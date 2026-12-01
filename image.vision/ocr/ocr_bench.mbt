///|
/// # 英文字符识别基准（S30）
///
/// 目标不是"测一遍就算"，而是把 GAP-22 的 289/348 换成一个**能复跑、有阈值**的数字：
///
/// - 类别：0-9 + A-Z 共 36 类（与内建字库同集）；
/// - 倍率：3 / 4 / 5 三档（同一字符被渲染成不同像素密度）；
/// - 退化：`clean` 与 `degraded` 两档。退化档模拟扫描重采样——面积平均缩到 0.75 倍再双线性
///   放大回原尺寸、3×3 均值模糊、±8 灰度噪声（确定性伪随机，同一输入永远同一输出）。
///
/// 因此 36 × 3 × 2 = 216 个样本。判对的条件是**整张图只切出一个字符且值等于标签**，
/// 切多了或切少了都算错（宁可低估，不要靠"取第一个字符"把结果做漂亮）。

///|
/// 单字符的命中统计。
pub(all) struct OcrBenchChar {
  label : String
  hits : Int32
  total : Int32
}

///|
/// 一对混淆（真值 → 误判值，出现次数）。
pub(all) struct OcrConfusion {
  expect : String
  got : String
  count : Int32
}

///|
/// 整轮基准的结果。
pub(all) struct OcrBenchReport {
  cases : Int32
  hits : Int32
  accuracy : Double
  clean_accuracy : Double
  degraded_accuracy : Double
  per_char : Array[OcrBenchChar]
  confusion : Array[OcrConfusion]
}

///|
/// 36 类标签（0-9 / A-Z），顺序稳定。
pub fn ocr_bench_labels() -> Array[Char] {
  let labels : Array[Char] = []
  for code in 48..<58 {
    match code.to_char() {
      Some(ch) => labels.push(ch)
      None => ()
    }
  }
  for code in 65..<91 {
    match code.to_char() {
      Some(ch) => labels.push(ch)
      None => ()
    }
  }
  labels
}

///|
/// 确定性线性同余（噪声用）：不依赖外部随机源，四后端一致。
fn ab_lcg(seed : Int32) -> Int32 {
  (seed * 1103515245 + 12345) & 0x7FFFFFFF
}

///|
/// 面积平均缩放到 `ratio` 再双线性放大回原尺寸（模拟扫描重采样）。
fn ab_resample(img : @types.Image, ratio : Double) -> @types.Image {
  let w = img.width
  let h = img.height
  let sw = @types.int_max(1, (w.to_double() * ratio).to_int())
  let sh = @types.int_max(1, (h.to_double() * ratio).to_int())
  // 1) 下采样（每目标像素取源块均值）
  let small : Array[Byte] = Array::make(sw * sh, b'\xFF')
  for y in 0..<sh {
    for x in 0..<sw {
      let x0 = x * w / sw
      let x1 = @types.int_max(x0 + 1, (x + 1) * w / sw)
      let y0 = y * h / sh
      let y1 = @types.int_max(y0 + 1, (y + 1) * h / sh)
      let mut sum = 0.0
      let mut n = 0
      for sy in y0..<y1 {
        for sx in x0..<x1 {
          sum += img.data[sy * w + sx].to_double()
          n += 1
        }
      }
      small[y * sw + x] = (sum / n.to_double()).to_int().to_byte()
    }
  }
  // 2) 放大回原尺寸（双线性）
  let out : Array[Byte] = Array::make(w * h, b'\xFF')
  for y in 0..<h {
    for x in 0..<w {
      let fx = (x.to_double() + 0.5) * sw.to_double() / w.to_double() - 0.5
      let fy = (y.to_double() + 0.5) * sh.to_double() / h.to_double() - 0.5
      let x0 = fx.floor().to_int()
      let y0 = fy.floor().to_int()
      let dx = fx - x0.to_double()
      let dy = fy - y0.to_double()
      let pick = fn(px : Int32, py : Int32) -> Double {
        if px < 0 || py < 0 || px >= sw || py >= sh {
          255.0
        } else {
          small[py * sw + px].to_double()
        }
      }
      let v00 = pick(x0, y0)
      let v10 = pick(x0 + 1, y0)
      let v01 = pick(x0, y0 + 1)
      let v11 = pick(x0 + 1, y0 + 1)
      let top = v00 + (v10 - v00) * dx
      let bottom = v01 + (v11 - v01) * dx
      out[y * w + x] = (top + (bottom - top) * dy).to_int().to_byte()
    }
  }
  @types.Image::{
    width: w,
    height: h,
    channels: 1,
    data: Bytes::from_array(out),
  }
}

