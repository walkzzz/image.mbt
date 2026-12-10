///|
/// TIFF Group 3 **二维行**（`T4Options` bit0 = 1）与 PDF `/CCITTFaxDecode K>0` 白盒测试（S41 / 0.1.98）。
///
/// 验证口径（写在前面，别误读）：
/// - 本节**不宣称**与外部解码器逐像素对拍——公开语料里 G3 二维行样本稀少
///   （Pillow / libtiff 的 `group3` 默认只写 1D 行，`T4Options=0`）。
/// - 这里用 T.4 标准码字**逐位构造**混合行位流：1D 行 + V0 / H / P 三种二维模式，
///   并对「首行必须是 1D」这条硬约束做负向断言。
/// - 码字取自 T.4：V0 = `1`、H = `001`、P = `0001`、EOL = `000000000001`；
///   白游程 4 = `1011`、8 = `10011`、2 = `0111`；黑游程 2 = `11`、4 = `011`。

///|
/// 小端 TIFF 头（各测试文件属不同测试包，helper 不能跨文件借用，就地复制一份）。
fn g3_make_header_le(out : Array[Byte], ifd_offset : Int32) -> Unit {
  out.push(b'\x49')
  out.push(b'\x49')
  out.push(b'\x2A')
  out.push(b'\x00')
  out.push((ifd_offset & 0xFF).to_byte())
  out.push(((ifd_offset >> 8) & 0xFF).to_byte())
  out.push(((ifd_offset >> 16) & 0xFF).to_byte())
  out.push(((ifd_offset >> 24) & 0xFF).to_byte())
}

///|
fn g3_write_entry(
  out : Array[Byte],
  tag : Int32,
  type_id : Int32,
  count : Int32,
  value : Int32,
) -> Unit {
  out.push((tag & 0xFF).to_byte())
  out.push(((tag >> 8) & 0xFF).to_byte())
  out.push((type_id & 0xFF).to_byte())
  out.push(((type_id >> 8) & 0xFF).to_byte())
  out.push((count & 0xFF).to_byte())
  out.push(((count >> 8) & 0xFF).to_byte())
  out.push(((count >> 16) & 0xFF).to_byte())
  out.push(((count >> 24) & 0xFF).to_byte())
  out.push((value & 0xFF).to_byte())
  out.push(((value >> 8) & 0xFF).to_byte())
  out.push(((value >> 16) & 0xFF).to_byte())
  out.push(((value >> 24) & 0xFF).to_byte())
}

