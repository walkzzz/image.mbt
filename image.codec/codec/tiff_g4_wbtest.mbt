///|
/// TIFF Group 4（T.6 二维）白盒测试（S38 / M23）。
///
/// 真实文件的逐像素一致性由 `scripts/check_ccitt_samples.mjs` 用
/// `benchmarks/golden/g30_tiff_ccitt_g4_128x64.tiff` 做：参考件同时被 Pillow(libtiff)
/// 与 MuPDF 两个独立解码器解出并互相比对为 0 差异。
///
/// 这里手写位流，码字取自 T.4/T.6 标准：
/// - V0 = `1`
/// - H  = `001`
/// - 白游程 4 = `1011`，黑游程 4 = `011`

///|
/// 构造最小 G4 TIFF（Compression=4）。`t6_options == 0` 表示不写 tag 293；
/// `fill_order == 0` 表示不写 tag 266。
fn g4_make_tiff(
  width : Int32,
  height : Int32,
  fill_order : Int32,
  t6_options : Int32,
  strip : Bytes,
) -> Bytes {
  let out : Array[Byte] = []
  let mut entries = 8
  if fill_order != 0 {
    entries += 1
  }
  if t6_options != 0 {
    entries += 1
  }
  let ifd_offset = 8
  let data_offset = ifd_offset + 2 + entries * 12 + 4
  make_tiff_header_le(out, ifd_offset)
  out.push((entries & 0xFF).to_byte())
  out.push(((entries >> 8) & 0xFF).to_byte())
  write_le_entry(out, 256, 3, 1, width)
  write_le_entry(out, 257, 3, 1, height)
  write_le_entry(out, 258, 3, 1, 1)
  write_le_entry(out, 259, 3, 1, 4)
  // Photometric=0（WhiteIsZero）：传真件常态，「CCITT 白」直接是亮度 255
  write_le_entry(out, 262, 3, 1, 0)
  if fill_order != 0 {
    write_le_entry(out, 266, 3, 1, fill_order)
  }
  write_le_entry(out, 273, 3, 1, data_offset)
  write_le_entry(out, 278, 3, 1, height)
  write_le_entry(out, 279, 3, 1, strip.length())
  if t6_options != 0 {
    write_le_entry(out, 293, 3, 1, t6_options)
  }
  for _ in 0..<4 {
    out.push(b'\x00')
  }
  for b in strip {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
test "tiff/g4: 全白行是单个 V0 码" {
  // 两行全白 → 位流 "11"
  let bits = ccitt_g4_strip(Bytes::from_array([b'\xFF', b'\x00']), 8, 2)
  assert_eq(bits.length(), 16)
  let mut black = 0
  for b in bits {
    if b {
      black += 1
    }
  }
  assert_eq(black, 0)
}

///|
test "tiff/g4: H 模式（白 4 + 黑 4）" {
  // 行 0：H + 白 run 4 + 黑 run 4 = "001" + "1011" + "011" = 0011011011
  // 参考行是全白虚拟行，笔色从白开始，所以左边 4 个白、右边 4 个黑。
  let bits = ccitt_g4_strip(Bytes::from_array([b'\x36', b'\xC0']), 8, 1)
  let mut left_black = 0
  let mut right_black = 0
  for x in 0..<4 {
    if bits[x] {
      left_black += 1
    }
  }
  for x in 4..<8 {
    if bits[x] {
      right_black += 1
    }
  }
  // 两个方向都断言，否则「整行全白」也能让单向断言通过
  assert_eq(left_black, 0)
  assert_eq(right_black, 4)
}

///|
test "tiff/g4: V0 复制上一行（参考行状态真的在推进）" {
  // 行 0 = 0011011011（白 4 黑 4），行 1 = "11"（白段 V0、黑段 V0，合起来原样复制参考行）
  let bits = ccitt_g4_strip(Bytes::from_array([b'\x36', b'\xF0']), 8, 2)
  let mut diff = 0
  for x in 0..<8 {
    if bits[x] != bits[8 + x] {
      diff += 1
    }
  }
  assert_eq(diff, 0)
  // 第二行也必须是白 4 黑 4，而不是「因为没解出来所以全白」
  let mut right_black = 0
  for x in 12..<16 {
    if bits[x] {
      right_black += 1
    }
  }
  assert_eq(right_black, 4)
}

///|
test "tiff/g4: 空位流不 panic，落到全白" {
  let bits = ccitt_g4_strip(Bytes::from_array([]), 16, 4)
  assert_eq(bits.length(), 64)
  let mut black = 0
  for b in bits {
    if b {
      black += 1
    }
  }
  assert_eq(black, 0)
}

///|
test "tiff/g4: 解不动时保留已解出的行" {
  // 行 0 正常（白 4 黑 4），行 1 只有半个码字（"0" 不再是任何完整模式）→ 行 1 起全白
  let bits = ccitt_g4_strip(Bytes::from_array([b'\x36', b'\xC0']), 8, 2)
  let mut first_row_black = 0
  for x in 4..<8 {
    if bits[x] {
      first_row_black += 1
    }
  }
  assert_eq(first_row_black, 4)
  let mut second_row_black = 0
  for x in 8..<16 {
    if bits[x] {
      second_row_black += 1
    }
  }
  assert_eq(second_row_black, 0)
}

///|
test "tiff/g4: width 非 8 倍数不越界" {
  // width=5：行 0 = H + 白 run 2 + 黑 run 3（白 2 = "0111"，黑 3 = "10"）
  // "001" + "0111" + "10" = 00101111 0
  let bits = ccitt_g4_strip(Bytes::from_array([b'\x2F', b'\x00']), 5, 1)
  assert_eq(bits.length(), 5)
  assert_true(!bits[0])
  assert_true(!bits[1])
  assert_true(bits[2])
  assert_true(bits[3])
  assert_true(bits[4])
}

///|
test "tiff/g4: decode_tiff_pure 走通 Compression=4" {
  let strip = Bytes::from_array([b'\x36', b'\xC0'])
  let tiff = g4_make_tiff(8, 1, 0, 0, strip)
  let img = decode_tiff_pure(tiff)
  assert_eq(img.width, 8)
  assert_eq(img.height, 1)
  assert_eq(img.channels, 1)
  // Photometric=0（WhiteIsZero）：白像素亮度 255、黑像素 0
  assert_eq(img.data[0].to_int(), 255)
  assert_eq(img.data[7].to_int(), 0)
}

///|
test "tiff/g4: FillOrder=2 与 1 解出同一幅图" {
  let strip = Bytes::from_array([b'\x36', b'\xC0'])
  let normal = decode_tiff_pure(g4_make_tiff(8, 1, 1, 0, strip))
  let reversed = decode_tiff_pure(
    g4_make_tiff(8, 1, 2, 0, tiff_reverse_bits(strip)),
  )
  let mut diff = 0
  for i in 0..<8 {
    if normal.data[i].to_int() != reversed.data[i].to_int() {
      diff += 1
    }
  }
  assert_eq(diff, 0)
}

///|
test "tiff/g4: T6Options 未压缩模式明确拒绝" {
  let strip = Bytes::from_array([b'\x36', b'\xC0'])
  let tiff = g4_make_tiff(8, 1, 0, 2, strip)
  let msg = try {
    decode_tiff_pure(tiff) |> ignore
    ""
  } catch {
    @types.LoadError::UnsupportedFormat(m) => m
    _ => ""
  }
  assert_true(msg.contains("未压缩模式"))
}