///|
/// 3×3 均值模糊 + ±8 灰度噪声。
fn ab_blur_noise(img : @types.Image, seed : Int32) -> @types.Image {
  let w = img.width
  let h = img.height
  let out : Array[Byte] = Array::make(w * h, b'\xFF')
  let mut state = seed
  for y in 0..<h {
    for x in 0..<w {
      let mut sum = 0.0
      let mut n = 0
      for dy in -1..<2 {
        for dx in -1..<2 {
          let sx = x + dx
          let sy = y + dy
          if sx >= 0 && sy >= 0 && sx < w && sy < h {
            sum += img.data[sy * w + sx].to_double()
            n += 1
          }
        }
      }
      state = ab_lcg(state)
      let noise = state % 17 - 8
      let v = sum / n.to_double() + noise.to_double()
      let clamped = if v < 0.0 { 0.0 } else if v > 255.0 { 255.0 } else { v }
      out[y * w + x] = clamped.to_int().to_byte()
    }
  }
  @types.Image::{
    width: w,
    height: h,
    channels: 1,
    data: Bytes::from_array(out),
  }
}

///|
/// 造一个基准样本：`mode` 为 `clean` / `degraded`。
fn ab_sample(ch : Char, scale : Int32, degraded : Bool) -> @types.Image? {
  match render_glyph(ch, scale~, margin=8) {
    None => None
    Some(img) =>
      if degraded {
        Some(ab_blur_noise(ab_resample(img, 0.75), scale * 7919 + 13))
      } else {
        Some(img)
      }
  }
}

///|
/// 跑整轮基准：36 类 × 3 档倍率 × 2 档退化 = 216 个样本。
pub fn ocr_letter_bench() -> OcrBenchReport raise @types.LoadError {
  let labels = ocr_bench_labels()
  let per_char : Array[OcrBenchChar] = []
  let conf : Array[OcrConfusion] = []
  let mut cases = 0
  let mut hits = 0
  let mut clean_cases = 0
  let mut clean_hits = 0
  let mut degraded_cases = 0
  let mut degraded_hits = 0
  for ch in labels {
    let label = ch.to_string()
    let mut ch_hits = 0
    let mut ch_total = 0
    for scale in [3, 4, 5] {
      for degraded in [false, true] {
        match ab_sample(ch, scale, degraded) {
          None => ()
          Some(img) => {
            let res = recognize_english(img)
            let text = res.text
            // 只认「单字符且等于标签」；切多头/切秃都不算对
            let ok = text.length() == 1 && text == label
            cases += 1
            ch_total += 1
            if degraded {
              degraded_cases += 1
            } else {
              clean_cases += 1
            }
            if ok {
              hits += 1
              ch_hits += 1
              if degraded {
                degraded_hits += 1
              } else {
                clean_hits += 1
              }
            } else {
              let got = if text == "" { "(空)" } else { text }
              let mut found = false
              for i in 0..<conf.length() {
                if conf[i].expect == label && conf[i].got == got {
                  conf[i] = OcrConfusion::{
                    expect: label,
                    got,
                    count: conf[i].count + 1,
                  }
                  found = true
                }
              }
              if !found {
                conf.push(OcrConfusion::{ expect: label, got, count: 1, })
              }
            }
          }
        }
      }
    }
    per_char.push(OcrBenchChar::{ label, hits: ch_hits, total: ch_total, })
  }
  // 混淆对按次数降序（手写冒泡：数组最多几十项，不值得引排序依赖）
  let mut i = 0
  while i < conf.length() {
    let mut j = i + 1
    while j < conf.length() {
      if conf[j].count > conf[i].count {
        let tmp = conf[i]
        conf[i] = conf[j]
        conf[j] = tmp
      }
      j += 1
    }
    i += 1
  }
  let acc = if cases > 0 { hits.to_double() / cases.to_double() } else { 0.0 }
  {
    cases,
    hits,
    accuracy: acc,
    clean_accuracy: if clean_cases > 0 {
      clean_hits.to_double() / clean_cases.to_double()
    } else {
      0.0
    },
    degraded_accuracy: if degraded_cases > 0 {
      degraded_hits.to_double() / degraded_cases.to_double()
    } else {
      0.0
    },
    per_char,
    confusion: conf,
  }
}