///|
/// 构造最小 G3 TIFF（Compression=3，`T4Options` 按参数写 tag 292）。
fn g3_make_tiff(
  width : Int32,
  height : Int32,
  t4_options : Int32,
  strip : Bytes,
) -> Bytes {
  let out : Array[Byte] = []
  // 256 / 257 / 258 / 259 / 262 / 273 / 278 / 279 / 292 = 9 项
  let entries = 9
  let ifd_offset = 8
  let data_offset = ifd_offset + 2 + entries * 12 + 4
  g3_make_header_le(out, ifd_offset)
  out.push((entries & 0xFF).to_byte())
  out.push(((entries >> 8) & 0xFF).to_byte())
  g3_write_entry(out, 256, 3, 1, width)
  g3_write_entry(out, 257, 3, 1, height)
  g3_write_entry(out, 258, 3, 1, 1)
  g3_write_entry(out, 259, 3, 1, 3)
  // Photometric=0（WhiteIsZero）：传真件常态
  g3_write_entry(out, 262, 3, 1, 0)
  g3_write_entry(out, 273, 3, 1, data_offset)
  g3_write_entry(out, 278, 3, 1, height)
  g3_write_entry(out, 279, 3, 1, strip.length())
  g3_write_entry(out, 292, 3, 1, t4_options)
  for _ in 0..<4 {
    out.push(b'\x00')
  }
  for b in strip {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
/// 把 `'0'` / `'1'` 串按 MSB-first 打成字节，尾部补 0 到字节边界。
fn g3_bits_of(text : String) -> Bytes {
  let out : Array[Byte] = []
  let chars = text.to_array()
  let mut acc = 0
  let mut n = 0
  for c in chars {
    let bit = if c == '1' { 1 } else { 0 }
    acc = (acc << 1) | bit
    n += 1
    if n == 8 {
      out.push(acc.to_byte())
      acc = 0
      n = 0
    }
  }
  if n > 0 {
    out.push((acc << (8 - n)).to_byte())
  }
  Bytes::from_array(out)
}

///|
/// 统计一段布尔图里的黑像素数。
fn g3_count_black(bits : Array[Bool], start : Int32, end : Int32) -> Int32 {
  let mut n = 0
  for i in start..<end {
    if bits[i] {
      n += 1
    }
  }
  n
}

///|
test "tiff/g3-2d: 首行 1D + 次行 V0，两行全白" {
  // EOL + tag1 + 白 8 = 000000000001 1 10011
  // EOL + tag0 + V0 = 000000000001 0 1
  let bits = g3_bits_of(
    "000000000001" + "1" + "10011" + "000000000001" + "0" + "1",
  )
  let got = ccitt_g3_2d_strip(bits, 8, 2)
  match got {
    None => fail("两行合法位流不该解失败")
    Some(out) => {
      assert_eq(out.length(), 16)
      assert_eq(g3_count_black(out, 0, 16), 0)
    }
  }
}

///|
test "tiff/g3-2d: 次行 H 模式产出「白 4 + 黑 4」" {
  // 行 0（1D）：白 4 = 1011，黑 4 = 011
  // 行 1（2D）：H = 001，白 4 = 1011，黑 4 = 011
  let bits = g3_bits_of(
    "000000000001" +
    "1" +
    "1011" +
    "011" +
    "000000000001" +
    "0" +
    "001" +
    "1011" +
    "011",
  )
  let got = ccitt_g3_2d_strip(bits, 8, 2)
  match got {
    None => fail("H 模式位流不该解失败")
    Some(out) => {
      // 两行都必须是「左边 4 白、右边 4 黑」；单向断言会让整行全白也能过
      assert_eq(g3_count_black(out, 0, 4), 0)
      assert_eq(g3_count_black(out, 4, 8), 4)
      assert_eq(g3_count_black(out, 8, 12), 0)
      assert_eq(g3_count_black(out, 12, 16), 4)
    }
  }
}

///|
test "tiff/g3-2d: 次行 P 模式跳过参考行的黑块" {
  // 行 0：白 2 = 0111，黑 2 = 11，白 4 = 1011（参考行中间有一块黑）
  // 行 1：P = 0001（a0 跳到 b2 = 4，颜色不变）+ V0 = 1 → 整行全白
  let bits = g3_bits_of(
    "000000000001" +
    "1" +
    "0111" +
    "11" +
    "1011" +
    "000000000001" +
    "0" +
    "0001" +
    "1",
  )
  let got = ccitt_g3_2d_strip(bits, 8, 2)
  match got {
    None => fail("P 模式位流不该解失败")
    Some(out) => {
      assert_eq(g3_count_black(out, 0, 8), 2)
      // 参考行黑块在 x = 2, 3
      assert_true(out[2])
      assert_true(out[3])
      // 次行整行白：P 模式把 [0,4) 一次吃掉，黑块不复制
      assert_eq(g3_count_black(out, 8, 16), 0)
    }
  }
}

///|
test "tiff/g3-2d: 首行 tag 为 0（2D）必须拒绝，不拿全白参考行硬顶" {
  let bits = g3_bits_of("000000000001" + "0" + "1")
  match ccitt_g3_2d_strip(bits, 8, 1) {
    None => ()
    Some(_) => fail("首行 2D 是坏流，必须返回 None")
  }
}

///|
test "tiff/g3-2d: 位流截断返回 None，不静默出半张图" {
  // 只有首行的 tag 与半个白游程码
  let bits = g3_bits_of("000000000001" + "1" + "10")
  match ccitt_g3_2d_strip(bits, 8, 2) {
    None => ()
    Some(_) => fail("截断位流必须返回 None")
  }
}

///|
test "tiff/g3-2d: 尺寸非法直接返回 None" {
  let bits = g3_bits_of("000000000001" + "1" + "10011")
  match ccitt_g3_2d_strip(bits, 0, 2) {
    None => ()
    Some(_) => fail("width = 0 应返回 None")
  }
}

///|
test "tiff/g3-2d: T4Options=1 的容器走混合行分支（端到端）" {
  let strip = g3_bits_of(
    "000000000001" +
    "1" +
    "1011" +
    "011" +
    "000000000001" +
    "0" +
    "001" +
    "1011" +
    "011",
  )
  let tiff = g3_make_tiff(8, 2, 1, strip)
  let img = decode_tiff_pure(tiff)
  assert_eq(img.width, 8)
  assert_eq(img.height, 2)
  assert_eq(img.channels, 1)
  // Photometric=0（WhiteIsZero）：黑 → 0x00、白 → 0xFF
  assert_eq(img.data[0].to_int(), 255)
  assert_eq(img.data[4].to_int(), 0)
  assert_eq(img.data[8].to_int(), 255)
  assert_eq(img.data[12].to_int(), 0)
}

///|
test "tiff/g3-2d: T4Options=0 的同一份位流按旧 1D 路径解（不回归）" {
  // 纯 1D 两行：白 4 黑 4；T4Options 不置位时走 ccitt_decode_strip
  let strip = g3_bits_of(
    "000000000001" + "1011" + "011" + "000000000001" + "1011" + "011",
  )
  let tiff = g3_make_tiff(8, 2, 0, strip)
  let img = decode_tiff_pure(tiff)
  assert_eq(img.width, 8)
  assert_eq(img.data[0].to_int(), 255)
  assert_eq(img.data[4].to_int(), 0)
  assert_eq(img.data[8].to_int(), 255)
  assert_eq(img.data[12].to_int(), 0)
}
