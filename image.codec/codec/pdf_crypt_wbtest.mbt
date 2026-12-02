// PDF 加密测试。

///|

///|
let pdf_crypt_hexchars : Array[String] = [
  "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
]

///|
fn pdf_crypt_hex(b : Bytes) -> String {
  let mut s = ""
  for i in 0..<b.length() {
    let v = b[i].to_int()
    s = s + pdf_crypt_hexchars[(v / 16) & 15] + pdf_crypt_hexchars[v & 15]
  }
  s
}

///|
fn pdf_crypt_hex_bytes(h : String) -> Bytes {
  let cs = @encoding/utf8.encode(h)
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < cs.length() {
    let hi = pdf_hex_val(cs[i].to_int())
    let lo = pdf_hex_val(cs[i + 1].to_int())
    out.push(((hi * 16 + lo) & 255).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
test "pdf/runlength/md5-vector" {
  let d = pdf_crypt_md5(b"abc")
  let hex = pdf_crypt_hex(d)
  if hex != "900150983cd24fb0d6963f7d28e17f72" {
    fail("MD5(abc) 不符")
  }
}

///|
test "pdf/crypt/rc4-vector" {
  let c = pdf_crypt_rc4(b"Key", b"Plaintext")
  let hex = pdf_crypt_hex(c)
  if hex != "bbf316e8d940af0ad3" {
    fail("RC4 向量不符")
  }
}

///|
test "pdf/crypt/aes-cbc-nist" {
  // NIST SP800-38A F.2.2 第一块
  let key = pdf_crypt_hex_bytes("2b7e151628aed2a6abf7158809cf4f3c")
  let iv = pdf_crypt_hex_bytes("000102030405060708090a0b0c0d0e0f")
  let ct = pdf_crypt_hex_bytes("7649abac8119b246cee98e9b12e9197d")
  let pt = @crypto.aes_cbc_decrypt(key, iv, ct) catch {
    _ => Bytes::make(0, b'\x00')
  }
  let hex = pdf_crypt_hex(pt)
  if hex != "6bc1bee22e409f96e93d7e117393172a" {
    fail("AES-CBC 向量不符: \{hex}")
  }
}

///|
test "pdf/crypt/aes128-filekey-and-objkey" {
  // 取自 PyMuPDF 生成的 AES-128 样本（_build/enc_aes128.pdf），
  // 期望值与 Python hashlib 独立算出的结果逐字节对齐。
  let o = pdf_crypt_hex_bytes(
    "566FA873EE33C797CD3B904FDADF814AFA34DF9A38F6ED41B984E2C6DA2AA6F5",
  )
  let id0 = pdf_crypt_hex_bytes("c2b4c28b020dc385c382c2a7c29cc396")
  let cfd : Map[String, PdfObj] = Map([("CFM", PdfName("AESV2"))])
  let cf : Map[String, PdfObj] = Map([("StdCF", PdfDict(cfd))])
  let d : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(4.0)),
    ("R", PdfNum(4.0)),
    ("Length", PdfNum(128.0)),
    ("P", PdfNum(-4.0)),
    ("O", PdfStr(o)),
    ("StmF", PdfName("StdCF")),
    ("CF", PdfDict(cf)),
  ])

  let info = match pdf_crypt_make(d, id0, Map([])) {
    Some(i) => i
    None => fail("AES-128 密钥派生返回 None")
  }
  let fk = pdf_crypt_hex(info.key)
  if fk != "618f841174775bfade24f0247b38f9b7" {
    fail("filekey 不符: \{fk}")
  }
  if !info.aes {
    fail("CFM/AESV2 未被识别")
  }
  let ok2 = pdf_crypt_hex(pdf_crypt_obj_key(info, 5, 0))
  if ok2 != "e39fdd39592b4f107d52a0a72cbdbb8b" {
    fail("objkey 不符: \{ok2}")
  }
  // 48 字节密文 = 16 IV + 32 密文，解出前 16 字节即原图
  let ct = pdf_crypt_hex_bytes(
    "ecdc644154c10857a869d214ec4eb6a23b5050a796b421719f15198a2b45529ba306b8a3cf595fe6b86cb942c317b81b",
  )
  let pt = pdf_crypt_hex(pdf_crypt_bytes(info, 5, 0, ct))
  if pt != "0050a0f0f0a05000204080c0c080402010101010101010101010101010101010" {
    fail("AES 解密结果不符: \{pt}")
  }
}

