///|
/// # 取消与超时 Cancel & Timeout
///
/// 分块循环的让出点：调用方给一个 `Deadline`，实现方在每个块边界查一次，
/// 命中就立刻返回 `budget/limit_time`，而不是跑完再看耗时。
///
/// 设计取舍：`Deadline` **不抛错误**，只暴露 `tripped_kind()`（0 正常 / 1 超时 / 2 取消）。
/// 这样每个包的 `raise` 集合不用变（`LoadError` / `ImageError` 各自保留），
/// 由调用点在原错误类型上自行抛，便于既有测试与调用点零迁移。
///
/// Yield points for chunked loops: the caller passes a `Deadline`, the implementation
/// checks it at every chunk boundary and bails out immediately instead of finishing first.
///
/// `Deadline` deliberately does not raise; it only reports `tripped_kind()`
/// (0 = fine, 1 = timeout, 2 = cancelled). Each package keeps its own `raise` set untouched.

///|
/// 取消位：可被多个分块循环共享的可变标志（同一线程内写，读方只看最新值）。
/// Cancellation flag shared across chunked loops.
pub(all) struct CancelToken {
  flag : Ref[Bool]
}

///|
/// 新建一个未取消的标志。A fresh, not-yet-cancelled token.
pub fn CancelToken::new() -> CancelToken {
  { flag: Ref(false), }
}

///|
/// 置位（幂等）。Set the flag (idempotent).
pub fn CancelToken::cancel(self : CancelToken) -> Unit {
  self.flag.val = true
}

///|
/// 是否已被取消。Whether cancellation was requested.
pub fn CancelToken::is_cancelled(self : CancelToken) -> Bool {
  self.flag.val
}

///|
/// 软截止：时间上限 + 可选取消位。每 `watch_every` 次 `tick` 才读一次时钟，
/// 把 `monotonic_clock` 的系统调用摊薄到 1/16，块内循环本身的开销不被让出点放大。
/// Soft deadline: wall-clock budget plus an optional cancel token. The clock is read
/// only once per `watch_every` ticks, so the yield point does not dominate the loop.
pub(all) struct Deadline {
  token : CancelToken
  max_us : Double
  started : @bench.Timestamp
  ticks : Ref[Int32]
  watch_every : Int32
  tripped : Ref[Int32]
}

///|
/// `0` = 正常，`1` = 超时（`budget/limit_time`），`2` = 调用方取消（`cancelled`）。
pub const KIND_OK : Int32 = 0

///|
/// 超时。Timeout.
pub const KIND_TIMEOUT : Int32 = 1

///|
/// 取消。Cancelled by caller.
pub const KIND_CANCELLED : Int32 = 2

///|
/// 新建截止：`max_ms <= 0` 表示不限时（只保留取消位，调用成本接近零）。
/// `max_ms <= 0` means unlimited time: only the cancel flag is kept, cost is negligible.
pub fn Deadline::new(max_ms : Int32) -> Deadline {
  {
    token: CancelToken::new(),
    max_us: if max_ms <= 0 {
      0.0
    } else {
      max_ms.to_double() * 1000.0
    },
    started: @bench.monotonic_clock_start(),
    ticks: Ref(0),
    watch_every: 16,
    tripped: Ref(KIND_OK),
  }
}

///|
/// 从 `DecodeLimits` 建（`max_ms <= 0` 同样表示不限时）。Build from decode limits.
pub fn Deadline::from_limits(limits : DecodeLimits) -> Deadline {
  Deadline::new(limits.max_ms.to_int())
}

///|
/// 冒烟：检查一次并累加计数。已判定过则直接返回，后续调用免费。
/// One check plus counter bump. Once tripped, later calls are free.
pub fn Deadline::tick(self : Deadline) -> Unit {
  if self.tripped.val != KIND_OK {
    return
  }
  if self.token.is_cancelled() {
    self.tripped.val = KIND_CANCELLED
    return
  }
  if self.max_us <= 0.0 {
    return
  }
  let n = self.ticks.val
  self.ticks.val = n + 1
  if n % self.watch_every != 0 {
    return
  }
  if @bench.monotonic_clock_end(self.started) >= self.max_us {
    self.tripped.val = KIND_TIMEOUT
  }
}

///|
/// 状态：见 `KIND_OK` / `KIND_TIMEOUT` / `KIND_CANCELLED`。
pub fn Deadline::tripped_kind(self : Deadline) -> Int32 {
  self.tripped.val
}

///|
/// 已用毫秒（截到 3 位小数）。Elapsed milliseconds, rounded to 3 decimals.
pub fn Deadline::elapsed_ms(self : Deadline) -> Double {
  let us = @bench.monotonic_clock_end(self.started)
  let ms = us / 1000.0
  (ms * 1000.0).round() / 1000.0
}

///|
/// 主动取消（外部把标志置位）。Cancel from the caller side.
pub fn Deadline::cancel(self : Deadline) -> Unit {
  self.token.cancel()
  self.tripped.val = KIND_CANCELLED
}

///|
/// 分块循环的让出点：`None` 立即返回，`Some(d)` 走 `d.tick()`。
/// Yield point for chunked loops; `None` is a no-op.
pub fn tick_optional(deadline : Deadline?) -> Unit {
  match deadline {
    Some(d) => d.tick()
    None => ()
  }
}

///|
/// 让出点 + 当场判定：命中就抛 `LoadError::DecodeFailed`，消息带 `budget/limit_time`
/// 或 `cancelled` 关键字，由 `image_error_from_load` 归到稳定码。
/// Yield point that raises immediately, with the keyword `budget/limit_time` (or `cancelled`)
/// embedded so `image_error_from_load` can map it to the stable code.
pub fn deadline_guard(
  deadline : Deadline?,
  phase : String,
) -> Unit raise LoadError {
  let d = match deadline {
    Some(d) => d
    None => return
  }
  d.tick()
  match d.tripped_kind() {
    KIND_TIMEOUT =>
      raise LoadError::DecodeFailed(
        "\{phase} 超出时间预算（budget/limit_time）：已用 \{d.elapsed_ms()} ms",
      )
    KIND_CANCELLED =>
      raise LoadError::DecodeFailed(
        "\{phase} 被调用方取消（cancelled）",
      )
    _ => ()
  }
}
