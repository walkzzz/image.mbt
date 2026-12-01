///|
/// # `imgtool serve` 的监听实现（serve@1，native only）
///
/// 契约在 [serve_contract.mbt] 与 `docs/serve_contract.md`；这里只负责把它跑起来：
/// `async/http` 的 `Server::run_forever(handler, max_connections=max_conn)`，
/// 每个连接一个任务，单线程并发，峰值内存 ≈ max_conn × 单请求预算。
///
/// 不做的事（与契约 §9 一致）：不落盘、不做 TLS、不做鉴权、不自己造请求队列。
/// 满载时 `run_forever` 停止 accept，新连接停在内核 listen backlog —— 这正是契约里
/// 「满载不排队、延迟不失控」的实现形态，另造一个队列只会让它反悔。

///|
#cfg(target="native")
priv struct ServeCtx {
  max_conn : Int32
  mem_budget : Int32
  max_ms : Int32
  quiet : Bool
  started : Int64
}

///|
/// 绑定结果。把「解析地址失败」和「端口占用」分开，是为了让调用方看到可区分的码，
/// 也让这两条错误路径能被白盒测试直接喂进坏地址 / 已占端口。
#cfg(target="native")
priv enum BindOut {
  Bound(@http.Server)
  BadAddr
  BindFailed
}

///|
#cfg(target="native")
fn bad_addr_json(addr : String, port : Int32) -> String {
  "{\"ok\":false,\"code\":\"serve/bad_addr\",\"message\":\"地址无法解析：\{addr}:\{port}\",\"hint\":\"用 --addr 127.0.0.1 --port 8730 这种形式\"}"
}

///|
#cfg(target="native")
fn bind_failed_json(addr : String, port : Int32) -> String {
  "{\"ok\":false,\"code\":\"serve/bind_failed\",\"message\":\"绑定失败：\{addr}:\{port}\",\"hint\":\"端口被占用就换一个；对外暴露才需要 --addr 0.0.0.0\"}"
}

///|
#cfg(target="native")
fn listen_json(addr : String, max_conn : Int32) -> String {
  "{\"ok\":true,\"event\":\"listen\",\"addr\":\"\{addr}\",\"schema\":\"\{SERVE_SCHEMA}\",\"max_conn\":\{max_conn}}"
}

///|
#cfg(target="native")
async fn serve_bind(addr : String, port : Int32) -> BindOut {
  let a = @socket.Addr::parse("\{addr}:\{port}") catch { _ => return BadAddr }
  let s = @http.Server::Server(a) catch { _ => return BindFailed }
  Bound(s)
}

///|
/// 事件循环本体：只剩 `run_forever` 这一层不可测的尾巴，所以刻意做薄。
#cfg(target="native")
async fn serve_loop(server : @http.Server, ctx : ServeCtx) -> Unit {
  server.run_forever(
    async fn(req, conn) { serve_handle(req, conn, ctx) },
    max_connections=ctx.max_conn,
  )
}

///|
/// 同步入口：`fn main` 里直接调用；内部 `run_async_main` 驱动事件循环。
/// 因此 `imgtool` 的普通子命令仍是纯同步路径，不多背一次运行时启动。
#cfg(target="native")
pub fn serve_run(
  addr : String,
  port : Int32,
  max_conn : Int32,
  mem_budget : Int32,
  max_ms : Int32,
  quiet : Bool,
) -> Unit {
  @async.run_async_main(async fn() {
    match serve_bind(addr, port) {
      Bound(server) => {
        let ctx : ServeCtx = {
          max_conn,
          mem_budget,
          max_ms,
          quiet,
          started: @async.now(),
        }
        if !quiet {
          println(listen_json(server.local_addr().to_string(), max_conn))
        }
        serve_loop(server, ctx)
      }
      BadAddr => {
        eprintln(bad_addr_json(addr, port))
        @env.exit(1)
      }
      BindFailed => {
        eprintln(bind_failed_json(addr, port))
        @env.exit(1)
      }
    }
  })
}

///|
/// max_ms 的**事后**判定：Recipe 链路还没有 Deadline 参数，只能在结果出来时判
/// 「超了没有」，超了把这次成功降级成 422，让调用方拿到确定信号而不是一条慢成功。
#cfg(target="native")
fn build_reply(
  code0 : Int32,
  ctype0 : String,
  body0 : Bytes,
  elapsed : Int64,
  max_ms : Int32,
) -> (Int32, String, Bytes) {
  if code0 == 200 && max_ms > 0 && elapsed > max_ms.to_int64() * 1000 {
    (
      422,
      "application/json",
      err_body(
        "budget/limit_time",
        "本次处理 \{ms_text(elapsed)}ms 超过 --max-ms \{max_ms}",
        "调高 --max-ms，或缩小请求（图太大就先缩再发）；Recipe 链路的真中断还没接线",
      ),
    )
  } else {
    (code0, ctype0, body0)
  }
}

