///|
/// `plan_recipe` 的白盒：只读容器头，尺寸推算要与真实执行一致，步骤名要与 `StepRec.name` 同源。

///|
test "plan: thumb 按 longest 缩，出 decode/resize/encode 三步" {
  let src = @lib.encode_png(rp_grad(64, 32, 3))
  let opts : RecipeOpts = { ..rp_opts(), longest: 16, }
  let p = plan_recipe("thumb", src, opts)
  assert_eq(p.src_width, 64)
  assert_eq(p.src_height, 32)
  assert_eq(p.out_width, 16)
  assert_eq(p.out_height, 8)
  assert_eq(p.steps.length(), 3)
  assert_eq(p.steps[0].name, "decode")
  assert_eq(p.steps[1].name, "resize")
  assert_eq(p.steps[2].name, "encode")
  assert_eq(p.decode_pixels.to_int(), 2048)
  assert_eq(p.peak_frame_bytes.to_int(), 6144)
  assert_eq(p.budget_axis, "")
}

///|
test "plan: thumb 不缩时只有 decode/encode" {
  let src = @lib.encode_png(rp_grad(40, 30, 3))
  let opts : RecipeOpts = { ..rp_opts(), longest: 64, }
  let p = plan_recipe("thumb", src, opts)
  assert_eq(p.out_width, 40)
  assert_eq(p.out_height, 30)
  assert_eq(p.steps.length(), 2)
  assert_eq(p.steps[1].name, "encode")
}

///|
test "plan: thumb 给了 max-bytes 就标字节轴且执行期反解" {
  let src = @lib.encode_png(rp_grad(40, 30, 3))
  let opts : RecipeOpts = { ..rp_opts(), max_bytes: 2000, }
  let p = plan_recipe("thumb", src, opts)
  assert_eq(p.budget_axis, "bytes")
  assert_eq(p.budget_bytes, 2000)
}

///|
test "plan: avatar 取中心方再缩到 256" {
  let src = @lib.encode_png(rp_grad(64, 32, 3))
  let p = plan_recipe("avatar", src, rp_opts())
  assert_eq(p.out_width, 256)
  assert_eq(p.out_height, 256)
  assert_eq(p.steps.length(), 4)
  assert_eq(p.steps[1].name, "crop")
  assert_eq(p.steps[1].width, 32)
  assert_eq(p.steps[2].name, "resize")
  assert_eq(p.steps[2].width, 256)
}

///|
test "plan: 方图 avatar 不裁（side 已等于原边）" {
  let src = @lib.encode_png(rp_grad(64, 64, 3))
  let p = plan_recipe("avatar", src, rp_opts())
  assert_eq(p.steps.length(), 3)
  assert_eq(p.steps[1].name, "resize")
}

///|
test "plan: code-intake 不改像素，longest 不生效" {
  let src = @lib.encode_png(rp_grad(80, 40, 3))
  let opts : RecipeOpts = { ..rp_opts(), longest: 16, }
  let p = plan_recipe("code-intake", src, opts)
  assert_eq(p.out_width, 80)
  assert_eq(p.out_height, 40)
  assert_eq(p.steps.length(), 3)
  assert_eq(p.steps[1].name, "scan")
}

///|
test "plan: doc-scan 六步算子链，1 通道输出" {
  let src = @lib.encode_png(rp_white(60, 40))
  let opts : RecipeOpts = { ..rp_opts(), longest: 0, }
  let p = plan_recipe("doc-scan", src, opts)
  assert_eq(p.steps.length(), 6)
  assert_eq(p.steps[5].name, "encode")
  assert_eq(p.steps[1].name, "grayscale")
  assert_eq(p.steps[2].name, "flatten")
  assert_eq(p.steps[3].name, "binarize")
  assert_eq(p.steps[4].name, "text-lines")
  assert_eq(p.out_width, 60)
}

///|
test "plan: ecom-white 方补边长取 max(w,h) 且标注依赖前景框" {
  let src = @lib.encode_png(rp_grad(80, 60, 3))
  let p = plan_recipe("ecom-white", src, rp_opts())
  assert_eq(p.out_width, 80)
  assert_eq(p.out_height, 80)
  let mut noted = false
  for s in p.steps {
    if s.name == "pad-square" && s.note.contains("前景框") {
      noted = true
    }
  }
  assert_true(noted)
}

