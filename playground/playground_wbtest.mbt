///|
/// 预算反解导出：格式化走通即返回结构化 JSON，且档位与代价表一致。
test "pg: img_budget 反解档位" {
  let wide = img_budget(300)
  assert_true(wide.contains("\"kb\":300"))
  assert_true(wide.contains("\"fit\":true"))
  assert_true(wide.contains("\"hex\":\"89504e47"))
  let tiny = img_budget(8)
  assert_true(tiny.contains("\"fit\":false"))
  assert_true(tiny.contains("\"scan\":1"))
  let mid = img_budget(120)
  assert_true(mid.contains("\"scans\":"))
  assert_true(mid.length() > 400)
}

///|
/// 一趟出表 + 挑档：字段与 CLI `previews --partial-plan --max-bytes` 同构；预算不够时不给假答案。
test "pg: img_partial_plan_at 一趟出表挑档" {
  let wide = img_partial_plan_at(400000)
  assert_true(wide.contains("\"plan_derived\":true"))
  assert_true(wide.contains("\"budget_axis\":\"bytes\""))
  assert_true(wide.contains("\"fit\":true"))
  let tiny = img_partial_plan_at(4000)
  assert_true(tiny.contains("\"scan_no\":0"))
  assert_true(tiny.contains("\"fit\":false"))
  // 不可满足时仍给 K=1 参考帧，hex 不能是空串（`"hex":""` 才是空）
  assert_true(tiny.contains("\"hex\":\"\"") == false)
  assert_true(tiny.length() > 2000)
  let mid = img_partial_plan_at(60000)
  assert_true(mid.contains("\"scan_no\":1") || mid.contains("\"scan_no\":2"))
}

///|
/// 五条 Recipe 都能出结构化回执：PNG 签名、步骤数组、每步带 `ms`（-1 只属于计划层）。
test "pg: img_recipe_run 五条都回结构化回执" {
  let cases = [
    ("thumb", 128),
    ("avatar", 160),
    ("doc-scan", 0),
    ("ecom-white", 0),
    ("sanitize", 0),
  ]
  for (name, longest) in cases {
    let out = img_recipe_run(name, longest, 85, 16)
    assert_true(out.contains("\"ok\":true"))
    assert_true(out.contains("\"recipe\":\"" + name + "\""))
    assert_true(out.contains("\"png\":\"89504e47"))
    assert_true(out.contains("\"steps\":["))
    assert_true(out.contains("\"ms\":"))
    assert_true(out.contains("\"ms\":-1.0") == false)
  }
}

///|
/// 未知 Recipe 不返回半截 JSON（页面据此显示"失败"而不是渲染一张空图）。
test "pg: img_recipe_run 未知名字回空串" {
  assert_eq(img_recipe_run("nope", 0, 85, 8), "")
}

///|
/// 毫秒格式化：两位小数，不出现 `0.1` 这种一位或科学计数。
test "pg: pg_ms2 保留两位" {
  assert_eq(pg_ms2(12.3456), "12.34")
  assert_eq(pg_ms2(1.05), "1.05")
  assert_eq(pg_ms2(200.0), "200.00")
}

///|
/// JSON 转义只动引号与反斜杠。
test "pg: pg_json_escape 转义引号" {
  assert_eq(pg_json_escape("a\"b"), "a\\\"b")
  assert_eq(pg_json_escape("plain"), "plain")
}
