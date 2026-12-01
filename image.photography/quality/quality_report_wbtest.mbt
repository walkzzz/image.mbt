// S29 质量口径白盒：格式化边界、体积比、窗口 SSIM 的局部敏感性、判定串。

///|
fn qr_solid(w : Int32, h : Int32, v : Int32) -> @types.Image {
  let data : Array[Byte] = []
  for _ in 0..<(w * h) {
    data.push(v.to_byte())
  }
  @types.Image::{
    width: w,
    height: h,
    channels: 1,
    data: Bytes::from_array(data),
  }
}

///|
fn qr_patch(
  w : Int32,
  h : Int32,
  px : Int32,
  py : Int32,
  pw : Int32,
  ph : Int32,
) -> @types.Image {
  let data : Array[Byte] = []
  for y in 0..<h {
    for x in 0..<w {
      let inside = x >= px && x < px + pw && y >= py && y < py + ph
      data.push((if inside { 255 } else { 0 }).to_byte())
    }
  }
  @types.Image::{
    width: w,
    height: h,
    channels: 1,
    data: Bytes::from_array(data),
  }
}

///|
test "q_fmtn: 两位补零" {
  inspect(q_fmtn(0.5, 2), content="0.50")
  inspect(q_fmtn(1.2345, 2), content="1.23")
  inspect(q_fmtn(-0.001, 3), content="-0.001")
}

///|
test "q_fmtn: 四位补前导零" {
  inspect(q_fmtn(0.0123, 4), content="0.0123")
  inspect(q_fmtn(0.9999, 4), content="0.9999")
  inspect(q_fmtn(100.0, 4), content="100.0000")
}

///|
test "q_fmtn: nan 原样" {
  inspect(q_fmtn(0.0 / 0.0, 2), content="nan")
}

///|
test "compute_volume_ratio: 半数与零参考" {
  assert_true(compute_volume_ratio(1000, 500) == 0.5)
  assert_true(compute_volume_ratio(0, 100) == 0.0)
  assert_true(compute_volume_ratio(400, 800) == 2.0)
}

///|
test "compute_ssim_windowed: 同图退化为 1" {
  let a = qr_patch(32, 32, 0, 0, 32, 32)
  assert_true(compute_ssim_windowed(a, a, 8) >= 0.99)
}

///|
test "compute_ssim_windowed: 局部塌陷时全局版被放大扣分" {
  let clean = qr_patch(64, 64, 0, 0, 0, 0)
  let spoiled = qr_patch(64, 64, 0, 0, 16, 16)
  let global = compute_ssim(clean, spoiled)
  let windowed = compute_ssim_windowed(clean, spoiled, 8)
  // 全局版把 1/16 的坏像素摊进整图统计量，分数直接塌到 1e-3 量级；
  // 窗口版按块记账：64 块里坏 4 块，结论仍然可读。
  assert_true(global < windowed)
  assert_true(windowed > 0.9)
  assert_true(windowed < 1.0)
}

///|
test "evaluate_quality: 全同 → pass 且体积比随参考" {
  let a = qr_solid(16, 16, 100)
  let th = default_quality_threshold()
  let r = evaluate_quality(a, a, 400, 320, th, 8)
  assert_true(r.pass)
  assert_true(r.failed.length() == 0)
  assert_true(r.volume_ratio == 0.8)
  assert_true(quality_verdict(r) == "pass")
}

///|
test "evaluate_quality: 画质差 + 体积涨 → 三项都违例" {
  let a = qr_solid(16, 16, 0)
  let b = qr_solid(16, 16, 250)
  let th = default_quality_threshold()
  let r = evaluate_quality(a, b, 400, 900, th, 8)
  assert_true(!r.pass)
  assert_true(r.failed.contains("psnr"))
  assert_true(r.failed.contains("ssim"))
  assert_true(r.failed.contains("volume"))
  assert_true(quality_verdict(r) == "fail:psnr,ssim,volume")
}

///|
test "evaluate_quality: 参考字节为 0 时体积项不判" {
  let a = qr_solid(8, 8, 10)
  let th = default_quality_threshold()
  let r = evaluate_quality(a, a, 0, 999, th, 8)
  assert_true(!r.failed.contains("volume"))
  assert_true(r.volume_ratio == 0.0)
}

///|
test "quality_report_to_string: 一行定宽" {
  let a = qr_solid(8, 8, 7)
  let r = evaluate_quality(a, a, 100, 100, default_quality_threshold(), 8)
  let line = quality_report_to_string(r)
  assert_true(line.has_prefix("psnr="))
  assert_true(line.contains(" ssim="))
  assert_true(line.contains(" ssimw="))
  assert_true(line.has_suffix("verdict=pass"))
}