///|
test "plan: redact-id 无手工框四步，有手工框多一步" {
  let src = @lib.encode_png(rp_grad(80, 40, 3))
  let p0 = plan_recipe("redact-id", src, rp_opts())
  assert_eq(p0.steps.length(), 4)
  assert_eq(p0.steps[1].name, "scan")
  assert_eq(p0.steps[2].name, "redact-auto")
  let opts : RecipeOpts = {
    ..rp_opts(),
    regions: [{ x: 0, y: 0, w: 8, h: 8, }],
  }
  let p1 = plan_recipe("redact-id", src, opts)
  assert_eq(p1.steps.length(), 5)
  assert_eq(p1.steps[3].name, "redact-manual")
}

///|
test "plan: sanitize 记 policy 与 regions 数" {
  let src = @lib.encode_png(rp_grad(40, 30, 3))
  let opts : RecipeOpts = {
    ..rp_opts(),
    policy: "strict",
    regions: [{ x: 0, y: 0, w: 4, h: 4, }, { x: 8, y: 8, w: 4, h: 4, }],
  }
  let p = plan_recipe("sanitize", src, opts)
  assert_eq(p.steps.length(), 3)
  assert_eq(p.steps[1].name, "policy")
  assert_eq(p.steps[1].note, "strict regions=2")
}

///|
test "plan: 未知 recipe 与非法 policy 都 raise InvalidArgument" {
  let src = @lib.encode_png(rp_grad(16, 16, 3))
  let err = Some(plan_recipe("nope", src, rp_opts())) catch { _ => None }
  assert_true(err is None)
  let bad : RecipeOpts = { ..rp_opts(), policy: "loose", }
  let err2 = Some(plan_recipe("sanitize", src, bad)) catch { _ => None }
  assert_true(err2 is None)
}

///|
test "plan: thumb-batch 名字保留，步骤按单张 thumb 推" {
  let src = @lib.encode_png(rp_grad(64, 32, 3))
  let opts : RecipeOpts = { ..rp_opts(), longest: 16, }
  let p = plan_recipe("thumb-batch", src, opts)
  assert_eq(p.recipe, "thumb-batch")
  assert_eq(p.out_width, 16)
  assert_eq(p.steps.length(), 3)
}

///|
test "plan: doc-scan 带 longest 在二值化之后缩" {
  let src = @lib.encode_png(rp_white(60, 40))
  let opts : RecipeOpts = { ..rp_opts(), longest: 20, }
  let p = plan_recipe("doc-scan", src, opts)
  assert_eq(p.steps.length(), 7)
  assert_eq(p.steps[5].name, "resize")
  assert_eq(p.out_width, 20)
}

///|
test "plan: redact-id 带 longest 先脱敏后缩" {
  let src = @lib.encode_png(rp_grad(80, 40, 3))
  let opts : RecipeOpts = { ..rp_opts(), longest: 20, }
  let p = plan_recipe("redact-id", src, opts)
  assert_eq(p.steps.length(), 5)
  assert_eq(p.steps[3].name, "resize")
  assert_eq(p.out_width, 20)
}

///|
test "plan: ecom-white 竖图方补边长取 height" {
  let src = @lib.encode_png(rp_grad(60, 80, 3))
  let p = plan_recipe("ecom-white", src, rp_opts())
  assert_eq(p.out_width, 80)
  assert_eq(p.out_height, 80)
}

///|
test "plan: thumb 竖图按 height 定长边" {
  let src = @lib.encode_png(rp_grad(40, 60, 3))
  let opts : RecipeOpts = { ..rp_opts(), longest: 20, }
  let p = plan_recipe("thumb", src, opts)
  assert_eq(p.out_height, 20)
  assert_true(p.out_width > 0)
  assert_true(p.out_width < 20)
}

///|
test "plan: code-intake 也能标字节轴" {
  let src = @lib.encode_png(rp_grad(40, 30, 3))
  let opts : RecipeOpts = { ..rp_opts(), max_bytes: 3000, }
  let p = plan_recipe("code-intake", src, opts)
  assert_eq(p.budget_axis, "bytes")
}

///|
test "plan: avatar 显式 longest 缩到该边长" {
  let src = @lib.encode_png(rp_grad(64, 64, 3))
  let opts : RecipeOpts = { ..rp_opts(), longest: 16, }
  let p = plan_recipe("avatar", src, opts)
  assert_eq(p.out_width, 16)
  assert_eq(p.out_height, 16)
}
