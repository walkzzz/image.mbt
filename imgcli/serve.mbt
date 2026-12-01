///|
/// `imgtool serve`：serve@1 的入口。
///
/// `--plan` 打印契约 JSON（不监听）；其余组合在 native 目标下真正起服务，
/// 其它目标（wasm-gc / js / wasm）没有 `async/http` 与 socket，显式回未实现。

///|
fn cmd_serve(flags : Flags) -> Out raise @types.ImageError {
  if flags.has("plan") {
    return serve_plan_json()
  }
  let addr = flags.str("addr", SERVE_DEFAULT_ADDR)
  let port = flags.int("port", SERVE_DEFAULT_PORT)
  let max_conn = flags.int("max-conn", SERVE_DEFAULT_MAX_CONN)
  let mem_budget = flags.int("mem-budget", SERVE_DEFAULT_MEM_BUDGET)
  let max_ms = flags.int("max-ms", SERVE_DEFAULT_MAX_MS)
  let quiet = flags.has("quiet")
  if port < 1 || port > 65535 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "port 必须在 1-65535（收到 \{port}）",
    )
  }
  if max_conn < 1 || max_conn > 64 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "max-conn 必须在 1-64（收到 \{max_conn}）",
    )
  }
  if mem_budget < 1024 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "mem-budget 至少 1024 字节（收到 \{mem_budget}）",
    )
  }
  serve_launch(addr, port, max_conn, mem_budget, max_ms, quiet)
}

///|
/// native：真正监听，永不返回（`run_forever` 是常驻循环）。
#cfg(target="native")
fn serve_launch(
  addr : String,
  port : Int32,
  max_conn : Int32,
  mem_budget : Int32,
  max_ms : Int32,
  quiet : Bool,
) -> Out raise @types.ImageError {
  serve_run(addr, port, max_conn, mem_budget, max_ms, quiet)
  // 服务只在信号/异常下退出；走到这里说明监听循环意外结束。
  raise @types.ImageError::Process(
    @types.ErrorCode::InvalidArgument,
    "serve 监听循环意外结束（端口 \{port}）",
  )
}

///|
/// 非 native：没有 async socket，明确报未实现，不留空壳。
#cfg(not(target="native"))
fn serve_launch(
  addr : String,
  port : Int32,
  max_conn : Int32,
  mem_budget : Int32,
  max_ms : Int32,
  quiet : Bool,
) -> Out {
  {
    "ok": jbool(false),
    "code": jstr("serve/not_implemented"),
    "message": jstr(
      "serve 只在 native 目标可用（契约 \{SERVE_SCHEMA}）：addr=\{addr} port=\{port} max_conn=\{max_conn} mem_budget=\{mem_budget} max_ms=\{max_ms} quiet=\{quiet}",
    ),
    "hint": jstr(
      "用 `moon build --release cmd/imgtool` 的 native 二进制起服务；`--plan` 在四目标都可用",
    ),
    "exit_code": jnum(1),
    "schema": jstr(SERVE_SCHEMA),
  }
}
