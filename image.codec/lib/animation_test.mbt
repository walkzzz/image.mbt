// 动画入口测试（S15）：帧数与延迟往返

///|
fn am_mk_img(w : Int32, h : Int32, ch : Int32, seed : Int32) -> @types.Image {
  let data : Array[Byte] = Array::make(w * h * ch, b'\x00')
  for i in 0..<data.length() {
    data[i] = ((i * 13 + seed) & 0xFF).to_byte()
  }
  @types.Image::{
    width: w,
    height: h,
    channels: ch,
    data: Bytes::from_array(data),
  }
}

///|
test "apng frames and delays roundtrip" {
  let f1 = am_mk_img(8, 6, 3, 0)
  let f2 = am_mk_img(8, 6, 3, 99)
  let frames : Array[@types.Image] = [f1, f2]
  let delays : Array[Int32] = [100, 200]
  let apng = @lib.encode_apng(frames, delays)
  let (got_frames, got_delays) = @lib.decode_animation(apng)
  assert_eq(got_frames.length(), 2)
  assert_eq(got_delays.length(), 2)
  assert_eq(got_delays[0], 100)
  assert_eq(got_delays[1], 200)
  assert_eq(got_frames[0].width, 8)
  assert_eq(got_frames[0].channels, 3)
}

///|
test "encode_apng rejects empty frames and delay mismatch" {
  let img = am_mk_img(4, 4, 3, 1)
  let mut hits = 0
  try {
    let _ = @lib.encode_apng([], [])
    assert_true(false)
  } catch {
    @types.LoadError::EncodeFailed(_) => hits = hits + 1
    _ => ()
  }
  try {
    let _ = @lib.encode_apng([img], [])
    assert_true(false)
  } catch {
    @types.LoadError::EncodeFailed(_) => hits = hits + 1
    _ => ()
  }
  assert_eq(hits, 2)
}

///|
test "gif single frame goes through decode_animation" {
  let img = am_mk_img(6, 5, 3, 7)
  let gif = @lib.encode_gif(img)
  let (frames, delays) = @lib.decode_animation(gif)
  assert_eq(frames.length(), 1)
  assert_eq(delays.length(), 1)
  assert_eq(frames[0].width, 6)
  assert_eq(frames[0].height, 5)
}

///|
test "decode_animation rejects static png" {
  let png = @codec.encode_png_pure(am_mk_img(4, 4, 3, 3))
  let mut hit = false
  try {
    let _ = @lib.decode_animation(png)
    assert_true(false)
  } catch {
    @types.LoadError::DecodeFailed(_) => hit = true
    _ => ()
  }
  assert_true(hit)
}

///|
test "gif animation frames and delays roundtrip" {
  // GIF 是 3-3-2 量化编码，像素不可能跨一轮逐字节还原，所以判据是**幂等**：
  // 解码一次之后再编码再解码，两轮解码结果必须逐字节相同（量化已收敛）。
  // 帧数与延迟必须两轮都不变 —— 只断言「能编码」挡不住悄悄只写首帧。
  let f1 = am_mk_img(8, 6, 3, 0)
  let f2 = am_mk_img(8, 6, 3, 41)
  let f3 = am_mk_img(8, 6, 3, 99)
  let f4 = am_mk_img(8, 6, 3, 7)
  let frames : Array[@types.Image] = [f1, f2, f3, f4]
  let delays : Array[Int32] = [100, 100, 100, 100]
  let gif = @lib.encode_gif_animation(frames, delays)
  let (round1, d1) = @lib.decode_animation(gif)
  assert_eq(round1.length(), 4)
  assert_eq(d1.length(), 4)
  for i in 0..<4 {
    assert_eq(d1[i], 100)
  }
  let gif2 = @lib.encode_gif_animation(round1, d1)
  let (round2, d2) = @lib.decode_animation(gif2)
  assert_eq(round2.length(), 4)
  assert_eq(d2.length(), 4)
  for i in 0..<4 {
    assert_eq(round2[i].data, round1[i].data)
    assert_eq(round2[i].width, round1[i].width)
    assert_eq(round2[i].channels, round1[i].channels)
  }
}

///|
test "encode_gif_animation rejects empty frames and delay mismatch" {
  let img = am_mk_img(4, 4, 3, 2)
  let mut hits = 0
  try {
    let _ = @lib.encode_gif_animation([], [])
    assert_true(false)
  } catch {
    @types.LoadError::EncodeFailed(_) => hits = hits + 1
    _ => ()
  }
  try {
    let _ = @lib.encode_gif_animation([img], [])
    assert_true(false)
  } catch {
    @types.LoadError::EncodeFailed(_) => hits = hits + 1
    _ => ()
  }
  assert_eq(hits, 2)
}
