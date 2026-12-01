///|
/// # `imgtool serve` 命令面契约（serve@1）
///
/// 这一层只冻结**命令面**：路由、字段、状态码映射、并发模型、退出码。
/// 监听与处理的实现进 S35 落地段；本轮先把契约变成可执行的东西 ——
/// `imgtool serve --plan` 打印的就是下面这张表，`scripts/check_serve_contract.mjs`
/// 校验文档与 plan JSON 的**路由名集合**一致，避免文档漂移。
///
/// 交付面：默认只监听 `127.0.0.1`；请求体不落盘，响应直接回流字节。

///|
/// 契约版本。改路由或字段语义必须同时改这个值。
pub const SERVE_SCHEMA : String = "serve@1"

///|
/// 默认监听地址：本机回环，不对外。
pub const SERVE_DEFAULT_ADDR : String = "127.0.0.1"

///|
/// 默认端口：8730。
pub const SERVE_DEFAULT_PORT : Int32 = 8730

///|
/// 默认并发上限：4（对应验收「并发 4 时峰值内存 ≤ 预算×4」）。
pub const SERVE_DEFAULT_MAX_CONN : Int32 = 4

///|
/// 默认单请求内存预算：256 MiB，同时是请求体上限。
pub const SERVE_DEFAULT_MEM_BUDGET : Int32 = 268435456

///|
/// 默认单请求软截止：10 秒（当前 Recipe 链路尚未接线，见 plan 的 `missing` 字段）。
pub const SERVE_DEFAULT_MAX_MS : Int32 = 10000

///|
/// 单条路由的描述。
pub(all) struct ServeRoute {
  verb : String
  path : String
  semantics : String
  success : String
}

///|
/// 路由表（v1 全部只读 + 单图处理，不落盘）。
pub fn serve_routes() -> Array[ServeRoute] {
  [
    {
      verb: "GET",
      path: "/healthz",
      semantics: "存活探测：版本、uptime、当前并发",
      success: "200 JSON {ok,version,uptime_s,max_conn}",
    },
    {
      verb: "GET",
      path: "/version",
      semantics: "版本与构建目标",
      success: "200 JSON {ok,version,target}",
    },
    {
      verb: "GET",
      path: "/recipes",
      semantics: "8 条 Recipe 的 id/summary/计划步骤链（与 `imgtool recipes` 同源）",
      success: "200 JSON {ok,recipes:[...]}",
    },
    {
      verb: "POST",
      path: "/recipe/:name",
      semantics: "请求体为图片字节；query 参数与同名 CLI flags 同义；默认回图",
      success: "200 图字节 + X-Img-* 头；`?format=json` 回 JSON",
    },
  ]
}

///|
/// 请求参数（query string）名与语义：与 CLI flags **同名同义**，不另起一套。
pub fn serve_query_params() -> Array[(String, String)] {
  [
    (
      "format", "输出格式（png/jpeg/webp/pnm），省略按 `accept` 推断",
    ),
    ("quality", "1-100，仅 JPEG/WebP 有损"),
    ("max-pixels", "单请求像素上限，覆盖服务级默认"),
    ("max-bytes", "单请求输出体积上限（回 `budget/limit_bytes`）"),
    ("max-ms", "单请求软截止（命中回 `budget/limit_time`）"),
    ("dry-run", "`1` 时只回 JSON 元信息，不回图字节"),
  ]
}

///|
/// HTTP 状态码 ↔ 稳定码的映射：调用方按 `code` 分流，状态码只做粗分类。
pub fn serve_status_map() -> Array[(Int32, String)] {
  [
    (200, "成功（图字节或 JSON）"),
    (400, "decode/* （坏图 / 不支持的格式）"),
    (404, "未知 Recipe 名"),
    (405, "方法不允许（如 GET /recipe/:name）"),
    (413, "budget/limit_bytes （请求体或输出体积超限）"),
    (
      422, "process/* · budget/limit_pixels · budget/limit_time · invalid_argument",
    ),
    (500, "encode/* · 内部异常（不 panic，一律回 JSON）"),
    (503, "并发已满（max_conn 用尽，`Retry-After: 1`）"),
  ]
}

