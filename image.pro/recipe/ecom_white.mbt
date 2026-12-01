///|
/// # ecom-white：电商白底图
///
/// 商品图的第一道工序是"去背景换纯白 + 补成正方形"。这里没有语义分割模型，
/// 走的是**边框估计 + 距离掩膜 + 最大连通域 + 掩膜收缩**这套几何/统计路线：
///
/// 1. 四条边 5% 环的均值当背景色（主图背景通常是纯色影棚，均值足够稳）；
/// 2. 逐像素与背景色的曼哈顿距离超 `tol` 判前景；
/// 3. `connected_components(8)` 取面积最大的块，扔掉反光点/粉尘噪点；
/// 4. 掩膜先闭运算补洞、再 `erode` 一次把 1px 边吃掉——这一步就是"光晕 ≤2px"的实现：
///    合成时对掩膜做**硬判**（>0 才拷原像素），边界不存在半透明混色；
/// 5. 白底合成 + 居中 pad 成正方形。
///
/// 验收用两个可核查的数：`border_white_mean`（外框均值 ≥250）、`halo_pixels`
/// （"非纯白但接近白"的像素数，白底干净时应为 0）。

///|
/// 外框 5% 环的逐通道均值，当作背景色。
fn ew_bg_color(img : @types.Image) -> (Int32, Int32, Int32) {
  let w = img.width
  let h = img.height
  let ch = img.channels
  let band_x = if w / 20 > 1 { w / 20 } else { 1 }
  let band_y = if h / 20 > 1 { h / 20 } else { 1 }
  let mut sr = 0
  let mut sg = 0
  let mut sb = 0
  let mut n = 0
  for y in 0..<h {
    let is_edge_row = y < band_y || y >= h - band_y
    let mut x = 0
    while x < w {
      let is_edge_col = x < band_x || x >= w - band_x
      if is_edge_row || is_edge_col {
        let base = (y * w + x) * ch
        if ch == 1 {
          let g = img.data[base].to_int()
          sr = sr + g
          sg = sg + g
          sb = sb + g
        } else {
          sr = sr + img.data[base].to_int()
          sg = sg + img.data[base + 1].to_int()
          sb = sb + img.data[base + 2].to_int()
        }
        n = n + 1
      }
      x = x + 2
    }
  }
  if n == 0 {
    (255, 255, 255)
  } else {
    (sr / n, sg / n, sb / n)
  }
}

///|
/// 距离掩膜：与背景色的曼哈顿距离和 > `tol * 3` 记前景（1 通道 0/255）。
fn ew_mask(
  img : @types.Image,
  bg : (Int32, Int32, Int32),
  tol : Int32,
) -> @types.Image {
  let (br, bgg, bb) = bg
  let w = img.width
  let h = img.height
  let ch = img.channels
  let n = w * h
  let out : Array[Byte] = Array::make(n, (0 : Byte))
  let need = tol * 3
  for i in 0..<n {
    let base = i * ch
    let (r, g, b) = if ch == 1 {
      (
        img.data[base].to_int(),
        img.data[base].to_int(),
        img.data[base].to_int(),
      )
    } else {
      (
        img.data[base].to_int(),
        img.data[base + 1].to_int(),
        img.data[base + 2].to_int(),
      )
    }
    let d = (r - br).abs() + (g - bgg).abs() + (b - bb).abs()
    if d > need {
      out[i] = b'\xFF'
    }
  }
  { width: w, height: h, channels: 1, data: Bytes::from_array(out), }
}

///|
/// 只保留面积最大的连通域，其余置 0。返回 (新掩膜, 该块面积)。
fn ew_largest(
  mask : @types.Image,
) -> (@types.Image, Int32) raise @types.LoadError {
  let (lab, comps) = @segment.connected_components(mask, 8)
  if comps.length() == 0 {
    return (mask, 0)
  }
  let mut best : @segment.ConnectedComponent = comps[0]
  for c in comps {
    if c.area > best.area {
      best = c
    }
  }
  let n = mask.width * mask.height
  let out : Array[Byte] = Array::make(n, (0 : Byte))
  for i in 0..<n {
    if lab.labels[i] == best.label {
      out[i] = b'\xFF'
    }
  }
  (
    {
      width: mask.width,
      height: mask.height,
      channels: 1,
      data: Bytes::from_array(out),
    },
    best.area,
  )
}

///|
/// 白底合成：掩膜 >0 的像素拷原图，其余涂白。硬判，不做 alpha 混合。
fn ew_compose(img : @types.Image, mask : @types.Image) -> @types.Image {
  let w = img.width
  let h = img.height
  let ch = img.channels
  let n = w * h
  let out : Array[Byte] = Array::make(n * ch, (255 : Byte))
  for i in 0..<n {
    if mask.data[i].to_int() > 0 {
      let base = i * ch
      for c in 0..<ch {
        out[base + c] = img.data[base + c]
      }
    }
  }
  { width: w, height: h, channels: ch, data: Bytes::from_array(out), }
}

///|
/// 居中 pad 成正方形（白底）。不缩放，只补边。
fn ew_pad_square(img : @types.Image) -> @types.Image {
  let side = if img.width >= img.height { img.width } else { img.height }
  if side == img.width && side == img.height {
    return img
  }
  let ch = img.channels
  let out : Array[Byte] = Array::make(side * side * ch, (255 : Byte))
  let ox = (side - img.width) / 2
  let oy = (side - img.height) / 2
  for y in 0..<img.height {
    for x in 0..<img.width {
      let si = (y * img.width + x) * ch
      let di = ((y + oy) * side + (x + ox)) * ch
      for c in 0..<ch {
        out[di + c] = img.data[si + c]
      }
    }
  }
  { width: side, height: side, channels: ch, data: Bytes::from_array(out), }
}

