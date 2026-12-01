///|
/// S30 基准的白盒断言：样本数、准确率、确定性，以及"退化了但还能认"的边界。
#cfg(target="native")
test "ob: 基准 216 样本、36 类、全对" {
  let r = ocr_letter_bench()
  assert_eq(r.cases, 216)
  assert_eq(r.hits, 216)
  assert_true(r.accuracy == 1.0)
  assert_true(r.clean_accuracy == 1.0)
  assert_true(r.degraded_accuracy == 1.0)
  assert_eq(r.per_char.length(), 36)
  assert_true(r.confusion.length() == 0)
  for one in r.per_char {
    assert_eq(one.total, 6)
    assert_eq(one.hits, 6)
  }
}

///|
#cfg(target="native")
test "ob: 36 类标签覆盖 0-9 与 A-Z" {
  let labels = ocr_bench_labels()
  assert_eq(labels.length(), 36)
  assert_eq(labels[0], '0')
  assert_eq(labels[9], '9')
  assert_eq(labels[10], 'A')
  assert_eq(labels[35], 'Z')
}

///|
#cfg(target="native")
test "ob: 退化样本与 clean 确实不同" {
  let clean = match render_glyph('R', scale=4, margin=8) {
    Some(img) => img
    None => abort("render_glyph 失败")
  }
  let degraded = ab_blur_noise(ab_resample(clean, 0.75), 17)
  assert_eq(degraded.width, clean.width)
  assert_eq(degraded.height, clean.height)
  let mut diff = 0
  for i in 0..<clean.data.length() {
    if clean.data[i] != degraded.data[i] {
      diff += 1
    }
  }
  // 重采样 + 模糊 + 噪声必然改像素；若为 0 说明退化链没生效
  assert_true(diff > clean.data.length() / 10)
}

///|
#cfg(target="native")
test "ob: 退化链同种子同输出" {
  let clean = match render_glyph('M', scale=3, margin=8) {
    Some(img) => img
    None => abort("render_glyph 失败")
  }
  let a = ab_blur_noise(ab_resample(clean, 0.75), 42)
  let b = ab_blur_noise(ab_resample(clean, 0.75), 42)
  let mut same = true
  for i in 0..<a.data.length() {
    if a.data[i] != b.data[i] {
      same = false
    }
  }
  assert_true(same)
}

///|
#cfg(target="native")
test "ob: 库外字符不出样本" {
  match ab_sample('?', 3, false) {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
}

///|
#cfg(target="native")
test "ob: 退化链在 1×1 上不越界" {
  let tiny : @types.Image = {
    width: 1,
    height: 1,
    channels: 1,
    data: Bytes::from_array([b'\xFF']),
  }
  let r = ab_resample(tiny, 0.75)
  assert_eq(r.width, 1)
  assert_eq(r.height, 1)
  let n = ab_blur_noise(r, 7)
  assert_eq(n.width, 1)
}
