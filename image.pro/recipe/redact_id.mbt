///|
/// # redact-id：证件 / 票据脱敏
///
/// 与 `sanitize` 的分工：`sanitize` 是"给框就打码"（块均值，适合对外发图前手标），
/// `redact-id` 是**先自动找敏感区、再实心覆盖**：
///
/// - 自动命中：复用 `scan_codes` 的条码/二维码结果（证件号、票据码就在这些框里），
///   每个命中框外扩 `pad` 像素；
/// - 手工补充：`opts.regions` 里的框同样处理（人脸、签名等条码找不到的东西）；
/// - 覆盖方式**不可逆**：整块填纯黑，不做块均值/模糊——均值仍可能被反解，实心填才叫脱敏；
/// - 编码即剥离元数据（我们本来就不写 EXIF）。
///
/// 验收口径：`diff_pixels(orig, out)` 在脱敏区内必须全部不同，`solid_pixels(out, 0)`
/// 精确等于各框面积（并集不重叠时）。

///|
/// 判断某一行在 `[x0, x1)` 带内是不是"条纹行"：相邻像素亮度跳变（>40）至少 6 次。
/// 条码行必满足（几十条黑白交替），文字行与空白行达不到。
fn ri_row_is_striped(
  img : @types.Image,
  x0 : Int32,
  x1 : Int32,
  y : Int32,
) -> Bool {
  let w = img.width
  let ch = img.channels
  let mut jumps = 0
  let mut prev = -1
  let mut x = x0
  while x < x1 {
    let base = (y * w + x) * ch
    let v = if ch == 1 {
      img.data[base].to_int()
    } else {
      let r = img.data[base].to_int()
      let g = img.data[base + 1].to_int()
      let b = img.data[base + 2].to_int()
      (r * 77 + g * 150 + b * 29) / 256
    }
    if prev >= 0 && (v - prev).abs() > 40 {
      jumps = jumps + 1
    }
    prev = v
    x = x + 1
  }
  jumps >= 6
}

///|
/// 把"扫描线那一行"扩成整条码带：从命中行向上/下连续找条纹行，返回 `[top, bot)`。
///
/// 解码器只在一条扫描线上定位，回执里的 `height` 常是 1；不扩高就只涂一条线，
///
/// 脱敏等于没脱。这是 `redact-id` 必须自己补的一步。
fn ri_code_band(
  img : @types.Image,
  x0 : Int32,
  x1 : Int32,
  y_hint : Int32,
) -> (Int32, Int32) {
  let w = img.width
  let h = img.height
  let lx = if x0 < 0 { 0 } else { x0 }
  let rx = if x1 > w { w } else { x1 }
  let mut top = if y_hint < 0 { 0 } else { y_hint }
  while top > 0 && ri_row_is_striped(img, lx, rx, top - 1) {
    top = top - 1
  }
  let mut bot = top + 1
  while bot < h && ri_row_is_striped(img, lx, rx, bot) {
    bot = bot + 1
  }
  (top, bot)
}

///|
/// 实心覆盖：把 `r` 内所有像素填成 `(rv,gv,bv)`，越界部分夹到边界（不 panic）。
/// 4 通道保留 alpha 原值——脱敏不该顺手改透明度。
pub fn solid_fill(
  img : @types.Image,
  r : @types.Region,
  rv : Byte,
  gv : Byte,
  bv : Byte,
) -> @types.Image {
  let w = img.width
  let h = img.height
  let ch = img.channels
  let x0 = if r.x < 0 { 0 } else { r.x }
  let y0 = if r.y < 0 { 0 } else { r.y }
  let x1 = if r.x + r.w > w { w } else { r.x + r.w }
  let y1 = if r.y + r.h > h { h } else { r.y + r.h }
  let n = img.data.length()
  let out : Array[Byte] = Array::make(n, (0 : Byte))
  for i in 0..<n {
    out[i] = img.data[i]
  }
  if x1 <= x0 || y1 <= y0 {
    return { width: w, height: h, channels: ch, data: Bytes::from_array(out), }
  }
  for y in y0..<y1 {
    for x in x0..<x1 {
      let base = (y * w + x) * ch
      if ch == 1 {
        out[base] = rv
      } else {
        out[base] = rv
        out[base + 1] = gv
        out[base + 2] = bv
      }
    }
  }
  { width: w, height: h, channels: ch, data: Bytes::from_array(out), }
}

