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
fn pdf_scan_objects(data : Bytes) -> (Map[Int32, PdfObj], Array[Int32]) {
  let n = data.length()
  let objs : Map[Int32, PdfObj] = Map([])
  let order : Array[Int32] = []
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
    let body_start = pdf_skip(data, pos + 3)
    match pdf_parse_item_safe(data, body_start, 0) {
      Some((obj, next)) => {
        let p = pdf_skip(data, next)
        let stored = if pdf_word_at(data, p, "stream") {
          let mut payload = p + 6
          if payload < n && data[payload].to_int() == 13 {
            payload = payload + 1
          }
          if payload < n && data[payload].to_int() == 10 {
            payload = payload + 1
          }
          let len = pdf_dict_int(pdf_dict_of(obj), "Length")
          let end = if len >= 0 && payload + len <= n {
            payload + len
          } else {
            pdf_find_endstream(data, payload)
          }
          PdfStream(pdf_dict_of(obj), data[payload:end].to_owned())
        } else {
          obj
        }
        objs.set(id, stored)
        order.push(id)
        pos = next
      }
      None => pos = pos + 3
    }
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
/// `/Decode` 数组：`[1 0]`（或每通道一对）表示反向映射，按通道取反。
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
      out.push((if hi < lo { 255 - v } else { v }).to_byte())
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
  let base = pdf_first_name_of([cs[1]])
  let base_ch = if base == "DeviceGray" || base == "CalGray" {
    1
  } else if base == "DeviceRGB" {
    3
  } else {
    raise @types.LoadError::UnsupportedFormat(
      "PDF：/Indexed 只支持 DeviceGray / DeviceRGB 底（收到 /\{base}）",
    )
  }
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
  let d = pdf_dict_of(o)
  let w = pdf_dict_int(d, "Width")
  let h = pdf_dict_int(d, "Height")
  let bpc0 = pdf_dict_int(d, "BitsPerComponent")
  let bpc = if bpc0 <= 0 { 8 } else { bpc0 }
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
    Some(PdfArr(a)) =>
      if pdf_first_name_of(a) == "Indexed" {
        is_indexed = true
        channel_count = 1
      } else {
        channel_count = pdf_color_channels(pdf_first_name_of(a))
      }
    Some(PdfName(s)) =>
      if s == "Indexed" {
        is_indexed = true
        channel_count = 1
      } else {
        channel_count = pdf_color_channels(s)
      }
    _ => ()
  }
  let filters = pdf_filter_names(d)
  let mut payload = pdf_stream_payload(o)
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
    } else if f == "DCTDecode" || f == "DCT" {
      dct = Some(decode_jpeg_pure(payload))
    } else if f == "" {
      ()
    } else {
      raise @types.LoadError::UnsupportedFormat(
        "PDF：不支持的图像滤镜 /\{f}（支持 无 / Flate / LZW / ASCII85 / ASCIIHex / DCT）",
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
/// 页对象个数。有页树时按 `/Kids` 计，否则退回扫 `/Type /Page`。
pub fn pdf_page_count(data : Bytes) -> Int32 {
  let (objs, order) = pdf_scan_objects(data)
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
    _ => None
  }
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
  out
}

///|
/// 按页树顺序出图，每页导出全部图像（M7）。
pub fn pdf_page_images_all(
  data : Bytes,
  max_pages : Int32,
) -> Array[PdfPageImage] raise @types.LoadError {
  let (objs, order) = pdf_scan_objects(data)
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
  let (objs, order) = pdf_scan_objects(data)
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
  let (objs, order) = pdf_scan_objects(data)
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
  let (objs, order) = pdf_scan_objects(data)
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
