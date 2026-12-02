///|
test "sample_is_deterministic" {
  let a = sample_4x4()
  let b = sample_4x4()
  inspect(a.width, content="4")
  inspect(a.channels, content="3")
  inspect(a.data.length(), content="48")
  inspect(same_pixels(a, b), content="true")
  inspect(a.data[0].to_int(), content="0")
  inspect(a.data[10].to_int(), content="50")
}

///|
test "same_pixels_rejects_shape_mismatch" {
  let a = sample_4x4()
  let tall = @types.Image::{
    width: 4,
    height: 8,
    channels: 3,
    data: Bytes::make(96, b'\x00'),
  }
  inspect(same_pixels(a, tall), content="false")
  let rgba = @types.Image::{
    width: 4,
    height: 4,
    channels: 4,
    data: Bytes::make(64, b'\x00'),
  }
  inspect(same_pixels(a, rgba), content="false")
}

///|
test "bmp_and_qoi_are_lossless" {
  let (bmp_ok, qoi_ok) = roundtrip_out()
  inspect(bmp_ok, content="true")
  inspect(qoi_ok, content="true")
}
