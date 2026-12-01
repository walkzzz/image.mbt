///|
/// serve@1 监听层的白盒测试（native only）。
///
/// 结构上刻意把「决策」和「IO」分开：`route_plan` / `recipe_reply` 是纯函数，
/// 所以这里能直接断言 405 / 404 / 413 / 200 与字段，不需要起真连接；
/// 真正的 socket 往返交给 `scripts/check_serve.mjs` 的端到端门禁。

///|
#cfg(target="native")
fn tb_ctx() -> ServeCtx {
  { max_conn: 4, mem_budget: 4096, max_ms: 10000, quiet: true, started: 0L, }
}

///|
#cfg(target="native")
fn tb_pnm() -> Bytes {
  // 2×2 的 P6：足够让 thumb 跑通解码 → 缩放 → 编码，又不依赖任何外部样本文件。
  let arr : Array[Byte] = []
  for b in @utf8.encode("P6\n2 2\n255\n") {
    arr.push(b)
  }
  arr.push(b'\x10')
  arr.push(b'\x20')
  arr.push(b'\x30')
  arr.push(b'\x40')
  arr.push(b'\x50')
  arr.push(b'\x60')
  arr.push(b'\x70')
  arr.push(b'\x80')
  arr.push(b'\x90')
  arr.push(b'\xa0')
  arr.push(b'\xb0')
  arr.push(b'\xc0')
  Bytes::from_array(arr)
}

///|
#cfg(target="native")
test "serve_run::split_path_query" {
  let (p1, q1) = split_path_query("/healthz")
  assert_eq(p1, "/healthz")
  assert_eq(q1.length(), 0)
  let (p2, q2) = split_path_query("/recipe/thumb?format=json&longest=64")
  assert_eq(p2, "/recipe/thumb")
  assert_eq(q2.get("format"), Some("json"))
  assert_eq(q2.get("longest"), Some("64"))
}

///|
#cfg(target="native")
test "serve_run::parse_query_edges" {
  // 无 `=` 的键给 "1"，空段跳过 —— 这样 `?dry-run` 与 `?dry-run=1` 等价。
  let q = parse_query("a=1&&flag&b=")
  assert_eq(q.get("a"), Some("1"))
  assert_eq(q.get("flag"), Some("1"))
  assert_eq(q.get("b"), Some(""))
  assert_eq(parse_query("").length(), 0)
}

///|
#cfg(target="native")
test "serve_run::verb_and_declared" {
  assert_eq(verb_of(@http.RequestMethod::Get), "GET")
  assert_eq(verb_of(@http.RequestMethod::Post), "POST")
  assert_eq(verb_of(@http.RequestMethod::Head), "HEAD")
  let h : @http.Headers = Map([])
  assert_eq(declared_length(h), -1)
  h["Content-Length"] = "12"
  assert_eq(declared_length(h), 12)
  h["Content-Length"] = "abc"
  assert_eq(declared_length(h), -1)
}

///|
#cfg(target="native")
test "serve_run::wants_json" {
  let h : @http.Headers = Map([])
  assert_false(wants_json(h, Map([])))
  assert_true(wants_json(h, Map([("format", "json")])))
  h["Accept"] = "application/json, text/plain"
  assert_true(wants_json(h, Map([])))
  // query 里的 format 优先于 Accept：显式要图就别回 JSON
  assert_false(wants_json(h, Map([("format", "png")])))
}

///|
#cfg(target="native")
test "serve_run::helpers" {
  assert_true(is_known_recipe("thumb"))
  assert_false(is_known_recipe("nosuch"))
  assert_eq(format_of("png"), Some(@types.ImageFormat::Png))
  assert_eq(format_of("jpg"), Some(@types.ImageFormat::Jpeg))
  assert_eq(format_of("nope"), None)
  assert_eq(mime_of(@types.ImageFormat::Png), "image/png")
  assert_eq(mime_of(@types.ImageFormat::Webp), "image/webp")
  assert_eq(mime_of(@types.ImageFormat::Tiff), "application/octet-stream")
  assert_eq(reason_of(200), "OK")
  assert_eq(reason_of(413), "Payload Too Large")
  assert_eq(reason_of(422), "Unprocessable Entity")
  assert_eq(reason_of(123), "Internal Server Error")
}

