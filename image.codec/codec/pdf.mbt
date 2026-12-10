/// PDF 只读容器（S38 / M1）。
///
/// 目标：把「扫描件 PDF」里的每页图像取出来变成数据，不做版面解析、不做文本排版、
/// 不做编辑。只覆盖最常见形态：
///
/// - 对象层：全文扫描 `N G obj … endobj`（**不解析 xref**）。10 页以内的扫描件用扫描法
///   更稳：坏 xref、xref stream、增量更新都不会让整份文件解不开。
/// - 页树：优先走 `/Type /Pages` 的 `/Kids`，找不到就按 `/Type /Page` 的对象号顺序。
/// - 图像：每页从 `/Resources /XObject` 里挑**面积最大**的那张（扫描件一页一张图；
///   页内再嵌小图标时，最大那张才是正文）。
/// - 滤镜：不压缩（`/Filter` 缺省）、`/FlateDecode`（含 `Predictor 15` PNG 反滤波）、
///   `/DCTDecode`（复用 `decode_jpeg_pure`）。`/JPXDecode` 等其余滤镜明确拒绝。
///
/// 不做：文字/矢量渲染、透明蒙版（`/SMask`）、多图合成、页面旋转。

///|
priv enum PdfObj {
  PdfNull
  PdfNum(Double)
  PdfStr(Bytes)
  PdfName(String)
  PdfRef(Int32)
  PdfArr(Array[PdfObj])
  PdfDict(Map[String, PdfObj])
  PdfStream(Map[String, PdfObj], Bytes)
}

///|
/// 一页里提取出来的一张图（`page` 从 1 开始，与阅读器页码一致）。
pub struct PdfPageImage {
  page : Int32
  width : Int32
  height : Int32
  channels : Int32
  data : Bytes
}

///|
fn pdf_ws(b : Int32) -> Bool {
  b == 0 || b == 9 || b == 10 || b == 12 || b == 13 || b == 32
}

///|
fn pdf_delim(b : Int32) -> Bool {
  b == 40 ||
  b == 41 ||
  b == 60 ||
  b == 62 ||
  b == 91 ||
  b == 93 ||
  b == 123 ||
  b == 125 ||
  b == 47 ||
  b == 37
}

///|
fn pdf_skip(data : Bytes, start : Int32) -> Int32 {
  let n = data.length()
  let mut pos = start
  let mut go = true
  while go && pos < n {
    let b = data[pos].to_int()
    if pdf_ws(b) {
      pos = pos + 1
    } else if b == 37 {
      while pos < n && data[pos].to_int() != 10 && data[pos].to_int() != 13 {
        pos = pos + 1
      }
    } else {
      go = false
    }
  }
  pos
}

///|
fn pdf_digit(b : Int32) -> Bool {
  b >= 48 && b <= 57
}

///|
fn pdf_ascii(b : Bytes) -> String {
  @encoding/utf8.decode(b) catch {
    _ => ""
  }
}

///|
fn pdf_stoi(s : String) -> Int32 {
  let mut v = 0
  for i in 0..<s.length() {
    let c = s[i]
    if c.to_int() >= 48 && c.to_int() <= 57 {
      v = v * 10 + (c.to_int() - 48)
    }
  }
  v
}

///|
fn pdf_parse_number(data : Bytes, start : Int32) -> (Double, Int32) {
  let n = data.length()
  let mut pos = start
  let mut neg = false
  if pos < n && (data[pos].to_int() == 45 || data[pos].to_int() == 43) {
    neg = data[pos].to_int() == 45
    pos = pos + 1
  }
  let mut v = 0.0
  while pos < n && pdf_digit(data[pos].to_int()) {
    v = v * 10.0 + (data[pos].to_int() - 48).to_double()
    pos = pos + 1
  }
  if pos < n && data[pos].to_int() == 46 {
    pos = pos + 1
    let mut scale = 0.1
    while pos < n && pdf_digit(data[pos].to_int()) {
      v = v + (data[pos].to_int() - 48).to_double() * scale
      scale = scale / 10.0
      pos = pos + 1
    }
  }
  (if neg { -v } else { v }, pos)
}

///|
fn pdf_parse_name(data : Bytes, start : Int32) -> (String, Int32) {
  let n = data.length()
  let mut pos = start + 1
  let out : Array[Byte] = []
  let mut go = true
  while go && pos < n {
    let b = data[pos].to_int()
    if pdf_ws(b) || pdf_delim(b) {
      go = false
    } else {
      out.push(data[pos])
      pos = pos + 1
    }
  }
  (pdf_ascii(Bytes::from_array(out)), pos)
}

///|
fn pdf_parse_literal_string(data : Bytes, start : Int32) -> (Bytes, Int32) {
  let n = data.length()
  let mut pos = start + 1
  let mut depth = 1
  let out : Array[Byte] = []
  let mut go = true
  while go && pos < n {
    let b = data[pos].to_int()
    if b == 92 {
      pos = pos + 1
      if pos < n {
        let e = data[pos].to_int()
        let mapped = if e == 110 {
          10
        } else if e == 114 {
          13
        } else if e == 116 {
          9
        } else if e == 98 {
          8
        } else if e == 102 {
          12
        } else {
          e
        }
        out.push(mapped.to_byte())
        pos = pos + 1
      }
    } else if b == 40 {
      depth = depth + 1
      out.push(data[pos])
      pos = pos + 1
    } else if b == 41 {
      depth = depth - 1
      if depth == 0 {
        pos = pos + 1
        go = false
      } else {
        out.push(data[pos])
        pos = pos + 1
      }
    } else {
      out.push(data[pos])
      pos = pos + 1
    }
  }
  (Bytes::from_array(out), pos)
}

///|
fn pdf_hex_val(b : Int32) -> Int32 {
  if b >= 48 && b <= 57 {
    b - 48
  } else if b >= 65 && b <= 70 {
    b - 55
  } else if b >= 97 && b <= 102 {
    b - 87
  } else {
    -1
  }
}

///|
fn pdf_parse_hex_string(data : Bytes, start : Int32) -> (Bytes, Int32) {
  let n = data.length()
  let mut pos = start + 1
  let out : Array[Byte] = []
  let mut hi = -1
  while pos < n && data[pos].to_int() != 62 {
    let v = pdf_hex_val(data[pos].to_int())
    if v >= 0 {
      if hi < 0 {
        hi = v
      } else {
        out.push((hi * 16 + v).to_byte())
        hi = -1
      }
    }
    pos = pos + 1
  }
  if hi >= 0 {
    out.push((hi * 16).to_byte())
  }
  if pos < n {
    pos = pos + 1
  }
  (Bytes::from_array(out), pos)
}

///|
fn pdf_word_at(data : Bytes, pos : Int32, word : String) -> Bool {
  let n = data.length()
  if pos + word.length() > n {
    return false
  }
  for i in 0..<word.length() {
    if data[pos + i].to_int() != word[i].to_int() {
      return false
    }
  }
  true
}

///|
fn pdf_parse_array(
  data : Bytes,
  start : Int32,
  depth : Int32,
) -> (PdfObj, Int32) raise @types.LoadError {
  let n = data.length()
  let items : Array[PdfObj] = []
  let mut pos = start
  while pos < n {
    pos = pdf_skip(data, pos)
    if pos < n && data[pos].to_int() == 93 {
      return (PdfArr(items), pos + 1)
    }
    if pos >= n {
      break
    }
    let (item, next) = pdf_parse_item(data, pos, depth)
    items.push(item)
    pos = next
  }
  raise @types.LoadError::DecodeFailed("PDF：数组未闭合")
}

///|
fn pdf_parse_dict(
  data : Bytes,
  start : Int32,
  depth : Int32,
) -> (PdfObj, Int32) raise @types.LoadError {
  let n = data.length()
  let map : Map[String, PdfObj] = Map([])
  let mut pos = start
  while pos < n {
    pos = pdf_skip(data, pos)
    if pos < n &&
      data[pos].to_int() == 62 &&
      pos + 1 < n &&
      data[pos + 1].to_int() == 62 {
      return (PdfDict(map), pos + 2)
    }
    if pos >= n {
      break
    }
    let (key, after_key) = pdf_parse_name(data, pos)
    let (value, after) = pdf_parse_item(data, after_key, depth)
    map.set(key, value)
    pos = after
  }
  raise @types.LoadError::DecodeFailed("PDF：字典未闭合")
}

///|
/// 解析一个对象。返回 `(对象, 新位置)`。深度上限防止坏文件把栈打穿。
fn pdf_parse_item(
  data : Bytes,
  start : Int32,
  depth : Int32,
) -> (PdfObj, Int32) raise @types.LoadError {
  if depth > 32 {
    raise @types.LoadError::DecodeFailed("PDF：对象嵌套过深")
  }
  let n = data.length()
  let pos = pdf_skip(data, start)
  if pos >= n {
    raise @types.LoadError::DecodeFailed("PDF：对象意外结束")
  }
  let b = data[pos].to_int()
  if b == 47 {
    let (name, next) = pdf_parse_name(data, pos)
    (PdfName(name), next)
  } else if b == 40 {
    let (s, next) = pdf_parse_literal_string(data, pos)
    (PdfStr(s), next)
  } else if b == 60 && pos + 1 < n && data[pos + 1].to_int() == 60 {
    let (d, next) = pdf_parse_dict(data, pos + 2, depth + 1)
    (d, next)
  } else if b == 60 {
    let (s, next) = pdf_parse_hex_string(data, pos)
    (PdfStr(s), next)
  } else if b == 91 {
    let (arr, next) = pdf_parse_array(data, pos + 1, depth + 1)
    (arr, next)
  } else if pdf_digit(b) || b == 45 || b == 43 || b == 46 {
    let (v, next) = pdf_parse_number(data, pos)
    let p1 = pdf_skip(data, next)
    if p1 < n && pdf_digit(data[p1].to_int()) {
      let (_, p2a) = pdf_parse_number(data, p1)
      let p2 = pdf_skip(data, p2a)
      if p2 < n &&
        data[p2].to_int() == 82 &&
        (p2 + 1 >= n || !pdf_digit(data[p2 + 1].to_int())) {
        return (PdfRef(v.to_int()), p2 + 1)
      }
    }
    (PdfNum(v), next)
  } else {
    let mut p = pos
    let mut go = true
    while go && p < n {
      let c = data[p].to_int()
      if pdf_ws(c) || pdf_delim(c) {
        go = false
      } else {
        p = p + 1
      }
    }
    let word = pdf_ascii(data[pos:p].to_owned())
    // true/false 走图像路径没有意义（只用于 /ImageMask），统一记成 1/0，
    // 省掉一个只为语法完整性存在的构造器。
    let obj = if word == "true" {
      PdfNum(1.0)
    } else if word == "false" {
      PdfNum(0.0)
    } else {
      PdfNull
    }
    (obj, p)
  }
}

///|
fn pdf_parse_item_safe(
  data : Bytes,
  start : Int32,
  depth : Int32,
) -> (PdfObj, Int32)? {
  try {
    let (obj, next) = pdf_parse_item(data, start, depth)
    Some((obj, next))
  } catch {
    _ => None
  }
}

///|
fn pdf_dict_of(obj : PdfObj) -> Map[String, PdfObj] {
  match obj {
    PdfDict(m) => m
    PdfStream(m, _) => m
    PdfNull | PdfNum(_) | PdfStr(_) | PdfName(_) | PdfRef(_) | PdfArr(_) =>
      Map([])
  }
}

///|
fn pdf_dict_int(d : Map[String, PdfObj], key : String) -> Int32 {
  match d.get(key) {
    Some(PdfNum(v)) => v.to_int()
    // 间接引用出现在数值位时返回对象号，M2 的页树解析再解引用；
    // 图像字典的 Width/Height 是直接数字，这里只是不丢字段。
    Some(PdfRef(n)) => n
    _ => -1
  }
}