///|
test "pdf/decode-map-white-point" {
  // /Decode 通用区间映射：反相、原样、白点压缩、零跨度四个分支
  assert_eq(pdf_decode_map(0, 0.0, 1.0), b'\x00')
  assert_eq(pdf_decode_map(255, 0.0, 1.0), b'\xFF')
  assert_eq(pdf_decode_map(0, 1.0, 0.0), b'\xFF')
  assert_eq(pdf_decode_map(255, 1.0, 0.0), b'\x00')
  assert_eq(pdf_decode_map(128, 0.0, 0.5), b'\xFF')
  assert_eq(pdf_decode_map(64, 0.0, 0.5), b'\x80')
  assert_eq(pdf_decode_map(10, 0.0, 0.5), b'\x14')
  // hi == lo 时退化为原值，避免除零
  assert_eq(pdf_decode_map(77, 0.3, 0.3), b'M')
}

///|
test "pdf/crypt/v5-unsupported" {
  // AES-256（V5/R6）本轮不支持，必须返回状态 2 而不是静默给噪声
  let objs : Map[Int32, PdfObj] = Map([
    (
      9,
      PdfDict(
        Map([
          ("Filter", PdfName("Standard")),
          ("V", PdfNum(5.0)),
          ("R", PdfNum(6.0)),
        ]),
      ),
    ),
  ])
  let data = pdf_t_utf8(
    "%PDF-1.7\ntrailer\n<< /Encrypt 9 0 R /ID [<00112233445566778899aabbccddeeff> <00112233445566778899aabbccddeeff>] >>\n%%EOF\n",
  )
  assert_eq(pdf_apply_encryption(objs, data), 2)
}

///|
test "pdf/crypt/plain-passthrough" {
  // 没有 trailer / 没有 /Encrypt：状态 0，数据原样
  let objs : Map[Int32, PdfObj] = Map([])
  let data = pdf_t_utf8("%PDF-1.4\n1 0 obj\n<< /A 1 >>\nendobj\n%%EOF\n")
  assert_eq(pdf_apply_encryption(objs, data), 0)
}

///|
test "pdf/crypt/pad-and-rc4-edges" {
  // 口令超过 32 字节只取前 32；空口令走满填充
  assert_eq(pdf_crypt_pad_pw(Bytes::make(40, b'A')).length(), 32)
  assert_eq(pdf_crypt_pad_pw(Bytes::make(0, b'\x00')).length(), 32)
  // 空密钥时 RC4 退化为原样返回
  let d = Bytes::from_array([b'\x01', b'\x02'])
  assert_eq(pdf_crypt_rc4(Bytes::make(0, b'\x00'), d).length(), 2)
  assert_eq(pdf_crypt_rc4(Bytes::make(0, b'\x00'), d)[0].to_int(), 1)
  // /P 负数按小端写满 4 字节
  let pb = pdf_crypt_p_bytes(-4)
  assert_eq(pb.length(), 4)
  assert_eq(pb[0].to_int(), 252)
  assert_eq(pb[3].to_int(), 255)
}

///|
test "pdf/crypt/make-r2-and-guards" {
  let o = pdf_crypt_hex_bytes(
    "00112233445566778899AABBCCDDEEFF00112233445566778899AABBCCDDEEFF",
  )
  // R2：密钥固定 5 字节，不做 50 轮迭代，也不是 AES
  let d2 : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(1.0)),
    ("R", PdfNum(2.0)),
    ("O", PdfStr(o)),
    ("P", PdfNum(-4.0)),
  ])
  let i2 = match
    pdf_crypt_make(
      d2,
      pdf_crypt_hex_bytes("000102030405060708090a0b0c0d0e0f"),
      Map([]),
    ) {
    Some(i) => i
    None => fail("R2 派生返回 None")
  }
  assert_eq(i2.n, 5)
  assert_false(i2.aes)
  assert_eq(i2.key.length(), 5)

  // 缺 /O 直接拒绝
  let noO : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
  ])
  assert_true(
    match pdf_crypt_make(noO, Bytes::make(0, b'\x00'), Map([])) {
      None => true
      Some(_) => false
    },
  )

  // 密钥长度越界（>16 字节）拒绝
  let tooLong : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
    ("R", PdfNum(3.0)),
    ("Length", PdfNum(200.0)),
    ("O", PdfStr(o)),
  ])
  assert_true(
    match pdf_crypt_make(tooLong, Bytes::make(0, b'\x00'), Map([])) {
      None => true
      Some(_) => false
    },
  )

  // V4 + /StmF /Identity：流不加密，n 归零
  let idP : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(4.0)),
    ("R", PdfNum(4.0)),
    ("Length", PdfNum(128.0)),
    ("O", PdfStr(o)),
    ("StmF", PdfName("Identity")),
  ])
  let i3 = match pdf_crypt_make(idP, Bytes::make(0, b'\x00'), Map([])) {
    Some(i) => i
    None => fail("Identity 派生返回 None")
  }
  assert_eq(i3.n, 0)

  // V4 缺 /CF：默认 StdCF 查不到 → CFM 为空 → 不当 AES
  let noCF : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(4.0)),
    ("R", PdfNum(4.0)),
    ("Length", PdfNum(128.0)),
    ("O", PdfStr(o)),
  ])
  let i4 = match pdf_crypt_make(noCF, Bytes::make(0, b'\x00'), Map([])) {
    Some(i) => i
    None => fail("缺 CF 派生返回 None")
  }
  assert_false(i4.aes)
}

