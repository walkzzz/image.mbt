///|
/// 小端 TIFF 头（wbtest 与 `_test.mbt` 属不同测试包，helper 不能跨包借用，就地复制一份）。
fn make_tiff_header_le(out : Array[Byte], ifd_offset : Int32) -> Unit {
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
fn write_le_entry(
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
/// CCITT 1D 编解码往返与 TIFF 容器接线测试（S31）。
///
/// 外部校验（与 Pillow / libtiff 逐像素对比）不在这里做：那需要读二进制样本文件，
/// 由 `scripts/check_ccitt_samples.mjs` 在 CI 里跑（`benchmarks/golden/g27..g29`）。
test "ccitt1d encode/decode roundtrip on a deterministic pattern" {
  let w = 137
  let h = 12
  let rows : Array[Array[Bool]] = []
  let mut seed = 20261201
  for y in 0..<h {
    let row : Array[Bool] = Array::make(w, false)
    let mut x = 0
    let mut is_black = y % 2 == 1
    while x < w {
      seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF
      let run = 1 + seed % 23
      let end = if x + run > w { w } else { x + run }
      if is_black {
        for i in x..<end {
          row[i] = true
        }
      }
      x = end
      is_black = !is_black
    }
    rows.push(row)
  }
  try {
    let enc = tiff_ccitt1d_encode(rows, w)
    let dec = tiff_ccitt1d_bits(enc, w, h)
    let mut diff = 0
    for y in 0..<h {
      for x in 0..<w {
        if dec[y * w + x] != rows[y][x] {
          diff += 1
        }
      }
    }
    assert_eq(diff, 0)
  } catch {
    _ => assert_true(false)
  }
}

///|
/// 长游程（> 64）必须走 makeup 码；1728 宽整行白是最长的一条标准 makeup。
test "ccitt1d long runs use makeup codes" {
  let w = 1728
  let rows : Array[Array[Bool]] = []
  // 全白行：一条 1728 的白游程
  rows.push(Array::make(w, false))
  // 全黑行：白 0 + 黑 1728
  rows.push(Array::make(w, true))
  // 1000 白 + 728 黑
  let mixed : Array[Bool] = Array::make(w, false)
  for i in 1000..<w {
    mixed[i] = true
  }
  rows.push(mixed)
  try {
    let enc = tiff_ccitt1d_encode(rows, w)
    let dec = tiff_ccitt1d_bits(enc, w, 3)
    let mut diff = 0
    for y in 0..<3 {
      for x in 0..<w {
        if dec[y * w + x] != rows[y][x] {
          diff += 1
        }
      }
    }
    assert_eq(diff, 0)
    // 编码后体积应是数量级压缩（1728 位 = 216 字节的原始位图，传真码只会更小）
    assert_true(enc.length() < w * 3 / 8)
  } catch {
    _ => assert_true(false)
  }
}

///|
/// 超过 1728 的游程要用扩展 makeup（Table 3），例如 2560 宽整行白。
test "ccitt1d extended makeup for runs beyond 1728" {
  let w = 2560
  let rows : Array[Array[Bool]] = [Array::make(w, false)]
  try {
    let enc = tiff_ccitt1d_encode(rows, w)
    let dec = tiff_ccitt1d_bits(enc, w, 1)
    let mut blacks = 0
    for x in 0..<w {
      if dec[x] {
        blacks += 1
      }
    }
    assert_eq(blacks, 0)
  } catch {
    _ => assert_true(false)
  }
}

///|
/// 1×1 极端尺寸不越界，且黑白两态都能正确往返。
test "ccitt1d single pixel" {
  try {
    for v in [false, true] {
      let rows : Array[Array[Bool]] = [[v]]
      let enc = tiff_ccitt1d_encode(rows, 1)
      let dec = tiff_ccitt1d_bits(enc, 1, 1)
      assert_eq(dec[0], v)
    }
  } catch {
    _ => assert_true(false)
  }
}

///|
/// 非法尺寸在入口就被拦下，而不是解到一半崩。
test "ccitt1d rejects non-positive dimensions" {
  try {
    tiff_ccitt1d_bits(Bytes::from_array([b'\x00']), 0, 4) |> ignore
    assert_true(false)
  } catch {
    @types.LoadError::DecodeFailed(_) => assert_true(true)
    _ => assert_true(false)
  }
}

///|
/// 行宽与 width 不一致时编码器报错（避免静默截断）。
test "ccitt1d encode rejects row width mismatch" {
  let rows : Array[Array[Bool]] = [Array::make(10, false)]
  try {
    tiff_ccitt1d_encode(rows, 12) |> ignore
    assert_true(false)
  } catch {
    @types.LoadError::DecodeFailed(_) => assert_true(true)
    _ => assert_true(false)
  }
}

///|
/// 构造一个最小 CCITT TIFF（Compression=2，小端），走完整的 decode_tiff_pure 路径。
fn ccitt_make_tiff(
  width : Int32,
  height : Int32,
  compression : Int32,
  t4_options : Int32?,
  bits : Int32,
  strip : Bytes,
) -> Bytes {
  let out : Array[Byte] = []
  let entries = if t4_options is Some(_) { 9 } else { 8 }
  let ifd_offset = 8
  let data_offset = ifd_offset + 2 + entries * 12 + 4
  make_tiff_header_le(out, ifd_offset)
  out.push((entries & 0xFF).to_byte())
  out.push(((entries >> 8) & 0xFF).to_byte())
  write_le_entry(out, 256, 3, 1, width)
  write_le_entry(out, 257, 3, 1, height)
  write_le_entry(out, 258, 3, 1, bits)
  write_le_entry(out, 259, 3, 1, compression)
  write_le_entry(out, 262, 3, 1, 1)
  write_le_entry(out, 273, 3, 1, data_offset)
  write_le_entry(out, 278, 3, 1, height)
  write_le_entry(out, 279, 3, 1, strip.length())
  match t4_options {
    Some(o) => write_le_entry(out, 292, 3, 1, o)
    None => ()
  }
  // next IFD = 0
  for _ in 0..<4 {
    out.push(b'\x00')
  }
  for b in strip {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
/// Compression=2（CCITT 1D，无 EOL）能完整解出来，像素与编码前一致（按 Photometric=1 反相）。
test "decode_tiff_pure decodes compression=2 ccitt1d" {
  let w = 64
  let h = 4
  let rows : Array[Array[Bool]] = []
  for y in 0..<h {
    let row : Array[Bool] = Array::make(w, false)
    for x in 0..<w {
      row[x] = (x + y * 7) % 11 < 4
    }
    rows.push(row)
  }
  try {
    let strip = tiff_ccitt1d_encode(rows, w)
    let tiff = ccitt_make_tiff(w, h, 2, None, 1, strip)
    let img = decode_tiff_pure(tiff)
    assert_eq(img.width, w)
    assert_eq(img.height, h)
    assert_eq(img.channels, 1)
    let data = img.data
    let mut diff = 0
    for y in 0..<h {
      for x in 0..<w {
        // Photometric=1 下「传真黑」是样本位 1 → 亮度 255，所以这里黑游程应为 255
        let want = if rows[y][x] { 255 } else { 0 }
        if data[y * w + x].to_int() != want {
          diff += 1
        }
      }
    }
    assert_eq(diff, 0)
  } catch {
    _ => assert_true(false)
  }
}

///|
/// 1-bit 之外的分辨率（8-bit + Compression=3）必须被明确拒绝，而不是当成 8-bit 灰度硬解。
test "decode_tiff_pure rejects ccitt with 8-bit samples" {
  let strip = Bytes::from_array([b'\x00', b'\x00'])
  let tiff = ccitt_make_tiff(8, 1, 3, None, 8, strip)
  try {
    decode_tiff_pure(tiff) |> ignore
    assert_true(false)
  } catch {
    @types.LoadError::DecodeFailed(msg) => assert_true(msg.contains("1-bit"))
    _ => assert_true(false)
  }
}

///|
/// T4Options bit0 置位 = 混合行（0.1.98 / S41 起支持）。首行必须是 1D：
/// 这份位流按「EOL + tag1 + 白 8」→「EOL + tag0 + H 模式（白 4 黑 4）」构造，必须解出来。
test "decode_tiff_pure accepts group3 2D rows" {
  // EOL 000000000001 | tag 1 | 白 8 = 10011 | EOL | tag 0 | H 001 | 白 4 = 1011 | 黑 4 = 011
  let text = "000000000001" +
    "1" +
    "10011" +
    "000000000001" +
    "0" +
    "001" +
    "1011" +
    "011"
  let bytes : Array[Byte] = []
  let mut acc = 0
  let mut n = 0
  for c in text.to_array() {
    let bit = if c == '1' { 1 } else { 0 }
    acc = (acc << 1) | bit
    n += 1
    if n == 8 {
      bytes.push(acc.to_byte())
      acc = 0
      n = 0
    }
  }
  if n > 0 {
    bytes.push((acc << (8 - n)).to_byte())
  }
  let strip = Bytes::from_array(bytes)
  let tiff = ccitt_make_tiff(8, 2, 3, Some(1), 1, strip)
  let img = decode_tiff_pure(tiff)
  assert_eq(img.width, 8)
  assert_eq(img.height, 2)
  // Photometric=1（BlackIsZero）：传真黑 → 255；次行右侧 4 像素是黑
  assert_eq(img.data[0].to_int(), 0)
  assert_eq(img.data[8 + 4].to_int(), 255)
}

///|
/// 混合行里首行就是 2D（没有参考行）属于坏流，必须报错，不拿全白参考行硬顶。
test "decode_tiff_pure rejects group3 mixed stream with 2D first row" {
  // EOL | tag 0 | V0 = 1
  let strip = Bytes::from_array([b'\x00', b'\x08', b'\x80'])
  let tiff = ccitt_make_tiff(8, 1, 3, Some(1), 1, strip)
  try {
    decode_tiff_pure(tiff) |> ignore
    assert_true(false)
  } catch {
    @types.LoadError::DecodeFailed(msg) =>
      assert_true(msg.contains("混合行"))
    _ => assert_true(false)
  }
}

///|
/// `tiff_ccitt1d_decode` 的两个 Photometric 方向：同一份位流，WhiteIsZero 与 BlackIsZero 输出互补。
test "ccitt1d decode maps polarity by photometric" {
  let w = 16
  let rows : Array[Array[Bool]] = []
  let row : Array[Bool] = Array::make(w, false)
  for x in 0..<w {
    row[x] = x % 3 == 0
  }
  rows.push(row)
  try {
    let strip = tiff_ccitt1d_encode(rows, w)
    let bw = tiff_ccitt1d_decode(strip, w, 1, white_is_zero=true)
    let bz = tiff_ccitt1d_decode(strip, w, 1, white_is_zero=false)
    let mut diff = 0
    for x in 0..<w {
      if bw.data[x].to_int() != 255 - bz.data[x].to_int() {
        diff += 1
      }
      // Photometric=1（BlackIsZero）下「传真黑」= 位 1 = 亮度 255
      let want = if rows[0][x] { 255 } else { 0 }
      if bz.data[x].to_int() != want {
        diff += 1
      }
    }
    assert_eq(diff, 0)
  } catch {
    _ => assert_true(false)
  }
}

///|
/// 多 strip：TIFF 允许把行切成多段，每段自带字节对齐。这里两段各 2 行，解码后应无缝拼回。
test "decode_tiff_pure decodes multi-strip ccitt" {
  let w = 32
  let rows : Array[Array[Bool]] = []
  for y in 0..<4 {
    let row : Array[Bool] = Array::make(w, false)
    for x in 0..<w {
      row[x] = (x / 4 + y) % 2 == 0
    }
    rows.push(row)
  }
  try {
    let strip_a = tiff_ccitt1d_encode([rows[0], rows[1]], w)
    let strip_b = tiff_ccitt1d_encode([rows[2], rows[3]], w)
    let tiff = ccitt_make_tiff_2strip(w, 4, 2, strip_a, strip_b)
    let img = decode_tiff_pure(tiff)
    assert_eq(img.width, w)
    assert_eq(img.height, 4)
    let data = img.data
    let mut diff = 0
    for y in 0..<4 {
      for x in 0..<w {
        let want = if rows[y][x] { 255 } else { 0 }
        if data[y * w + x].to_int() != want {
          diff += 1
        }
      }
    }
    assert_eq(diff, 0)
  } catch {
    _ => assert_true(false)
  }
}

///|
/// 两段 strip 的最小 TIFF（Compression=2，RowsPerStrip=2）。
///
/// StripOffsets / StripByteCounts 都是多值：按 TIFF 规则 count*typesize > 4 时 value 字段存
/// **指向值数组的偏移**，所以这里用 LONG(4) × count=2，再把两个偏移与两个长度放在 IFD 之后。
fn ccitt_make_tiff_2strip(
  width : Int32,
  height : Int32,
  compression : Int32,
  strip_a : Bytes,
  strip_b : Bytes,
) -> Bytes {
  let out : Array[Byte] = []
  let entries = 8
  let ifd_offset = 8
  let arrays_at = ifd_offset + 2 + entries * 12 + 4
  let arrays_len = 16
  let off_a = arrays_at + arrays_len
  let off_b = off_a + strip_a.length()
  make_tiff_header_le(out, ifd_offset)
  out.push((entries & 0xFF).to_byte())
  out.push(((entries >> 8) & 0xFF).to_byte())
  write_le_entry(out, 256, 4, 1, width)
  write_le_entry(out, 257, 4, 1, height)
  write_le_entry(out, 258, 3, 1, 1)
  write_le_entry(out, 259, 3, 1, compression)
  write_le_entry(out, 262, 3, 1, 1)
  write_le_entry(out, 273, 4, 2, arrays_at)
  write_le_entry(out, 278, 3, 1, 2)
  write_le_entry(out, 279, 4, 2, arrays_at + 8)
  for _ in 0..<4 {
    out.push(b'\x00')
  }
  // offsets[2] + counts[2]，各 4 字节小端
  for v in [off_a, off_b, strip_a.length(), strip_b.length()] {
    out.push((v & 0xFF).to_byte())
    out.push(((v >> 8) & 0xFF).to_byte())
    out.push(((v >> 16) & 0xFF).to_byte())
    out.push(((v >> 24) & 0xFF).to_byte())
  }
  for b in strip_a {
    out.push(b)
  }
  for b in strip_b {
    out.push(b)
  }
  Bytes::from_array(out)
}