///|
#cfg(target="native")
test "serve_run::opts_of" {
  let o = opts_of(
    Map([
      ("format", "png"),
      ("quality", "72"),
      ("max-bytes", "900"),
      ("longest", "48"),
    ]),
  )
  assert_eq(o.format, @types.ImageFormat::Png)
  assert_eq(o.quality, 72)
  assert_eq(o.max_bytes, 900)
  assert_eq(o.longest, 48)
  // 坏值不 abort：忽略该字段，保留默认
  let d = opts_of(Map([("quality", "x"), ("longest", "-")]))
  // 坏值不 abort：忽略该字段，保留 RecipeOpts 默认（quality 85 / longest 0）
  assert_eq(d.quality, 85)
  assert_eq(d.longest, 0)
}

///|
#cfg(target="native")
test "serve_run::parse_int_and_ms_text" {
  assert_eq(parse_int("42"), Some(42))
  assert_eq(parse_int("-7"), Some(-7))
  assert_eq(parse_int("4x"), None)
  assert_eq(ms_text(9L), "0.009")
  assert_eq(ms_text(1234L), "1.234")
  assert_eq(ms_text(12000L), "12.000")
}

///|
#cfg(target="native")
test "serve_run::json_and_error_bytes" {
  let b = json_bytes({ "ok": jbool(true) })
  assert_true(b.length() > 4)
  let e = err_body("x/y", "m", "h")
  assert_true(@utf8.decode(e).contains("\"code\":\"x/y\""))
}

///|
#cfg(target="native")
test "serve_run::route_plan_healthz" {
  let ctx = tb_ctx()
  match route_plan("GET", "/healthz", Map([]), -1, 3000L, ctx) {
    Reply(c, t, b) => {
      assert_eq(c, 200)
      assert_eq(t, "application/json")
      let s = @utf8.decode(b)
      assert_true(s.contains("\"version\""))
      assert_true(s.contains("\"uptime_s\":3"))
    }
    _ => fail("healthz 不该需要 body")
  }
}

///|
#cfg(target="native")
test "serve_run::route_plan_method_guards" {
  let ctx = tb_ctx()
  match route_plan("POST", "/healthz", Map([]), -1, 0L, ctx) {
    Reply(c, _, _) => assert_eq(c, 405)
    _ => fail("healthz 非 GET 应 405")
  }
  match route_plan("POST", "/version", Map([]), -1, 0L, ctx) {
    Reply(c, _, _) => assert_eq(c, 405)
    _ => fail("version 非 GET 应 405")
  }
  match route_plan("POST", "/recipes", Map([]), -1, 0L, ctx) {
    Reply(c, _, _) => assert_eq(c, 405)
    _ => fail("recipes 非 GET 应 405")
  }
  match route_plan("GET", "/recipe/thumb", Map([]), -1, 0L, ctx) {
    Reply(c, _, _) => assert_eq(c, 405)
    _ => fail("recipe 非 POST 应 405")
  }
}

///|
#cfg(target="native")
test "serve_run::route_plan_recipes" {
  match route_plan("GET", "/recipes", Map([]), -1, 0L, tb_ctx()) {
    Reply(c, _, b) => {
      assert_eq(c, 200)
      let s = @utf8.decode(b)
      assert_true(s.contains("\"recipes\""))
      assert_true(s.contains("\"thumb\""))
    }
    _ => fail("recipes 应直接回")
  }
}

