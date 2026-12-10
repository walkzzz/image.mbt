///|
/// # TIFF CCITT 传真类编解码（Compression=2 / 3 / 4）
///
/// TIFF 里三种传真类压缩：
///
/// | Compression | 名称 | 行结构 |
/// |---|---|---|
/// | 2 | CCITT 1D（modified Huffman RLE） | 行首字节对齐，**无 EOL** |
/// | 3 | CCITT Group 3 | 行首字节对齐，行前/行尾有 EOL `000000000001`；`T4Options`（tag 292）bit0=1 时混合 2D 行 |
/// | 4 | CCITT Group 4（T.6） | 双向编码，`ccitt_g4_strip` |
///
/// 一维（1D）路径：`Compression=2` 与 `Compression=3` 的 1D 行；`Compression=3` 且
/// `T4Options` bit0 置位时走 `ccitt_g3_2d_strip`（行前 1 bit tag：`1` = 1D、`0` = 2D，
/// 首行必须是 1D，2D 行复用 `pdf_ccitt_g4_row`）。
///
/// 位序是 MSB-first（与 TIFF 其余位打包一致）。一行从左到右、以**白**游程起始；若实际以黑
/// 起始，标准写法是先送一个长度 0 的白游程——解码侧不需要特殊处理，按 0 填充即可。

///|
/// 把字节流展开成位数组（MSB-first）。解码器全程在这个位数组上走，避免"跨字节读位"的指针簿记。
fn ccitt_bits(data : Bytes) -> Array[Bool] {
  let n = data.length()
  let bits : Array[Bool] = Array::make(n * 8, false)
  for i in 0..<n {
    let v = data[i].to_int()
    for b in 0..<8 {
      bits[i * 8 + b] = ((v >> (7 - b)) & 1) == 1
    }
  }
  bits
}

///|
/// 位数组 → 字节（末字节右侧补 0）。
fn ccitt_pack(bits : Array[Bool]) -> Bytes {
  let n = (bits.length() + 7) / 8
  let out : Array[Byte] = Array::make(n, b'\x00')
  for i in 0..<bits.length() {
    if bits[i] {
      let idx = i / 8
      let bit = 7 - i % 8
      out[idx] = (out[idx].to_int() | (1 << bit)).to_byte()
    }
  }
  Bytes::from_array(out)
}

///|
/// 在 `table`（`[run, code, len]`）里找"恰好在第 `len` 位、且值等于 `code`"的项。
fn ccitt_lookup(
  table : Array[Array[Int32]],
  code : Int32,
  len : Int32,
) -> Int32? {
  for entry in table {
    if entry[2] == len && entry[1] == code {
      return Some(entry[0])
    }
  }
  None
}

///|
/// 读一个码字：逐位累积，同色的三张表（终止 / makeup / 扩展 makeup）一起查。
///
/// 返回 `(run, 是否是终止码)`。三张表在同一颜色下是前缀码集，最多命中一个。
/// 返回 `None` 表示读到 13 位仍无匹配——码表外的位流，按损坏处理。
fn ccitt_read_code(
  bits : Array[Bool],
  pos : Array[Int32],
  is_black : Bool,
) -> (Int32, Bool)? {
  let term = if is_black {
    ccitt_black_terminating()
  } else {
    ccitt_white_terminating()
  }
  let makeup = if is_black {
    ccitt_black_makeup()
  } else {
    ccitt_white_makeup()
  }
  let ext = ccitt_extended_makeup()
  let mut code = 0
  let mut len = 0
  while len < 13 {
    let p = pos[0]
    if p >= bits.length() {
      return None
    }
    code = (code << 1) | (if bits[p] { 1 } else { 0 })
    pos[0] = p + 1
    len += 1
    match ccitt_lookup(term, code, len) {
      Some(run) => return Some((run, true))
      None => ()
    }
    match ccitt_lookup(makeup, code, len) {
      Some(run) => return Some((run, false))
      None => ()
    }
    match ccitt_lookup(ext, code, len) {
      Some(run) => return Some((run, false))
      None => ()
    }
  }
  None
}

///|
/// 读一段同色游程（0 或若干个 makeup + 一个终止码）。`limit` 是还剩多少像素可用，
/// 超过它就是损坏（防止一个坏码把行撑到几十万像素）。
fn ccitt_read_run(
  bits : Array[Bool],
  pos : Array[Int32],
  is_black : Bool,
  limit : Int32,
) -> Int32? {
  let mut total = 0
  // 上界 64：单个游程最多「若干 makeup + 1 个终止码」，正常不超过 ~40 个码字
  for _ in 0..<64 {
    match ccitt_read_code(bits, pos, is_black) {
      None => return None
      Some(pair) => {
        let (run, is_term) = pair
        total += run
        if is_term {
          return Some(total)
        }
        if total > limit {
          // 连续 makeup 叠加超过剩余宽度：位流已不可信
          return None
        }
      }
    }
  }
  None
}

