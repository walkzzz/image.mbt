///|
/// Recipe 层补覆盖测试：默认值 / 格式选择 / 无质量轴预算 / 质量轴归一 / strict+区域。

///|
test "recipe/avatar: 正方形输入不裁，longest=0 落到 256" {
  let src = @lib.encode_png(rp_grad(32, 32, 3))
  let o : RecipeOpts = {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
  let r = run_recipe("avatar", src, o)
  assert_eq(r.image.width, 256)
  assert_eq(r.image.height, 256)
  let mut has_crop = false
  for st in r.steps {
    if st.name == "crop" {
      has_crop = true
    }
  }
  assert_false(has_crop)
}

///|
test "recipe/pick_format: 未指定时 alpha → png，无 alpha → jpeg" {
  let rgba = @lib.encode_png(rp_grad(8, 8, 4))
  let rgb = @lib.encode_png(rp_grad(8, 8, 3))
  let o : RecipeOpts = {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
  let r1 = run_recipe("thumb", rgba, o)
  assert_true(r1.format == @types.ImageFormat::Png)
  let r2 = run_recipe("thumb", rgb, o)
  assert_true(r2.format == @types.ImageFormat::Jpeg)
}

///|
test "recipe/sanitize: 无质量轴格式加体积上限 → LimitBytes（不静默超限）" {
  let src = @lib.encode_png(rp_grad(32, 32, 3))
  let o : RecipeOpts = {
    format: @types.ImageFormat::Png,
    longest: 0,
    max_bytes: 10,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "metadata",
    regions: [],
  }
  try {
    let _ = run_recipe("sanitize", src, o)
    assert_true(false)
  } catch {
    @types.ImageError::Process(@types.ErrorCode::LimitBytes, _) =>
      assert_true(true)
    _ => assert_true(false)
  }
}

///|
test "recipe/thumb: quality 越界归一（0 → 85，200 → 100）" {
  let src = @lib.encode_png(rp_grad(16, 8, 3))
  let o0 : RecipeOpts = {
    format: @types.ImageFormat::Jpeg,
    longest: 0,
    max_bytes: 0,
    quality: 0,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
  let r0 = run_recipe("thumb", src, o0)
  assert_eq(r0.quality, 85)
  let o1 : RecipeOpts = {
    format: @types.ImageFormat::Jpeg,
    longest: 0,
    max_bytes: 0,
    quality: 200,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
  let r1 = run_recipe("thumb", src, o1)
  assert_eq(r1.quality, 100)
}

///|
test "recipe/sanitize: strict 给区域只打该区，blur_radius 生效" {
  let src = @lib.encode_png(rp_checker(24, 24))
  let o : RecipeOpts = {
    format: @types.ImageFormat::Png,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 4,
    policy: "strict",
    regions: [@types.Region::new(1, 1, 5, 5)],
  }
  let r = run_recipe("sanitize", src, o)
  assert_eq(r.redacted, 1)
  assert_true(r.blurred)
  assert_eq(r.image.width, 24)
  assert_eq(r.image.height, 24)
}
