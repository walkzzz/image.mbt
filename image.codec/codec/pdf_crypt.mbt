// PDF 加密支持（Standard Security Handler，R2 / R3 / R4）。
//
// 只处理「空用户密码」这一主路径：绝大多数商业 PDF 设了权限位但不设打开密码，
// 用户视角就是「不输密码也能看」。算法按 PDF 32000-1 §7.6.3.3/§7.6.3.4 实现：
// 文件密钥 = MD5(填充后的口令 ‖ /O ‖ /P ‖ /ID[0])（R>=3 再迭代 50 轮），
// 对象密钥 = MD5(文件密钥 ‖ 对象号 ‖ 代次)（AES 再拼 "sAlT"）。

///|
/// Standard Security Handler 的 32 字节填充串（PDF 32000-1 表 21）。
let pdf_crypt_pad : FixedArray[Byte] = [
  b'\x28', b'\xbf', b'\x4e', b'\x5e', b'\x4e', b'\x75', b'\x8a', b'\x41', b'\x64',
  b'\x00', b'\x4e', b'\x56', b'\xff', b'\xfa', b'\x01', b'\x08', b'\x2e', b'\x2e',
  b'\x00', b'\xb6', b'\xd0', b'\x68', b'\x3e', b'\x80', b'\x2f', b'\x0c', b'\xa9',
  b'\xfe', b'\x64', b'\x53', b'\x69', b'\x7a',
]

///|
fn pdf_crypt_fa_bytes(f : FixedArray[Byte]) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<f.length() {
    out.push(f[i])
  }
  Bytes::from_array(out)
}

///|
fn pdf_crypt_concat(a : Bytes, b : Bytes) -> Bytes {
  let out : Array[Byte] = []
  for i in 0..<a.length() {
    out.push(a[i])
  }
  for i in 0..<b.length() {
    out.push(b[i])
  }
  Bytes::from_array(out)
}

///|
fn pdf_crypt_slice(b : Bytes, from : Int32, to : Int32) -> Bytes {
  let start = if from < 0 { 0 } else { from }
  let end = if to > b.length() { b.length() } else { to }
  let out : Array[Byte] = []
  if end > start {
    for i in start..<end {
      out.push(b[i])
    }
  }
  Bytes::from_array(out)
}

///|
fn pdf_crypt_md5(b : Bytes) -> Bytes {
  let h = @crypto.MD5::new()
  h.update(b)
  pdf_crypt_fa_bytes(h.finalize())
}

///|
/// 口令补足到 32 字节：不足时接填充串，超长时只取前 32。
fn pdf_crypt_pad_pw(pw : Bytes) -> Bytes {
  let out : Array[Byte] = []
  let n = pw.length()
  let take = if n > 32 { 32 } else { n }
  for i in 0..<take {
    out.push(pw[i])
  }
  for i in take..<32 {
    out.push(pdf_crypt_pad[i])
  }
  Bytes::from_array(out)
}

///|
/// `/P` 按小端 4 字节写入（有符号值原样落字节）。
fn pdf_crypt_p_bytes(p : Int32) -> Bytes {
  let out : Array[Byte] = [
    (p & 255).to_byte(),
    ((p >> 8) & 255).to_byte(),
    ((p >> 16) & 255).to_byte(),
    ((p >> 24) & 255).to_byte(),
  ]
  Bytes::from_array(out)
}

///|
/// RC4 流密码（PDF 的 V1/V2 与 V4 `/CFM /V2` 都用它）。
fn pdf_crypt_rc4(key : Bytes, data : Bytes) -> Bytes {
  let nk = key.length()
  if nk <= 0 {
    return data
  }
  let s : Array[Int32] = []
  for i in 0..<256 {
    s.push(i)
  }
  let mut j = 0
  for i in 0..<256 {
    j = (j + s[i] + key[i % nk].to_int()) & 255
    let t = s[i]
    s[i] = s[j]
    s[j] = t
  }
  let out : Array[Byte] = []
  let mut i = 0
  let mut k = 0
  for p in 0..<data.length() {
    i = (i + 1) & 255
    k = (k + s[i]) & 255
    let t = s[i]
    s[i] = s[k]
    s[k] = t
    let idx = (s[i] + s[k]) & 255
    out.push((data[p].to_int() ^ s[idx]).to_byte())
  }
  Bytes::from_array(out)
}

