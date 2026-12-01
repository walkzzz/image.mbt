///|
/// 带预算解码的让出点接线：`decode_with_limits` / `load_from_bytes_auto` 必须把
/// `Deadline` 真正传到分块循环里，命中即返回 `budget/limit_time`。

///|
test "load_from_bytes_auto: 已取消的 deadline 在 PNG 分支当场命中" {
  let d = @types.Deadline::new(0)
  d.cancel()
  try {
    let _ = @lib.load_from_bytes_auto(
      @types.DOC_TEST_PNG_1X1_RGBA,
      deadline=Some(d),
    )
    assert_true(false)
  } catch {
    @types.LoadError::DecodeFailed(m) => assert_true(m.contains("cancelled"))
    _ => assert_true(false)
  }
}

///|
test "load_from_bytes_auto: 已取消的 deadline 在 PNM 分支当场命中" {
  let d = @types.Deadline::new(0)
  d.cancel()
  try {
    let _ = @lib.load_from_bytes_auto(@types.DOC_TEST_PNM_1X1, deadline=Some(d))
    assert_true(false)
  } catch {
    @types.LoadError::DecodeFailed(m) => assert_true(m.contains("cancelled"))
    _ => assert_true(false)
  }
}

///|
test "load_from_bytes_auto: deadline=None 与不传等价" {
  let a = @lib.load_from_bytes_auto(@types.DOC_TEST_PNG_1X1_RGBA)
  let b = @lib.load_from_bytes_auto(@types.DOC_TEST_PNG_1X1_RGBA, deadline=None)
  assert_eq(a.width, 1)
  assert_eq(b.height, 1)
}

///|
test "decode_with_limits: 预算充足时不受影响" {
  let limits = @types.DecodeLimits::default_limits()
  let img = @lib.decode_with_limits(@types.DOC_TEST_PNG_1X1_RGBA, limits)
  assert_eq(img.width, 1)
  assert_eq(img.channels, 4)
}
