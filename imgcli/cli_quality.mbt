///|
/// `quality` — 两张已编码图的**质量口径**回执（S29）。
///
/// 三件一起给：PSNR（dB）、窗口 SSIM（`window×window` 块均值）、体积比（候选/参考）。
/// 判定阈值可由 `--min-psnr` / `--min-ssim` / `--max-ratio` 覆盖，默认读库层
/// `@quality.default_quality_threshold()`，**CLI 不另存一份数字**。
///
/// 回执里 `failed` 是违例项数组（`psnr` / `ssim` / `volume`），`pass` 为全过；
/// `line` 是与 `quality_report_to_string` 逐字一致的单行摘要，golden 直接 diff 它。

///|
fn Flags::dbl(self : Flags, key : String, default : Double) -> Double {
  match self.values.get(key) {
    Some(v) => @string.parse_double(v) catch { _ => default }
    None => default
  }
}

///|
/// 截到 1e-3 的 JSON 数字：`monotonic_clock` 那类 16 位尾巴不进回执。
fn q3(v : Double) -> @json.Json {
  if v != v {
    return @json.Json::null()
  }
  let bias = if v >= 0.0 { 0.5 } else { -0.5 }
  let scaled = (v * 1000.0 + bias).to_int()
  @json.Json::number(scaled.to_double() / 1000.0)
}

///|
fn cmd_quality(flags : Flags) -> Out raise @types.ImageError {
  let ref_path = flags.positional[0]
  let cand_path = flags.positional[1]
  let ref_bytes = src_bytes(ref_path)
  let cand_bytes = src_bytes(cand_path)
  let limits = limits_of(flags)
  let ref_img = @lib.decode_with_limits(ref_bytes, limits)
  let cand_img = @lib.decode_with_limits(cand_bytes, limits)
  let base = @quality.default_quality_threshold()
  let threshold : @quality.QualityThreshold = {
    min_psnr: flags.dbl("min-psnr", base.min_psnr),
    min_ssim: flags.dbl("min-ssim", base.min_ssim),
    max_volume_ratio: flags.dbl("max-ratio", base.max_volume_ratio),
  }
  let window = flags.int("window", 8)
  let report = @quality.evaluate_quality(
    ref_img,
    cand_img,
    ref_bytes.length(),
    cand_bytes.length(),
    threshold,
    window,
  )
  let failed_json : Array[@json.Json] = []
  for f in report.failed {
    failed_json.push(jstr(f))
  }
  result({
    "reference": jstr(ref_path),
    "candidate": jstr(cand_path),
    "width": jnum(ref_img.width),
    "height": jnum(ref_img.height),
    "channels": jnum(ref_img.channels.min(cand_img.channels)),
    "psnr": q3(report.psnr),
    "ssim": q3(report.ssim),
    "ssim_windowed": q3(report.ssim_windowed),
    "mse": q3(report.mse),
    "mae": q3(report.mae),
    "reference_bytes": jnum(report.reference_bytes),
    "candidate_bytes": jnum(report.candidate_bytes),
    "volume_ratio": q3(report.volume_ratio),
    "window": jnum(window),
    "min_psnr": q3(threshold.min_psnr),
    "min_ssim": q3(threshold.min_ssim),
    "max_ratio": q3(threshold.max_volume_ratio),
    "pass": jbool(report.pass),
    "failed": @json.Json::array(failed_json),
    "verdict": jstr(@quality.quality_verdict(report)),
    "line": jstr(@quality.quality_report_to_string(report)),
  })
}
