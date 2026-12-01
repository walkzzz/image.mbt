// S30 白盒：`ocrbench` 子命令的回执形状与阈值分支。

///|
#cfg(target="native")
test "cli-s30: ocrbench 回执形状" {
  let out = cli_dispatch(["ocrbench", "--min", "0.01"])
  assert_true(cli_ok(out))
  match out.get("cases") {
    Some(j) => assert_true(j.stringify() == "216")
    None => assert_true(false)
  }
  assert_true(cli_has(out, "accuracy"))
  assert_true(cli_has(out, "clean_accuracy"))
  assert_true(cli_has(out, "degraded_accuracy"))
  assert_true(cli_has(out, "per_char"))
  assert_true(cli_has(out, "confusion"))
  // 36 类逐字符命中，全对
  match out.get("hits") {
    Some(j) => assert_true(j.stringify() == "216")
    None => assert_true(false)
  }
}

///|
#cfg(target="native")
test "cli-s30: ocrbench 阈值不达标时带 exit_code=1" {
  // 下限设成 1.01 必然不达标：回执里 ok=false、code 与退出码都要给
  let out = cli_dispatch(["ocrbench", "--min", "1.01"])
  assert_true(!cli_ok(out))
  assert_true(cli_has(out, "accuracy"))
  match out.get("exit_code") {
    Some(j) => assert_true(j.stringify() == "1")
    None => assert_true(false)
  }
  match out.get("code") {
    Some(j) => assert_true(j.stringify().contains("accuracy_below_min"))
    None => assert_true(false)
  }
}