///|
test "pdf/crypt/bytes-edges" {
  let o = pdf_crypt_hex_bytes(
    "566FA873EE33C797CD3B904FDADF814AFA34DF9A38F6ED41B984E2C6DA2AA6F5",
  )
  let cfd : Map[String, PdfObj] = Map([("CFM", PdfName("AESV2"))])
  let cf : Map[String, PdfObj] = Map([("StdCF", PdfDict(cfd))])
  let d : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(4.0)),
    ("R", PdfNum(4.0)),
    ("Length", PdfNum(128.0)),
    ("P", PdfNum(-4.0)),
    ("O", PdfStr(o)),
    ("StmF", PdfName("StdCF")),
    ("CF", PdfDict(cf)),
  ])
  let info = match
    pdf_crypt_make(
      d,
      pdf_crypt_hex_bytes("c2b4c28b020dc385c382c2a7c29cc396"),
      Map([]),
    ) {
    Some(i) => i
    None => fail("no info")
  }
  // 空载荷原样返回；AES 载荷不足一个 IV 时返回空
  assert_eq(pdf_crypt_bytes(info, 5, 0, Bytes::make(0, b'\x00')).length(), 0)
  assert_eq(
    pdf_crypt_bytes(info, 5, 0, Bytes::from_array([b'\x01', b'\x02'])).length(),
    0,
  )
  // 48 字节里去掉尾部 16 字节填充，只剩一个可解块
  let ct = pdf_crypt_hex_bytes(
    "ecdc644154c10857a869d214ec4eb6a23b5050a796b421719f15198a2b45529ba306b8a3cf595fe6b86cb942c317b81b",
  )
  assert_eq(pdf_crypt_bytes(info, 5, 0, ct).length(), 32)
  // n == 0（Identity）时对象密钥为空
  let zero = match
    pdf_crypt_make(
      Map([
        ("Filter", PdfName("Standard")),
        ("V", PdfNum(4.0)),
        ("R", PdfNum(4.0)),
        ("O", PdfStr(o)),
        ("StmF", PdfName("Identity")),
      ]),
      Bytes::make(0, b'\x00'),
      Map([]),
    ) {
    Some(i) => i
    None => fail("identity info")
  }
  assert_eq(pdf_crypt_obj_key(zero, 5, 0).length(), 0)
}

///|
test "pdf/crypt/trailer-fallback-and-id" {
  // 没有 trailer 关键字时退回 /Type /XRef 流字典
  let xref : Map[Int32, PdfObj] = Map([])
  xref.set(
    7,
    PdfStream(
      Map([("Type", PdfName("XRef")), ("Encrypt", PdfRef(9))]),
      Bytes::make(0, b'\x00'),
    ),
  )
  xref.set(
    9,
    PdfDict(
      Map([
        ("Filter", PdfName("Standard")),
        ("V", PdfNum(5.0)),
        ("R", PdfNum(6.0)),
      ]),
    ),
  )
  let data = pdf_t_utf8("%PDF-1.7\n1 0 obj\n<</A 1>>\nendobj\n%%EOF\n")
  let t = pdf_crypt_trailer_dict(data, xref)
  assert_eq(pdf_dict_name(t, "Type"), "XRef")
  assert_eq(pdf_apply_encryption(xref, data), 2)

  // /ID 缺失、空数组、首元素非字符串都退化为空
  assert_eq(pdf_crypt_id0(Map([])).length(), 0)
  let emptyId : Map[String, PdfObj] = Map([("ID", PdfArr([]))])
  assert_eq(pdf_crypt_id0(emptyId).length(), 0)
  let numId : Map[String, PdfObj] = Map([("ID", PdfArr([PdfNum(1.0)]))])
  assert_eq(pdf_crypt_id0(numId).length(), 0)

  // /Encrypt 指向不存在的对象：视为未加密
  let noRef : Map[Int32, PdfObj] = Map([])
  let d2 = pdf_t_utf8("%PDF-1.4\ntrailer\n<< /Encrypt 12 0 R >>\n%%EOF\n")
  assert_eq(pdf_apply_encryption(noRef, d2), 0)
}

