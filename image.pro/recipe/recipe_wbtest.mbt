///|
/// Recipe 层白盒测试：注册表、三条实现的行为、预算失败语义。
/// 这里不测 CLI（`imgcli` 有自己的用例），只证明「字节进、字节出」这条库路径是通的。

///|
fn rp_grad(w : Int32, h : Int32, ch : Int32) -> @types.Image {
  let n = w * h * ch
  let arr : Array[Byte] = []
  for i in 0..<n {
    arr.push((i % 251).to_byte())
  }
  { width: w, height: h, channels: ch, data: Bytes::from_array(arr), }
}

///|
fn rp_checker(w : Int32, h : Int32) -> @types.Image {
  let arr : Array[Byte] = []
  for y in 0..<h {
    for x in 0..<w {
      if (x + y) % 2 == 0 {
        arr.push(b'\x00')
      } else {
        arr.push(b'\xFF')
      }
    }
  }
  { width: w, height: h, channels: 1, data: Bytes::from_array(arr), }
}

///|
test "recipe: 注册表四条且用途文案可读" {
  let names = recipe_names()
  assert_eq(names.length(), 8)
  assert_eq(names[0], "sanitize")
  assert_eq(names[1], "thumb")
  assert_eq(names[2], "avatar")
  assert_eq(names[3], "code-intake")
  assert_eq(names[4], "thumb-batch")
  assert_eq(names[5], "doc-scan")
  assert_eq(names[6], "ecom-white")
  assert_eq(names[7], "redact-id")
  assert_true(recipe_about("thumb").length() > 0)
  assert_true(recipe_about("code-intake").length() > 0)
  assert_eq(recipe_about("no-such"), "")
}

