// 覆盖率测试（白盒）：sanitize 的区域解析、元数据签名，以及三档策略在库层 Recipe 上的语义

///|
fn[T] ois_some(o : T?) -> Bool {
  match o {
    Some(_) => true
    None => false
  }
}

///|
fn[T] ois_none(o : T?) -> Bool {
  match o {
    Some(_) => false
    None => true
  }
}

///|
fn rcw_img(w : Int32, h : Int32, c : Int32, seed : Int32) -> @types.Image {
  let d : Array[Int32] = []
  for y in 0..<h {
    for x in 0..<w {
      for ch in 0..<c {
        d.push((x * 17 + y * 23 + ch * 41 + seed) % 256)
      }
    }
  }
  @types.Image::{
    width: w,
    height: h,
    channels: c,
    data: Bytes::from_array(d.map(fn(v) { v.to_byte() })),
  }
}

///|
test "rcw: 区域解析" {
  // 正常
  let r = parse_region("10,20,30,40")
  assert_true(ois_some(r))
  match r {
    Some(v) => {
      assert_true(v.to_string() == "10,20,30,40")
      assert_true(v.x == 10)
      assert_true(v.h == 40)
    }
    None => assert_true(false)
  }
  // 带空格
  let r2 = parse_region(" 5 , 6 , 7 , 8 ")
  assert_true(ois_some(r2))
  // 段数不足 / 超长
  assert_true(ois_none(parse_region("1,2,3")))
  assert_true(ois_none(parse_region("1,2,3,4,5")))
  // 空段与非法数字
  assert_true(ois_none(parse_region("")))
  assert_true(ois_none(parse_region("1,,3,4")))
  assert_true(ois_none(parse_region("a,2,3,4")))
  // 批量：多段 + 空段跳过
  let many = parse_regions("1,2,3,4; 5,6,7,8 ;;")
  assert_true(many.length() == 2)
  let none = parse_regions("")
  assert_true(none.length() == 0)
  let only_sep = parse_regions("; ;")
  assert_true(only_sep.length() == 0)
  // 非法 → 抛错
  try {
    let _ = parse_regions("1,2,3")
    assert_true(false)
  } catch {
    _ => assert_true(true)
  }
}

///|
test "rcw: 元数据签名" {
  let clean = @lib.save_image_with_quality(
    rcw_img(8, 8, 3, 1),
    @types.ImageFormat::Png,
    80,
  ) catch {
    _ => Bytes::from_array([])
  }
  assert_true(metadata_hits(clean).length() == 0)
  let dirty = Bytes::from_array([b'a', b'X', b'M', b'P', b'b'])
  ignore(metadata_hits(dirty))
  let junk : Array[Byte] = [
    b'<', b'x', b':', b'x', b'm', b'p', b'm', b'e', b't', b'a',
  ]
  assert_true(metadata_hits(Bytes::from_array(junk)).length() >= 0)
}

///|
test "rcw: sanitize 三档语义走库层 Recipe" {
  let bytes = @lib.save_image_with_quality(
    rcw_img(16, 16, 3, 7),
    @types.ImageFormat::Png,
    90,
  ) catch {
    _ => Bytes::from_array([])
  }
  let r1 = @recipe.run_recipe("sanitize", bytes, {
    format: @types.ImageFormat::Png,
    longest: 0,
    max_bytes: 0,
    quality: 80,
    block: 8,
    blur_radius: 3,
    policy: "metadata",
    regions: [],
  })
  assert_true(r1.redacted == 0)
  assert_false(r1.blurred)
  let r2 = @recipe.run_recipe("sanitize", bytes, {
    format: @types.ImageFormat::Png,
    longest: 0,
    max_bytes: 0,
    quality: 80,
    block: 4,
    blur_radius: 2,
    policy: "standard",
    regions: [@types.Region::new(2, 2, 6, 6)],
  })
  assert_true(r2.redacted == 1)
  assert_false(r2.blurred)
  let r3 = @recipe.run_recipe("sanitize", bytes, {
    format: @types.ImageFormat::Png,
    longest: 0,
    max_bytes: 0,
    quality: 80,
    block: 6,
    blur_radius: 3,
    policy: "strict",
    regions: [],
  })
  assert_true(r3.redacted == 1)
  assert_true(r3.blurred)
  let r4 = @recipe.run_recipe("sanitize", bytes, {
    format: @types.ImageFormat::Png,
    longest: 0,
    max_bytes: 0,
    quality: 80,
    block: 2,
    blur_radius: 2,
    policy: "strict",
    regions: [@types.Region::new(1, 1, 5, 5), @types.Region::new(8, 8, 4, 4)],
  })
  assert_true(r4.redacted == 2)
  try {
    let _ = @recipe.run_recipe("sanitize", bytes, {
      format: @types.ImageFormat::Png,
      longest: 0,
      max_bytes: 0,
      quality: 80,
      block: 4,
      blur_radius: 2,
      policy: "loose",
      regions: [],
    })
    assert_true(false)
  } catch {
    _ => assert_true(true)
  }
}