///|
/// 解一行（1D）：返回 `width` 个布尔，`true = 黑`。
///
/// 行内以白起始，黑/白交替；若解出的总长度超过 `width`，多余部分丢弃（TIFF 的行可以比
/// `ImageWidth` 写得更长，标准允许 padding，真实文件里常见）。
fn ccitt_decode_row(
  bits : Array[Bool],
  pos : Array[Int32],
  width : Int32,
) -> Array[Bool]? {
  let row : Array[Bool] = Array::make(width, false)
  let mut x = 0
  let mut is_black = false
  while x < width {
    let remaining = width - x
    match ccitt_read_run(bits, pos, is_black, remaining) {
      None => return None
      Some(run) => {
        let end = if run > remaining { width } else { x + run }
        if is_black {
          for i in x..<end {
            row[i] = true
          }
        }
        x = end
        is_black = !is_black
      }
    }
  }
  Some(row)
}

///|
/// 跳过 EOL（`000000000001`）与 FILL（额外 0）。返回是否真的跳过了 EOL。
///
/// G3 的行可能以 EOL 结尾，也可能开头就是 EOL（T.4 要求首行前有一个）。用"宽容"策略：
/// 只要读到 ≥11 个 0 后跟一个 1 就吞掉；不是 EOL 就原样退回，交给行解码。
fn ccitt_skip_eol(bits : Array[Bool], pos : Array[Int32]) -> Bool {
  let start = pos[0]
  let mut zeros = 0
  let mut p = start
  while p < bits.length() {
    if bits[p] {
      if zeros >= 11 {
        pos[0] = p + 1
        return true
      }
      pos[0] = start
      return false
    }
    zeros += 1
    p += 1
    if zeros > 4096 {
      // 一整段 0 却没等到 1：损坏
      break
    }
  }
  pos[0] = start
  false
}

///|
/// 解一个 strip：`height` 行、每行 `width` 像素。`has_eol` 为真时按 G3 处理（行首对齐 + 跳 EOL）。
///
/// 返回 `height × width` 的布尔（`true = 黑`）。解不动的行按"整行白"补齐——传真件里
/// 空白行本来就占多数，比直接 throw 更贴近真实容错习惯；但**完全解不出任何黑像素**的
/// 情形仍由调用方按 photometric 决定输出，不在这里静默判死。
fn ccitt_decode_strip(
  data : Bytes,
  width : Int32,
  height : Int32,
  has_eol : Bool,
) -> Array[Bool] {
  let bits = ccitt_bits(data)
  let pos : Array[Int32] = [0]
  let out : Array[Bool] = Array::make(width * height, false)
  // 实测（Pillow / libtiff 生成的 G3）行数据并不字节对齐：EOL 紧跟在数据最后一位之后，
  // 下一行数据接着 EOL 的 '1' 往下写。所以这里只做「行前跳 EOL」——EOL 前缀那些 0 天然
  // 把某些编码器补的对齐位一起吃掉了，两种风格都能过。
  for y in 0..<height {
    if has_eol {
      ccitt_skip_eol(bits, pos) |> ignore
    } else {
      // Compression=2（无 EOL）：TIFF 规定每个编码行从字节边界开始，行尾的补位必须跳过
      let p = pos[0]
      let aligned = (p + 7) / 8 * 8
      if aligned > p {
        pos[0] = aligned
      }
    }
    match ccitt_decode_row(bits, pos, width) {
      Some(row) =>
        for x in 0..<width {
          out[y * width + x] = row[x]
        }
      None => () // 本行损坏：游标不动，下一轮的行前 EOL 扫描会重新找同步点
    }
  }
  out
}

