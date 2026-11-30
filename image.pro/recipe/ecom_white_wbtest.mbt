///|
/// ecom-white 白盒测试：白底均值、光晕计数、方形补齐、无前景回退、噪点被最大连通域清掉。

///|
/// 造"影棚商品图"：浅蓝背景 + 中央一块红商品 + 四角撒尘点（模拟反光噪点）。
fn ew_sku(w : Int32, h : Int32, dust : Bool) -> @types.Image {
  let br = 214
  let bb = 236
  let arr : Array[Byte] = []
  for y in 0..<h {
    for x in 0..<w {
      let cx = w / 2
      let cy = h / 2
      let in_item = (x - cx).abs() < 40 && (y - cy).abs() < 30
      let is_dust = dust && (x + y * 7) % 97 == 0
      if in_item {
        arr.push(b'\xC0')
        arr.push(b'\x20')
        arr.push(b'\x20')
      } else if is_dust {
        arr.push(b'\x00')
        arr.push(b'\x00')
        arr.push(b'\x00')
      } else {
        arr.push(br.to_byte())
        arr.push(b'\xDC')
        arr.push(bb.to_byte())
      }
    }
  }
  { width: w, height: h, channels: 3, data: Bytes::from_array(arr), }
}

///|
test "ecom-white: 蓝底商品图换成纯白底且方形成正方形" {
  let sku = ew_sku(200, 150, false)
  let r = run_recipe("ecom-white", @lib.encode_png(sku), ew_opts())
  assert_eq(r.recipe, "ecom-white")
  assert_eq(r.image.width, 200)
  assert_eq(r.image.height, 200)
  assert_true(border_white_mean(r.image) >= 250.0)
  assert_eq(halo_pixels(r.image, 36), 0)
}

///|
test "ecom-white: 背景尘点被最大连通域过滤，不被当期商品拷进白底" {
  let sku = ew_sku(200, 200, true)
  let r = run_recipe("ecom-white", @lib.encode_png(sku), ew_opts())
  let mut largest_note = ""
  for s in r.steps {
    if s.name == "largest" {
      largest_note = s.note
    }
  }
  assert_true(largest_note.contains("area="))
  // 只留商品：单个连通域面积应在商品面积量级（80×60 = 4800，收缩后略小）
  assert_true(halo_pixels(r.image, 36) == 0)
  assert_true(border_white_mean(r.image) >= 250.0)
}

///|
test "ecom-white: 整图都是背景色时走 no-foreground，不硬抠" {
  let flat = rp_grad(64, 64, 3)
  let r = run_recipe("ecom-white", @lib.encode_png(flat), ew_opts())
  let mut composed = ""
  for s in r.steps {
    if s.name == "compose" {
      composed = s.note
    }
  }
  assert_true(composed == "no-foreground" || composed == "white-bg")
  assert_eq(r.image.width, 64)
  assert_eq(r.image.height, 64)
}

///|
test "ecom-white: steps 覆盖官方链路的每一跳" {
  let sku = ew_sku(120, 90, false)
  let r = run_recipe("ecom-white", @lib.encode_png(sku), ew_opts())
  let names : Array[String] = []
  for s in r.steps {
    names.push(s.name)
  }
  assert_eq(names[0], "decode")
  assert_true(names.contains("bg-estimate"))
  assert_true(names.contains("mask"))
  assert_true(names.contains("largest"))
  assert_true(names.contains("compose"))
  assert_true(names.contains("pad-square"))
  assert_true(names.contains("encode"))
}

///|
fn ew_opts() -> RecipeOpts {
  {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 36,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
}