///|
#cfg(target="native")
test "serve_run::route_plan_recipe_branches" {
  let ctx = tb_ctx()
  match route_plan("POST", "/recipe/nosuch", Map([]), -1, 0L, ctx) {
    Reply(c, _, b) => {
      assert_eq(c, 404)
      assert_true(@utf8.decode(b).contains("unknown_recipe"))
    }
    _ => fail("未知 recipe 应 404")
  }
  // Content-Length 超预算：直接 413，不去读 body
  match route_plan("POST", "/recipe/thumb", Map([]), 99999, 0L, ctx) {
    Reply(c, _, b) => {
      assert_eq(c, 413)
      assert_true(@utf8.decode(b).contains("budget/limit_bytes"))
    }
    _ => fail("超预算应 413")
  }
  // 正常：需要 body
  match
    route_plan("POST", "/recipe/thumb", Map([("longest", "64")]), 100, 0L, ctx) {
    NeedBody(name, q) => {
      assert_eq(name, "thumb")
      assert_eq(q.get("longest"), Some("64"))
    }
    _ => fail("正常 recipe 应要 body")
  }
  match route_plan("GET", "/nope", Map([]), -1, 0L, ctx) {
    Reply(c, _, b) => {
      assert_eq(c, 404)
      assert_true(@utf8.decode(b).contains("unknown_path"))
    }
    _ => fail("未知路径应 404")
  }
}

///|
#cfg(target="native")
test "serve_run::recipe_reply_empty_and_over" {
  let h : @http.Headers = Map([])
  let ctx = tb_ctx()
  match recipe_reply("thumb", Bytes::from_array([]), Map([]), h, ctx) {
    (c, _, b) => {
      assert_eq(c, 400)
      assert_true(@utf8.decode(b).contains("decode/empty"))
    }
  }
  let big = Bytes::from_array(Array::make(8192, b'\x00'))
  match recipe_reply("thumb", big, Map([]), h, ctx) {
    (c, _, b) => {
      assert_eq(c, 413)
      assert_true(@utf8.decode(b).contains("budget/limit_bytes"))
    }
  }
}

///|
#cfg(target="native")
test "serve_run::recipe_reply_bad_image_and_ok" {
  let h : @http.Headers = Map([])
  let ctx = tb_ctx()
  let bad = @utf8.encode("not an image")
  match recipe_reply("thumb", bad, Map([]), h, ctx) {
    (c, t, _) => {
      assert_eq(c, 400)
      assert_eq(t, "application/json")
    }
  }
  // 真跑一条 Recipe：2×2 P6 → thumb（无缩放）→ JPEG 字节
  match recipe_reply("thumb", tb_pnm(), Map([]), h, ctx) {
    (c, t, b) => {
      assert_eq(c, 200)
      assert_eq(t, "image/jpeg")
      assert_true(b.length() > 10)
    }
  }
  // JSON 模式带 steps
  match recipe_reply("thumb", tb_pnm(), Map([("format", "json")]), h, ctx) {
    (c, _, b) => {
      assert_eq(c, 200)
      let s = @utf8.decode(b)
      assert_true(s.contains("\"steps\""))
      assert_true(s.contains("\"recipe\":\"thumb\""))
    }
  }
}

///|
#cfg(target="native")
test "serve_run::status_of_image_error_families" {
  let e = @types.ImageError::Decode(@types.ErrorCode::Truncated, "truncated")
  assert_eq(status_of_image_error(e), 400)
  let e2 = @types.ImageError::Budget(@types.ErrorCode::LimitBytes, "too big")
  assert_eq(status_of_image_error(e2), 413)
  let e3 = @types.ImageError::Process(
    @types.ErrorCode::InvalidArgument,
    "bad arg",
  )
  assert_eq(status_of_image_error(e3), 422)
}

