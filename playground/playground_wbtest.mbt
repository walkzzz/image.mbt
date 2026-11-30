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