///|
fn pdf_dict_name(d : Map[String, PdfObj], key : String) -> String {
  match d.get(key) {
    Some(PdfName(s)) => s
    // 有的生成器把 /Filter 之类的名字写成字面字符串。
    Some(PdfStr(s)) => pdf_ascii(s)
    // /Filter [/FlateDecode] 这种数组形式取第一个名字。
    Some(PdfArr(a)) => pdf_first_name_of(a)
    _ => ""
  }
}

///|
fn pdf_find_endstream(data : Bytes, from : Int32) -> Int32 {
  let n = data.length()
  let mut pos = from
  while pos < n {
    if pdf_word_at(data, pos, "endstream") {
      return pos
    }
    pos = pos + 1
  }
  n
}

///|
/// 全文扫描对象：每次命中 `obj` 关键字后往前取 `数字 数字 obj`。
fn pdf_scan_objects(
  data : Bytes,
  pw : Bytes,
) -> (Map[Int32, PdfObj], Array[Int32]) raise @types.LoadError {
  let n = data.length()
  let objs : Map[Int32, PdfObj] = Map([])
  let order : Array[Int32] = []
  // 流载荷起点：间接 `/Length` 要等全部对象到位后靠它重切
  let pstarts : Map[Int32, Int32] = Map([])
  // 对象头里的代（generation）：加密文件派生对象密钥要用，见 pdf_apply_encryption
  let gens : Map[Int32, Int32] = Map([])
  // 被 xref 标成 free 的对象的留底，供「删了却还被引用」的坏文件兜底
  let freed : Map[Int32, PdfObj] = Map([])
  let mut pos = 0
  while pos + 2 < n {
    let is_obj = data[pos].to_int() == 111 &&
      data[pos + 1].to_int() == 98 &&
      data[pos + 2].to_int() == 106
    let pre_ws = pos == 0 || pdf_ws(data[pos - 1].to_int())
    let post_ok = pos + 3 >= n ||
      pdf_ws(data[pos + 3].to_int()) ||
      pdf_delim(data[pos + 3].to_int())
    let hit = is_obj && pre_ws && post_ok
    if !hit {
      pos = pos + 1
      continue
    }
    let mut back = pos - 1
    while back > 0 && pdf_ws(data[back].to_int()) {
      back = back - 1
    }
    let gen_end = back + 1
    let mut gen_start = back
    while gen_start > 0 && pdf_digit(data[gen_start - 1].to_int()) {
      gen_start = gen_start - 1
    }
    let gen_text = pdf_ascii(data[gen_start:gen_end].to_owned())
    let mut num_end = gen_start
    while num_end > 0 && pdf_ws(data[num_end - 1].to_int()) {
      num_end = num_end - 1
    }
    let mut num_start = num_end
    while num_start > 0 && pdf_digit(data[num_start - 1].to_int()) {
      num_start = num_start - 1
    }
    let num_text = pdf_ascii(data[num_start:num_end].to_owned())
    if num_text.length() == 0 || gen_text.length() == 0 {
      pos = pos + 3
      continue
    }
    let id = pdf_stoi(num_text)
    let gen = pdf_stoi(gen_text)
    let body_start = pdf_skip(data, pos + 3)
    match pdf_parse_item_safe(data, body_start, 0) {
      Some((obj, next)) => {
        let (stored, pstart) = pdf_wrap_stream_pos(data, obj, next)
        objs.set(id, stored)
        gens.set(id, gen)
        if pstart >= 0 {
          pstarts.set(id, pstart)
        }
        order.push(id)
        pos = next
      }
      None => pos = pos + 3
    }
  }
  // 交叉引用层：全文扫描是「兜底」（xref 坏掉的破文件也能读），
  // 但权威性以 xref 链为准——增量更新里被释放的对象必须删掉，压缩在对象流里的对象必须补进来。
  let (entries, _) = pdf_xref_chain(data)
  if entries.length() > 0 {
    pdf_xref_apply(data, objs, order, entries, pstarts, gens, freed)
  }
  // 间接 `/Length` 先按真值重切一次，再解密（解密按长度切块，密文长度必须是准的）
  pdf_resolve_lengths(data, objs, pstarts)
  // 有 /Encrypt 时先按 Standard handler 解密全部流（口令为空或调用方给的 pw）。
  // 2 = 方式不支持，3 = 方式支持但口令错/缺失：分开报，调用方据此决定「换工具」还是「要口令」。
  let st = pdf_apply_encryption(objs, data, pw, gens)
  if st == 2 {
    raise @types.LoadError::UnsupportedFormat(
      "PDF：文件已加密但加密方式不受支持（仅支持 Standard handler 的 RC4 40/128、AES-128 与 AES-256）",
    )
  } else if st == 3 {
    raise @types.LoadError::DecodeFailed(
      "PDF：口令错误或缺失——文件已加密（Standard handler），请用 --password 提供正确的用户或所有者口令",
    )
  } else if st == 4 {
    raise @types.LoadError::DecodeFailed(
      "PDF：权限校验失败——/Perms 与 /P 不一致，文件的权限字段被改过（口令本身是对的）",
    )
  } else if st == 5 {
    raise @types.LoadError::DecodeFailed(
      "PDF：加密字典不完整——/O、/U、/UE、/OE 或 /Length 缺失/被截断，换口令也打不开，文件本身已损坏",
    )
  }
  // 对象流必须等解密之后再解：`/Type /ObjStm` 的载荷本身是被加密的整块流。
  if entries.length() > 0 {
    pdf_xref_expand_objstm(objs, order, entries, gens)
    pdf_xref_prune_freed(objs, freed)
    // `/Length` 的值对象有可能压在对象流里，展开后再补一次
    pdf_resolve_lengths(data, objs, pstarts)
  }
  (objs, order)
}

///|
fn pdf_paeth(a : Int32, b : Int32, c : Int32) -> Int32 {
  let p = a + b - c
  let pa = if p > a { p - a } else { a - p }
  let pb = if p > b { p - b } else { b - p }
  let pc = if p > c { p - c } else { c - p }
  if pa <= pb && pa <= pc {
    a
  } else if pb <= pc {
    b
  } else {
    c
  }
}

///|
/// PNG 预测器（`/Predictor 15`）反滤波：每行开头一个 filter 字节（0–4）。
fn pdf_png_unpredict(
  raw : Bytes,
  columns : Int32,
  colors : Int32,
  bpc : Int32,
) -> Bytes {
  let row_len = (columns * colors * bpc + 7) / 8
  let bpp = (colors * bpc + 7) / 8
  if row_len <= 0 {
    return raw
  }
  let n = raw.length()
  let rows = n / (row_len + 1)
  let out : Array[Byte] = []
  let prev : Array[Byte] = []
  for r in 0..<rows {
    let base = r * (row_len + 1)
    let filter = raw[base].to_int()
    let row : Array[Byte] = []
    for i in 0..<row_len {
      row.push(raw[base + 1 + i])
    }
    for i in 0..<row_len {
      let x = row[i].to_int()
      let left = if i >= bpp { row[i - bpp].to_int() } else { 0 }
      let up = if r > 0 && i < prev.length() { prev[i].to_int() } else { 0 }
      let up_left = if r > 0 && i >= bpp && i - bpp < prev.length() {
        prev[i - bpp].to_int()
      } else {
        0
      }
      let v = if filter == 1 {
        x + left
      } else if filter == 2 {
        x + up
      } else if filter == 3 {
        x + (left + up) / 2
      } else if filter == 4 {
        x + pdf_paeth(left, up, up_left)
      } else {
        x
      }
      row[i] = (v & 255).to_byte()
    }
    out.append(row)
    prev.clear()
    prev.append(row)
  }
  Bytes::from_array(out)
}

///|
/// base85 五元组 → 4 字节。`keep` 是尾部允许输出的字节数。
fn pdf_a85_emit(grp : Array[Int64], keep : Int32, out : Array[Byte]) -> Unit {
  let v : Int64 = (((grp[0] * 85 + grp[1]) * 85 + grp[2]) * 85 + grp[3]) * 85 +
    grp[4]
  let mut k = 0
  if k < keep {
    out.push(((v >> 24) & 255).to_int().to_byte())
    k = k + 1
  }
  if k < keep {
    out.push(((v >> 16) & 255).to_int().to_byte())
    k = k + 1
  }
  if k < keep {
    out.push(((v >> 8) & 255).to_int().to_byte())
    k = k + 1
  }
  if k < keep {
    out.push((v & 255).to_int().to_byte())
    k = k + 1
  }
  ignore(k)
}

///|
/// `/LZWDecode`：9–12 位变长码，`/EarlyChange` 默认 1（提前一位扩宽）。
fn pdf_lzw_decode(raw : Bytes, early : Int32) -> Bytes {
  let dict : Array[Array[Byte]] = []
  let out : Array[Byte] = []
  for i in 0..<256 {
    dict.push([i.to_byte()])
  }
  dict.push([])
  dict.push([])
  let mut width = 9
  let mut bit = 0
  let total = raw.length() * 8
  let mut prev : Array[Byte]? = None
  while bit + width <= total {
    let mut code = 0
    for k in 0..<width {
      let p = bit + k
      let byte = raw[p / 8].to_int()
      code = (code << 1) | ((byte >> (7 - p % 8)) & 1)
    }
    bit = bit + width
    if code == 256 {
      dict.clear()
      for i in 0..<256 {
        dict.push([i.to_byte()])
      }
      dict.push([])
      dict.push([])
      width = 9
      prev = None
      continue
    }
    if code == 257 {
      break
    }
    let entry : Array[Byte] = if code < dict.length() {
      dict[code]
    } else {
      match prev {
        Some(p) =>
          if p.length() > 0 {
            let nn : Array[Byte] = []
            nn.append(p)
            nn.push(p[0])
            nn
          } else {
            []
          }
        None => []
      }
    }
    if entry.length() == 0 {
      break
    }
    out.append(entry)
    match prev {
      Some(p) =>
        if dict.length() < 4096 {
          let nn : Array[Byte] = []
          nn.append(p)
          nn.push(entry[0])
          dict.push(nn)
        }
      None => ()
    }
    prev = Some(entry)
    let lim = if early == 1 { (1 << width) - 1 } else { 1 << width }
    if dict.length() >= lim && width < 12 {
      width = width + 1
    }
  }
  Bytes::from_array(out)
}

///|
/// `/ASCII85Decode`：`z` 代表四个零字节，尾部不足五元组时补 `u`。
fn pdf_ascii85_decode(raw : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let grp : Array[Int64] = []
  let pad : Int64 = 84
  for i in 0..<raw.length() {
    let c = raw[i].to_int()
    if c == 122 {
      if grp.length() == 0 {
        out.push(b'\x00')
        out.push(b'\x00')
        out.push(b'\x00')
        out.push(b'\x00')
      }
    } else if c >= 33 && c <= 117 {
      grp.push((c - 33).to_int64())
      if grp.length() == 5 {
        pdf_a85_emit(grp, 4, out)
        grp.clear()
      }
    }
  }
  if grp.length() > 0 {
    let have = grp.length()
    for _ in 0..<(5 - have) {
      grp.push(pad)
    }
    pdf_a85_emit(grp, have - 1, out)
  }
  Bytes::from_array(out)
}

///|
/// `/ASCIIHexDecode`：十六进制对，遇 `>` 结束，奇数位末字节补 0。
fn pdf_asciihex_decode(raw : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let mut hi = -1
  for i in 0..<raw.length() {
    let c = raw[i].to_int()
    if c == 62 {
      break
    }
    let v = pdf_hex_val(c)
    if v >= 0 {
      if hi < 0 {
        hi = v
      } else {
        out.push(((hi * 16 + v) & 255).to_byte())
        hi = -1
      }
    }
  }
  if hi >= 0 {
    out.push((hi * 16).to_byte())
  }
  Bytes::from_array(out)
}

