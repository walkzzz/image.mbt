///|
/// # doc-scan：文档拍照增强
///
/// 手机拍纸张的典型退化是「光照不均 + 低对比 + 轻微噪声」，文字本身并不糊。
/// 所以链路不是猛锐化，而是：灰度 → CLAHE 把局部光照拉平 → 局部自适应二值化把墨/纸切开。
///
/// 验收口径用可核查的数，而不是"看起来清楚"：`count_text_lines` 对原图与产图各数一次
/// 文本行（行投影上连续墨行段），`steps` 里记 `before` / `after`，调用方直接比。

///|
/// 取按 BT.709 近似的灰度值（1 通道直接返回）。
fn ds_gray(img : @types.Image, x : Int32, y : Int32) -> Int32 {
  let ch = img.channels
  let base = (y * img.width + x) * ch
  if ch == 1 {
    return img.data[base].to_int()
  }
  let r = img.data[base].to_int()
  let g = img.data[base + 1].to_int()
  let b = img.data[base + 2].to_int()
  (r * 77 + g * 150 + b * 29) / 256
}

///|
/// 数文本行：某行暗像素（<128）达到宽度 1/4 记为「墨行」，连续墨行段高 ≥3 算一行。
///
/// 采样步长 2——行计数只要行间结构，不必逐像素；3000×4000 的照片也只扫 1/4 的点。
pub fn count_text_lines(img : @types.Image) -> Int32 {
  let w = img.width
  let h = img.height
  if w <= 0 || h <= 0 {
    return 0
  }
  let cols = (w + 1) / 2
  let need = if cols / 4 > 2 { cols / 4 } else { 2 }
  let mut lines = 0
  let mut run = 0
  for y in 0..<h {
    let mut ink = 0
    let mut x = 0
    while x < w {
      if ds_gray(img, x, y) < 128 {
        ink = ink + 1
      }
      x = x + 2
    }
    if ink >= need {
      run = run + 1
    } else {
      if run >= 3 {
        lines = lines + 1
      }
      run = 0
    }
  }
  if run >= 3 {
    lines = lines + 1
  }
  lines
}

///|
/// doc-scan Recipe：读 → 灰度 → CLAHE 去光照 → 自适应高斯二值化 → 编码。
///
/// 输出固定 1 通道（黑白文本图），适合再给 OCR；`longest` 会在二值化之后按长边缩一次，
/// 让「先增强再缩」而不是「先缩再增强」——后者会把细笔画先糊掉。
fn recipe_doc_scan(
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  let steps : Array[StepRec] = []
  let img = step_decode(data, steps)
  let before = count_text_lines(img)
  let gray = @color.to_grayscale(img) catch {
    e => raise @types.image_error_from_load(e)
  }
  steps.push({
    name: "grayscale",
    note: "",
    width: gray.width,
    height: gray.height,
    bytes: -1,
    ms: seg_ms(),
  })
  let flat = @color.clahe(gray, 8, 2.0) catch {
    e => raise @types.image_error_from_load(e)
  }
  steps.push({
    name: "flatten",
    note: "clahe tile=8 clip=2",
    width: flat.width,
    height: flat.height,
    bytes: -1,
    ms: seg_ms(),
  })
  let bin = @color.adaptive_threshold_gaussian(flat, 15, 10) catch {
    e => raise @types.image_error_from_load(e)
  }
  steps.push({
    name: "binarize",
    note: "gaussian block=15 c=10",
    width: bin.width,
    height: bin.height,
    bytes: -1,
    ms: seg_ms(),
  })
  let after = count_text_lines(bin)
  steps.push({
    name: "text-lines",
    note: "before=\{before} after=\{after}",
    width: bin.width,
    height: bin.height,
    bytes: -1,
    ms: seg_ms(),
  })
  let mut cur = bin
  let (tw, th) = fit_longest(cur, opts.longest)
  if tw != cur.width || th != cur.height {
    cur = @transform.resize_to_contain(
      cur,
      tw,
      th,
      Array::make(1, (255 : Byte)),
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
    recipe: "doc-scan",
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
