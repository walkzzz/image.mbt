///|
/// # 英文 OCR ocr/english_ocr
///
/// 图像处理库子模块
/// 图像处理库子模块 Image processing library submodule
// 英文 OCR
// 数字+字母识别（0-9, A-Z, a-z）

///|
/// 英文 OCR 配置
#derive(Eq, @debug.Debug)
pub(all) struct EnglishOcrConfig {
  min_char_width : Int32
  max_char_width : Int32
  target_size : Int32
  distance_metric : String
  case_sensitive : Bool
}

///|
pub extend EnglishOcrConfig with Eq::{not_equal, equal}

///|
pub extend EnglishOcrConfig with @debug.Debug::{to_repr}

///|
/// 创建默认英文 OCR 配置
pub fn english_ocr_default_config() -> EnglishOcrConfig {
  EnglishOcrConfig::{
    min_char_width: 5,
    max_char_width: 60,
    target_size: 32,
    distance_metric: "euclidean",
    case_sensitive: false,
  }
}

///|
/// 生成英文字符模板（0-9, A-Z / 可选 a-z）。
///
/// 模板不是手画形状，而是从内建 5×7 字库（`glyph_bank.mbt`）**用与样本同一条链路渲染**：
/// 渲染 → 裁到墨迹包围盒 → 缩放到 `target_size` → 取 `grid×grid` 密度。
/// 每个字符给 `scales` 里的每个整数倍各出一份模板（默认 3/4/5），匹配时取最小距离，
/// 用来吸收"同一字符被渲染成不同像素密度"时的取整抖动。
pub fn generate_english_templates(
  case_sensitive~ : Bool = false,
  target_size~ : Int32 = 32,
  grid_size~ : Int32 = 8,
  scales~ : Array[Int32] = [3, 4, 5],
) -> Array[(String, Array[Double])] {
  let templates : Array[(String, Array[Double])] = []
  let push_char = (label : String, ch : Char) => {
    for scale in scales {
      match glyph_template_features(ch, scale, target_size, grid_size) {
        Some(features) => templates.push((label, features))
        None => ()
      }
    }
  }
  // 数字 0-9
  for digit in 0..<10 {
    match (48 + digit).to_char() {
      Some(ch) => push_char(ch.to_string(), ch)
      None => ()
    }
  }
  // 大写字母 A-Z
  for code in 65..<91 {
    match code.to_char() {
      Some(ch) => push_char(ch.to_string(), ch)
      None => ()
    }
  }
  // 区分大小写时补小写（字库折叠到大写，但标签要保留小写）
  if case_sensitive {
    for code in 97..<123 {
      match code.to_char() {
        Some(ch) => push_char(ch.to_string(), ch)
        None => ()
      }
    }
  }
  templates
}

///|
/// 墨迹包围盒（白底 255 / 黑字 <= 128）。
fn glyph_ink_box(img : @types.Image) -> (Int32, Int32, Int32, Int32) {
  let w = img.width
  let h = img.height
  let mut min_x = w
  let mut min_y = h
  let mut max_x = -1
  let mut max_y = -1
  for y in 0..<h {
    for x in 0..<w {
      if img.data[y * w + x].to_int() > 128 {
        if x < min_x {
          min_x = x
        }
        if y < min_y {
          min_y = y
        }
        if x > max_x {
          max_x = x
        }
        if y > max_y {
          max_y = y
        }
      }
    }
  }
  if max_x < 0 || max_y < 0 {
    return (0, 0, w, h)
  }
  (min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)
}

///|
/// 单个字符在给定渲染倍率下的模板特征。
///
/// 与 `recognize_english` 的样本路径逐段对齐：同一渲染器 → 同一 bbox 裁剪 →
/// 同一 `extract_char_region_english` 缩放 → 同一 `extract_char_features_english` 密度。
fn glyph_template_features(
  ch : Char,
  scale : Int32,
  target_size : Int32,
  grid_size : Int32,
) -> Array[Double]? {
  match render_glyph(ch, scale~, margin=4) {
    None => None
    Some(img) => {
      let (bx, by, bw, bh) = glyph_ink_box(img)
      let norm = extract_char_region_english(img, bx, by, bw, bh, target_size)
      Some(extract_char_features_english(norm, grid_size))
    }
  }
}

