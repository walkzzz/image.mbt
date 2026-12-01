///|
/// 浏览器演示导出层的白盒测试。
///
/// 这一层没有 socket、没有文件，全部是「文本/hex 进 → JSON/hex 出」的纯计算，
/// 所以能在 native 覆盖率里被完整跑到：`docs/index.html` 与 Pages 演示用的是同一批函数，
/// 这里测的是页面真正在调的东西，不是替代品。

///|
test "playground::version_and_qr" {
  let v = img_version()
  assert_true(v.length() >= 3)
  assert_true(v.contains("."))
  assert_true(img_qr_max_bytes() > 0)
  let hex = img_qr_png_hex("hello world", 6, 4)
  assert_true(hex.length() > 800)
  // 空文本与放不下的文本都回空串，由页面自己兜
  assert_eq(img_qr_png_hex("", 6, 4), "")
  // quiet_zone < 4 被夹到 4：结果不该是空
  assert_true(img_qr_png_hex("x", 4, 0).length() > 0)
  let filtered = img_qr_filter_png_hex("hello", 12, 2)
  assert_true(filtered.length() > 0)
  let summary = img_png_summary(hex)
  assert_true(summary.length() > 0)
  assert_eq(img_png_summary(""), "")
  assert_eq(img_png_summary("zz"), "")
}

///|
test "playground::partial_demo" {
  assert_true(img_partial_demo(1).contains("\"stuck\":"))
  assert_true(img_partial_demo(50).contains("\"png\":\""))
  assert_true(img_partial_demo(120).contains("\"jpeg\":"))
  assert_true(img_partial_scan(1).contains("\"scans\":"))
  assert_true(img_partial_scan(9).contains("\"complete\":"))
}

///|
test "playground::plan_and_budget" {
  assert_true(img_partial_plan().contains("\"plan\":["))
  assert_true(img_budget(8).contains("\"fit\":"))
  assert_true(img_budget(1).length() > 0)
  assert_true(img_partial_plan_at(20000).contains("\"plan_derived\":true"))
  // 装不下任何一档时 pick=0、hex 退回 K=1 参考帧
  assert_true(img_partial_plan_at(1).contains("\"fit\":false"))
}

///|
test "playground::recipe_run" {
  assert_true(img_recipe_run("thumb", 128, 85, 8).contains("\"ok\":true"))
  assert_true(img_recipe_run("avatar", 64, 80, 8).contains("\"steps\":["))
  // sanitize 走 strict 档
  assert_true(
    img_recipe_run("sanitize", 0, 85, 8).contains("\"recipe\":\"sanitize\""),
  )
  assert_true(img_recipe_run("ecom-white", 0, 85, 8).length() > 0)
  // 未知 recipe：库侧报错 → 页面拿到空串
  assert_eq(img_recipe_run("nosuch", 0, 85, 8), "")
}