///|
test "pdf/cs-channels-indirect" {
  // /ColorSpace 为间接引用 + /ICCBased 流字典给 /N
  let objs : Map[Int32, PdfObj] = Map([])
  objs.set(6, PdfStream(Map([("N", PdfNum(3.0))]), Bytes::make(0, b'\x00')))
  let (ch, idx) = pdf_cs_channels(objs, PdfRef(6), 0)
  assert_eq(ch, 3)
  assert_false(idx)
  // /Indexed：按基色空间算通道，并标记索引色
  let indexed : Map[Int32, PdfObj] = Map([])
  indexed.set(
    8,
    PdfArr([
      PdfName("Indexed"),
      PdfName("DeviceRGB"),
      PdfNum(255.0),
      PdfStr(Bytes::make(0, b'\x00')),
    ]),
  )
  let (ch2, idx2) = pdf_cs_channels(indexed, PdfRef(8), 0)
  // 索引色每像素是 1 字节下标，调色板在 /Lookup 里
  assert_eq(ch2, 1)
  assert_true(idx2)
  // 递归深度超过上限后不再下钻，按三通道兜底
  let (ch3, _) = pdf_cs_channels(objs, PdfRef(6), 8)
  assert_eq(ch3, 3)
}

///|
test "pdf/crypt/decrypt-streams" {
  // 走通「真的把流替换成明文」的那条循环：内联 /Encrypt + R2，密钥 5 字节
  let o = pdf_crypt_hex_bytes(
    "00112233445566778899AABBCCDDEEFF00112233445566778899AABBCCDDEEFF",
  )
  let objs : Map[Int32, PdfObj] = Map([])
  objs.set(
    4,
    PdfStream(
      Map([("Type", PdfName("XObject")), ("Subtype", PdfName("Image"))]),
      Bytes::from_array([b'\x01', b'\x02', b'\x03']),
    ),
  )
  // /Type /XRef 的流必须跳过，不参与解密
  objs.set(
    5,
    PdfStream(Map([("Type", PdfName("XRef"))]), Bytes::from_array([b'\x09'])),
  )
  objs.set(
    9,
    PdfDict(
      Map([
        ("Filter", PdfName("Standard")),
        ("V", PdfNum(1.0)),
        ("R", PdfNum(2.0)),
        ("O", PdfStr(o)),
        ("P", PdfNum(-4.0)),
      ]),
    ),
  )
  let data = pdf_t_utf8(
    "%PDF-1.4\ntrailer\n<< /Encrypt 9 0 R /ID [<000102030405060708090a0b0c0d0e0f>] >>\n%%EOF\n",
  )
  assert_eq(pdf_apply_encryption(objs, data), 1)
  // 解密后的流长度不变；XRef 流保持原样
  match objs.get(4) {
    Some(PdfStream(_, p)) => assert_eq(p.length(), 3)
    _ => fail("流未被替换")
  }
  match objs.get(5) {
    Some(PdfStream(_, p)) => assert_eq(p[0].to_int(), 9)
    _ => fail("XRef 流被改了")
  }
}

///|
test "pdf/decode-map-clamp" {
  // 结果低于 0 时夹到 0，高于 255 时夹到 255
  assert_eq(pdf_decode_map(10, 0.5, 1.0), b'\x00')
  assert_eq(pdf_decode_map(250, 0.0, 0.2), b'\xFF')
}

///|
test "pdf/cs-channels-arrays" {
  let empty : Map[Int32, PdfObj] = Map([])
  // /CalGray、/CalRGB、/Lab 三个数组形态
  let (g, _) = pdf_cs_channels(empty, PdfArr([PdfName("CalGray")]), 0)
  assert_eq(g, 1)
  let (r, _) = pdf_cs_channels(empty, PdfArr([PdfName("CalRGB")]), 0)
  assert_eq(r, 3)
  let (l, _) = pdf_cs_channels(empty, PdfArr([PdfName("Lab")]), 0)
  assert_eq(l, 3)
  // [/ICCBased] 缺第二元素时按三通道兜底
  let (i, _) = pdf_cs_channels(empty, PdfArr([PdfName("ICCBased")]), 0)
  assert_eq(i, 3)
  // 未知名字按 pdf_color_channels 兜底
  let (u, _) = pdf_cs_channels(empty, PdfName("DeviceCMYK"), 0)
  assert_eq(u, 4)
}