///|
/// 英文 OCR 识别（完整流水线）
pub fn recognize_english(
  img : @types.Image,
  config? : EnglishOcrConfig,
) -> OcrResult raise @types.LoadError {
  // 输入验证
  if img.width <= 0 || img.height <= 0 {
    raise @types.LoadError::DecodeFailed(
      "recognize_english: 图像尺寸必须大于0",
    )
  }
  if img.channels != 1 {
    raise @types.LoadError::DecodeFailed(
      "recognize_english: 仅支持单通道灰度图",
    )
  }
  let expected_size = img.width * img.height
  if img.data.length() != expected_size {
    raise @types.LoadError::DecodeFailed(
      "recognize_english: 数据大小不匹配，期望 " +
      expected_size.to_string() +
      "，实际 " +
      img.data.length().to_string(),
    )
  }

  let cfg = match config {
    Some(c) => c
    None => english_ocr_default_config()
  }
  // 配置验证
  if cfg.min_char_width <= 0 {
    raise @types.LoadError::DecodeFailed(
      "recognize_english: min_char_width必须大于0",
    )
  }
  if cfg.max_char_width < cfg.min_char_width {
    raise @types.LoadError::DecodeFailed(
      "recognize_english: max_char_width不能小于min_char_width",
    )
  }
  if cfg.target_size <= 0 {
    raise @types.LoadError::DecodeFailed(
      "recognize_english: target_size必须大于0",
    )
  }
  // 1. 预处理
  // 极性归一 + 二值快路径：整链前景约定是「墨=亮」，输入可能是白底黑字
  let preprocessed = ocr_prepare_ink(img)
  // 2. 字符分割
  let char_regions = complete_char_segmentation(
    preprocessed,
    min_char_width=cfg.min_char_width,
    max_char_width=cfg.max_char_width,
  )
  // 3. 生成模板
  let templates = generate_english_templates(
    case_sensitive=cfg.case_sensitive,
    target_size=cfg.target_size,
  )
  // 4. 对每个字符进行识别
  let char_results : Array[OcrCharResult] = []
  let mut text = ""
  let mut total_confidence = 0.0
  for _tup0 in char_regions {
    let (x, y, w, h) = _tup0
    // 提取字符图像
    let char_img = extract_char_region_english(
      preprocessed,
      x,
      y,
      w,
      h,
      cfg.target_size,
    )
    // 提取特征
    let features = extract_char_features_english(char_img, 8)
    // 模板匹配
    let result = match_template_english(
      features,
      templates,
      cfg.distance_metric,
    )
    text += result.0
    total_confidence += result.1
    char_results.push(OcrCharResult::{
      char: result.0,
      confidence: result.1,
      x,
      y,
      width: w,
      height: h,
    })
  }
  let avg_confidence = if char_results.length() > 0 {
    total_confidence / char_results.length().to_double()
  } else {
    0.0
  }
  OcrResult::{ text, confidence: avg_confidence, characters: char_results, }
}