///|
/// 一个请求的全过程：解析 path/query → 决策 → 回字节或 JSON。
#cfg(target="native")
async fn serve_handle(
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
  ctx : ServeCtx,
) -> Unit {
  let t0 = @async.now()
  let raw = req.path
  let (path, query) = split_path_query(raw)
  let verb = verb_of(req.meth)
  let (code0, ctype0, body0) = match
    route_plan(
      verb,
      path,
      query,
      declared_length(req.headers),
      @async.now(),
      ctx,
    ) {
    Reply(c, t, b) => (c, t, b)
    NeedBody(name, q) =>
      match read_body(conn) {
        None =>
          (
            400,
            "application/json",
            err_body(
              "decode/body_read", "请求体读取失败", "重发一次；确认没有用 chunked",
            ),
          )
        Some(b) => recipe_reply(name, b, q, req.headers, ctx)
      }
  }
  let (code, ctype, body) = build_reply(
    code0,
    ctype0,
    body0,
    @async.now() - t0,
    ctx.max_ms,
  )
  let hdrs : Map[@http.CaseInsensitiveString, String] = Map([])
  hdrs["Content-Type"] = ctype
  hdrs["Content-Length"] = body.length().to_string()
  hdrs["X-Img-Ms"] = ms_text(@async.now() - t0)
  conn.send_response(code, reason_of(code), extra_headers=hdrs)
  conn.write(body)
  conn.end_response()
  if !ctx.quiet {
    println(
      "{\"event\":\"req\",\"method\":\"\{verb}\",\"path\":\"\{path}\",\"status\":\{code},\"out\":\{body.length()},\"ms\":\"\{ms_text(@async.now() - t0)}}",
    )
  }
}

///|
/// 路由决策的两种结果：要么直接回，要么还需要请求体才能算。
#cfg(target="native")
priv enum RoutePlan {
  Reply(Int32, String, Bytes)
  NeedBody(String, Map[String, String])
}

///|
/// 路由决策（纯函数，不碰连接）：查表 + 参数校验，**副作用为零**，所以能直接单测。
/// `now` 显式传入而不是在函数里取时间，一是可测，二是让 uptime 只有一个来源。
#cfg(target="native")
fn route_plan(
  verb : String,
  path : String,
  query : Map[String, String],
  declared : Int32,
  now : Int64,
  ctx : ServeCtx,
) -> RoutePlan {
  if path == "/healthz" {
    if verb != "GET" {
      return Reply(
        405,
        "application/json",
        err_body(
          "method_not_allowed", "healthz 只接受 GET", "换 GET 再来",
        ),
      )
    }
    return Reply(
      200,
      "application/json",
      json_bytes({
        "ok": jbool(true),
        "version": jstr(version),
        "uptime_s": jnum(((now - ctx.started) / 1000).to_int()),
        "max_conn": jnum(ctx.max_conn),
      }),
    )
  }
  if path == "/version" {
    if verb != "GET" {
      return Reply(
        405,
        "application/json",
        err_body(
          "method_not_allowed", "version 只接受 GET", "换 GET 再来",
        ),
      )
    }
    return Reply(
      200,
      "application/json",
      json_bytes({
        "ok": jbool(true),
        "version": jstr(version),
        "target": jstr("native"),
        "schema": jstr(SERVE_SCHEMA),
      }),
    )
  }
  if path == "/recipes" {
    if verb != "GET" {
      return Reply(
        405,
        "application/json",
        err_body(
          "method_not_allowed", "recipes 只接受 GET", "换 GET 再来",
        ),
      )
    }
    let items : Array[@json.Json] = []
    for n in @recipe.recipe_names() {
      items.push(
        @json.Json::object({
          "id": jstr(n),
          "about": jstr(@recipe.recipe_about(n)),
        }),
      )
    }
    return Reply(
      200,
      "application/json",
      json_bytes({ "ok": jbool(true), "recipes": @json.Json::array(items) }),
    )
  }
  if path.has_prefix("/recipe/") {
    let name = path[8:].to_owned()
    if verb != "POST" {
      return Reply(
        405,
        "application/json",
        err_body(
          "method_not_allowed", "recipe 只接受 POST", "把图片字节放进请求体",
        ),
      )
    }
    if !is_known_recipe(name) {
      return Reply(
        404,
        "application/json",
        err_body(
          "unknown_recipe",
          "未注册的 Recipe：\{name}",
          "GET /recipes 看全部 8 条",
        ),
      )
    }
    // 预算先于读取：Content-Length 超了就直接 413，一个字节都不读进内存。
    if declared > ctx.mem_budget {
      return Reply(
        413,
        "application/json",
        err_body(
          "budget/limit_bytes",
          "请求体 \{declared} 字节超过 --mem-budget \{ctx.mem_budget}",
          "调高 --mem-budget 或先缩图再发",
        ),
      )
    }
    return NeedBody(name, query)
  }
  Reply(
    404,
    "application/json",
    err_body(
      "unknown_path",
      "没有这条路由：\{path}",
      "GET /healthz · GET /version · GET /recipes · POST /recipe/<name>",
    ),
  )
}