///|
/// 两张同尺寸同通道图里"像素值不同"的像素数（任一通道不同即计 1）。
pub fn diff_pixels(a : @types.Image, b : @types.Image) -> Int32 {
  if a.width != b.width || a.height != b.height || a.channels != b.channels {
    return -1
  }
  let ch = a.channels
  let n = a.width * a.height
  let mut count = 0
  for i in 0..<n {
    let base = i * ch
    let mut same = true
    for c in 0..<ch {
      if a.data[base + c] != b.data[base + c] {
        same = false
        break
      }
    }
    if !same {
      count = count + 1
    }
  }
  count
}

///|
/// 统计纯 `(rv,gv,bv)` 的像素数（验收"实心黑铺满矩形"）。
pub fn solid_pixels(
  img : @types.Image,
  rv : Byte,
  gv : Byte,
  bv : Byte,
) -> Int32 {
  let ch = img.channels
  let n = img.width * img.height
  let mut count = 0
  for i in 0..<n {
    let base = i * ch
    let hit = if ch == 1 {
      img.data[base] == rv
    } else {
      img.data[base] == rv &&
      img.data[base + 1] == gv &&
      img.data[base + 2] == bv
    }
    if hit {
      count = count + 1
    }
  }
  count
}

///|
/// redact-id Recipe：读 →（自动命中条码区 + 手工框）实心覆盖 → 编码。
///
/// 无命中且无手工框时不失败：返回原图并记 `nothing-to-redact`——证件扫描件可能真没码，
/// 让调用方自己判断要不要补框。
fn recipe_redact_id(
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  let steps : Array[StepRec] = []
  let img0 = step_decode(data, steps)
  let mut img = img0
  let pad = if opts.block > 0 { opts.block } else { 4 }
  let hits = scan_codes(img)
  steps.push({
    name: "scan",
    note: "hits=\{hits.length()}",
    width: img.width,
    height: img.height,
    bytes: -1,
    ms: seg_ms(),
  })
  let mut auto = 0
  for hit in hits {
    let (top, bot) = ri_code_band(
      img,
      hit.x,
      hit.x + hit.width,
      hit.y + hit.height / 2,
    )
    let r = @types.Region::new(
      hit.x - pad,
      top - pad,
      hit.width + pad * 2,
      bot - top + pad * 2,
    )
    img = solid_fill(img, r, b'\x00', b'\x00', b'\x00')
    auto = auto + 1
  }
  if auto > 0 {
    steps.push({
      name: "redact-auto",
      note: "blocks=\{auto} pad=\{pad}",
      width: img.width,
      height: img.height,
      bytes: -1,
      ms: seg_ms(),
    })
  }
  let mut manual = 0
  for r in opts.regions {
    img = solid_fill(img, r, b'\x00', b'\x00', b'\x00')
    manual = manual + 1
  }
  if manual > 0 {
    steps.push({
      name: "redact-manual",
      note: "blocks=\{manual}",
      width: img.width,
      height: img.height,
      bytes: -1,
      ms: seg_ms(),
    })
  }
  if auto == 0 && manual == 0 {
    steps.push({
      name: "redact",
      note: "nothing-to-redact",
      width: img.width,
      height: img.height,
      bytes: -1,
      ms: seg_ms(),
    })
  }
  let (tw, th) = fit_longest(img, opts.longest)
  let mut cur = img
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
    recipe: "redact-id",
    image: cur,
    bytes,
    format: fmt0,
    steps,
    quality: q0,
    redacted: auto + manual,
    blurred: false,
    codes: hits,
  }
}
