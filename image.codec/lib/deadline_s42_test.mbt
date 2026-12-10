///|
/// `--max-ms` 覆盖面无空洞（0.1.99 / S42）：每个解码分支在首个让出点就要能命中
/// 「已取消」的 deadline，不能等整个解码器跑完才在入口判一次。
///
/// 这里用最省事的手法：`Deadline::new(0)` 之后立刻 `cancel()`，只要该解码循环真的
/// 插了 `deadline_guard`，第一行/第一块就会抛 `cancelled`；没插则整段解码静默成功。
/// 约定：辅助函数返回空串表示「确实命中了 cancelled」，否则返回失败说明。

///|
fn s42_img() -> @types.Image {
  // 4×4 RGB，四象限不同色，保证各编码器都不会退化成一字节输出
  let data : Array[Byte] = []
  for y in 0..<4 {
    for x in 0..<4 {
      data.push((if x < 2 { 0 } else { 255 }).to_byte())
      data.push((if y < 2 { 0 } else { 255 }).to_byte())
      data.push(((x + y) * 32).to_byte())
    }
  }
  @types.Image::{
    width: 4,
    height: 4,
    channels: 3,
    data: Bytes::from_array(data),
  }
}

///|
fn s42_cancelled() -> @types.Deadline {
  let d = @types.Deadline::new(0)
  d.cancel()
  d
}

///|
fn s42_check(f : (@types.Deadline) -> Unit raise @types.LoadError) -> String {
  try {
    f(s42_cancelled())
    "解码器没有在让出点命中已取消的 deadline"
  } catch {
    @types.LoadError::DecodeFailed(m) =>
      if m.contains("cancelled") {
        ""
      } else {
        "命中了别的错误：\{m}"
      }
    e => "期望 cancelled，实得 \{e}"
  }
}

///|
test "S42: JPEG 解码命中 deadline" {
  let bytes = @codec.encode_jpeg_pure(s42_img())
  let r = s42_check(d => {
    @codec.decode_jpeg_pure(bytes, deadline=Some(d)) |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: JPEG progressive 解码命中 deadline" {
  let bytes = @codec.encode_jpeg_progressive(s42_img(), 90)
  let r = s42_check(d => {
    @codec.decode_jpeg_pure(bytes, deadline=Some(d)) |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: BMP 解码命中 deadline" {
  let bytes = @codec.encode_bmp_pure(s42_img())
  let r = s42_check(d => {
    @codec.decode_bmp_pure(bytes, deadline=Some(d)) |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: GIF 解码命中 deadline" {
  let bytes = @codec.encode_gif_pure(s42_img())
  let r = s42_check(d => {
    @codec.decode_gif_pure(bytes, deadline=Some(d)) |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: QOI 解码命中 deadline" {
  let bytes = @codec.encode_qoi_pure(s42_img())
  let r = s42_check(d => {
    @codec.decode_qoi_pure(bytes, deadline=Some(d)) |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: TIFF 解码命中 deadline" {
  let bytes = @codec.encode_tiff_pure(s42_img())
  let r = s42_check(d => {
    @codec.decode_tiff_pure(bytes, deadline=Some(d)) |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: WebP 无损解码命中 deadline" {
  let bytes = @codec.encode_webp_lossless(s42_img())
  let r = s42_check(d => {
    @codec.decode_webp_pure(bytes, deadline=Some(d)) |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: PSD 解码命中 deadline" {
  // 26 字节头 + 3 个零长段 + compression 0 + 3 通道 × 4 像素
  let b : Array[Byte] = []
  for v in [0x38, 0x42, 0x50, 0x53] {
    b.push(v.to_byte())
  }
  b.push(b'\x00')
  b.push(b'\x01') // version 1
  for _ in 0..<6 {
    b.push(b'\x00')
  }
  b.push(b'\x00')
  b.push(b'\x03') // channelCount 3
  for v in [0, 0, 0, 4, 0, 0, 0, 4] {
    b.push(v.to_byte()) // h = 4, w = 4
  }
  b.push(b'\x00')
  b.push(b'\x08') // bitdepth 8
  b.push(b'\x00')
  b.push(b'\x03') // colorMode RGB
  for _ in 0..<3 {
    for _ in 0..<4 {
      b.push(b'\x00') // 三个段的长度都写 0
    }
  }
  b.push(b'\x00')
  b.push(b'\x00') // compression 0
  for _ in 0..<48 {
    b.push(b'\x80') // 3 通道 × 4 × 4 像素
  }
  let bytes = Bytes::from_array(b)
  let r = s42_check(d => {
    @codec.decode_psd_pure(bytes, deadline=Some(d)) |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: APNG 走 PNG 分支也带 deadline" {
  let r = s42_check(d => {
    @codec.decode_apng_pure(@types.DOC_TEST_PNG_1X1_RGBA, deadline=Some(d))
    |> ignore
  })
  if r != "" {
    fail(r)
  }
}

///|
test "S42: deadline=None 时新接线不改变结果" {
  let img = s42_img()
  let gif = @codec.encode_gif_pure(img)
  let a = @codec.decode_gif_pure(gif)
  let b = @codec.decode_gif_pure(gif, deadline=None)
  assert_true(a.data == b.data)
  let tiff = @codec.encode_tiff_pure(img)
  assert_true(
    @codec.decode_tiff_pure(tiff).data ==
    @codec.decode_tiff_pure(tiff, deadline=None).data,
  )
}