///|
/// 读请求体：失败给 `None`，由调用方决定回什么（读失败不是「空体」）。
#cfg(target="native")
async fn read_body(conn : @http.ServerConnection) -> Bytes? {
  let b = conn.read_all() catch { _ => return None }
  Some(b)
}

///|
/// 请求体到手之后的全部工作：空体 / 超预算 / 跑 Recipe / 决定回图还是回 JSON。
/// 纯同步（`run_recipe` 本身是同步的），因此也能单测。
#cfg(target="native")
fn recipe_reply(
  name : String,
  in_bytes : Bytes,
  query : Map[String, String],
  headers : @http.Headers,
  ctx : ServeCtx,
) -> (Int32, String, Bytes) {
  if in_bytes.length() == 0 {
    return (
      400,
      "application/json",
      err_body(
        "decode/empty", "请求体为空", "POST /recipe/<name> 时把图片字节放进 body",
      ),
    )
  }
  if in_bytes.length() > ctx.mem_budget {
    return (
      413,
      "application/json",
      err_body(
        "budget/limit_bytes",
        "请求体 \{in_bytes.length()} 字节超过 --mem-budget \{ctx.mem_budget}",
        "调高 --mem-budget 或先缩图再发",
      ),
    )
  }
  let opts = opts_of(query)
  let r = @recipe.run_recipe(name, in_bytes, opts) catch {
    e =>
      return (
        status_of_image_error(e),
        "application/json",
        json_bytes(error_json(e)),
      )
  }
  if query.get("dry-run") == Some("1") || wants_json(headers, query) {
    let steps : Array[@json.Json] = []
    for s in r.steps {
      steps.push(
        @json.Json::object({
          "name": jstr(s.name),
          "width": jnum(s.width),
          "height": jnum(s.height),
          "bytes": jnum(s.bytes),
          "ms": jnum(s.ms.to_int()),
        }),
      )
    }
    return (
      200,
      "application/json",
      json_bytes({
        "ok": jbool(true),
        "recipe": jstr(r.recipe),
        "width": jnum(r.image.width()),
        "height": jnum(r.image.height()),
        "channels": jnum(r.image.channels()),
        "bytes": jnum(r.bytes.length().to_int()),
        "format": jstr(format_name(r.format)),
        "quality": jnum(r.quality),
        "steps": @json.Json::array(steps),
      }),
    )
  }
  (200, mime_of(r.format), r.bytes)
}

// ---------------------------------------------------------------------------
// 小工具
// ---------------------------------------------------------------------------

///|
#cfg(target="native")
fn split_path_query(raw : String) -> (String, Map[String, String]) {
  match raw.find("?") {
    Some(i) => (raw[0:i].to_owned(), parse_query(raw[i + 1:].to_owned()))
    None => (raw, Map([]))
  }
}

///|
#cfg(target="native")
fn parse_query(s : String) -> Map[String, String] {
  let out : Map[String, String] = Map([])
  for pair_v in s.split("&") {
    let pair = pair_v.to_owned()
    if pair.length() == 0 {
      continue
    }
    match pair.find("=") {
      Some(i) => out[pair[0:i].to_owned()] = pair[i + 1:].to_owned()
      None => out[pair] = "1"
    }
  }
  out
}

///|
#cfg(target="native")
fn verb_of(m : @http.RequestMethod) -> String {
  match m {
    @http.RequestMethod::Get => "GET"
    @http.RequestMethod::Post => "POST"
    @http.RequestMethod::Head => "HEAD"
    _ => "OTHER"
  }
}