///|
/// `/RunLengthDecode`（PDF 7.4.5）：长度字节 0–127 → 其后 L+1 个字节原样复制；
/// 128 → 结束；129–255 → 紧随的 1 个字节重复 257-L 次。
fn pdf_runlength_decode(raw : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let n = raw.length()
  let mut i = 0
  while i < n {
    let l = raw[i].to_int()
    if l == 128 {
      break
    }
    if l < 128 {
      let cnt = l + 1
      let mut k = 0
      while k < cnt && i + 1 + k < n {
        out.push(raw[i + 1 + k])
        k = k + 1
      }
      i = i + 1 + cnt
    } else {
      let cnt = 257 - l
      if i + 1 < n {
        let b = raw[i + 1]
        let mut k = 0
        while k < cnt {
          out.push(b)
          k = k + 1
        }
      }
      i = i + 2
    }
  }
  Bytes::from_array(out)
}

///|
/// TIFF 预测器（`/Predictor 2`）：每个样本减去同行前一颜色分量。只做 8 位。
fn pdf_tiff_unpredict(
  raw : Bytes,
  columns : Int32,
  colors : Int32,
  bpc : Int32,
) -> Bytes {
  if bpc != 8 || colors <= 0 || columns <= 0 {
    return raw
  }
  let row_len = columns * colors
  let n = raw.length()
  let out : Array[Byte] = []
  for r in 0..<(n / row_len) {
    let base = r * row_len
    for i in 0..<row_len {
      let x = raw[base + i].to_int()
      let left = if i >= colors { out[base + i - colors].to_int() } else { 0 }
      out.push(((x + left) & 255).to_byte())
    }
  }
  Bytes::from_array(out)
}

///|
/// 1/2/4 位分量按位拆开并缩放到 0–255。
fn pdf_expand_bits(
  raw : Bytes,
  w : Int32,
  h : Int32,
  ch : Int32,
  bpc : Int32,
) -> Bytes {
  let row_bytes = (w * ch * bpc + 7) / 8
  let max_v = (1 << bpc) - 1
  let scale = 255 / max_v
  let out : Array[Byte] = []
  for r in 0..<h {
    let base = r * row_bytes
    for s in 0..<(w * ch) {
      let bitpos = s * bpc
      let idx = base + bitpos / 8
      if idx >= raw.length() {
        out.push(b'\x00')
      } else {
        let shift = 8 - bpc - bitpos % 8
        let v = (raw[idx].to_int() >> shift) & max_v
        out.push((v * scale).to_byte())
      }
    }
  }
  Bytes::from_array(out)
}

///|
/// 16 位分量降采样到 8 位：大端取高字节。
fn pdf_downsample16(raw : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let n = raw.length() / 2
  for i in 0..<n {
    out.push(raw[i * 2])
  }
  Bytes::from_array(out)
}

///|
/// `/Mask` 指向 1 位 stencil 图时解出 alpha（`/ImageMask` 语义：0 透明、1 不透明）。
fn pdf_stencil_alpha(o : PdfObj, w : Int32, h : Int32) -> Bytes? {
  let d = pdf_dict_of(o)
  let mw = pdf_dict_int(d, "Width")
  let mh = pdf_dict_int(d, "Height")
  if mw <= 0 || mh <= 0 {
    return None
  }
  let bpc0 = pdf_dict_int(d, "BitsPerComponent")
  let bpc = if bpc0 <= 0 { 1 } else { bpc0 }
  if bpc > 8 {
    return None
  }
  let filters = pdf_filter_names(d)
  let mut payload = pdf_stream_payload(o)
  for i in 0..<filters.length() {
    let f = filters[i]
    if f == "FlateDecode" || f == "Fl" {
      payload = @util.zlib_inflate(payload) catch { _ => return None }
    } else if f == "LZWDecode" || f == "LZW" {
      payload = pdf_lzw_decode(payload, 1)
    } else if f == "ASCIIHexDecode" || f == "AHx" {
      payload = pdf_asciihex_decode(payload)
    } else if f == "ASCII85Decode" || f == "A85" {
      payload = pdf_ascii85_decode(payload)
    } else if f == "RunLengthDecode" || f == "RL" {
      payload = pdf_runlength_decode(payload)
    } else if f == "" {
      ()
    } else {
      return None
    }
  }
  let alpha = pdf_nearest_resize(
    pdf_expand_bits(payload, mw, mh, 1, bpc),
    mw,
    mh,
    w,
    h,
    1,
  )
  // `/Decode [1 0]` 时 stencil 语义反相（M7）。
  let decoder : Array[PdfObj] = match d.get("Decode") {
    Some(PdfArr(a)) => a
    _ => []
  }
  if decoder.length() >= 2 && pdf_dbl_of(decoder[1]) < pdf_dbl_of(decoder[0]) {
    let inv : Array[Byte] = []
    for i in 0..<alpha.length() {
      inv.push((255 - alpha[i].to_int()).to_byte())
    }
    return Some(Bytes::from_array(inv))
  }
  Some(alpha)
}

///|
/// 按 `/Rotate`（0/90/180/270）旋转解码结果。
fn pdf_rotate_image(im : PdfPageImage, deg : Int32) -> PdfPageImage {
  let ch = im.channels
  let w = im.width
  let h = im.height
  if deg != 90 && deg != 180 && deg != 270 {
    return im
  }
  let out : Array[Byte] = []
  if deg == 180 {
    for i in 0..<(w * h) {
      let src = (w * h - 1 - i) * ch
      for c in 0..<ch {
        out.push(im.data[src + c])
      }
    }
    return {
      page: im.page,
      width: w,
      height: h,
      channels: ch,
      data: Bytes::from_array(out),
    }
  }
  let nw = h
  let nh = w
  for ny in 0..<nh {
    for nx in 0..<nw {
      let sx = if deg == 90 { ny } else { w - 1 - ny }
      let sy = if deg == 90 { h - 1 - nx } else { nx }
      let src = (sy * w + sx) * ch
      for c in 0..<ch {
        out.push(im.data[src + c])
      }
    }
  }
  {
    page: im.page,
    width: nw,
    height: nh,
    channels: ch,
    data: Bytes::from_array(out),
  }
}

///|
/// 最近邻缩放（只用于 `/SMask` 与主图尺寸不一致时对齐）。
fn pdf_nearest_resize(
  src : Bytes,
  sw : Int32,
  sh : Int32,
  dw : Int32,
  dh : Int32,
  ch : Int32,
) -> Bytes {
  if sw == dw && sh == dh {
    return src
  }
  if sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0 {
    return src
  }
  let out : Array[Byte] = []
  for y in 0..<dh {
    let sy = if dh > 1 { y * sh / dh } else { 0 }
    for x in 0..<dw {
      let sx = if dw > 1 { x * sw / dw } else { 0 }
      let si = (sy * sw + sx) * ch
      for c in 0..<ch {
        let v = if si + c < src.length() { src[si + c] } else { b'\x00' }
        out.push(v)
      }
    }
  }
  Bytes::from_array(out)
}

///|
/// 解图并合成 `/SMask`：灰度 mask 当 alpha，RGB(A)→RGBA、Gray(A)→GrayA。
/// mask 解不出来时退回原图（不让一个坏 mask 废掉整页）。
fn pdf_decode_image_masked(
  objs : Map[Int32, PdfObj],
  o : PdfObj,
  page : Int32,
) -> PdfPageImage raise @types.LoadError {
  let im = pdf_decode_image(objs, o, page)
  let d = pdf_dict_of(o)
  // 硬蒙版：`/Mask` 为数值数组时是颜色键，命中即全透明。
  match d.get("Mask") {
    Some(PdfArr(a)) => {
      let bpc0 = pdf_dict_int(d, "BitsPerComponent")
      let bpc = if bpc0 <= 0 { 8 } else { bpc0 }
      let maxv = (1 << bpc) - 1
      let key : Array[Int32] = []
      for item in a {
        let v = pdf_dbl_of(item).to_int()
        key.push(if maxv > 0 { v * 255 / maxv } else { v })
      }
      if key.length() >= im.channels && (im.channels == 1 || im.channels == 3) {
        return {
          page: im.page,
          width: im.width,
          height: im.height,
          channels: im.channels + 1,
          data: pdf_apply_color_key(im.data, im.channels, key),
        }
      }
    }
    _ => ()
  }
  // `/Mask` 指向 1 位 stencil 图：解出 alpha 后合成。
  match d.get("Mask") {
    Some(m) => {
      let mo = pdf_lookup(objs, m)
      match mo {
        PdfStream(_, _) =>
          match pdf_stencil_alpha(mo, im.width, im.height) {
            Some(alpha) => {
              let base_ch = if im.channels == 1 {
                1
              } else if im.channels == 3 {
                3
              } else {
                0
              }
              if base_ch > 0 {
                let out : Array[Byte] = []
                for i in 0..<(im.width * im.height) {
                  for c in 0..<base_ch {
                    out.push(im.data[i * base_ch + c])
                  }
                  out.push(if i < alpha.length() { alpha[i] } else { b'\xff' })
                }
                return {
                  page: im.page,
                  width: im.width,
                  height: im.height,
                  channels: base_ch + 1,
                  data: Bytes::from_array(out),
                }
              }
            }
            None => ()
          }
        _ => ()
      }
    }
    None => ()
  }
  let mask_obj = match d.get("SMask") {
    Some(PdfRef(mid)) => pdf_lookup(objs, PdfRef(mid))
    Some(other) => other
    None => return im
  }
  match mask_obj {
    PdfStream(_, _) => {
      let mask = pdf_decode_image(objs, mask_obj, page) catch { _ => return im }
      if mask.channels != 1 {
        return im
      }
      let alpha = pdf_nearest_resize(
        mask.data,
        mask.width,
        mask.height,
        im.width,
        im.height,
        1,
      )
      let base_ch = if im.channels == 1 { 1 } else { 3 }
      let out : Array[Byte] = []
      let total = im.width * im.height
      for i in 0..<total {
        for c in 0..<base_ch {
          out.push(im.data[i * base_ch + c])
        }
        out.push(if i < alpha.length() { alpha[i] } else { b'\xff' })
      }
      {
        page: im.page,
        width: im.width,
        height: im.height,
        channels: base_ch + 1,
        data: Bytes::from_array(out),
      }
    }
    _ => im
  }
}

///|
fn pdf_color_channels(cs : String) -> Int32 {
  if cs == "DeviceGray" || cs == "CalGray" {
    1
  } else if cs == "DeviceCMYK" {
    4
  } else {
    3
  }
}

///|
fn pdf_cmyk_to_rgb(data : Bytes) -> Bytes {
  let n = data.length() / 4
  let out : Array[Byte] = []
  for i in 0..<n {
    let c = data[i * 4].to_int()
    let m = data[i * 4 + 1].to_int()
    let y = data[i * 4 + 2].to_int()
    let k = data[i * 4 + 3].to_int()
    out.push(((255 - c) * (255 - k) / 255).to_byte())
    out.push(((255 - m) * (255 - k) / 255).to_byte())
    out.push(((255 - y) * (255 - k) / 255).to_byte())
  }
  Bytes::from_array(out)
}

///|
fn pdf_first_name_of(arr : Array[PdfObj]) -> String {
  for item in arr {
    match item {
      PdfName(s) => return s
      _ => ()
    }
  }
  ""
}

///|
fn pdf_dbl_of(o : PdfObj) -> Double {
  match o {
    PdfNum(v) => v
    _ => 0.0
  }
}

///|
/// `/Filter` 允许是单个名字或数组；数组表示链式滤镜（如 `[/ASCII85Decode /FlateDecode]`）。
fn pdf_filter_names(d : Map[String, PdfObj]) -> Array[String] {
  let out : Array[String] = []
  match d.get("Filter") {
    Some(PdfName(s)) => out.push(s)
    Some(PdfStr(s)) => out.push(pdf_ascii(s))
    Some(PdfArr(a)) =>
      for item in a {
        match item {
          PdfName(s) => out.push(s)
          PdfStr(s) => out.push(pdf_ascii(s))
          _ => ()
        }
      }
    _ => ()
  }
  out
}

