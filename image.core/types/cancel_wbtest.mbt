///|
/// 取消与截止的单元测试：让出点必须在分块循环内生效，而不是跑完再判。

///|
test "cancel token: 默认未取消，cancel 幂等" {
  let t = CancelToken::new()
  assert_false(t.is_cancelled())
  t.cancel()
  assert_true(t.is_cancelled())
  t.cancel()
  assert_true(t.is_cancelled())
}

///|
test "deadline: max_ms<=0 表示不限时，tick 不改状态" {
  let d = Deadline::new(0)
  assert_eq(d.tripped_kind(), KIND_OK)
  for _ in 0..<1000 {
    d.tick()
  }
  assert_eq(d.tripped_kind(), KIND_OK)
}

///|
test "deadline: 超时后被 tick 判定为 KIND_TIMEOUT" {
  let d = Deadline::new(1)
  // 自旋到至少跨过 1ms（每 16 次 tick 才读一次时钟）
  let us0 = @bench.monotonic_clock_start()
  let mut spun = 0
  while @bench.monotonic_clock_end(us0) < 2000.0 {
    spun += 1
  }
  assert_true(spun >= 0)
  for _ in 0..<40 {
    d.tick()
  }
  assert_eq(d.tripped_kind(), KIND_TIMEOUT)
}

///|
test "deadline: 取消位优先，且不依赖时钟" {
  let d = Deadline::new(0)
  d.cancel()
  assert_eq(d.tripped_kind(), KIND_CANCELLED)
  // 已判定后 tick 不再改变结论
  for _ in 0..<40 {
    d.tick()
  }
  assert_eq(d.tripped_kind(), KIND_CANCELLED)
}

///|
test "deadline: elapsed_ms 非负且随运行增长" {
  let d = Deadline::new(10)
  let a = d.elapsed_ms()
  let us0 = @bench.monotonic_clock_start()
  while @bench.monotonic_clock_end(us0) < 1500.0 {
    ()
  }
  let b = d.elapsed_ms()
  assert_true(a >= 0.0)
  assert_true(b > a)
}

///|
test "deadline: from_limits 把 max_ms 带过来" {
  let limits = DecodeLimits::{
    max_pixels: 1000L,
    max_bytes: 1000L,
    max_ms: 0L,
  }
  let d = Deadline::from_limits(limits)
  assert_eq(d.tripped_kind(), KIND_OK)
  for _ in 0..<40 {
    d.tick()
  }
  assert_eq(d.tripped_kind(), KIND_OK)
}

///|
test "tick_optional: None 是空操作" {
  tick_optional(None)
  assert_true(true)
}

///|
test "deadline_guard: None 不抛" {
  try {
    deadline_guard(None, "测试")
    assert_true(true)
  } catch {
    _ => assert_true(false)
  }
}

///|
test "deadline_guard: 取消位命中时抛 cancelled" {
  let d = Deadline::new(0)
  d.cancel()
  try {
    deadline_guard(Some(d), "测试")
    assert_true(false)
  } catch {
    LoadError::DecodeFailed(m) => assert_true(m.contains("cancelled"))
    _ => assert_true(false)
  }
}

///|
test "deadline_guard: 超时命中时消息带 budget/limit_time" {
  let d = Deadline::new(1)
  let us0 = @bench.monotonic_clock_start()
  while @bench.monotonic_clock_end(us0) < 2000.0 {
    ()
  }
  try {
    for _ in 0..<40 {
      deadline_guard(Some(d), "测试")
    }
    assert_true(false)
  } catch {
    LoadError::DecodeFailed(m) => {
      assert_true(m.contains("budget/limit_time"))
      assert_true(m.contains("测试"))
    }
    _ => assert_true(false)
  }
}
