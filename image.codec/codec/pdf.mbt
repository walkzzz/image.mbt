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
  let im = pdf_decode_image(o, page)
  let d = pdf_dict_of(o)
  let mask_obj = match d.get("SMask") {
    Some(PdfRef(mid)) => pdf_lookup(objs, PdfRef(mid))
    Some(other) => other
    None => return im
  }
  match mask_obj {
    PdfStream(_, _) => {
      let mask = pdf_decode_image(mask_obj, page) catch { _ => return im }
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
  if bpc != 8 && bpc != 4 && bpc != 2 && bpc != 1 {
    raise @types.LoadError::UnsupportedFormat(
      "PDF：只支持 1/2/4/8 位分量（收到 \{bpc}）",
    )
  }
  let cs = pdf_dict_name(d, "ColorSpace")
  let channel_count = pdf_color_channels(cs)
  let filter = pdf_dict_name(d, "Filter")
  let raw0 = pdf_stream_payload(o)
  let raw = if filter == "FlateDecode" || filter == "Fl" {
    @util.zlib_inflate(raw0)
  } else if filter == "DCTDecode" || filter == "DCT" {
    let img = decode_jpeg_pure(raw0)
    return {
      page,
      width: img.width,
      height: img.height,
      channels: img.channels,
      data: img.data,
    }
  } else if filter == "" {
    raw0
  } else {
    raise @types.LoadError::UnsupportedFormat(
      "PDF：不支持的图像滤镜 /\{filter}（支持 无 / FlateDecode / DCTDecode）",
    )
  }
  let unpredicted = if filter == "FlateDecode" || filter == "Fl" {
    let dp = match d.get("DecodeParms") {
      Some(PdfDict(m)) => m
      _ => Map([])
    }
    let predictor = pdf_dict_int(dp, "Predictor")
    let cols0 = pdf_dict_int(dp, "Columns")
    let cols = if cols0 > 0 { cols0 } else { w }
    if predictor >= 10 {
      pdf_png_unpredict(raw, cols, channel_count, bpc)
    } else if predictor == 2 {
      pdf_tiff_unpredict(raw, cols, channel_count, bpc)
    } else {
      raw
    }
  } else {
    raw
  }
  // 1/2/4 位分量展开成 8 位（PDF 规范：样本乘以 255/(2^bpc-1)）。
  let expanded = if bpc < 8 {
    pdf_expand_bits(unpredicted, w, h, channel_count, bpc)
  } else {
    unpredicted
  }
  let ch = if channel_count == 4 { 3 } else { channel_count }
  let pixels = if channel_count == 4 {
    pdf_cmyk_to_rgb(expanded)
  } else {
    expanded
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
    PdfStream(_, _) => Some(pdf_decode_image_masked(objs, best, page_no))
    _ => None
  }
}

///|
/// 按页树顺序出图（M2）：每页取 `/Resources /XObject` 里面积最大的图像。
/// 拿不到页树时返回空数组，调用方可以退回 `pdf_page_images`。
pub fn pdf_page_images_by_tree(
  data : Bytes,
  max_pages : Int32,
) -> Array[PdfPageImage] raise @types.LoadError {
  let (objs, order) = pdf_scan_objects(data)
  let ids = pdf_page_ids(objs, order)
  let limit = if max_pages <= 0 { 10 } else { max_pages }
  let out : Array[PdfPageImage] = []
  let mut n = 0
  for pid in ids {
    if n >= limit {
      break
    }
    n = n + 1
    match pdf_page_image_of(objs, pid, n) {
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
          out.push(pdf_decode_image(o, out.length() + 1))
        }
      None => ()
    }
  }
  out
}
