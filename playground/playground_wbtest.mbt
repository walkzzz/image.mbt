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