///|
/// 提取字符区域（英文OCR专用）
fn extract_char_region_english(
  img : @types.Image,
  x : Int32,
  y : Int32,
  width : Int32,
  height : Int32,
  target_size : Int32,
) -> @types.Image {
  let w = img.width
  let h = img.height
  let crop_w = if x + width > w { w - x } else { width }
  let crop_h = if y + height > h { h - y } else { height }
  if crop_w <= 0 || crop_h <= 0 {
    let empty : Array[Byte] = Array::make(target_size * target_size, b'\x00')
    return @types.Image::{
      width: target_size,
      height: target_size,
      channels: 1,
      data: Bytes::from_array(empty),
    }
  }
  let scale = if crop_w > crop_h {
    target_size.to_double() / crop_w.to_double()
  } else {
    target_size.to_double() / crop_h.to_double()
  }
  let new_w = @types.int_max(1, (crop_w.to_double() * scale).to_int())
  let new_h = @types.int_max(1, (crop_h.to_double() * scale).to_int())
  let offset_x = (target_size - new_w) / 2
  let offset_y = (target_size - new_h) / 2
  let out : Array[Byte] = Array::make(target_size * target_size, b'\x00')
  let data = img.data
  for py in 0..<new_h {
    for px in 0..<new_w {
      let src_x = x + px * crop_w / new_w
      let src_y = y + py * crop_h / new_h
      if src_x < w && src_y < h {
        out[(offset_y + py) * target_size + (offset_x + px)] = data[src_y * w +
          src_x]
      }
    }
  }
  @types.Image::{
    width: target_size,
    height: target_size,
    channels: 1,
    data: Bytes::from_array(out),
  }
}

///|
/// 提取字符特征（英文OCR专用）
fn extract_char_features_english(
  char_img : @types.Image,
  grid_size : Int32,
) -> Array[Double] {
  let w = char_img.width
  let h = char_img.height
  let data = char_img.data
  let cell_w = w / grid_size
  let cell_h = h / grid_size
  let features : Array[Double] = []
  for r in 0..<grid_size {
    for c in 0..<grid_size {
      let mut count = 0
      let mut total = 0
      for py in 0..<cell_h {
        for px in 0..<cell_w {
          let sx = c * cell_w + px
          let sy = r * cell_h + py
          if sx < w && sy < h {
            total += 1
            if data[sy * w + sx].to_int() > 128 {
              count += 1
            }
          }
        }
      }
      let density = if total > 0 {
        count.to_double() / total.to_double()
      } else {
        0.0
      }
      features.push(density)
    }
  }
  features
}

///|
/// 模板匹配（英文OCR专用）
fn match_template_english(
  features : Array[Double],
  templates : Array[(String, Array[Double])],
  distance_metric : String,
) -> (String, Double) {
  let mut best_label = "?"
  let mut best_dist = 1000000.0
  for _tup1 in templates {
    let (label, template) = _tup1
    let dist = match distance_metric {
      "manhattan" => manhattan_distance_eng(features, template)
      "cosine" => cosine_distance_eng(features, template)
      _ => euclidean_distance_eng(features, template)
    }
    if dist < best_dist {
      best_dist = dist
      best_label = label
    }
  }
  let confidence = if best_dist > 0.0 { 1.0 / (1.0 + best_dist) } else { 1.0 }
  (best_label, confidence)
}

///|
/// 局部欧氏距离
fn euclidean_distance_eng(a : Array[Double], b : Array[Double]) -> Double {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  let mut sum_sq = 0.0
  for i in 0..<n {
    let diff = a[i] - b[i]
    sum_sq += diff * diff
  }
  sum_sq.sqrt()
}

///|
/// 局部曼哈顿距离
fn manhattan_distance_eng(a : Array[Double], b : Array[Double]) -> Double {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  let mut sum = 0.0
  for i in 0..<n {
    sum += (a[i] - b[i]).abs()
  }
  sum
}

///|
/// 局部余弦距离
fn cosine_distance_eng(a : Array[Double], b : Array[Double]) -> Double {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  let mut dot = 0.0
  let mut norm_a = 0.0
  let mut norm_b = 0.0
  for i in 0..<n {
    dot += a[i] * b[i]
    norm_a += a[i] * a[i]
    norm_b += b[i] * b[i]
  }
  let denom = norm_a.sqrt() * norm_b.sqrt()
  if denom > 0.0 {
    1.0 - dot / denom
  } else {
    1.0
  }
}