///|
/// 第 `idx` 个滤镜的 `/DecodeParms`：单字典对应唯一滤镜，数组按下标取。
fn pdf_parms_at(d : Map[String, PdfObj], idx : Int32) -> Map[String, PdfObj] {
  match d.get("DecodeParms") {
    Some(PdfDict(m)) => if idx == 0 { m } else { Map([]) }
    Some(PdfArr(a)) =>
      if idx >= 0 && idx < a.length() {
        pdf_dict_of(a[idx])
      } else {
        Map([])
      }
    _ => Map([])
  }
}

///|
/// `/Decode` 的单通道映射：把样本值 `v`（0–255）按 `[lo, hi]` 线性映射回 0–255。
/// `[1 0]` 得到反相，`[0 1]` 原样，`[0 0.5]` 表示白点压缩（负数区间也能正确夹取）。
fn pdf_decode_map(v : Int32, lo : Double, hi : Double) -> Byte {
  let span = hi - lo
  if span == 0.0 {
    return v.to_byte()
  }
  let mut o = (v.to_double() / 255.0 - lo) / span * 255.0
  if o < 0.0 {
    o = 0.0
  }
  if o > 255.0 {
    o = 255.0
  }
  (o + 0.5).to_int().to_byte()
}

///|
/// `/Decode` 数组取成 `Array[Double]`（每通道一对）；缺失或不是数组时返回空数组。
///
/// 与 `pdf_apply_decode` 分开是刻意的：那条路只认 8 位整数样本，这里要喂给 JPEG 解码器，
/// 且**不能**把 `/Indexed` 的索引值当成颜色映射（调用方按 `is_indexed` 自行跳过）。
fn pdf_decode_doubles(d : Map[String, PdfObj]) -> Array[Double] {
  let arr : Array[PdfObj] = match d.get("Decode") {
    Some(PdfArr(a)) => a
    _ => []
  }
  let out : Array[Double] = []
  for o in arr {
    out.push(pdf_dbl_of(o))
  }
  out
}

///|
/// `/Decode` 数组：每通道一对 `[lo hi]`，缺省时原样返回。
fn pdf_apply_decode(px : Bytes, ch : Int32, d : Map[String, PdfObj]) -> Bytes {
  let arr : Array[PdfObj] = match d.get("Decode") {
    Some(PdfArr(a)) => a
    _ => []
  }
  if arr.length() < ch * 2 || ch <= 0 {
    return px
  }
  let out : Array[Byte] = []
  let n = px.length() / ch
  for i in 0..<n {
    for c in 0..<ch {
      let v = px[i * ch + c].to_int()
      let lo = pdf_dbl_of(arr[c * 2])
      let hi = pdf_dbl_of(arr[c * 2 + 1])
      out.push(pdf_decode_map(v, lo, hi))
    }
  }
  Bytes::from_array(out)
}

///|
/// `/Mask` 颜色键：命中键值的像素置为全透明，输出多一个 alpha 通道。
fn pdf_apply_color_key(px : Bytes, ch : Int32, key : Array[Int32]) -> Bytes {
  let n = px.length() / ch
  let out : Array[Byte] = []
  for i in 0..<n {
    let mut hit = true
    for c in 0..<ch {
      if px[i * ch + c].to_int() != key[c] {
        hit = false
      }
    }
    let a : Byte = if hit { b'\x00' } else { b'\xff' }
    if ch == 1 {
      out.push(px[i])
      out.push(a)
    } else if ch == 3 {
      out.push(px[i * 3])
      out.push(px[i * 3 + 1])
      out.push(px[i * 3 + 2])
      out.push(a)
    }
  }
  Bytes::from_array(out)
}

///|
/// `/Indexed` 调色板：索引字节经查找表换成 RGB。底色彩空间支持灰度与 RGB。
fn pdf_indexed_image(
  objs : Map[Int32, PdfObj],
  d : Map[String, PdfObj],
  idx : Bytes,
  w : Int32,
  h : Int32,
  page : Int32,
) -> PdfPageImage raise @types.LoadError {
  let cs : Array[PdfObj] = match d.get("ColorSpace") {
    Some(PdfArr(a)) => a
    _ => []
  }
  if cs.length() < 4 {
    raise @types.LoadError::UnsupportedFormat(
      "PDF：/Indexed 色彩空间缺少查找表",
    )
  }
  // 底色空间统一走 pdf_cs_channels：DeviceGray/CalGray/ICCBased(N=1) → 1，
  // DeviceRGB/CalRGB/Lab/ICCBased(N=3) → 3；4 通道（CMYK/DeviceN）暂不支持。
  let (bch, _) = pdf_cs_channels(objs, cs[1], 0)
  if bch != 1 && bch != 3 {
    raise @types.LoadError::UnsupportedFormat(
      "PDF：/Indexed 底色空间只支持 1/3 通道（Gray / RGB / ICCBased N=1|3，收到 \{bch} 通道）",
    )
  }
  let base_ch = bch
  let lookup : Bytes = match cs[3] {
    PdfStr(s) => s
    PdfStream(_, s) => s
    _ =>
      match pdf_lookup(objs, cs[3]) {
        PdfStr(s) => s
        PdfStream(_, s) => s
        _ => Bytes::make(0, b'\x00')
      }
  }
  let out : Array[Byte] = []
  let n = w * h
  for i in 0..<n {
    let k = if i < idx.length() { idx[i].to_int() } else { 0 }
    let off = k * base_ch
    if base_ch == 1 {
      let g = if off < lookup.length() { lookup[off].to_int() } else { 0 }
      out.push(g.to_byte())
      out.push(g.to_byte())
      out.push(g.to_byte())
    } else {
      let r = if off < lookup.length() { lookup[off].to_int() } else { 0 }
      let gg = if off + 1 < lookup.length() {
        lookup[off + 1].to_int()
      } else {
        0
      }
      let b = if off + 2 < lookup.length() {
        lookup[off + 2].to_int()
      } else {
        0
      }
      out.push(r.to_byte())
      out.push(gg.to_byte())
      out.push(b.to_byte())
    }
  }
  { page, width: w, height: h, channels: 3, data: Bytes::from_array(out), }
}

///|
fn pdf_stream_payload(o : PdfObj) -> Bytes {
  match o {
    PdfStream(_, data) => data
    _ => Bytes::make(0, b'\x00')
  }
}

///|
fn pdf_is_image_stream(o : PdfObj) -> Bool {
  match o {
    PdfStream(d, _) => pdf_dict_name(d, "Subtype") == "Image"
    _ => false
  }
}

///|
/// 把一张图像 XObject 解成 `PdfPageImage`。`page` 由调用方按出现顺序给。
fn pdf_decode_image(
  objs : Map[Int32, PdfObj],
  o : PdfObj,
  page : Int32,
) -> PdfPageImage raise @types.LoadError {
  pdf_decode_image_core(objs, pdf_dict_of(o), pdf_stream_payload(o), page)
}

///|
/// 图像解码核心：从「字典 + 原始载荷」出发，不关心载荷是 XObject 流还是内联图像。
fn pdf_decode_image_core(
  objs : Map[Int32, PdfObj],
  d : Map[String, PdfObj],
  payload0 : Bytes,
  page : Int32,
) -> PdfPageImage raise @types.LoadError {
  let w = pdf_dict_int(d, "Width")
  let h = pdf_dict_int(d, "Height")
  let bpc0 = pdf_dict_int(d, "BitsPerComponent")
  let mut bpc = if bpc0 <= 0 { 8 } else { bpc0 }
  if w <= 0 || h <= 0 {
    raise @types.LoadError::DecodeFailed(
      "PDF：图像尺寸无效（\{w}x\{h}）",
    )
  }
  if bpc != 16 && bpc != 8 && bpc != 4 && bpc != 2 && bpc != 1 {
    raise @types.LoadError::UnsupportedFormat(
      "PDF：只支持 1/2/4/8/16 位分量（收到 \{bpc}）",
    )
  }
  let cs_obj = d.get("ColorSpace")
  let mut is_indexed = false
  let mut channel_count = 3
  match cs_obj {
    Some(o) => {
      let (ch, idx) = pdf_cs_channels(objs, o, 0)
      channel_count = ch
      is_indexed = idx
    }
    _ => ()
  }
  let filters = pdf_filter_names(d)
  let mut payload = payload0
  let mut dct : @types.Image? = None
  for i in 0..<filters.length() {
    let f = filters[i]
    let parms = pdf_parms_at(d, i)
    if f == "FlateDecode" || f == "Fl" {
      payload = @util.zlib_inflate(payload)
      let pred = pdf_dict_int(parms, "Predictor")
      let cols0 = pdf_dict_int(parms, "Columns")
      let cols = if cols0 > 0 { cols0 } else { w }
      if pred >= 10 {
        payload = pdf_png_unpredict(payload, cols, channel_count, bpc)
      } else if pred == 2 {
        payload = pdf_tiff_unpredict(payload, cols, channel_count, bpc)
      }
    } else if f == "ASCII85Decode" || f == "A85" {
      payload = pdf_ascii85_decode(payload)
    } else if f == "LZWDecode" || f == "LZW" {
      let early = pdf_dict_int(parms, "EarlyChange")
      payload = pdf_lzw_decode(payload, if early >= 0 { early } else { 1 })
    } else if f == "ASCIIHexDecode" || f == "AHx" {
      payload = pdf_asciihex_decode(payload)
    } else if f == "RunLengthDecode" || f == "RL" {
      payload = pdf_runlength_decode(payload)
    } else if f == "CCITTFaxDecode" || f == "CCF" {
      let ck = pdf_dict_int(parms, "K")
      let cc = pdf_dict_int(parms, "Columns")
      let cr = pdf_dict_int(parms, "Rows")
      let cbl = pdf_dict_int(parms, "BlackIs1")
      bpc = 1
      if !is_indexed {
        channel_count = 1
      }
      payload = pdf_ccitt_decode(payload, cc, cr, ck, cbl > 0, w, h)
    } else if f == "DCTDecode" || f == "DCT" {
      // `/Decode` 作用在 DCT 的**样本域**（PDF 8.9.5.3）：四分量时必须在 CMYK 合成前映射，
      // 反相 CMYK 再合成 ≠ 合成后反相 RGB。老式 PDF 用 `/Decode [1 0 …]` 修正
      // 「样本没按 Adobe 惯例倒置」的 CMYK JPEG（GAP-60）。
      let dmap = pdf_decode_doubles(d)
      let mapped = if is_indexed || dmap.length() == 0 {
        decode_jpeg_pure(payload)
      } else {
        decode_jpeg_mapped(payload, dmap)
      }
      dct = Some(mapped)
    } else if f == "" {
      ()
    } else {
      raise @types.LoadError::UnsupportedFormat(
        "PDF：不支持的图像滤镜 /\{f}（支持 无 / Flate / LZW / ASCII85 / ASCIIHex / RunLength / DCT / CCITT）",
      )
    }
  }
  match dct {
    Some(img) =>
      return {
        page,
        width: img.width,
        height: img.height,
        channels: img.channels,
        data: img.data,
      }
    None => ()
  }
  // 1/2/4 位分量展开成 8 位（PDF 规范：样本乘以 255/(2^bpc-1)）。
  let expanded = if bpc == 16 {
    pdf_downsample16(payload)
  } else if bpc < 8 {
    pdf_expand_bits(payload, w, h, channel_count, bpc)
  } else {
    payload
  }
  if is_indexed {
    return pdf_indexed_image(objs, d, expanded, w, h, page)
  }
  let decoded = pdf_apply_decode(expanded, channel_count, d)
  // 专色（Separation / 单通道 DeviceN）：tint → 替代空间。认得出但算不了的要明确拒绝，
  // 按 3 通道硬读只会得到乱色——静默错比报错更糟。
  let spot_like = match cs_obj {
    Some(o) => pdf_cs_is_spot(objs, o, 0)
    _ => false
  }
  if spot_like {
    let spot = match cs_obj {
      Some(o) => pdf_cs_spot(objs, o, 0)
      _ => None
    }
    match spot {
      Some(sp) => {
        let colored = pdf_spot_to_color(sp, decoded)
        let need = w * h * sp.alt_ch
        if colored.length() < need {
          raise @types.LoadError::DecodeFailed(
            "PDF：专色图像数据不足（\{colored.length()} < \{need}）",
          )
        }
        let clipped = if colored.length() > need {
          colored[0:need].to_owned()
        } else {
          colored
        }
        return {
          page,
          width: w,
          height: h,
          channels: sp.alt_ch,
          data: clipped,
        }
      }
      None =>
        raise @types.LoadError::UnsupportedFormat(
          "PDF：/Separation //DeviceN 目前只支持「单分量 + /FunctionType 2 色调变换 + DeviceGray|DeviceRGB 替代空间」",
        )
    }
  }
  let ch = if channel_count == 4 { 3 } else { channel_count }
  let pixels = if channel_count == 4 {
    pdf_cmyk_to_rgb(decoded)
  } else {
    decoded
  }
  let need = w * h * ch
  if pixels.length() < need {
    raise @types.LoadError::DecodeFailed(
      "PDF：图像数据不足（\{pixels.length()} < \{need}）",
    )
  }
  // /Length 缺失时按 endstream 切可能带一个换行，这里按像素所需长度截齐。
  let clipped = if pixels.length() > need {
    pixels[0:need].to_owned()
  } else {
    pixels
  }
  { page, width: w, height: h, channels: ch, data: clipped, }
}