///|
#cfg(target="native")
fn declared_length(headers : @http.Headers) -> Int32 {
  match headers.get(@http.CaseInsensitiveString("content-length")) {
    Some(s) =>
      match parse_int(s.trim().to_owned()) {
        Some(n) => n
        None => -1
      }
    None => -1
  }
}

///|
#cfg(target="native")
fn warns_json(headers : @http.Headers) -> Bool {
  match headers.get(@http.CaseInsensitiveString("accept")) {
    Some(a) => a.contains("application/json")
    None => false
  }
}

///|
#cfg(target="native")
fn wants_json(headers : @http.Headers, query : Map[String, String]) -> Bool {
  match query.get("format") {
    Some(f) => f == "json"
    None => warns_json(headers)
  }
}

///|
#cfg(target="native")
fn is_known_recipe(name : String) -> Bool {
  for n in @recipe.recipe_names() {
    if n == name {
      return true
    }
  }
  false
}

///|
#cfg(target="native")
fn opts_of(query : Map[String, String]) -> @recipe.RecipeOpts {
  let mut opts = @recipe.RecipeOpts::new()
  match query.get("format") {
    Some(f) =>
      match format_of(f) {
        Some(fmt) => opts = { ..opts, format: fmt, }
        None => ()
      }
    None => ()
  }
  match query.get("quality") {
    Some(q) =>
      match parse_int(q) {
        Some(n) => opts = { ..opts, quality: n, }
        None => ()
      }
    None => ()
  }
  match query.get("max-bytes") {
    Some(b) =>
      match parse_int(b) {
        Some(n) => opts = { ..opts, max_bytes: n, }
        None => ()
      }
    None => ()
  }
  match query.get("longest") {
    Some(l) =>
      match parse_int(l) {
        Some(n) => opts = { ..opts, longest: n, }
        None => ()
      }
    None => ()
  }
  opts
}

///|
#cfg(target="native")
fn format_of(s : String) -> @types.ImageFormat? {
  match s {
    "png" => Some(@types.ImageFormat::Png)
    "jpeg" | "jpg" => Some(@types.ImageFormat::Jpeg)
    "webp" => Some(@types.ImageFormat::Webp)
    "pnm" | "pgm" | "ppm" => Some(@types.ImageFormat::Pnm)
    "bmp" => Some(@types.ImageFormat::Bmp)
    "qoi" => Some(@types.ImageFormat::Qoi)
    _ => None
  }
}

///|
#cfg(target="native")
fn mime_of(f : @types.ImageFormat) -> String {
  match f {
    @types.ImageFormat::Png => "image/png"
    @types.ImageFormat::Jpeg => "image/jpeg"
    @types.ImageFormat::Webp => "image/webp"
    @types.ImageFormat::Pnm => "image/x-portable-anymap"
    @types.ImageFormat::Bmp => "image/bmp"
    @types.ImageFormat::Qoi => "image/qoi"
    _ => "application/octet-stream"
  }
}

///|
#cfg(target="native")
fn reason_of(code : Int32) -> String {
  match code {
    200 => "OK"
    400 => "Bad Request"
    404 => "Not Found"
    405 => "Method Not Allowed"
    413 => "Payload Too Large"
    422 => "Unprocessable Entity"
    503 => "Service Unavailable"
    _ => "Internal Server Error"
  }
}

///|
#cfg(target="native")
fn status_of_image_error(e : @types.ImageError) -> Int32 {
  let code = e.code()
  if code.has_prefix("decode/") {
    400
  } else if code == "budget/limit_bytes" {
    413
  } else if code.has_prefix("budget/") || code.has_prefix("process/") {
    422
  } else {
    500
  }
}

///|
#cfg(target="native")
fn json_bytes(out : Out) -> Bytes {
  @utf8.encode(@json.Json::object(out).stringify())
}

///|
#cfg(target="native")
fn err_body(code : String, message : String, hint : String) -> Bytes {
  json_bytes({
    "ok": jbool(false),
    "code": jstr(code),
    "message": jstr(message),
    "hint": jstr(hint),
  })
}

///|
/// 十进制解析：复用 core 的 `parse_int`，失败给 `None`（query 参数是用户输入，不能 abort）。
#cfg(target="native")
fn parse_int(s : String) -> Int32? {
  let v = @string.parse_int(s) catch { _ => return None }
  Some(v)
}

///|
#cfg(target="native")
fn ms_text(us : Int64) -> String {
  let ms = us / 1000
  let frac = (us % 1000).to_int()
  let f = if frac < 10 {
    "00" + frac.to_string()
  } else if frac < 100 {
    "0" + frac.to_string()
  } else {
    frac.to_string()
  }
  ms.to_string() + "." + f
}
