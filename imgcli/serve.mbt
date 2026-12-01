///|
/// `imgtool serve`：S35 的命令面入口。
///
/// 本版只实现 `--plan`（打印 serve@1 契约的 JSON 真值）；真正的监听与处理进 S35 落地段。
/// 不带 `--plan` 时**不假装起服务**：回 `serve/not_implemented` 并附上已校验的监听参数，
/// 调用方可据此先把客户端照契约写好。

///|
fn cmd_serve(flags : Flags) -> Out raise @types.ImageError {
  if flags.has("plan") {
    return serve_plan_json()
  }
  let addr = flags.str("addr", SERVE_DEFAULT_ADDR)
  let port = flags.int("port", SERVE_DEFAULT_PORT)
  let max_conn = flags.int("max-conn", SERVE_DEFAULT_MAX_CONN)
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
  {
    "ok": jbool(false),
    "code": jstr("serve/not_implemented"),
    "message": jstr(
      "serve 监听尚未实现（契约已冻结为 \{SERVE_SCHEMA}）：addr=\{addr} port=\{port} max_conn=\{max_conn} 已通过参数校验",
    ),
    "hint": jstr(
      "先跑 `imgtool serve --plan` 取命令面（路由/字段/状态码/退出码）；监听与处理见 S35 落地段",
    ),
    "exit_code": jnum(1),
    "schema": jstr(SERVE_SCHEMA),
  }
}