///|
fn pdf_lookup(objs : Map[Int32, PdfObj], o : PdfObj) -> PdfObj {
  match o {
    PdfRef(id) =>
      match objs.get(id) {
        Some(x) => x
        None => PdfNull
      }
    _ => o
  }
}

///|
/// 解析 `/ColorSpace` 的实际通道数：支持名字、`/ICCBased`（读流字典的 `/N`）、
/// `/Indexed`、`/CalGray` / `/CalRGB`，以及间接引用（真实 PDF 基本都是 `7 0 R`）。
fn pdf_cs_channels(
  objs : Map[Int32, PdfObj],
  o : PdfObj,
  depth : Int32,
) -> (Int32, Bool) {
  if depth > 4 {
    return (3, false)
  }
  match o {
    PdfRef(_) => pdf_cs_channels(objs, pdf_lookup(objs, o), depth + 1)
    PdfName(s) => (pdf_color_channels(s), s == "Indexed")
    PdfStream(d, _) => {
      let n = pdf_dict_int(d, "N")
      (if n > 0 { n } else { 3 }, false)
    }
    PdfArr(a) => {
      let head = pdf_first_name_of(a)
      if head == "Indexed" || head == "I" {
        (1, true)
      } else if head == "ICCBased" {
        if a.length() >= 2 {
          pdf_cs_channels(objs, a[1], depth + 1)
        } else {
          (3, false)
        }
      } else if head == "Separation" {
        // 单色版：样本就是 1 个 tint 值
        (1, false)
      } else if head == "DeviceN" {
        // 多色版：n 个分量；通道数按名字个数算（后续若不支持会明确报错）
        match a.length() >= 2 {
          true =>
            match a[1] {
              PdfArr(names) =>
                (if names.length() > 0 { names.length() } else { 1 }, false)
              _ => (1, false)
            }
          false => (1, false)
        }
      } else if head == "CalGray" {
        (1, false)
      } else if head == "CalRGB" || head == "Lab" {
        (3, false)
      } else {
        (pdf_color_channels(head), false)
      }
    }
    _ => (3, false)
  }
}

///|
/// `/Separation`（专色）与单通道 `/DeviceN` 的色调变换计划：
/// 样本是 1 个 tint 值，经 `/FunctionType 2`（C0 + t^n·(C1-C0)）映射到 `/Alternate` 空间的通道。
/// 只支持 DeviceGray / DeviceRGB 作为替代空间——这两种覆盖了绝大多数专色印刷件。
priv struct PdfSpot {
  alt_ch : Int32
  c0 : Array[Double]
  c1 : Array[Double]
  n : Double
}

///|
/// 判断色彩空间是不是 `/Separation` / `/DeviceN`（与「能不能算」分开：能认出来但不支持的，要明确报错）。
fn pdf_cs_is_spot(objs : Map[Int32, PdfObj], o : PdfObj, depth : Int32) -> Bool {
  if depth > 4 {
    return false
  }
  match o {
    PdfRef(_) => pdf_cs_is_spot(objs, pdf_lookup(objs, o), depth + 1)
    PdfArr(a) => {
      let head = pdf_first_name_of(a)
      head == "Separation" || head == "DeviceN"
    }
    _ => false
  }
}

///|
fn pdf_dict_num_at(d : Map[String, PdfObj], key : String) -> Array[Double]? {
  match d.get(key) {
    Some(PdfArr(a)) => {
      let out : Array[Double] = []
      for v in a {
        match v {
          PdfNum(x) => out.push(x)
          _ => return None
        }
      }
      Some(out)
    }
    _ => None
  }
}

///|
/// 把 `/Separation` / `/DeviceN` 解析成 `PdfSpot`；不是这两类就返回 None。
/// 识别到了但结构不认识时返回 Some(空计划) 由调用方报错——静默按 3 通道读会出乱色。
fn pdf_cs_spot(
  objs : Map[Int32, PdfObj],
  o : PdfObj,
  depth : Int32,
) -> PdfSpot? {
  if depth > 4 {
    return None
  }
  match o {
    PdfRef(_) => pdf_cs_spot(objs, pdf_lookup(objs, o), depth + 1)
    PdfArr(a) => {
      let head = pdf_first_name_of(a)
      let alt_i = if head == "Separation" {
        2
      } else if head == "DeviceN" {
        // 只有单色版才等价于 Separation；多色版要按 n 个 tint 混色，暂不支持
        match a.length() >= 2 {
          true =>
            match a[1] {
              PdfArr(names) => if names.length() == 1 { 2 } else { return None }
              _ => return None
            }
          false => return None
        }
      } else {
        return None
      }
      if a.length() < alt_i + 2 {
        return None
      }
      let (alt_ch, _) = pdf_cs_channels(objs, a[alt_i], depth + 1)
      if alt_ch != 1 && alt_ch != 3 {
        return None
      }
      let fobj = pdf_lookup(objs, a[alt_i + 1])
      let fd = pdf_dict_of(fobj)
      if pdf_dict_int(fd, "FunctionType") != 2 {
        return None
      }
      let mut c0 = match pdf_dict_num_at(fd, "C0") {
        Some(v) => v
        None => [0.0]
      }
      let mut c1 = match pdf_dict_num_at(fd, "C1") {
        Some(v) => v
        None => [1.0]
      }
      let nn = match fd.get("N") {
        Some(PdfNum(x)) => x
        _ => 1.0
      }
      // 单值 C0/C1 配 RGB 替代空间时按规范复制到每个通道
      if c0.length() == 1 && alt_ch == 3 {
        c0 = [c0[0], c0[0], c0[0]]
      }
      if c1.length() == 1 && alt_ch == 3 {
        c1 = [c1[0], c1[0], c1[0]]
      }
      if c0.length() != alt_ch || c1.length() != alt_ch {
        return None
      }
      Some({ alt_ch, c0, c1, n: nn, })
    }
    _ => None
  }
}

///|
/// 逐样本做色调变换：t∈[0,255] → t/255 → ^n → C0 + k·(C1-C0)，钳到 [0,1] 再回字节。
fn pdf_spot_to_color(spot : PdfSpot, data : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let total = data.length()
  let mut i = 0
  while i < total {
    let t = data[i].to_double() / 255.0
    let k = if spot.n == 1.0 { t } else { pdf_pow(t, spot.n) }
    let mut j = 0
    while j < spot.alt_ch {
      let v = spot.c0[j] + k * (spot.c1[j] - spot.c0[j])
      let cl = if v < 0.0 { 0.0 } else if v > 1.0 { 1.0 } else { v }
      out.push((cl * 255.0 + 0.5).to_int().to_byte())
      j = j + 1
    }
    i = i + 1
  }
  Bytes::from_array(out)
}

///|
fn pdf_pow(base : Double, e : Double) -> Double {
  if base <= 0.0 {
    return 0.0
  }
  if e == 1.0 {
    return base
  }
  // exp(e·ln base)：专色函数的指数一般很小（1~3），自带 log/exp 足够
  pdf_exp(e * pdf_ln(base))
}

///|
fn pdf_ln(x : Double) -> Double {
  if x <= 0.0 {
    return 0.0
  }
  // 先归一到 [1/√2, √2) 缩小 z，再用 atanh 级数 ln y = 2(z + z³/3 + z⁵/5 + …)
  let mut y = x
  let mut k = 0.0
  while y >= 1.4142135623730951 {
    y = y / 2.0
    k = k + 1.0
  }
  while y < 0.7071067811865476 {
    y = y * 2.0
    k = k - 1.0
  }
  let z = (y - 1.0) / (y + 1.0)
  let z2 = z * z
  let mut term = z
  let mut sum = 0.0
  let mut m = 1
  while m <= 21 {
    sum = sum + term / m.to_double()
    term = term * z2
    m = m + 2
  }
  2.0 * sum + k * 0.6931471805599453
}

///|
fn pdf_exp(x : Double) -> Double {
  // 先做区间压缩再展开，避免大指数爆掉
  let mut n = 0
  let mut y = x
  while y > 1.0 {
    y = y - 1.0
    n = n + 1
  }
  while y < -1.0 {
    y = y + 1.0
    n = n - 1
  }
  let mut term = 1.0
  let mut sum = 1.0
  let mut i = 1
  while i <= 14 {
    term = term * y / i.to_double()
    sum = sum + term
    i = i + 1
  }
  let e1 = 2.718281828459045
  let mut out = sum
  let mut c = 0
  while c < n {
    out = out * e1
    c = c + 1
  }
  while c > n {
    out = out / e1
    c = c - 1
  }
  out
}

///|
/// 走 `/Pages` → `/Kids` 递归收集页对象号（M2）。深度上限 16，防坏文件成环。
fn pdf_walk_pages(
  objs : Map[Int32, PdfObj],
  id : Int32,
  depth : Int32,
  acc : Array[Int32],
) -> Unit {
  if depth > 16 || acc.length() > 64 {
    return
  }
  let node = match objs.get(id) {
    Some(o) => o
    None => return
  }
  let d = pdf_dict_of(node)
  if pdf_dict_name(d, "Type") == "Page" {
    acc.push(id)
    return
  }
  match d.get("Kids") {
    Some(PdfArr(kids)) =>
      for k in kids {
        match k {
          PdfRef(kid) => pdf_walk_pages(objs, kid, depth + 1, acc)
          _ => ()
        }
      }
    _ => ()
  }
}

///|
/// 带 `/Rotate` 继承的页树遍历（M7）：`/Rotate` 是可继承属性，最近祖先生效、子节点覆盖，
/// 不做角度相加。`inherited` 初值给 -1 表示祖先未设置。
fn pdf_walk_pages_rot(
  objs : Map[Int32, PdfObj],
  id : Int32,
  depth : Int32,
  inherited : Int32,
  ids : Array[Int32],
  rots : Array[Int32],
) -> Unit {
  if depth > 16 || ids.length() > 64 {
    return
  }
  let node = match objs.get(id) {
    Some(o) => o
    None => return
  }
  let d = pdf_dict_of(node)
  let mut rot = inherited
  if d.contains("Rotate") {
    rot = pdf_dict_int(d, "Rotate")
  }
  if pdf_dict_name(d, "Type") == "Page" {
    ids.push(id)
    rots.push(rot)
    return
  }
  match d.get("Kids") {
    Some(PdfArr(kids)) =>
      for k in kids {
        match k {
          PdfRef(kid) =>
            pdf_walk_pages_rot(objs, kid, depth + 1, rot, ids, rots)
          _ => ()
        }
      }
    _ => ()
  }
}