///|
#cfg(target="native")
test "serve_run::json_texts" {
  assert_true(bad_addr_json("127.0.0.1", 8730).contains("serve/bad_addr"))
  assert_true(bind_failed_json("0.0.0.0", 80).contains("serve/bind_failed"))
  let l = listen_json("127.0.0.1:8730", 4)
  assert_true(l.contains("\"event\":\"listen\""))
  assert_true(l.contains("\"schema\":\"serve@1\""))
}

///|
#cfg(target="native")
test "serve_run::build_reply_deadline" {
  let body = Bytes::from_array([b'\x01'])
  let (c, t, b) = build_reply(200, "image/png", body, 500L, 10000)
  assert_eq(c, 200)
  assert_eq(t, "image/png")
  assert_eq(b.length(), 1)
  // 超 --max-ms：成功被降级成 422，body 换成 JSON
  let (c2, t2, b2) = build_reply(200, "image/png", body, 12000L * 1000L, 10000)
  assert_eq(c2, 422)
  assert_eq(t2, "application/json")
  assert_true(@utf8.decode(b2).contains("budget/limit_time"))
  // max_ms=0 表示不限
  let (c3, _, _) = build_reply(200, "image/png", body, 999L * 1000L, 0)
  assert_eq(c3, 200)
  // 非 200 不降级
  let (c4, _, _) = build_reply(404, "application/json", body, 999L * 1000L, 1)
  assert_eq(c4, 404)
}

///|
#cfg(target="native")
test "serve_run::format_and_mime_full" {
  // format_of 只认契约里公开的这几种；其余一律 None，由 Recipe 走默认
  for m in ["webp", "pnm", "pgm", "ppm", "bmp", "qoi", "jpeg", "jpg"] {
    let f = format_of(m)
    assert_true(f is Some(_))
    assert_true(mime_of(f.unwrap()).length() > 3)
  }
  assert_eq(format_of("gif"), None)
  assert_eq(format_of("ppm-raw"), None)
  assert_eq(mime_of(@types.ImageFormat::Pnm), "image/x-portable-anymap")
  assert_eq(mime_of(@types.ImageFormat::Bmp), "image/bmp")
  assert_eq(mime_of(@types.ImageFormat::Qoi), "image/qoi")
  // 未公开的格式落到兜底 MIME
  assert_eq(mime_of(@types.ImageFormat::Gif), "application/octet-stream")
}

///|
#cfg(target="native")
test "serve_run::reason_of_full" {
  assert_eq(reason_of(400), "Bad Request")
  assert_eq(reason_of(404), "Not Found")
  assert_eq(reason_of(405), "Method Not Allowed")
}

///|
#cfg(target="native")
test "serve_run::ms_text_fractions" {
  assert_eq(ms_text(1L), "0.001")
  assert_eq(ms_text(55L), "0.055")
  assert_eq(ms_text(999L), "0.999")
}

///|
#cfg(target="native")
test "serve_run::opts_of_unknown_keys_ignored" {
  // 只认契约里那 6 个 query 参数；别的键不进 RecipeOpts，保持默认
  let o = opts_of(
    Map([
      ("block", "16"),
      ("blur", "2"),
      ("policy", "strict"),
      ("format", "webp"),
    ]),
  )
  assert_eq(o.block, 8)
  assert_eq(o.blur_radius, 0)
  assert_eq(o.policy, "standard")
  assert_eq(o.format, @types.ImageFormat::Webp)
}

///|
#cfg(target="native")
test "serve_run::serve_bind_bad_addr" {
  @async.run_async_main(async fn() {
    match serve_bind("not-an-addr", 8730) {
      BadAddr => ()
      _ => fail("坏地址必须报 BadAddr")
    }
  })
}

///|
#cfg(target="native")
test "serve_run::serve_bind_ok_then_close" {
  @async.run_async_main(async fn() {
    match serve_bind("127.0.0.1", 0) {
      Bound(s) => {
        assert_true(s.local_addr().to_string().length() > 6)
        s.close()
      }
      _ => fail("回环 port 0 必须能绑上")
    }
  })
}
