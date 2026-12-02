///|
fn same_pixels(a : @types.Image, b : @types.Image) -> Bool {
  if a.width != b.width || a.height != b.height || a.channels != b.channels {
    return false
  }
  for i in 0..<a.data.length() {
    if a.data[i] != b.data[i] {
      return false
    }
  }
  true
}

///|
/// 4×4 的确定性样本：`data[i] = i*5 % 256`，不依赖随机数。
fn sample_4x4() -> @types.Image {
  let data : Array[Byte] = []
  for i in 0..<48 {
    data.push((i * 5 % 256).to_byte())
  }
  @types.Image::{
    width: 4,
    height: 4,
    channels: 3,
    data: Bytes::from_array(data),
  }
}

///|
/// BMP / QOI 两条纯 MoonBit 往返，返回 `(bmp 逐像素一致, qoi 逐像素一致)`。
fn roundtrip_out() -> (Bool, Bool) noraise {
  let img = sample_4x4()
  let bmp_ok = try {
    let bmp = @codec.encode_bmp_pure(img)
    same_pixels(img, @codec.decode_bmp_pure(bmp))
  } catch {
    _ => false
  }
  let qoi_ok = try {
    let qoi = @codec.encode_qoi_pure(img)
    same_pixels(img, @codec.decode_qoi_pure(qoi))
  } catch {
    _ => false
  }
  (bmp_ok, qoi_ok)
}

///|
fn main {
  let img = sample_4x4()
  let (bmp_ok, qoi_ok) = roundtrip_out()
  println(
    "bmp: \{@codec.encode_bmp_pure(img).length()} bytes, pixel-exact=\{bmp_ok}",
  )
  println(
    "qoi: \{@codec.encode_qoi_pure(img).length()} bytes, pixel-exact=\{qoi_ok}",
  )
}