///|
/// 页对象号 + 该页生效的 `/Rotate`（已沿父链继承）。
fn pdf_page_ids_rot(
  objs : Map[Int32, PdfObj],
  order : Array[Int32],
) -> (Array[Int32], Array[Int32]) {
  let mut catalog_id = 0
  for id in order {
    match objs.get(id) {
      Some(o) =>
        if pdf_dict_name(pdf_dict_of(o), "Type") == "Catalog" {
          catalog_id = id
        }
      None => ()
    }
  }
  let ids : Array[Int32] = []
  let rots : Array[Int32] = []
  if catalog_id != 0 {
    match objs.get(catalog_id) {
      Some(c) =>
        match pdf_dict_of(c).get("Pages") {
          Some(PdfRef(pid)) => pdf_walk_pages_rot(objs, pid, 0, -1, ids, rots)
          _ => ()
        }
      None => ()
    }
  }
  if ids.length() > 0 {
    return (ids, rots)
  }
  for id in order {
    match objs.get(id) {
      Some(o) =>
        if pdf_dict_name(pdf_dict_of(o), "Type") == "Page" {
          ids.push(id)
          rots.push(pdf_dict_int(pdf_dict_of(o), "Rotate"))
        }
      None => ()
    }
  }
  (ids, rots)
}

///|
/// 页对象号列表：优先页树（Catalog → Pages → Kids），拿不到才退回按对象顺序扫 `/Type /Page`。
fn pdf_page_ids(
  objs : Map[Int32, PdfObj],
  order : Array[Int32],
) -> Array[Int32] {
  let mut catalog_id = 0
  for id in order {
    match objs.get(id) {
      Some(o) =>
        if pdf_dict_name(pdf_dict_of(o), "Type") == "Catalog" {
          catalog_id = id
        }
      None => ()
    }
  }
  let acc : Array[Int32] = []
  if catalog_id != 0 {
    match objs.get(catalog_id) {
      Some(c) =>
        match pdf_dict_of(c).get("Pages") {
          Some(PdfRef(pid)) => pdf_walk_pages(objs, pid, 0, acc)
          _ => ()
        }
      None => ()
    }
  }
  if acc.length() > 0 {
    return acc
  }
  let seen : Array[Int32] = []
  for id in order {
    if seen.contains(id) {
      continue
    }
    seen.push(id)
    match objs.get(id) {
      Some(o) =>
        if pdf_dict_name(pdf_dict_of(o), "Type") == "Page" {
          acc.push(id)
        }
      None => ()
    }
  }
  acc
}

///|
/// 口令字符串 → UTF-8 字节（PDF 加密口令按字节处理，中文口令也能传）。
pub fn pdf_password_bytes(pw : String) -> Bytes {
  @encoding/utf8.encode(pw)
}

///|

///|
/// 页对象个数。有页树时按 `/Kids` 计，否则退回扫 `/Type /Page`。
pub fn pdf_page_count(data : Bytes) -> Int32 {
  pdf_page_count_pw(data, Bytes::make(0, b'\x00'))
}

///|
/// 带口令的页数（加密 PDF 用）。
pub fn pdf_page_count_pw(data : Bytes, pw : Bytes) -> Int32 {
  let (objs, order) = pdf_scan_objects(data, pw) catch { _ => return 0 }
  pdf_page_ids(objs, order).length()
}

///|
/// 一页里面积最大的图像 XObject（M2：走 `/Resources /XObject` 精确归属）。
fn pdf_page_image_of(
  objs : Map[Int32, PdfObj],
  page_id : Int32,
  page_no : Int32,
  rot : Int32,
) -> PdfPageImage? raise @types.LoadError {
  let page = pdf_dict_of(pdf_lookup(objs, PdfRef(page_id)))
  let res = match page.get("Resources") {
    Some(r) => pdf_dict_of(pdf_lookup(objs, r))
    None => Map([])
  }
  let xo = match res.get("XObject") {
    Some(x) => pdf_dict_of(pdf_lookup(objs, x))
    None => Map([])
  }
  let mut best : PdfObj = PdfNull
  let mut best_area = 0
  for (_, v) in xo {
    let o = pdf_lookup(objs, v)
    if pdf_is_image_stream(o) {
      let d = pdf_dict_of(o)
      let area = pdf_dict_int(d, "Width") * pdf_dict_int(d, "Height")
      if area > best_area {
        best_area = area
        best = o
      }
    }
  }
  match best {
    PdfStream(_, _) => {
      let im = pdf_decode_image_masked(objs, best, page_no)
      Some(pdf_rotate_image(im, rot))
    }
    _ => {
      // 整页只有内联图像（LaTeX/ps2pdf 常见）时不能返回「本页无图」
      let inlines = pdf_inline_images_of(objs, page_id, page_no, rot)
      if inlines.length() > 0 {
        Some(inlines[0])
      } else {
        None
      }
    }
  }
}

///|
/// 内联图像（`BI … ID … EI`）的键缩写展开。PDF 规范表 92：/W /H /BPC /CS /F /DP /D /IM /I。
fn pdf_inline_key(k : String) -> String {
  if k == "W" {
    "Width"
  } else if k == "H" {
    "Height"
  } else if k == "BPC" {
    "BitsPerComponent"
  } else if k == "CS" {
    "ColorSpace"
  } else if k == "F" {
    "Filter"
  } else if k == "DP" {
    "DecodeParms"
  } else if k == "D" {
    "Decode"
  } else if k == "IM" {
    "ImageMask"
  } else if k == "I" {
    "Interpolate"
  } else if k == "L" {
    "Length"
  } else {
    k
  }
}

///|
/// 内联图像里的色彩空间是缩写（/G /RGB /CMYK /I）。名字直接换成全称，
/// 数组（`[/I /RGB 3 <…>]`、`[/Separation …]`）统一报不支持——内联图像几乎不用这些。
fn pdf_inline_cs(v : PdfObj) -> PdfObj raise @types.LoadError {
  match v {
    PdfName(n) =>
      if n == "G" || n == "DeviceGray" {
        PdfName("DeviceGray")
      } else if n == "RGB" || n == "DeviceRGB" {
        PdfName("DeviceRGB")
      } else if n == "CMYK" || n == "DeviceCMYK" {
        PdfName("DeviceCMYK")
      } else {
        PdfName(n)
      }
    PdfArr(_) =>
      raise @types.LoadError::UnsupportedFormat(
        "PDF：内联图像 /CS 数组形式（Indexed / ICCBased / Separation）暂不支持",
      )
    other => other
  }
}

///|
fn pdf_decode_inline_image(
  objs : Map[Int32, PdfObj],
  d : Map[String, PdfObj],
  payload : Bytes,
  page : Int32,
) -> PdfPageImage raise @types.LoadError {
  let w = pdf_dict_int(d, "Width")
  let h = pdf_dict_int(d, "Height")
  if w <= 0 || h <= 0 {
    raise @types.LoadError::DecodeFailed(
      "PDF：内联图像尺寸无效（\{w}x\{h}），缺少 /W 或 /H",
    )
  }
  if pdf_dict_int(d, "ImageMask") > 0 {
    raise @types.LoadError::UnsupportedFormat(
      "PDF：内联图像 /IM（stencil 蒙版）暂不支持",
    )
  }
  pdf_decode_image_core(objs, d, payload, page)
}

///|
/// 页内容流解码（只认内容流会用到的滤镜：Flate / LZW / ASCII85 / ASCIIHex / RunLength）。
/// 遇到别的滤镜就返回空——内容流解不开不该让整份 PDF 读图失败。
fn pdf_content_stream_bytes(o : PdfObj) -> Bytes raise @types.LoadError {
  let empty = Bytes::make(0, b'\x00')
  match o {
    PdfStream(d, payload0) => {
      let mut payload = payload0
      let filters = pdf_filter_names(d)
      for i in 0..<filters.length() {
        let f = filters[i]
        let parms = pdf_parms_at(d, i)
        if f == "FlateDecode" || f == "Fl" {
          payload = @util.zlib_inflate(payload)
        } else if f == "ASCII85Decode" || f == "A85" {
          payload = pdf_ascii85_decode(payload)
        } else if f == "LZWDecode" || f == "LZW" {
          let early = pdf_dict_int(parms, "EarlyChange")
          payload = pdf_lzw_decode(payload, if early >= 0 { early } else { 1 })
        } else if f == "ASCIIHexDecode" || f == "AHx" {
          payload = pdf_asciihex_decode(payload)
        } else if f == "RunLengthDecode" || f == "RL" {
          payload = pdf_runlength_decode(payload)
        } else if f != "" {
          return empty
        }
      }
      payload
    }
    _ => empty
  }
}

///|
/// 一页的内容流字节：`/Contents` 可能是单个流，也可能是流数组（规范要求按顺序拼接，段间补空白）。
fn pdf_page_content_bytes(objs : Map[Int32, PdfObj], page_id : Int32) -> Bytes {
  let page = pdf_dict_of(pdf_lookup(objs, PdfRef(page_id)))
  match page.get("Contents") {
    Some(c) =>
      match pdf_lookup(objs, c) {
        PdfArr(items) => {
          let out : Array[Byte] = []
          for it in items {
            let part = pdf_content_stream_bytes(pdf_lookup(objs, it)) catch {
              _ => Bytes::make(0, b'\x00')
            }
            for b in part {
              out.push(b)
            }
            out.push(b'\x0A')
          }
          Bytes::from_array(out)
        }
        other =>
          pdf_content_stream_bytes(other) catch {
            _ => Bytes::make(0, b'\x00')
          }
      }
    None => Bytes::make(0, b'\x00')
  }
}

///|
/// 从内容流的 `BI` 之后开始解析一张内联图像，返回 `(图像, 下一个扫描位置)`。
/// 单独成函数是为了「一张坏图不拖垮整页」——调用方用 catch 跳过它继续往后扫。
fn pdf_inline_one_at(
  content : Bytes,
  from : Int32,
  objs : Map[Int32, PdfObj],
  page_no : Int32,
  rot : Int32,
) -> (PdfPageImage, Int32) raise @types.LoadError {
  let n = content.length()
  let map : Map[String, PdfObj] = Map([])
  let mut p = from
  let mut saw_id = false
  while !saw_id && p < n {
    p = pdf_skip(content, p)
    if p + 1 < n &&
      content[p].to_int() == 73 &&
      content[p + 1].to_int() == 68 &&
      (p + 2 >= n || pdf_ws(content[p + 2].to_int())) {
      saw_id = true
      p = p + 2
    } else {
      let (k, ka) = pdf_parse_name(content, p)
      let (v, va) = pdf_parse_item(content, ka, 0)
      let key = pdf_inline_key(k)
      map.set(key, if key == "ColorSpace" { pdf_inline_cs(v) } else { v })
      p = va
    }
  }
  if !saw_id {
    raise @types.LoadError::DecodeFailed("PDF：内联图像缺 ID 分隔符")
  }
  // ID 后恰好一个空白
  if p < n && pdf_ws(content[p].to_int()) {
    p = p + 1
  }
  let start = p
  let mut q = p
  let mut end = n
  while q + 1 < n {
    if content[q].to_int() == 69 &&
      content[q + 1].to_int() == 73 &&
      q > start &&
      pdf_ws(content[q - 1].to_int()) &&
      (
        q + 2 >= n ||
        pdf_ws(content[q + 2].to_int()) ||
        pdf_delim(content[q + 2].to_int())
      ) {
      end = q
      break
    }
    q = q + 1
  }
  let mut payload_end = end
  if payload_end > start && pdf_ws(content[payload_end - 1].to_int()) {
    payload_end = payload_end - 1
  }
  let payload = content[start:payload_end].to_owned()
  let im = pdf_decode_inline_image(objs, map, payload, page_no)
  let next = if end + 2 <= n { end + 2 } else { n }
  (pdf_rotate_image(im, rot), next)
}

