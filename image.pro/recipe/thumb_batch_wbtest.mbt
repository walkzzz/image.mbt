///|
/// thumb-batch 白盒测试：批量尺寸、峰值口径、体积上限逐张生效、单张形态与 thumb 同源。

///|
fn tb_opts(longest : Int32, max_bytes : Int32) -> RecipeOpts {
  {
    format: @types.ImageFormat::Unknown,
    longest,
    max_bytes,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
}

///|
test "recipe/thumb-batch: 两图批量，尺寸对得上且峰值只算单张" {
  let a = @lib.encode_png(rp_grad(64, 32, 3))
  let b = @lib.encode_png(rp_checker(48, 48))
  let inputs : Array[(String, Bytes)] = [("a.png", a), ("b.png", b)]
  let out = run_thumb_batch(inputs, tb_opts(16, 0))
  assert_eq(out.items.length(), 2)
  assert_eq(out.items[0].name, "a.png")
  assert_eq(out.items[0].src_width, 64)
  assert_eq(out.items[0].src_height, 32)
  assert_eq(out.items[0].width, 16)
  assert_eq(out.items[0].height, 8)
  assert_eq(out.items[1].src_width, 48)
  assert_eq(out.items[1].width, 16)
  assert_eq(out.items[1].height, 16)
  // 峰值 = 单张最大帧（16×16），不是两帧之和
  assert_eq(out.peak_frame_pixels, 256)
  assert_eq(out.total_in_bytes, a.length().to_int() + b.length().to_int())
  assert_eq(
    out.total_out_bytes,
    out.items[0].bytes.length().to_int() + out.items[1].bytes.length().to_int(),
  )
}

///|
test "recipe/thumb-batch: max_bytes 对每张独立生效" {
  let a = @lib.encode_png(rp_grad(64, 32, 3))
  let b = @lib.encode_png(rp_checker(48, 48))
  let inputs : Array[(String, Bytes)] = [("a.png", a), ("b.png", b)]
  let out = run_thumb_batch(inputs, tb_opts(16, 800))
  for it in out.items {
    assert_true(it.bytes.length().to_int() <= 800)
  }
}

///|
test "recipe/thumb-batch: 单张形态与 thumb 同算法（字节数一致，名字不同）" {
  let src = @lib.encode_png(rp_grad(64, 32, 3))
  let rb = run_recipe("thumb-batch", src, tb_opts(16, 0))
  let rt = run_recipe("thumb", src, tb_opts(16, 0))
  assert_eq(rb.recipe, "thumb-batch")
  assert_eq(rt.recipe, "thumb")
  assert_eq(rb.steps[0].name, "decode")
  assert_eq(rb.bytes.length(), rt.bytes.length())
  assert_eq(rb.image.width, rt.image.width)
}