///|
/// 外框 5% 环的像素均值（白底图应 ≥250）。验收口径：背景干净，不靠目视。
pub fn border_white_mean(img : @types.Image) -> Double {
  let w = img.width
  let h = img.height
  let ch = img.channels
  let band_x = if w / 20 > 1 { w / 20 } else { 1 }
  let band_y = if h / 20 > 1 { h / 20 } else { 1 }
  let mut sum = 0.0
  let mut n = 0
  for y in 0..<h {
    let is_edge_row = y < band_y || y >= h - band_y
    let mut x = 0
    while x < w {
      let is_edge_col = x < band_x || x >= w - band_x
      if is_edge_row || is_edge_col {
        let base = (y * w + x) * ch
        let v = if ch == 1 {
          img.data[base].to_int()
        } else {
          let r = img.data[base].to_int()
          let g = img.data[base + 1].to_int()
          let b = img.data[base + 2].to_int()
          (r * 77 + g * 150 + b * 29) / 256
        }
        sum = sum + v.to_double()
        n = n + 1
      }
      x = x + 2
    }
  }
  if n == 0 {
    return 255.0
  }
  sum / n.to_double()
}

///|
/// 「光晕像素」：不是纯白、但离白很近（三通道和距白 < `tol * 3`）的像素数。
/// 白底硬判合成后该值应为 0；非 0 说明掩膜把背景混色带进了商品边缘。
pub fn halo_pixels(img : @types.Image, tol : Int32) -> Int32 {
  let w = img.width
  let h = img.height
  let ch = img.channels
  let n = w * h
  let near = tol * 3
  let mut count = 0
  for i in 0..<n {
    let base = i * ch
    let (r, g, b) = if ch == 1 {
      (
        img.data[base].to_int(),
        img.data[base].to_int(),
        img.data[base].to_int(),
      )
    } else {
      (
        img.data[base].to_int(),
        img.data[base + 1].to_int(),
        img.data[base + 2].to_int(),
      )
    }
    let d = (255 - r).abs() + (255 - g).abs() + (255 - b).abs()
    if d > 0 && d < near {
      count = count + 1
    }
  }
  count
}

///|
/// ecom-white Recipe：读 → 边框估背景 → 距离掩膜 → 最大连通域 → 闭运算 + 收缩 → 白底合成 → 方形补齐 → 编码。
///
/// `tol` 由 `block` 旋钮控制（默认 36）：越大越"宽进"，把接近背景的浅色商品也当前景。
/// 掩膜为空（整图就是背景色）时不硬抠，原图直接方形补齐，`steps` 记 `no-foreground`。
fn recipe_ecom_white(
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  let steps : Array[StepRec] = []
  let img = step_decode(data, steps)
  let tol = if opts.block > 0 { opts.block } else { 36 }
  let bg = ew_bg_color(img)
  let (br, bgg, bb) = bg
  steps.push({
    name: "bg-estimate",
    note: "rgb=\{br},\{bgg},\{bb}",
    width: img.width,
    height: img.height,
    bytes: -1,
    ms: seg_ms(),
  })
  let raw = ew_mask(img, bg, tol)
  steps.push({
    name: "mask",
    note: "tol=\{tol}",
    width: img.width,
    height: img.height,
    bytes: -1,
    ms: seg_ms(),
  })
  let closed = @segment.morph_close(raw)
  let (big, area) = ew_largest(closed) catch {
    e => raise @types.image_error_from_load(e)
  }
  steps.push({
    name: "largest",
    note: "area=\{area}",
    width: img.width,
    height: img.height,
    bytes: -1,
    ms: seg_ms(),
  })
  let mut out = if area > 0 {
    // 收缩 1px：掩膜边界那圈混着背景色，硬拷会把灰边带进白底
    let shrunk = @segment.erode(big)
    steps.push({
      name: "shrink",
      note: "erode 1",
      width: img.width,
      height: img.height,
      bytes: -1,
      ms: seg_ms(),
    })
    ew_compose(img, shrunk)
  } else {
    steps.push({
      name: "compose",
      note: "no-foreground",
      width: img.width,
      height: img.height,
      bytes: -1,
      ms: seg_ms(),
    })
    img
  }
  if area > 0 {
    steps.push({
      name: "compose",
      note: "white-bg",
      width: out.width,
      height: out.height,
      bytes: -1,
      ms: seg_ms(),
    })
  }
  let squared = ew_pad_square(out)
  if squared.width != out.width || squared.height != out.height {
    steps.push({
      name: "pad-square",
      note: "side=\{squared.width}",
      width: squared.width,
      height: squared.height,
      bytes: -1,
      ms: seg_ms(),
    })
    out = squared
  }
  let (tw, th) = fit_longest(out, opts.longest)
  let mut cur = out
  if tw != cur.width || th != cur.height {
    cur = @transform.resize_to_contain(
      cur,
      tw,
      th,
      Array::make(cur.channels, (255 : Byte)),
    ) catch {
      e => raise @types.image_error_from_load(e)
    }
    steps.push({
      name: "resize",
      note: "",
      width: cur.width,
      height: cur.height,
      bytes: -1,
      ms: seg_ms(),
    })
  }
  let fmt0 = pick_format(cur, opts.format)
  let (bytes, q0) = encode_fit(cur, fmt0, opts.quality, opts.max_bytes)
  steps.push({
    name: "encode",
    note: "quality=\{q0}",
    width: cur.width,
    height: cur.height,
    bytes: bytes.length().to_int(),
    ms: seg_ms(),
  })
  {
    recipe: "ecom-white",
    image: cur,
    bytes,
    format: fmt0,
    steps,
    quality: q0,
    redacted: 0,
    blurred: false,
    codes: [],
  }
}