///|
/// 扫一页内容流里的内联图像，按出现顺序返回。
///
/// 定位规则（规范 + 现实折中）：`BI` 是一个完整词；`ID` 之后**恰好一个**空白字节就是
/// 数据起点；结尾 `EI` 必须前接空白、后接空白或分隔符。二进制数据里碰巧出现 `EI`
/// 的极端文件会被切错，但这类文件本来就不能用无滤镜内联（producer 会用 ASCIIHex/Flate）。
/// 单张图解析失败（伪 `BI`、坏参数、解不出）只跳过它，不放弃整页。
fn pdf_inline_images_of(
  objs : Map[Int32, PdfObj],
  page_id : Int32,
  page_no : Int32,
  rot : Int32,
) -> Array[PdfPageImage] {
  let content = pdf_page_content_bytes(objs, page_id)
  let n = content.length()
  let out : Array[PdfPageImage] = []
  let mut pos = 0
  while pos < n {
    pos = pdf_skip(content, pos)
    if pos >= n {
      break
    }
    // 读一个词（遇到分隔符就停）
    let mut e = pos
    while e < n &&
          !pdf_ws(content[e].to_int()) &&
          !pdf_delim(content[e].to_int()) {
      e = e + 1
    }
    let word = pdf_ascii(content[pos:e].to_owned())
    if word == "BI" {
      let mut next = e
      let im = try {
        let (img, after) = pdf_inline_one_at(content, e, objs, page_no, rot)
        next = after
        Some(img)
      } catch {
        _ => None
      }
      match im {
        Some(img) => out.push(img)
        None => ()
      }
      pos = if next > pos { next } else { e }
      if pos <= e {
        pos = e + 1
      }
    } else if e <= pos {
      pos = pos + 1
    } else {
      pos = e
    }
  }
  out
}

///|
/// 一页里的所有图像 XObject，按面积从大到小（M7：扫描件拼页、一页多图）。
fn pdf_page_images_all_of(
  objs : Map[Int32, PdfObj],
  page_id : Int32,
  page_no : Int32,
  rot : Int32,
) -> Array[PdfPageImage] raise @types.LoadError {
  let page = pdf_dict_of(pdf_lookup(objs, PdfRef(page_id)))
  let res = match page.get("Resources") {
    Some(r) => pdf_dict_of(pdf_lookup(objs, r))
    None => Map([])
  }
  let xo = match res.get("XObject") {
    Some(x) => pdf_dict_of(pdf_lookup(objs, x))
    None => Map([])
  }
  let found : Array[PdfObj] = []
  let areas : Array[Int32] = []
  for (_, v) in xo {
    let o = pdf_lookup(objs, v)
    if pdf_is_image_stream(o) {
      let d = pdf_dict_of(o)
      found.push(o)
      areas.push(pdf_dict_int(d, "Width") * pdf_dict_int(d, "Height"))
    }
  }
  let n = found.length()
  for i in 0..<n {
    for j in 0..<(n - 1 - i) {
      if areas[j] < areas[j + 1] {
        let to = found[j]
        found[j] = found[j + 1]
        found[j + 1] = to
        let ta = areas[j]
        areas[j] = areas[j + 1]
        areas[j + 1] = ta
      }
    }
  }
  let out : Array[PdfPageImage] = []
  for k in 0..<n {
    let im = pdf_decode_image_masked(objs, found[k], page_no)
    out.push(pdf_rotate_image(im, rot))
  }
  // 内联图像（BI/ID/EI）在内容流里，不在 /Resources；解不开就当这页没有，不影响 XObject
  for im in pdf_inline_images_of(objs, page_id, page_no, rot) {
    out.push(im)
  }
  out
}

///|
/// 按页树顺序出图，每页导出全部图像（M7）。
pub fn pdf_page_images_all(
  data : Bytes,
  max_pages : Int32,
) -> Array[PdfPageImage] raise @types.LoadError {
  pdf_page_images_all_pw(data, max_pages, Bytes::make(0, b'\x00'))
}

///|
pub fn pdf_page_images_all_pw(
  data : Bytes,
  max_pages : Int32,
  pw : Bytes,
) -> Array[PdfPageImage] raise @types.LoadError {
  let (objs, order) = pdf_scan_objects(data, pw)
  let (ids, rots) = pdf_page_ids_rot(objs, order)
  let limit = if max_pages <= 0 { 10 } else { max_pages }
  let out : Array[PdfPageImage] = []
  let mut n = 0
  for i in 0..<ids.length() {
    if n >= limit {
      break
    }
    n = n + 1
    for im in pdf_page_images_all_of(objs, ids[i], n, rots[i]) {
      out.push(im)
    }
  }
  out
}

///|
/// 按页树顺序出图（M2）：每页取 `/Resources /XObject` 里面积最大的图像。
/// 拿不到页树时返回空数组，调用方可以退回 `pdf_page_images`。
pub fn pdf_page_images_by_tree(
  data : Bytes,
  max_pages : Int32,
) -> Array[PdfPageImage] raise @types.LoadError {
  pdf_page_images_by_tree_pw(data, max_pages, Bytes::make(0, b'\x00'))
}

///|
pub fn pdf_page_images_by_tree_pw(
  data : Bytes,
  max_pages : Int32,
  pw : Bytes,
) -> Array[PdfPageImage] raise @types.LoadError {
  let (objs, order) = pdf_scan_objects(data, pw)
  let (ids, rots) = pdf_page_ids_rot(objs, order)
  let limit = if max_pages <= 0 { 10 } else { max_pages }
  let out : Array[PdfPageImage] = []
  let mut n = 0
  for i in 0..<ids.length() {
    if n >= limit {
      break
    }
    n = n + 1
    match pdf_page_image_of(objs, ids[i], n, rots[i]) {
      Some(im) => out.push(im)
      None => ()
    }
  }
  out
}

///|
/// 图像 XObject 的个数（按对象出现顺序计），给调用方判断是否值得解。
pub fn pdf_image_count(data : Bytes) -> Int32 {
  pdf_image_count_pw(data, Bytes::make(0, b'\x00'))
}

///|
pub fn pdf_image_count_pw(data : Bytes, pw : Bytes) -> Int32 {
  let (objs, order) = pdf_scan_objects(data, pw) catch { _ => return 0 }
  let mut count = 0
  for id in order {
    match objs.get(id) {
      Some(o) => if pdf_is_image_stream(o) { count = count + 1 }
      None => ()
    }
  }
  count
}

///|
/// 把 PDF 里的图像 XObject 按出现顺序解成 `Image`，最多 10 张（S38 roadmap 口径）。
///
/// 扫描件 PDF 一页一张图，出现顺序与页码一致；图文混排的文档可能错位，
/// 需要精确页归属时再走页树（M2）。
pub fn pdf_page_images(
  data : Bytes,
) -> Array[PdfPageImage] raise @types.LoadError {
  pdf_page_images_limited(data, 10)
}

///|
pub fn pdf_page_images_limited(
  data : Bytes,
  max_pages : Int32,
) -> Array[PdfPageImage] raise @types.LoadError {
  pdf_page_images_limited_pw(data, max_pages, Bytes::make(0, b'\x00'))
}

///|
pub fn pdf_page_images_limited_pw(
  data : Bytes,
  max_pages : Int32,
  pw : Bytes,
) -> Array[PdfPageImage] raise @types.LoadError {
  let (objs, order) = pdf_scan_objects(data, pw)
  let limit = if max_pages <= 0 { 10 } else { max_pages }
  let out : Array[PdfPageImage] = []
  for id in order {
    if out.length() >= limit {
      break
    }
    match objs.get(id) {
      Some(o) =>
        if pdf_is_image_stream(o) {
          out.push(pdf_decode_image_masked(objs, o, out.length() + 1))
        }
      None => ()
    }
  }
  out
}

///|
let pdf_ccitt_white_codes : Array[(Int32, Int32, Int32)] = [
  (53, 8, 0),
  (7, 6, 1),
  (7, 4, 2),
  (8, 4, 3),
  (11, 4, 4),
  (12, 4, 5),
  (14, 4, 6),
  (15, 4, 7),
  (19, 5, 8),
  (20, 5, 9),
  (7, 5, 10),
  (8, 5, 11),
  (8, 6, 12),
  (3, 6, 13),
  (52, 6, 14),
  (53, 6, 15),
  (42, 6, 16),
  (43, 6, 17),
  (39, 7, 18),
  (12, 7, 19),
  (8, 7, 20),
  (23, 7, 21),
  (3, 7, 22),
  (4, 7, 23),
  (40, 7, 24),
  (43, 7, 25),
  (19, 7, 26),
  (36, 7, 27),
  (24, 7, 28),
  (2, 8, 29),
  (3, 8, 30),
  (26, 8, 31),
  (27, 8, 32),
  (18, 8, 33),
  (19, 8, 34),
  (20, 8, 35),
  (21, 8, 36),
  (22, 8, 37),
  (23, 8, 38),
  (40, 8, 39),
  (41, 8, 40),
  (42, 8, 41),
  (43, 8, 42),
  (44, 8, 43),
  (45, 8, 44),
  (4, 8, 45),
  (5, 8, 46),
  (10, 8, 47),
  (11, 8, 48),
  (82, 8, 49),
  (83, 8, 50),
  (84, 8, 51),
  (85, 8, 52),
  (36, 8, 53),
  (37, 8, 54),
  (88, 8, 55),
  (89, 8, 56),
  (90, 8, 57),
  (91, 8, 58),
  (74, 8, 59),
  (75, 8, 60),
  (50, 8, 61),
  (51, 8, 62),
  (52, 8, 63),
  (27, 5, 64),
  (18, 5, 128),
  (23, 6, 192),
  (55, 7, 256),
  (54, 8, 320),
  (55, 8, 384),
  (100, 8, 448),
  (101, 8, 512),
  (104, 8, 576),
  (103, 8, 640),
  (204, 9, 704),
  (205, 9, 768),
  (210, 9, 832),
  (211, 9, 896),
  (212, 9, 960),
  (213, 9, 1024),
  (214, 9, 1088),
  (215, 9, 1152),
  (216, 9, 1216),
  (217, 9, 1280),
  (218, 9, 1344),
  (219, 9, 1408),
  (152, 9, 1472),
  (153, 9, 1536),
  (154, 9, 1600),
  (24, 6, 1664),
  (155, 9, 1728),
]

///|
let pdf_ccitt_black_codes : Array[(Int32, Int32, Int32)] = [
  (55, 10, 0),
  (2, 3, 1),
  (3, 2, 2),
  (2, 2, 3),
  (3, 3, 4),
  (3, 4, 5),
  (2, 4, 6),
  (3, 5, 7),
  (5, 6, 8),
  (4, 6, 9),
  (4, 7, 10),
  (5, 7, 11),
  (7, 7, 12),
  (4, 8, 13),
  (7, 8, 14),
  (24, 9, 15),
  (23, 10, 16),
  (24, 10, 17),
  (8, 10, 18),
  (103, 11, 19),
  (104, 11, 20),
  (108, 11, 21),
  (55, 11, 22),
  (40, 11, 23),
  (23, 11, 24),
  (24, 11, 25),
  (202, 12, 26),
  (203, 12, 27),
  (204, 12, 28),
  (205, 12, 29),
  (104, 12, 30),
  (105, 12, 31),
  (106, 12, 32),
  (107, 12, 33),
  (210, 12, 34),
  (211, 12, 35),
  (212, 12, 36),
  (213, 12, 37),
  (214, 12, 38),
  (215, 12, 39),
  (108, 12, 40),
  (109, 12, 41),
  (218, 12, 42),
  (219, 12, 43),
  (84, 12, 44),
  (85, 12, 45),
  (86, 12, 46),
  (87, 12, 47),
  (100, 12, 48),
  (101, 12, 49),
  (82, 12, 50),
  (83, 12, 51),
  (36, 12, 52),
  (55, 12, 53),
  (56, 12, 54),
  (39, 12, 55),
  (40, 12, 56),
  (88, 12, 57),
  (89, 12, 58),
  (43, 12, 59),
  (44, 12, 60),
  (90, 12, 61),
  (102, 12, 62),
  (103, 12, 63),
  (15, 10, 64),
  (200, 12, 128),
  (201, 12, 192),
  (91, 12, 256),
  (51, 12, 320),
  (52, 12, 384),
  (53, 12, 448),
  (108, 13, 512),
  (109, 13, 576),
  (74, 13, 640),
  (75, 13, 704),
  (76, 13, 768),
  (77, 13, 832),
  (114, 13, 896),
  (115, 13, 960),
  (116, 13, 1024),
  (117, 13, 1088),
  (118, 13, 1152),
  (119, 13, 1216),
  (82, 13, 1280),
  (83, 13, 1344),
  (84, 13, 1408),
  (85, 13, 1472),
  (90, 13, 1536),
  (91, 13, 1600),
  (100, 13, 1664),
  (101, 13, 1728),
]

