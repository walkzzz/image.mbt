///|
test "make_sample_shape" {
  let img = make_sample(64, 48)
  inspect(img.width, content="64")
  inspect(img.height, content="48")
  inspect(img.channels, content="3")
  inspect(img.data.length(), content="9216")
  // 左上角：r=0、g=0、色块 = 40
  inspect(img.data[0].to_int(), content="0")
  inspect(img.data[2].to_int(), content="40")
  // 右下角：r/g 都到 255
  let last = (47 * 64 + 63) * 3
  inspect(img.data[last].to_int(), content="255")
  inspect(img.data[last + 1].to_int(), content="255")
}

///|
test "pixel_digest_ignores_alpha" {
  let rgb = make_sample(8, 8)
  let data : Array[Byte] = []
  for i in 0..<(rgb.width * rgb.height) {
    data.push(rgb.data[i * 3])
    data.push(rgb.data[i * 3 + 1])
    data.push(rgb.data[i * 3 + 2])
    data.push(b'\xff')
  }
  let rgba = @types.Image::{
    width: rgb.width,
    height: rgb.height,
    channels: 4,
    data: Bytes::from_array(data),
  }
  inspect(pixel_digest(rgba) == pixel_digest(rgb), content="true")
}

///|
test "demo_out_full_pipeline" {
  let o = demo_out()
  inspect(o.png_len > 0, content="true")
  inspect(o.webp_len > 0, content="true")
  inspect(o.dec_w, content="64")
  inspect(o.dec_h, content="48")
  inspect(o.digest_ok, content="true")
  inspect(o.resized_w, content="32")
  inspect(o.resized_h, content="24")
  inspect(o.verify_ok, content="true")
}

///|
test "zero_out_is_the_failure_marker" {
  let z = zero_out()
  inspect(z.png_len, content="0")
  inspect(z.digest_ok, content="false")
}
