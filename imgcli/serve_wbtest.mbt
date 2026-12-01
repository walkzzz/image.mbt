///|
/// serve@1 命令面契约的白盒测试。
///
/// 覆盖点：路由/参数/状态码/退出码表的完整性，plan JSON 的字段可达，
/// 以及"未实现"必须显式（不假装起服务）。

///|
test "serve::routes_fixed" {
  let names = serve_route_names()
  inspect(names.length(), content="4")
  inspect(names[0], content="GET /healthz")
  inspect(names[1], content="GET /version")
  inspect(names[2], content="GET /recipes")
  inspect(names[3], content="POST /recipe/:name")
}

///|
test "serve::schema_and_defaults" {
  inspect(SERVE_SCHEMA, content="serve@1")
  inspect(SERVE_DEFAULT_ADDR, content="127.0.0.1")
  inspect(SERVE_DEFAULT_PORT, content="8730")
  inspect(SERVE_DEFAULT_MAX_CONN, content="4")
}

///|
test "serve::query_params_are_cli_names" {
  let ps = serve_query_params()
  inspect(ps.length(), content="6")
  // 与 CLI flags 同名同义：不许出现第二套命名（如 out_fmt / maxpix）
  inspect(ps[0].0, content="format")
  inspect(ps[1].0, content="quality")
  inspect(ps[2].0, content="max-pixels")
  inspect(ps[3].0, content="max-bytes")
  inspect(ps[4].0, content="max-ms")
  inspect(ps[5].0, content="dry-run")
}

///|
test "serve::status_map_covers_all_families" {
  let m = serve_status_map()
  inspect(m.length(), content="8")
  // 400 给 decode/*、413 给 limit_bytes、422 给 process/* 与像素/时间预算
  inspect(m[1].0, content="400")
  inspect(m[4].0, content="413")
  inspect(m[5].0, content="422")
}

///|
test "serve::plan_json_shape" {
  let plan = serve_plan_json()
  match plan.get("schema") {
    Some(@json.Json::String(s)) => inspect(s, content="serve@1")
    _ => fail("schema 缺失")
  }
  match plan.get("implemented") {
    Some(@json.Json::False) => ()
    _ => fail("当前必须显式 implemented=false")
  }
  match plan.get("routes") {
    Some(@json.Json::Object(routes)) => inspect(routes.length(), content="4")
    _ => fail("routes 必须是对象")
  }
  match plan.get("exit_codes") {
    Some(@json.Json::Object(codes)) => inspect(codes.length(), content="3")
    _ => fail("exit_codes 必须是对象")
  }
}

///|
test "serve::plan_is_one_line_json" {
  let line = @json.Json::object(serve_plan_json()).stringify()
  if line.contains("\n") {
    fail("plan 必须是单行 JSON")
  }
  if !line.contains("\"schema\":\"serve@1\"") {
    fail("plan 里找不到 schema")
  }
}

///|
test "serve::not_implemented_is_explicit" {
  // 不带 --plan 时不能返回 ok=true：监听未实现，必须让调用方看得见
  let out = cmd_serve(parse_flags([]))
  match out.get("ok") {
    Some(@json.Json::False) => ()
    _ => fail("未实现时必须 ok=false")
  }
  match out.get("code") {
    Some(@json.Json::String(c)) => inspect(c, content="serve/not_implemented")
    _ => fail("缺 code")
  }
}

///|
test "serve::port_out_of_range_rejected" {
  // 越界先报 invalid_argument，不能落到"未实现"分支（否则调用方以为只是没上线）
  let out = cmd_serve(parse_flags(["--port", "70000"])) catch {
    e => error_json(e)
  }
  match out.get("code") {
    Some(@json.Json::String(c)) =>
      inspect(c, content="process/invalid_argument")
    _ => fail("缺 code")
  }
}