///|
let pdf_ccitt_ext_codes : Array[(Int32, Int32, Int32)] = [
  (8, 11, 1792),
  (12, 11, 1856),
  (13, 11, 1920),
  (18, 12, 1984),
  (19, 12, 2048),
  (20, 12, 2112),
  (21, 12, 2176),
  (22, 12, 2240),
  (23, 12, 2304),
  (28, 12, 2368),
  (29, 12, 2432),
  (30, 12, 2496),
  (31, 12, 2560),
]

// ===== CCITT Group 3/4（/CCITTFaxDecode）=====

///|
/// 读一位；越界返回 -1。`st[0]` 是位偏移。
fn pdf_ccitt_bit(src : Bytes, st : Array[Int32]) -> Int32 {
  let p = st[0]
  if p >= src.length() * 8 {
    return -1
  }
  let v = (src[p / 8].to_int() >> (7 - p % 8)) & 1
  st[0] = p + 1
  v
}

///|
/// 按码长查表解一个 Huffman 码，返回 run 长度（-1 表示流损坏）。
fn pdf_ccitt_code(
  tbl : Array[Map[Int32, Int32]],
  src : Bytes,
  st : Array[Int32],
) -> Int32 {
  let mut code = 0
  let mut len = 0
  while len < 14 {
    let b = pdf_ccitt_bit(src, st)
    if b < 0 {
      return -1
    }
    code = (code << 1) | b
    len = len + 1
    if len >= 2 {
      match tbl[len].get(code) {
        Some(r) => return r
        None => ()
      }
    }
  }
  -1
}

///|
/// 解一个 run：makeup（>=64）可连续多个，最后以 terminating（<64）收尾。
fn pdf_ccitt_run(
  tbl : Array[Map[Int32, Int32]],
  src : Bytes,
  st : Array[Int32],
) -> Int32 {
  let mut total = 0
  let mut done = false
  while !done {
    let r = pdf_ccitt_code(tbl, src, st)
    if r < 0 {
      return -1
    }
    total = total + r
    if r < 64 {
      done = true
    }
  }
  total
}

///|
/// 码表按码长建查找表（白/黑各一份，扩展 makeup 两边共用）。
fn pdf_ccitt_tables() -> (Array[Map[Int32, Int32]], Array[Map[Int32, Int32]]) {
  let w : Array[Map[Int32, Int32]] = []
  let b : Array[Map[Int32, Int32]] = []
  for _ in 0..<17 {
    w.push(Map([]))
    b.push(Map([]))
  }
  for (c, l, r) in pdf_ccitt_white_codes {
    w[l].set(c, r)
  }
  for (c, l, r) in pdf_ccitt_black_codes {
    b[l].set(c, r)
  }
  for (c, l, r) in pdf_ccitt_ext_codes {
    w[l].set(c, r)
    b[l].set(c, r)
  }
  (w, b)
}

///|
/// 取参考行某像素（1 = 白，0 = 黑）。
fn pdf_ccitt_pbit(row : Array[Byte], x : Int32) -> Int32 {
  (row[x / 8].to_int() >> (7 - x % 8)) & 1
}

///|
/// 按笔色填 `[s, e)`：笔色为白才置 1，黑保持 0（行缓冲预置 0）。
fn pdf_ccitt_row_fill(
  row : Array[Byte],
  s : Int32,
  e : Int32,
  pen_white : Bool,
  width : Int32,
) -> Unit {
  if pen_white {
    let mut ee = e
    if ee > width {
      ee = width
    }
    let mut x = s
    if x < 0 {
      x = 0
    }
    while x < ee {
      row[x / 8] = (row[x / 8].to_int() | (128 >> (x % 8))).to_byte()
      x = x + 1
    }
  }
}

///|
/// 参考行上找 b1 / b2：行首 a0 视为 -1 处白像素，跳过白段（b2 再跳黑段）；
/// 行内按笔色跳过「反色段 + 同色段」（b2 再跳一段反色）。
fn pdf_ccitt_find_b(
  prev : Array[Byte],
  wi : Int32,
  at_start : Bool,
  pen_white : Bool,
  width : Int32,
  has_prev : Bool,
  want_b2 : Bool,
) -> Int32 {
  if !has_prev {
    return width
  }
  let mut i = wi
  if at_start {
    while i < width && pdf_ccitt_pbit(prev, i) == 1 {
      i = i + 1
    }
    if want_b2 {
      while i < width && pdf_ccitt_pbit(prev, i) == 0 {
        i = i + 1
      }
    }
    return i
  }
  let opp = if pen_white { 0 } else { 1 }
  let same = if pen_white { 1 } else { 0 }
  while i < width && pdf_ccitt_pbit(prev, i) == opp {
    i = i + 1
  }
  while i < width && pdf_ccitt_pbit(prev, i) == same {
    i = i + 1
  }
  if want_b2 {
    while i < width && pdf_ccitt_pbit(prev, i) == opp {
      i = i + 1
    }
  }
  i
}

///|
/// G3 一维行：白黑 run 交替，笔色随 run 切换（码表跟着切）。
fn pdf_ccitt_line_1d(
  tw : Array[Map[Int32, Int32]],
  tb : Array[Map[Int32, Int32]],
  src : Bytes,
  st : Array[Int32],
  width : Int32,
  row : Array[Byte],
) -> Bool {
  let mut x = 0
  let mut pen_white = true
  let mut gcount = 0
  while x < width {
    let t = if pen_white { tw } else { tb }
    let r = pdf_ccitt_run(t, src, st)
    if r < 0 {
      return false
    }
    if x + r > width {
      return false
    }
    pdf_ccitt_row_fill(row, x, x + r, pen_white, width)
    x = x + r
    pen_white = !pen_white
    gcount = gcount + 1
    if gcount > width * 2 + 16 {
      return false
    }
  }
  true
}

///|
/// 跳过 G3 的 EOL（≥11 个 0 后跟 1，共 12 位）；不是 EOL 时回退位偏移。
fn pdf_ccitt_skip_eol(src : Bytes, st : Array[Int32]) -> Bool {
  let save = st[0]
  let mut zeros = 0
  let mut scanning = true
  while scanning {
    let b = pdf_ccitt_bit(src, st)
    if b < 0 {
      st[0] = save
      return false
    }
    if b == 0 {
      zeros = zeros + 1
    } else {
      scanning = false
    }
  }
  if zeros >= 11 {
    return true
  }
  st[0] = save
  false
}

///|
/// G4（T.6）二维行：V/H/P 三种模式，参考上一行的像素。
fn pdf_ccitt_g4_row(
  tw : Array[Map[Int32, Int32]],
  tb : Array[Map[Int32, Int32]],
  src : Bytes,
  st : Array[Int32],
  width : Int32,
  prev : Array[Byte],
  curr : Array[Byte],
  has_prev : Bool,
) -> Bool {
  let mut wi = 0
  let mut pen_white = true
  let mut at_start = true
  while wi < width {
    let mut code = 0
    let mut len = 0
    let mut mode = -100
    while len < 7 && mode == -100 {
      let b = pdf_ccitt_bit(src, st)
      if b < 0 {
        return false
      }
      code = (code << 1) | b
      len = len + 1
      if len == 1 && code == 1 {
        mode = 0
      } else if len == 3 {
        if code == 3 {
          mode = 1
        } else if code == 2 {
          mode = -1
        } else if code == 1 {
          mode = 100
        }
      } else if len == 4 && code == 1 {
        mode = 101
      } else if len == 6 {
        if code == 3 {
          mode = 2
        } else if code == 2 {
          mode = -2
        }
      } else if len == 7 {
        if code == 3 {
          mode = 3
        } else if code == 2 {
          mode = -3
        }
      }
    }
    if mode == -100 {
      return false
    }
    if mode == 101 {
      let b2 = pdf_ccitt_find_b(
        prev, wi, at_start, pen_white, width, has_prev, true,
      )
      if b2 < wi || b2 > width {
        return false
      }
      pdf_ccitt_row_fill(curr, wi, b2, pen_white, width)
      wi = b2
    } else if mode == 100 {
      let t1 = if pen_white { tw } else { tb }
      let r1 = pdf_ccitt_run(t1, src, st)
      if r1 < 0 || wi + r1 > width {
        return false
      }
      pdf_ccitt_row_fill(curr, wi, wi + r1, pen_white, width)
      wi = wi + r1
      pen_white = !pen_white
      let t2 = if pen_white { tw } else { tb }
      let r2 = pdf_ccitt_run(t2, src, st)
      if r2 < 0 || wi + r2 > width {
        return false
      }
      pdf_ccitt_row_fill(curr, wi, wi + r2, pen_white, width)
      wi = wi + r2
      pen_white = !pen_white
    } else {
      let b1 = pdf_ccitt_find_b(
        prev, wi, at_start, pen_white, width, has_prev, false,
      )
      let a1 = b1 + mode
      if a1 < wi || a1 > width {
        return false
      }
      pdf_ccitt_row_fill(curr, wi, a1, pen_white, width)
      wi = a1
      pen_white = !pen_white
    }
    at_start = false
  }
  true
}

///|
/// `/CCITTFaxDecode`：`k < 0` 走 G4（T.6），`k == 0` 走 G3 一维（带 EOL），
/// `k > 0` 走 G3 混合行（行前 tag 位：`1` = 1D、`0` = 2D，首行必须 1D）。
/// 输出 1 位打包数据（1 = 白），宽度对齐到 `out_w`，再由上层按 `/BlackIs1` 反相并展开。
fn pdf_ccitt_decode(
  raw : Bytes,
  columns : Int32,
  rows : Int32,
  k : Int32,
  black_is1 : Bool,
  out_w : Int32,
  out_h : Int32,
) -> Bytes {
  let cols = if columns > 0 { columns } else { out_w }
  let rws = if rows > 0 { rows } else { out_h }
  let rb = (cols + 7) / 8
  let ob = (out_w + 7) / 8
  let (tw, tb) = pdf_ccitt_tables()
  let st : Array[Int32] = [0]
  let out : Array[Byte] = []
  let mut prev : Array[Byte] = []
  let mut has_prev = false
  let mut r = 0
  let mut alive = true
  while r < out_h {
    let curr : Array[Byte] = []
    for _ in 0..<rb {
      curr.push(b'\x00')
    }
    if r < rws && alive {
      let ok = if k < 0 {
        pdf_ccitt_g4_row(tw, tb, raw, st, cols, prev, curr, has_prev)
      } else if k == 0 {
        let _ = pdf_ccitt_skip_eol(raw, st)
        pdf_ccitt_line_1d(tw, tb, raw, st, cols, curr)
      } else {
        // K > 0：混合行，与 TIFF `T4Options` bit0 同一套语义
        // （tag 1 = 1D、0 = 2D；首行 1D）。首行 tag 不是 1 视为坏流。
        let _ = pdf_ccitt_skip_eol(raw, st)
        let tag = pdf_ccitt_bit(raw, st)
        if r == 0 && tag != 1 {
          false
        } else if tag == 1 {
          pdf_ccitt_line_1d(tw, tb, raw, st, cols, curr)
        } else {
          pdf_ccitt_g4_row(tw, tb, raw, st, cols, prev, curr, has_prev)
        }
      }
      if !ok {
        alive = false
      }
      prev = curr
      has_prev = true
    }
    let mut x = 0
    while x < ob {
      if x < rb {
        out.push(curr[x])
      } else {
        out.push(b'\x00')
      }
      x = x + 1
    }
    r = r + 1
  }
  if black_is1 {
    let inv : Array[Byte] = []
    for b in out {
      inv.push((255 - b.to_int()).to_byte())
    }
    return Bytes::from_array(inv)
  }
  Bytes::from_array(out)
}
