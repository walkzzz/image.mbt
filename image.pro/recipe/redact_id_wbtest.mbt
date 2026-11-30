///|
/// redact-id 白盒测试：条码区自动实心覆盖、手工框精确覆盖、无目标时不误伤。

///|
test "redact-id: 证件上的条码被自动命中并实心覆盖" {
  let src = rp_ean13_img()
  let r = run_recipe("redact-id", @lib.encode_png(src), ri_opts([]))
  assert_eq(r.recipe, "redact-id")
  assert_true(r.redacted >= 1)
  assert_eq(r.codes.length(), 1)
  assert_true(solid_pixels(r.image, b'\x00', b'\x00', b'\x00') > 0)
  // 解码器只报一条扫描线（height=1），红块必须自己扩到整条码高：190×40 = 7600
  assert_true(solid_pixels(r.image, b'\x00', b'\x00', b'\x00') >= 190 * 40)
  assert_true(diff_pixels(src, r.image) > 0)
  let mut scan_note = ""
  let mut has_auto = false
  for s in r.steps {
    if s.name == "scan" {
      scan_note = s.note
    }
    if s.name == "redact-auto" {
      has_auto = true
    }
  }
  assert_true(scan_note.contains("hits=1"))
  assert_true(has_auto)
}

///|
test "redact-id: 手工框精确覆盖 10×10，其余像素不动" {
  let src = rp_grad(64, 32, 3)
  let r = run_recipe(
    "redact-id",
    @lib.encode_png(src),
    ri_opts([@types.Region::new(0, 0, 10, 10)]),
  )
  assert_eq(r.redacted, 1)
  assert_eq(diff_pixels(src, r.image), 100)
  assert_true(solid_pixels(r.image, b'\x00', b'\x00', b'\x00') >= 100)
}

///|
test "redact-id: 无条码无手工框时走 nothing-to-redact，不误伤像素" {
  let src = rp_grad(64, 32, 3)
  let r = run_recipe("redact-id", @lib.encode_png(src), ri_opts([]))
  assert_eq(r.redacted, 0)
  assert_eq(diff_pixels(src, r.image), 0)
  let mut note = ""
  for s in r.steps {
    if s.name == "redact" {
      note = s.note
    }
  }
  assert_eq(note, "nothing-to-redact")
}

///|
fn ri_opts(regions : Array[@types.Region]) -> RecipeOpts {
  {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 4,
    blur_radius: 0,
    policy: "standard",
    regions,
  }
}

///|
/// redact-id 边界用例：越界框、空框、多通道、alpha 保留、通道不匹配、带 longest 缩。

///|
/// 3 通道竖条纹：用于在多通道图上验证「条纹行」判定（走 RGB 亮度分支）。
fn ri_stripes3(w : Int32, h : Int32) -> @types.Image {
  let arr : Array[Byte] = []
  for _ in 0..<h {
    for x in 0..<w {
      let on = x / 4 % 2 == 0
      let v : Byte = if on { b'\x00' } else { b'\xFF' }
      arr.push(v)
      arr.push(v)
      arr.push(v)
    }
  }
  { width: w, height: h, channels: 3, data: Bytes::from_array(arr), }
}

///|
/// 4 通道图：alpha 固定 255，用来验证脱敏不动透明度。
fn ri_rgba(w : Int32, h : Int32) -> @types.Image {
  let arr : Array[Byte] = []
  for i in 0..<(w * h) {
    arr.push((i % 200).to_byte())
    arr.push(b'\x40')
    arr.push(b'\x80')
    arr.push(b'\xFF')
  }
  { width: w, height: h, channels: 4, data: Bytes::from_array(arr), }
}

///|
test "redact-id: 越界框被夹到边界，只填图内那部分" {
  let src = rp_grad(20, 20, 3)
  let out = solid_fill(
    src,
    @types.Region::new(-5, -5, 10, 10),
    b'\x00',
    b'\x00',
    b'\x00',
  )
  assert_eq(diff_pixels(src, out), 25)
}

///|
test "redact-id: 空框 / 全越界框 / 负尺寸框都不改像素" {
  let src = rp_grad(20, 20, 3)
  let a = solid_fill(
    src,
    @types.Region::new(100, 100, 0, 0),
    b'\x00',
    b'\x00',
    b'\x00',
  )
  assert_eq(diff_pixels(src, a), 0)
  let b = solid_fill(
    src,
    @types.Region::new(30, 30, 10, 10),
    b'\x00',
    b'\x00',
    b'\x00',
  )
  assert_eq(diff_pixels(src, b), 0)
  let c = solid_fill(
    src,
    @types.Region::new(10, 10, -4, -4),
    b'\x00',
    b'\x00',
    b'\x00',
  )
  assert_eq(diff_pixels(src, c), 0)
}

///|
test "redact-id: 4 通道只改 RGB，alpha 原样保留" {
  let src = ri_rgba(8, 8)
  let out = solid_fill(
    src,
    @types.Region::new(0, 0, 8, 8),
    b'\x00',
    b'\x00',
    b'\x00',
  )
  let n = 8 * 8
  for i in 0..<n {
    assert_eq(out.data[i * 4], b'\x00')
    assert_eq(out.data[i * 4 + 3], b'\xFF')
  }
}

///|
test "redact-id: 尺寸或通道不一致时 diff_pixels 返回 -1" {
  let a = rp_grad(8, 8, 3)
  let b = rp_grad(8, 8, 1)
  let c = rp_grad(4, 8, 3)
  assert_eq(diff_pixels(a, b), -1)
  assert_eq(diff_pixels(a, c), -1)
  assert_eq(diff_pixels(a, a), 0)
}

///|
test "redact-id: 3 通道条纹图上也能把扫描线扩成整条带" {
  let src = ri_stripes3(64, 40)
  let (top, bot) = ri_code_band(src, 0, 64, 20)
  assert_eq(top, 0)
  assert_eq(bot, 40)
}

///|
test "redact-id: 带 longest 时先脱敏再缩，steps 里有 resize" {
  let src = rp_ean13_img()
  let opts : RecipeOpts = { ..ri_opts([]), longest: 60, }
  let r = run_recipe("redact-id", @lib.encode_png(src), opts)
  let mut has_resize = false
  for s in r.steps {
    if s.name == "resize" {
      has_resize = true
    }
  }
  assert_true(has_resize)
  assert_eq(r.image.width, 60)
  assert_eq(r.image.height, 15)
}