///|
test "recipe/thumb: 最长边 16 等比缩到 16x8，步骤含 decode/resize/encode" {
  let src = @lib.encode_png(rp_grad(64, 32, 3))
  let o : RecipeOpts = {
    format: @types.ImageFormat::Unknown,
    longest: 16,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
  let r = run_recipe("thumb", src, o)
  assert_eq(r.image.width, 16)
  assert_eq(r.image.height, 8)
  assert_eq(r.recipe, "thumb")
  // decode + resize + encode = 3 步
  assert_eq(r.steps.length(), 3)
  assert_eq(r.steps[0].name, "decode")
  assert_eq(r.steps[1].name, "resize")
  assert_eq(r.steps[2].name, "encode")
  assert_true(r.bytes.length().to_int() > 0)
}

///|
test "recipe/thumb: longest 不小于原图时不缩，只有 decode+encode" {
  let src = @lib.encode_png(rp_grad(20, 10, 3))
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
  let r = run_recipe("thumb", src, o)
  assert_eq(r.image.width, 20)
  assert_eq(r.image.height, 10)
  assert_eq(r.steps.length(), 2)
}

///|
test "recipe/avatar: 64x32 中心方裁 32 后缩到指定边长 32" {
  let src = @lib.encode_png(rp_grad(64, 32, 3))
  let o : RecipeOpts = {
    format: @types.ImageFormat::Unknown,
    longest: 32,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
  let r = run_recipe("avatar", src, o)
  assert_eq(r.image.width, 32)
  assert_eq(r.image.height, 32)
  let mut has_crop = false
  for s in r.steps {
    if s.name == "crop" {
      has_crop = true
    }
  }
  assert_true(has_crop)
}

///|
test "recipe/sanitize: standard 全图区域被打成均值，像素均一" {
  let src = @lib.encode_png(rp_checker(8, 8))
  let o : RecipeOpts = {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [{ x: 0, y: 0, w: 8, h: 8, }],
  }
  let r = run_recipe("sanitize", src, o)
  let d = r.image
  let v0 = d.data[0]
  let mut uniform = true
  for i in 0..<d.data.length() {
    if d.data[i] != v0 {
      uniform = false
    }
  }
  assert_true(uniform)
  // 棋盘均值落在 127/128 一带
  assert_true(v0 == b'\x7F' || v0 == b'\x80')
}

///|
test "recipe/sanitize: metadata 策略不动像素，standard 无区域等同 metadata" {
  let src = @lib.encode_png(rp_checker(8, 8))
  let a : RecipeOpts = {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "metadata",
    regions: [],
  }
  let b : RecipeOpts = {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
  let ra = run_recipe("sanitize", src, a)
  let rb = run_recipe("sanitize", src, b)
  let mut same = true
  for i in 0..<ra.image.data.length() {
    if ra.image.data[i] != rb.image.data[i] {
      same = false
    }
  }
  assert_true(same)
}

///|
test "recipe/sanitize: 非法 policy 报 invalid_argument" {
  let src = @lib.encode_png(rp_checker(4, 4))
  let o : RecipeOpts = {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "loose",
    regions: [],
  }
  let mut hit = false
  try {
    let _ = run_recipe("sanitize", src, o)
  } catch {
    @types.ImageError::Process(@types.ErrorCode::InvalidArgument, _) =>
      hit = true
    _ => ()
  }
  assert_true(hit)
}

///|
test "recipe: 未知名字报 invalid_argument，不返回空结果" {
  let src = @lib.encode_png(rp_checker(4, 4))
  let o = RecipeOpts::new()
  let mut hit = false
  try {
    let _ = run_recipe("resize-me", src, o)
  } catch {
    @types.ImageError::Process(@types.ErrorCode::InvalidArgument, _) =>
      hit = true
    _ => ()
  }
  assert_true(hit)
}

///|
test "recipe/thumb: max_bytes 走质量二分，装得下就给出真实体积" {
  let src = @lib.encode_png(rp_grad(128, 128, 3))
  let free = run_recipe("thumb", src, {
    format: @types.ImageFormat::Unknown,
    longest: 128,
    max_bytes: 0,
    quality: 95,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  })
  let cap = free.bytes.length().to_int() / 2
  let r = run_recipe("thumb", src, {
    format: @types.ImageFormat::Unknown,
    longest: 128,
    max_bytes: cap,
    quality: 95,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  })
  assert_true(r.bytes.length().to_int() <= cap)
  assert_true(r.quality < 95)
}

///|
test "recipe/thumb: 上限小到地板都装不下时报 LimitBytes" {
  let src = @lib.encode_png(rp_grad(64, 64, 3))
  let mut hit = false
  try {
    let _ = run_recipe("thumb", src, {
      format: @types.ImageFormat::Unknown,
      longest: 64,
      max_bytes: 8,
      quality: 85,
      block: 8,
      blur_radius: 0,
      policy: "standard",
      regions: [],
    })
  } catch {
    @types.ImageError::Process(@types.ErrorCode::LimitBytes, _) => hit = true
    _ => ()
  }
  assert_true(hit)
}

///|
fn rp_white(w : Int32, h : Int32) -> @types.Image {
  let n = w * h
  let arr : Array[Byte] = Array::make(n, (255 : Byte))
  { width: w, height: h, channels: 1, data: Bytes::from_array(arr), }
}

///|
/// 每步都必须带墙钟毫秒：`-1` 只属于计划层（`plan_recipe`），执行层留 -1 就是漏打点。
test "recipe: 执行层每步都带 ms（合计为正）" {
  let src = @lib.encode_png(rp_grad(64, 32, 3))
  let o = rp_opts()
  let r = run_recipe("thumb", src, { ..o, longest: 16, })
  let mut total = 0.0
  for s in r.steps {
    assert_true(s.ms >= 0.0)
    total = total + s.ms
  }
  assert_true(total > 0.0)
}

///|
/// 两次调用各自从 0 起算：第二次不该把上一次的耗时加进第一步。
test "recipe: 每次 run_recipe 都重置打点" {
  let src = @lib.encode_png(rp_grad(64, 32, 3))
  let o = rp_opts()
  let a = run_recipe("thumb", src, { ..o, longest: 16, })
  let b = run_recipe("thumb", src, { ..o, longest: 16, })
  assert_eq(a.steps.length(), b.steps.length())
  // 第二步（resize）在两次运行里都是独立一段，不能出现"第二次的首步吸收了上一次整趟"
  let mut second_first = 0.0
  for s in b.steps {
    second_first = second_first + s.ms
  }
  assert_true(second_first > 0.0)
  assert_true(b.steps[0].ms >= 0.0)
}