///|
/// 解一个 G4（T.6）strip：`height` 行、每行 `width` 像素，返回 `true = 黑` 的布尔图。
///
/// G4 是纯二维编码：没有 EOL、没有 1D 行，每个 strip 的第一行以「全白参考行」起步
/// （`has_prev = false`）。行解码直接复用 `pdf_ccitt_g4_row`——同包内只有这一份 T.6 实现，
/// 它内部用「1 = 白」的打包行缓冲，这里只负责极性翻转与参考行拷贝。
///
/// 解不动时停止，后续行保持白：与 `ccitt_decode_strip` 的容错口径一致（传真件空白行为主），
/// 但已经解出的行不会被回滚。
pub fn ccitt_g4_strip(
  data : Bytes,
  width : Int32,
  height : Int32,
) -> Array[Bool] {
  let (tw, tb) = pdf_ccitt_tables()
  let st : Array[Int32] = [0]
  let rb = (width + 7) / 8
  let prev : Array[Byte] = Array::make(rb, b'\x00')
  let curr : Array[Byte] = Array::make(rb, b'\x00')
  let out : Array[Bool] = Array::make(width * height, false)
  let mut has_prev = false
  let mut alive = true
  let mut y = 0
  while y < height && alive {
    let mut i = 0
    while i < rb {
      curr[i] = b'\x00'
      i += 1
    }
    if !pdf_ccitt_g4_row(tw, tb, data, st, width, prev, curr, has_prev) {
      alive = false
    } else {
      has_prev = true
      let mut x = 0
      while x < width {
        // 打包缓冲里 1 = 白、0 = 黑；本函数对外 1 = 黑
        out[y * width + x] = pdf_ccitt_pbit(curr, x) == 0
        x += 1
      }
      let mut c = 0
      while c < rb {
        prev[c] = curr[c]
        c += 1
      }
      y += 1
    }
  }
  out
}

///|
/// 解一个 **G3 混合行** strip（T.4 二维扩展，`T4Options`（tag 292）bit0 = 1）。
///
/// 行格式：`EOL → 1 位 tag → 行数据`。tag `1` = 本行按一维编码，`0` = 本行按二维编码
/// （参考上一行）。**首行必须是 1D**——没有参考行时二维无从谈起，故返回 `None`。
///
/// 二维行本体复用同包的 `pdf_ccitt_g4_row`（T.6 实现，已被 `g30` 样本经 Pillow + MuPDF
/// 双参考件逐像素质证），一维行走 `pdf_ccitt_line_1d`；两者都按「1 = 白」打包，
/// 这里统一翻成「`true` = 黑」，与 `ccitt_g4_strip` 同一个对外口径。
///
/// 解不动（位流截断、首行不是 1D）时返回 `None`，由调用方决定报错——**不猜**：
/// G3 没有「全白虚拟参考行」这条兜底，首行 2D 是坏流，不是宽容场景。
pub fn ccitt_g3_2d_strip(
  data : Bytes,
  width : Int32,
  height : Int32,
) -> Array[Bool]? {
  if width <= 0 || height <= 0 {
    return None
  }
  let (tw, tb) = pdf_ccitt_tables()
  let st : Array[Int32] = [0]
  let rb = (width + 7) / 8
  let prev : Array[Byte] = Array::make(rb, b'\x00')
  let curr : Array[Byte] = Array::make(rb, b'\x00')
  let out : Array[Bool] = Array::make(width * height, false)
  let mut has_prev = false
  let mut y = 0
  while y < height {
    let mut i = 0
    while i < rb {
      curr[i] = b'\x00'
      i += 1
    }
    // 行前 EOL 用宽容扫描：编码器可能省掉、也可能多补对齐 0
    let _ = pdf_ccitt_skip_eol(data, st)
    let tag = pdf_ccitt_bit(data, st)
    if tag < 0 {
      return None
    }
    if y == 0 && tag != 1 {
      return None
    }
    let ok = if tag == 1 {
      pdf_ccitt_line_1d(tw, tb, data, st, width, curr)
    } else {
      pdf_ccitt_g4_row(tw, tb, data, st, width, prev, curr, has_prev)
    }
    if !ok {
      return None
    }
    has_prev = true
    let mut x = 0
    while x < width {
      // 打包缓冲里 1 = 白、0 = 黑；本函数对外 1 = 黑
      out[y * width + x] = pdf_ccitt_pbit(curr, x) == 0
      x += 1
    }
    let mut c = 0
    while c < rb {
      prev[c] = curr[c]
      c += 1
    }
    y += 1
  }
  Some(out)
}