///|
/// 一个已解开的口令派生出来的文件级密钥与算法参数。
priv struct PdfCryptInfo {
  key : Bytes
  n : Int32
  aes : Bool
}

///|
fn pdf_crypt_int(d : Map[String, PdfObj], key : String, dflt : Int32) -> Int32 {
  match d.get(key) {
    Some(PdfNum(v)) => v.to_int()
    _ => dflt
  }
}

///|
/// 从 `/Encrypt` 字典 + `/ID[0]` 推出空口令的文件密钥。
/// `V5`（AES-256）需要 SHA-256 迭代哈希，这里明确返回 `None`。
fn pdf_crypt_make(
  d : Map[String, PdfObj],
  id0 : Bytes,
  objs : Map[Int32, PdfObj],
) -> PdfCryptInfo? {
  let v = pdf_crypt_int(d, "V", 0)
  let r = pdf_crypt_int(d, "R", 2)
  let length_bits = pdf_crypt_int(d, "Length", 40)
  if v >= 5 || r >= 5 {
    return None
  }
  let o = match d.get("O") {
    Some(PdfStr(s)) => s
    _ => return None
  }
  let p = pdf_crypt_int(d, "P", 0)
  let n = if r == 2 { 5 } else { length_bits / 8 }
  if n <= 0 || n > 16 {
    return None
  }
  let pw = pdf_crypt_pad_pw(Bytes::make(0, b'\x00'))
  let seed = pdf_crypt_concat(
    pdf_crypt_concat(pw, o),
    pdf_crypt_concat(pdf_crypt_p_bytes(p), id0),
  )
  let mut key = pdf_crypt_md5(seed)
  if r >= 3 {
    for _ in 0..<50 {
      key = pdf_crypt_md5(pdf_crypt_slice(key, 0, n))
    }
  }
  let mut aes = false
  if v == 4 {
    let stmf = pdf_dict_name(d, "StmF")
    let cf = match d.get("CF") {
      Some(o) => pdf_dict_of(pdf_lookup(objs, o))
      _ => Map([])
    }
    if stmf == "Identity" {
      return Some({ key: Bytes::make(0, b'\x00'), n: 0, aes: false, })
    }
    let name = if stmf == "" { "StdCF" } else { stmf }
    let cfd : Map[String, PdfObj] = match cf.get(name) {
      Some(o) => pdf_dict_of(o)
      _ => Map([])
    }
    let cfm = pdf_dict_name(cfd, "CFM")
    aes = cfm == "AESV2"
  }
  Some({ key: pdf_crypt_slice(key, 0, n), n, aes, })
}

///|
/// 单个对象的密钥（AES 走 "sAlT" 变体）。
fn pdf_crypt_obj_key(info : PdfCryptInfo, num : Int32, gen : Int32) -> Bytes {
  if info.n == 0 {
    return Bytes::make(0, b'\x00')
  }
  let tail : Array[Byte] = [
    (num & 255).to_byte(),
    ((num >> 8) & 255).to_byte(),
    ((num >> 16) & 255).to_byte(),
    (gen & 255).to_byte(),
    ((gen >> 8) & 255).to_byte(),
  ]
  if info.aes {
    // 规范写的是「append sAlT and hash again」，主流实现（pypdf / pdfminer / MuPDF）
    // 都是把 4 字节直接拼在对象号/代次之后做一次 MD5，而不是对第一次结果二次哈希。
    let salt : Array[Byte] = [b'\x73', b'\x41', b'\x6c', b'\x54']
    let buf = pdf_crypt_concat(
      pdf_crypt_concat(info.key, Bytes::from_array(tail)),
      Bytes::from_array(salt),
    )
    pdf_crypt_slice(pdf_crypt_md5(buf), 0, 16)
  } else {
    let k0 = pdf_crypt_md5(pdf_crypt_concat(info.key, Bytes::from_array(tail)))
    let len = if info.n + 5 > 16 { 16 } else { info.n + 5 }
    pdf_crypt_slice(k0, 0, len)
  }
}

