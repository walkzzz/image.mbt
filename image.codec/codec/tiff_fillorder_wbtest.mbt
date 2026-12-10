///|
/// TIFF `/FillOrder`（tag 266）白盒测试（S38 / M22，收口 GAP-58）。
///
/// 外部一致性由 `scripts/check_ccitt_samples.mjs` 用
/// `benchmarks/golden/g37_tiff_ccitt_fill2_128x64.tiff` 做（参考件就是 g27 的位图，
/// 该样本的位流经 libtiff 独立确认：位反转 + FillOrder=2 解出来与原图逐像素相同）。

///|
/// 构造带 `/FillOrder` 的 CCITT TIFF（小端）。`fill_order == 0` 表示不写这条 tag。
fn tfo_make_tiff(
  width : Int32,
  height : Int32,
  compression : Int32,
  fill_order : Int32,
  strip : Bytes,
) -> Bytes {
  let out : Array[Byte] = []
  let entries = if fill_order == 0 { 8 } else { 9 }
  let ifd_offset = 8
  let data_offset = ifd_offset + 2 + entries * 12 + 4
  make_tiff_header_le(out, ifd_offset)
  out.push((entries & 0xFF).to_byte())
  out.push(((entries >> 8) & 0xFF).to_byte())
  write_le_entry(out, 256, 3, 1, width)
  write_le_entry(out, 257, 3, 1, height)
  write_le_entry(out, 258, 3, 1, 1)
  write_le_entry(out, 259, 3, 1, compression)
  write_le_entry(out, 262, 3, 1, 1)
  // tag 266 按升序应排在 262 与 273 之间
  if fill_order != 0 {
    write_le_entry(out, 266, 3, 1, fill_order)
  }
  write_le_entry(out, 273, 3, 1, data_offset)
  write_le_entry(out, 278, 3, 1, height)
  write_le_entry(out, 279, 3, 1, strip.length())
  for _ in 0..<4 {
    out.push(b'\x00')
  }
  for b in strip {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
/// 逐行图案：宽 `w`、行 `seed` 步进，返回「传真黑」位。
fn tfo_pattern(w : Int32, h : Int32) -> Array[Array[Bool]] {
  let rows : Array[Array[Bool]] = []
  for y in 0..<h {
    let row : Array[Bool] = Array::make(w, false)
    for x in 0..<w {
      row[x] = (x * 3 + y * 5) % 13 < 5
    }
    rows.push(row)
  }
  rows
}

///|
/// 最小 8-bit 灰度 TIFF（Compression=1），用来钉住「非 CCITT 路径不会被静默按位序 1 解」。
fn tfo_make_gray8(
  width : Int32,
  height : Int32,
  fill_order : Int32,
  data : Bytes,
) -> Bytes {
  tfo_make_gray8_c(width, height, 1, fill_order, data)
}

///|
/// 同上，但可指定 Compression（1 无压缩 / 8 Deflate）。
fn tfo_make_gray8_c(
  width : Int32,
  height : Int32,
  compression : Int32,
  fill_order : Int32,
  data : Bytes,
) -> Bytes {
  let out : Array[Byte] = []
  let entries = if fill_order == 0 { 8 } else { 9 }
  let ifd_offset = 8
  let data_offset = ifd_offset + 2 + entries * 12 + 4
  make_tiff_header_le(out, ifd_offset)
  out.push((entries & 0xFF).to_byte())
  out.push(((entries >> 8) & 0xFF).to_byte())
  write_le_entry(out, 256, 3, 1, width)
  write_le_entry(out, 257, 3, 1, height)
  write_le_entry(out, 258, 3, 1, 8)
  write_le_entry(out, 259, 3, 1, compression)
  write_le_entry(out, 262, 3, 1, 1)
  if fill_order != 0 {
    write_le_entry(out, 266, 3, 1, fill_order)
  }
  write_le_entry(out, 273, 3, 1, data_offset)
  write_le_entry(out, 278, 3, 1, height)
  write_le_entry(out, 279, 3, 1, data.length())
  for _ in 0..<4 {
    out.push(b'\x00')
  }
  for b in data {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
test "tiff/fillorder: 8-bit 无压缩 + FillOrder=2 逐字节反转（对齐 libtiff）" {
  let px = Bytes::from_array([
    b'\x00', b'\x40', b'\x80', b'\xC0', b'\x20', b'\x60', b'\xA0', b'\xE0',
  ])
  // 先确认这个构造器本身是可解的（否则下面的断言可能是在测别的原因）
  let ok = decode_tiff_pure(tfo_make_gray8(4, 2, 1, px))
  assert_eq(ok.width, 4)
  assert_eq(ok.data[3].to_int(), 0xC0)
  // 同一份字节流标成 FillOrder=2：libtiff 的 postdecode 也是整段位反转
  // （2026-12-10 用 Pillow 12.3 / libtiff 实测：tag 266=2 + 未反转字节 ⇒ 输出位反转后的像素）
  let flipped = decode_tiff_pure(tfo_make_gray8(4, 2, 2, px))
  let expect = tiff_reverse_bits(px)
  assert_eq(flipped.data.length(), expect.length())
  let mut diff = 0
  for i in 0..<expect.length() {
    if flipped.data[i].to_int() != expect[i].to_int() {
      diff += 1
    }
  }
  assert_eq(diff, 0)
  // 反过来：字节流先反转、再标 2，必须与 FillOrder=1 逐字节相同（这才是正常写法的文件）
  let round = decode_tiff_pure(tfo_make_gray8(4, 2, 2, tiff_reverse_bits(px)))
  let mut diff2 = 0
  for i in 0..<ok.data.length() {
    if round.data[i].to_int() != ok.data[i].to_int() {
      diff2 += 1
    }
  }
  assert_eq(diff2, 0)
}

///|
test "tiff/fillorder: Deflate 的位反转作用在压缩流上（对齐 libtiff）" {
  let px = Bytes::from_array([
    b'\x00', b'\x11', b'\x22', b'\x33', b'\x44', b'\x55', b'\x66', b'\x77', b'\x88',
    b'\x99', b'\xAA', b'\xBB',
  ])
  let plain = decode_tiff_pure(tfo_make_gray8_c(4, 3, 1, 1, px))
  let packed = zlib_compress(px)
  // libtiff 是先反转 strip **原始字节**（压缩流），再交给 inflate —— 所以样本这么造
  let flipped_stream = tiff_reverse_bits(packed)
  let got = decode_tiff_pure(tfo_make_gray8_c(4, 3, 8, 2, flipped_stream))
  assert_eq(got.width, plain.width)
  assert_eq(got.height, plain.height)
  let mut diff = 0
  for i in 0..<plain.data.length() {
    if got.data[i].to_int() != plain.data[i].to_int() {
      diff += 1
    }
  }
  assert_eq(diff, 0)
  // 反向钉子：压缩流本身没反转却标了 FillOrder=2，必须解不开（证明反转确实发生在解压之前）
  let must_fail = try {
    decode_tiff_pure(tfo_make_gray8_c(4, 3, 8, 2, packed)) |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(must_fail)
}

///|
test "tiff/fillorder: tiff_reverse_bits 端点与对称位" {
  let from : Array[Int32] = [
    0x00, 0xFF, 0x01, 0x80, 0xA0, 0x0F, 0xF0, 0x55, 0xAA, 0x81,
  ]
  let to : Array[Int32] = [
    0x00, 0xFF, 0x80, 0x01, 0x05, 0xF0, 0x0F, 0xAA, 0x55, 0x81,
  ]
  assert_eq(from.length(), to.length())
  for i in 0..<from.length() {
    let got = tiff_reverse_bits(Bytes::from_array([from[i].to_byte()]))
    assert_eq(got.length(), 1)
    assert_eq(got[0].to_int(), to[i])
  }
}

///|
test "tiff/fillorder: tiff_reverse_bits 对合（两次回到原值）" {
  let all : Array[Byte] = []
  for v in 0..<256 {
    all.push(v.to_byte())
  }
  let once = tiff_reverse_bits(Bytes::from_array(all))
  let twice = tiff_reverse_bits(once)
  assert_eq(twice.length(), 256)
  let mut diff = 0
  for v in 0..<256 {
    if twice[v].to_int() != v {
      diff += 1
    }
  }
  assert_eq(diff, 0)
}

///|
test "tiff/fillorder: tiff_reverse_bits 空输入" {
  assert_eq(tiff_reverse_bits(Bytes::from_array([])).length(), 0)
}

///|
test "tiff/fillorder: FillOrder=2 解出的像素与 FillOrder=1 相同" {
  let w = 96
  let h = 6
  let rows = tfo_pattern(w, h)
  let strip = tiff_ccitt1d_encode(rows, w)
  let normal = tfo_make_tiff(w, h, 2, 1, strip)
  let reversed = tfo_make_tiff(w, h, 2, 2, tiff_reverse_bits(strip))
  let a = decode_tiff_pure(normal)
  let b = decode_tiff_pure(reversed)
  assert_eq(a.width, b.width)
  assert_eq(a.height, b.height)
  assert_eq(a.data.length(), b.data.length())
  let mut diff = 0
  for i in 0..<a.data.length() {
    if a.data[i].to_int() != b.data[i].to_int() {
      diff += 1
    }
  }
  assert_eq(diff, 0)
}

///|
test "tiff/fillorder: 缺 tag 时按 1 处理" {
  let w = 32
  let h = 4
  let rows = tfo_pattern(w, h)
  let strip = tiff_ccitt1d_encode(rows, w)
  let no_tag = tfo_make_tiff(w, h, 2, 0, strip)
  let explicit_one = tfo_make_tiff(w, h, 2, 1, strip)
  let a = decode_tiff_pure(no_tag)
  let b = decode_tiff_pure(explicit_one)
  let mut diff = 0
  for i in 0..<a.data.length() {
    if a.data[i].to_int() != b.data[i].to_int() {
      diff += 1
    }
  }
  assert_eq(diff, 0)
}

///|
test "tiff/fillorder: 声明 2 但位流没反转 → 结果必须不同（防分支退化成空操作）" {
  let w = 96
  let h = 6
  let rows = tfo_pattern(w, h)
  let strip = tiff_ccitt1d_encode(rows, w)
  let normal = decode_tiff_pure(tfo_make_tiff(w, h, 2, 1, strip))
  // 同一个高位在前的位流，却标成 FillOrder=2：实现会先反转，解出来必然不同
  let mismatched = decode_tiff_pure(tfo_make_tiff(w, h, 2, 2, strip)) catch {
    _ => abort("FillOrder=2 走错位流时不该抛错")
  }
  let mut diff = 0
  let n = if normal.data.length() < mismatched.data.length() {
    normal.data.length()
  } else {
    mismatched.data.length()
  }
  for i in 0..<n {
    if normal.data[i].to_int() != mismatched.data[i].to_int() {
      diff += 1
    }
  }
  assert_true(diff > 0)
}

///|
test "tiff/fillorder: 非法值明确拒绝" {
  let strip = Bytes::from_array([b'\x00', b'\x00'])
  for bad in [3, 7, 100] {
    let tiff = tfo_make_tiff(8, 1, 2, bad, strip)
    let msg = try {
      decode_tiff_pure(tiff) |> ignore
      ""
    } catch {
      @types.LoadError::UnsupportedFormat(m) => m
      _ => ""
    }
    assert_true(msg.contains("FillOrder"))
    assert_true(msg.contains("1 / 2"))
  }
}

///|
test "tiff/fillorder: Group 3（带 EOL）下 FillOrder=2 同样对齐" {
  let w = 64
  let h = 3
  let rows = tfo_pattern(w, h)
  let strip = tiff_ccitt1d_encode(rows, w)
  let a = decode_tiff_pure(tfo_make_tiff(w, h, 3, 1, strip))
  let b = decode_tiff_pure(tfo_make_tiff(w, h, 3, 2, tiff_reverse_bits(strip)))
  let mut diff = 0
  for i in 0..<a.data.length() {
    if a.data[i].to_int() != b.data[i].to_int() {
      diff += 1
    }
  }
  assert_eq(diff, 0)
}
