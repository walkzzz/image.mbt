///|
/// # 质量口径（S29）
///
/// 把「这个处理到底劣化了多少」压成三件可复算的指标：
///
/// 1. **PSNR**（dB）：逐通道 MSE 推出的峰值信噪比，复用 `compute_psnr`；
/// 2. **SSIM**：分「全局版」与「窗口版」两种口径，窗口版按 `window×window` 不重叠块
///    逐块算局部统计量再取平均，对局部失真（块噪、局部糊）比全局版敏感得多；
/// 3. **体积比**（`candidate_bytes / reference_bytes`）：编码后字节数相对参考的变化倍数。
///
/// 三条同时给出才算「有承诺」：只看 PSNR 会漏掉结构塌陷，只看体积比会放过画质崩坏。
/// 阈值口径见 `default_quality_threshold`，违例项名字列在 `QualityReport.failed`，
/// CLI 与 golden 用例读同一份，避免两边各说一套。

///|
/// 质量判定阈值：三项各自的下限 / 上限。
///
/// - `min_psnr` 与 `min_ssim` 是**下限**（越大越好）；
/// - `max_volume_ratio` 是**上限**（越小越好，1.0 表示「不许变大」）。
pub(all) struct QualityThreshold {
  min_psnr : Double
  min_ssim : Double
  max_volume_ratio : Double
}

///|
/// 默认口径：PSNR ≥ 30 dB、窗口 SSIM ≥ 0.95、体积比 ≤ 1.0。
///
/// 30 dB 是「肉眼基本看不出差异」的常用下限，0.95 对窗口 SSIM 已经算严；
/// 体积比默认卡在 1.0，意味着**默认不承诺「变小又变好」**，要变小必须显式放宽。
pub fn default_quality_threshold() -> QualityThreshold {
  { min_psnr: 30.0, min_ssim: 0.95, max_volume_ratio: 1.0, }
}

///|
/// 一次质量评估的结果：三件指标 + 判定 + 违例项。
pub(all) struct QualityReport {
  psnr : Double
  ssim : Double
  ssim_windowed : Double
  mse : Double
  mae : Double
  reference_bytes : Int32
  candidate_bytes : Int32
  volume_ratio : Double
  pass : Bool
  failed : Array[String]
}

///|
pub impl @debug.Debug for QualityReport with fn to_repr(self : QualityReport) -> @debug.Repr {
  @debug.Repr::ctor("QualityReport", [
    (None, @debug.Repr::string(quality_report_to_string(self))),
  ])
}

///|
/// 两位小数格式化，四舍五入，负数保号。
///
/// 库里不依赖 `@string` 的浮点格式化（各后端输出宽度不一致，golden 会抖），
/// 统一走整数缩放。
fn q_fmtn(v : Double, digits : Int32) -> String {
  if v != v {
    return "nan"
  }
  let neg = v < 0.0
  let a = if neg { -v } else { v }
  let mut scale = 1.0
  let mut places = 0
  while places < digits {
    scale = scale * 10.0
    places += 1
  }
  let n = (a * scale + 0.5).to_int()
  let unit = scale.to_int()
  let int_part = n / unit
  let mut frac = n % unit
  let mut frac_s = ""
  // 补前导零：4 位时 0.0123 的 frac 是 123，要写成 0123。
  let mut pad = digits - 1
  while pad > 0 {
    let d = frac % 10
    frac_s = d.to_string() + frac_s
    frac = frac / 10
    pad -= 1
  }
  frac_s = (frac % 10).to_string() + frac_s
  let body = int_part.to_string() + "." + frac_s
  if neg {
    "-" + body
  } else {
    body
  }
}

///|
fn q_fmt2(v : Double) -> String {
  q_fmtn(v, 2)
}

///|
fn q_fmt4(v : Double) -> String {
  q_fmtn(v, 4)
}

///|
/// 体积比：`candidate_bytes / reference_bytes`。
///
/// 参考字节为 0 时无从比较，回 0.0（不当作违例，调用方用 `failed` 里没有 `volume` 判断）。
pub fn compute_volume_ratio(
  reference_bytes : Int32,
  candidate_bytes : Int32,
) -> Double {
  if reference_bytes <= 0 {
    return 0.0
  }
  candidate_bytes.to_double() / reference_bytes.to_double()
}