///|
/// 解一个对象的密文（RC4 直接流解密；AES 前 16 字节是 IV）。
fn pdf_crypt_bytes(
  info : PdfCryptInfo,
  num : Int32,
  gen : Int32,
  payload : Bytes,
) -> Bytes {
  if info.n == 0 || payload.length() == 0 {
    return payload
  }
  let k = pdf_crypt_obj_key(info, num, gen)
  if info.aes {
    if payload.length() <= 16 {
      return Bytes::make(0, b'\x00')
    }
    let iv = pdf_crypt_slice(payload, 0, 16)
    let body = pdf_crypt_slice(payload, 16, payload.length())
    let body2 = pdf_crypt_slice(body, 0, body.length() - body.length() % 16)
    @crypto.aes_cbc_decrypt(k, iv, body2) catch {
      _ => Bytes::make(0, b'\x00')
    }
  } else {
    pdf_crypt_rc4(k, payload)
  }
}

///|
/// trailer 字典：先按 `trailer` 关键字取，再退回 `/Type /XRef` 流的字典。
fn pdf_crypt_trailer_dict(
  data : Bytes,
  objs : Map[Int32, PdfObj],
) -> Map[String, PdfObj] {
  let n = data.length()
  let mut pos = n
  while pos > 0 {
    pos = pos - 1
    if pdf_word_at(data, pos, "trailer") {
      match pdf_parse_item_safe(data, pos + 7, 0) {
        Some((PdfDict(d), _)) => return d
        _ => ()
      }
    }
  }
  for (_, o) in objs {
    match o {
      PdfStream(d, _) => if pdf_dict_name(d, "Type") == "XRef" { return d }
      _ => ()
    }
  }
  Map([])
}

///|
/// 取 `/ID` 数组的第一个元素（缺失时返回空串，很多加密文件仍能解）。
fn pdf_crypt_id0(t : Map[String, PdfObj]) -> Bytes {
  match t.get("ID") {
    Some(PdfArr(a)) =>
      if a.length() > 0 {
        match a[0] {
          PdfStr(s) => s
          _ => Bytes::make(0, b'\x00')
        }
      } else {
        Bytes::make(0, b'\x00')
      }
    _ => Bytes::make(0, b'\x00')
  }
}

///|
/// 对扫描出的全部对象就地解密。
/// 返回 0 = 文件未加密；1 = 已用 Standard handler 解开；2 = 加密但本轮不支持（V5/AES-256 等）。
fn pdf_apply_encryption(objs : Map[Int32, PdfObj], data : Bytes) -> Int32 {
  let trailer = pdf_crypt_trailer_dict(data, objs)
  // `/Encrypt` 既可能是 `12 0 R`，也可能是写在 trailer 里的内联字典（PyMuPDF 就这么写）。
  let (edict, eid) : (Map[String, PdfObj], Int32) = match
    trailer.get("Encrypt") {
    Some(PdfRef(n)) =>
      match objs.get(n) {
        Some(o) => (pdf_dict_of(o), n)
        None => return 0
      }
    Some(PdfDict(d)) => (d, -1)
    _ => return 0
  }
  if pdf_dict_name(edict, "Filter") != "Standard" {
    return 2
  }
  let id0 = pdf_crypt_id0(trailer)
  let info = match pdf_crypt_make(edict, id0, objs) {
    Some(i) => i
    None => return 2
  }
  if info.n == 0 {
    return 0
  }
  for id in objs.keys() {
    if id != eid {
      match objs.get(id) {
        Some(PdfStream(d, payload)) =>
          if pdf_dict_name(d, "Type") != "XRef" {
            let plain = pdf_crypt_bytes(info, id, 0, payload)
            objs.set(id, PdfStream(d, plain))
          }
        _ => ()
      }
    }
  }
  1
}