///|
/// 响应头约定（值为示意，实际按请求计算）。
pub fn serve_headers() -> Array[(String, String)] {
  [
    ("Content-Type", "image/png 或 application/json"),
    ("Content-Length", "必有；不支持 chunked 请求体"),
    ("X-Img-Width", "输出宽"),
    ("X-Img-Height", "输出高"),
    ("X-Img-Channels", "输出通道数"),
    ("X-Img-Bytes", "输出字节数"),
    ("X-Img-Ms", "处理耗时（毫秒，3 位小数）"),
    ("X-Img-Recipe", "命中的 Recipe 名"),
    ("Retry-After", "仅 503 时出现，固定 1 秒"),
  ]
}

///|
/// 进程退出码（沿用 CLI 合同，不新增）。
pub fn serve_exit_codes() -> Array[(Int32, String)] {
  [
    (0, "正常（服务被信号终止）"),
    (1, "启动失败：端口占用 / 参数非法 / 契约校验失败"),
    (2, "预算不可满足（沿用 `budget/unsatisfiable` 合同）"),
  ]
}

///|
/// 并发模型说明（写进 plan，也写进文档，避免两处说法不一致）。
pub fn serve_concurrency_note() -> String {
  "单线程 async：`Server::run_forever(handler, max_connections=max_conn)`。任务级并发，" +
  "峰值内存 ≈ max_conn × 单请求预算（默认 4 × 256 MiB）。满载时新连接回 503 + Retry-After。"
}

///|
/// `serve --plan` 的输出：契约的可执行真值。
pub fn serve_plan_json() -> Out {
  let routes : Out = Map([])
  for r in serve_routes() {
    let entry : Out = {
      "method": jstr(r.verb),
      "semantics": jstr(r.semantics),
      "success": jstr(r.success),
    }
    routes[r.path] = @json.Json::object(entry)
  }
  let params : Out = Map([])
  for (k, v) in serve_query_params() {
    params[k] = jstr(v)
  }
  let status : Out = Map([])
  for (code, meaning) in serve_status_map() {
    status[code.to_string()] = jstr(meaning)
  }
  let headers : Out = Map([])
  for (k, v) in serve_headers() {
    headers[k] = jstr(v)
  }
  let exits : Out = Map([])
  for (code, meaning) in serve_exit_codes() {
    exits[code.to_string()] = jstr(meaning)
  }
  {
    "ok": jbool(true),
    "schema": jstr(SERVE_SCHEMA),
    "listen": @json.Json::object({
      "addr": jstr(SERVE_DEFAULT_ADDR),
      "port": jnum(SERVE_DEFAULT_PORT),
      "default_max_conn": jnum(SERVE_DEFAULT_MAX_CONN),
      "note": jstr(
        "默认只绑定回环地址；对外暴露需要显式 --addr",
      ),
    }),
    "concurrency": jstr(serve_concurrency_note()),
    "routes": @json.Json::object(routes),
    "query_params": @json.Json::object(params),
    "status_map": @json.Json::object(status),
    "headers": @json.Json::object(headers),
    "exit_codes": @json.Json::object(exits),
    "implemented": jbool(true),
    "missing": jstr(
      "逐请求 max_ms 未接线：Recipe 链路没有 Deadline 参数（CLI 侧 PNG/PNM 解码已接）",
    ),
    "next": jstr("S36：wasm ABI 指针保活表（F-07）"),
  }
}

///|
/// 契约里的路由名集合（供门禁与文档比对）。
pub fn serve_route_names() -> Array[String] {
  let out : Array[String] = []
  for r in serve_routes() {
    out.push(r.verb + " " + r.path)
  }
  out
}