///|
/// 窗口版 SSIM：按 `window × window` 不重叠块逐块算 SSIM，再取块均值。
///
/// 与全局版（`compute_ssim`，整图一组统计量）的差别在**记账粒度**：
/// 整图只坏了一小块时，那点坏像素会把整图的均值/方差一起拖走，全局 SSIM 被放大成
/// 近乎整体扣分（实测 64×64 里 16×16 一块全白，全局版掉到 1e-3 量级）；窗口版只让
/// 受影响的块降分，结论是「64 块里坏了 4 块」，对「哪里坏了、坏多少」可解释。
/// `window <= 1` 或图太小（短边 < 2）时退化为全局版。
pub fn compute_ssim_windowed(
  img1 : @types.Image,
  img2 : @types.Image,
  window : Int32,
) -> Double {
  if img1.width != img2.width || img1.height != img2.height {
    return -1.0
  }
  let w = img1.width
  let h = img1.height
  if window <= 1 || w < 2 || h < 2 {
    return compute_ssim(img1, img2)
  }
  let channels = img1.channels.min(img2.channels)
  if channels <= 0 {
    return 0.0
  }
  let c1 = 0.01 * 255.0 * (0.01 * 255.0)
  let c2 = 0.03 * 255.0 * (0.03 * 255.0)
  let mut block_sum = 0.0
  let mut blocks = 0
  let mut by = 0
  while by < h {
    let y_end = (by + window).min(h)
    let mut bx = 0
    while bx < w {
      let x_end = (bx + window).min(w)
      let count = ((x_end - bx) * (y_end - by) * channels).to_double()
      // 块内统计量：均值 / 方差 / 协方差，一次遍历。
      let mut s1 = 0.0
      let mut s2 = 0.0
      let mut sq1 = 0.0
      let mut sq2 = 0.0
      let mut prod = 0.0
      for y in by..<y_end {
        for x in bx..<x_end {
          let idx = (y * w + x) * img1.channels
          let idx2 = (y * w + x) * img2.channels
          for c in 0..<channels {
            let v1 = img1.data[idx + c].to_double()
            let v2 = img2.data[idx2 + c].to_double()
            s1 += v1
            s2 += v2
            sq1 += v1 * v1
            sq2 += v2 * v2
            prod += v1 * v2
          }
        }
      }
      let m1 = s1 / count
      let m2 = s2 / count
      let var1 = sq1 / count - m1 * m1
      let var2 = sq2 / count - m2 * m2
      let covar = prod / count - m1 * m2
      let numerator = (2.0 * m1 * m2 + c1) * (2.0 * covar + c2)
      let denominator = (m1 * m1 + m2 * m2 + c1) * (var1 + var2 + c2)
      if denominator > 0.0 {
        block_sum += numerator / denominator
      }
      blocks += 1
      bx += window
    }
    by += window
  }
  if blocks > 0 {
    block_sum / blocks.to_double()
  } else {
    0.0
  }
}

///|
/// 一次评估：PSNR / SSIM（全局 + 窗口）/ MSE / MAE / 体积比 / 判定。
///
/// `reference_bytes` 是参考图编码后的字节数，`candidate_bytes` 是候选图编码后的字节数；
/// 传 0 表示未知，此时体积比记 0.0 且不参与判定。
pub fn evaluate_quality(
  reference : @types.Image,
  candidate : @types.Image,
  reference_bytes : Int32,
  candidate_bytes : Int32,
  threshold : QualityThreshold,
  window : Int32,
) -> QualityReport {
  let mse = compute_mse(reference, candidate)
  let mae = compute_mae(reference, candidate)
  let psnr = compute_psnr(reference, candidate)
  let ssim = compute_ssim(reference, candidate)
  let ssim_windowed = compute_ssim_windowed(reference, candidate, window)
  let volume_ratio = compute_volume_ratio(reference_bytes, candidate_bytes)
  let failed : Array[String] = []
  if psnr < threshold.min_psnr {
    failed.push("psnr")
  }
  if ssim_windowed < threshold.min_ssim {
    failed.push("ssim")
  }
  if reference_bytes > 0 &&
    candidate_bytes > 0 &&
    volume_ratio > threshold.max_volume_ratio {
    failed.push("volume")
  }
  {
    psnr,
    ssim,
    ssim_windowed,
    mse,
    mae,
    reference_bytes,
    candidate_bytes,
    volume_ratio,
    pass: failed.length() == 0,
    failed,
  }
}

///|
/// 判定串：`pass` 或 `fail:psnr,ssim`（违例项按检查顺序，逗号分隔，稳定可比）。
pub fn quality_verdict(report : QualityReport) -> String {
  if report.pass {
    return "pass"
  }
  let mut s = "fail:"
  for i in 0..<report.failed.length() {
    if i > 0 {
      s = s + ","
    }
    s = s + report.failed[i]
  }
  s
}

///|
/// 单行报告：`psnr=32.10 ssim=0.99 ssimw=0.98 mse=4.02 mae=1.51 vol=0.83 verdict=pass`。
///
/// 一行一个样本，golden 与 CI 日志可直接 diff。
pub fn quality_report_to_string(report : QualityReport) -> String {
  "psnr=" +
  q_fmt2(report.psnr) +
  " ssim=" +
  q_fmt4(report.ssim) +
  " ssimw=" +
  q_fmt4(report.ssim_windowed) +
  " mse=" +
  q_fmt2(report.mse) +
  " mae=" +
  q_fmt2(report.mae) +
  " vol=" +
  q_fmt4(report.volume_ratio) +
  " verdict=" +
  quality_verdict(report)
}