///|
/// 编码一个游程：`run ≥ 64` 时先出 makeup（`extended` 用于 >1728），再出终止码。
fn ccitt_emit_run(bits : Array[Bool], run : Int32, is_black : Bool) -> Unit {
  let term = if is_black {
    ccitt_black_terminating()
  } else {
    ccitt_white_terminating()
  }
  let makeup = if is_black {
    ccitt_black_makeup()
  } else {
    ccitt_white_makeup()
  }
  let ext = ccitt_extended_makeup()
  let emit = fn(entry : Array[Int32]) -> Unit {
    let code = entry[1]
    let len = entry[2]
    for i in 0..<len {
      bits.push(((code >> (len - 1 - i)) & 1) == 1)
    }
  }
  let mut left = run
  // 标准表的 makeup 上限 1728；更长的行用扩展表（1792–2560）叠加
  while left >= 1792 {
    let mut picked : Array[Int32]? = None
    for entry in ext {
      if entry[0] <= left {
        match picked {
          None => picked = Some(entry)
          Some(prev) => if entry[0] > prev[0] { picked = Some(entry) }
        }
      }
    }
    match picked {
      Some(entry) => {
        emit(entry)
        left -= entry[0]
      }
      None => break
    }
  }
  while left >= 64 {
    let mut picked : Array[Int32]? = None
    for entry in makeup {
      if entry[0] <= left {
        match picked {
          None => picked = Some(entry)
          Some(prev) => if entry[0] > prev[0] { picked = Some(entry) }
        }
      }
    }
    match picked {
      Some(entry) => {
        emit(entry)
        left -= entry[0]
      }
      None => break
    }
  }
  // 余下 0..63 用终止码
  for entry in term {
    if entry[0] == left {
      emit(entry)
      return
    }
  }
}

///|
/// 编码一整行：黑白交替出码字，若首像素是黑则先出长度 0 的白游程。
fn ccitt_encode_row(bits : Array[Bool], row : Array[Bool]) -> Unit {
  let w = row.length()
  let mut x = 0
  let mut is_black = false
  // 首像素为黑：先写一个 0 长度白游程
  if w > 0 && row[0] {
    ccitt_emit_run(bits, 0, false)
    is_black = true
  }
  while x < w {
    let mut run = 0
    while x + run < w && row[x + run] == is_black {
      run += 1
    }
    ccitt_emit_run(bits, run, is_black)
    x += run
    is_black = !is_black
  }
  // 收尾：若最后一段结束在边界上，标准仍要求下一个交替的 0 长度码？不需要。
}

///|
/// 编码一组行（1D、无 EOL），每行各自字节对齐。返回可直接写进 TIFF strip 的字节。
pub fn tiff_ccitt1d_encode(
  rows : Array[Array[Bool]],
  width : Int32,
) -> Bytes raise @types.LoadError {
  let stream : Array[Bool] = []
  for row in rows {
    let line : Array[Bool] = []
    if row.length() != width {
      raise @types.LoadError::DecodeFailed(
        "tiff_ccitt1d_encode: 行宽与 width 不一致",
      )
    }
    ccitt_encode_row(line, row)
    // 行尾补 0 到字节边界
    while line.length() % 8 != 0 {
      line.push(false)
    }
    for b in line {
      stream.push(b)
    }
  }
  ccitt_pack(stream)
}

///|
/// 解码 1D 位图（供测试与 TIFF 解码共用）。
///
/// 输出统一成「黑 = 0 / 白 = 255」的 1 通道灰度——TIFF 的 Photometric 只说明**文件里**0 代表
/// 哪一边，而 `@types.Image` 的 1 通道语义是亮度，所以这里一次映射到位，调用方不必再反相。
pub fn tiff_ccitt1d_decode(
  data : Bytes,
  width : Int32,
  height : Int32,
  has_eol~ : Bool = false,
  white_is_zero~ : Bool = false,
) -> @types.Image raise @types.LoadError {
  if width <= 0 || height <= 0 {
    raise @types.LoadError::DecodeFailed(
      "tiff_ccitt1d_decode: 尺寸必须大于 0",
    )
  }
  @types.check_dims(width, height, 1)
  let raw = ccitt_decode_strip(data, width, height, has_eol)
  let n = width * height
  let out : Array[Byte] = Array::make(n, b'\xFF')
  for i in 0..<n {
    // 传真位流里 raw=true 是「黑游程」，对应样本位 1；Photometric=0（WhiteIsZero）时
    // 样本 0 才是白，于是位 1 反而要映射成亮度 0
    let v = if raw[i] == white_is_zero { b'\x00' } else { b'\xFF' }
    out[i] = v
  }
  @types.Image::{ width, height, channels: 1, data: Bytes::from_array(out), }
}

///|
/// 只解位图、不做灰度映射（测试里比位更直接）。
pub fn tiff_ccitt1d_bits(
  data : Bytes,
  width : Int32,
  height : Int32,
  has_eol~ : Bool = false,
) -> Array[Bool] raise @types.LoadError {
  if width <= 0 || height <= 0 {
    raise @types.LoadError::DecodeFailed(
      "tiff_ccitt1d_bits: 尺寸必须大于 0",
    )
  }
  ccitt_decode_strip(data, width, height, has_eol)
}
