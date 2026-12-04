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

  let info = match pdf_crypt_make(d, id0, Map([]), Bytes::make(0, b'\x00')) {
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
test "pdf/crypt/v5-missing-keys" {
  // V5 声明了算法但缺少 /O /U /UE：M18 起按「字典损坏」=5 显式拒绝（不是「算法不支持」=2），
  // 因为换工具/换口令都救不了，调用方该直接判坏文件。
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
  assert_eq(
    pdf_apply_encryption(objs, data, Bytes::make(0, b'\x00'), Map([])),
    5,
  )
}

///|
test "pdf/crypt/plain-passthrough" {
  // 没有 trailer / 没有 /Encrypt：状态 0，数据原样
  let objs : Map[Int32, PdfObj] = Map([])
  let data = pdf_t_utf8("%PDF-1.4\n1 0 obj\n<< /A 1 >>\nendobj\n%%EOF\n")
  assert_eq(
    pdf_apply_encryption(objs, data, Bytes::make(0, b'\x00'), Map([])),
    0,
  )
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
      Bytes::make(0, b'\x00'),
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
    match
      pdf_crypt_make(
        noO,
        Bytes::make(0, b'\x00'),
        Map([]),
        Bytes::make(0, b'\x00'),
      ) {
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
    match
      pdf_crypt_make(
        tooLong,
        Bytes::make(0, b'\x00'),
        Map([]),
        Bytes::make(0, b'\x00'),
      ) {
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
  let i3 = match
    pdf_crypt_make(
      idP,
      Bytes::make(0, b'\x00'),
      Map([]),
      Bytes::make(0, b'\x00'),
    ) {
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
  let i4 = match
    pdf_crypt_make(
      noCF,
      Bytes::make(0, b'\x00'),
      Map([]),
      Bytes::make(0, b'\x00'),
    ) {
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
      Bytes::make(0, b'\x00'),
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
      Bytes::make(0, b'\x00'),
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
  // /Encrypt 从 /Type /XRef 流字典取到；V5 缺 /O /U /UE → 字典损坏(5)
  assert_eq(
    pdf_apply_encryption(xref, data, Bytes::make(0, b'\x00'), Map([])),
    5,
  )

  // /ID 缺失、空数组、首元素非字符串都退化为空
  assert_eq(pdf_crypt_id0(Map([])).length(), 0)
  let emptyId : Map[String, PdfObj] = Map([("ID", PdfArr([]))])
  assert_eq(pdf_crypt_id0(emptyId).length(), 0)
  let numId : Map[String, PdfObj] = Map([("ID", PdfArr([PdfNum(1.0)]))])
  assert_eq(pdf_crypt_id0(numId).length(), 0)

  // /Encrypt 指向不存在的对象：视为未加密
  let noRef : Map[Int32, PdfObj] = Map([])
  let d2 = pdf_t_utf8("%PDF-1.4\ntrailer\n<< /Encrypt 12 0 R >>\n%%EOF\n")
  assert_eq(
    pdf_apply_encryption(noRef, d2, Bytes::make(0, b'\x00'), Map([])),
    0,
  )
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
  let id0 = pdf_crypt_hex_bytes("000102030405060708090A0B0C0D0E0F")
  // 空口令 + R2 的 /U = RC4(MD5(pad+O+P+ID0)[:5], pad)。M18 起 /U 是「字典完整」的必要项，
  // 所以这里必须造出与 /O /P /ID 自洽的 /U，否则会先被判成字典损坏。
  let pad0 = pdf_crypt_pad_pw(Bytes::make(0, b'\x00'))
  let k0 = pdf_crypt_key_from_pad(pad0, o, -4, id0, 2, 5)
  let u = pdf_crypt_rc4(k0, pad0)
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
        ("U", PdfStr(u)),
        ("P", PdfNum(-4.0)),
      ]),
    ),
  )
  let data = pdf_t_utf8(
    "%PDF-1.4\ntrailer\n<< /Encrypt 9 0 R /ID [<000102030405060708090a0b0c0d0e0f>] >>\n%%EOF\n",
  )
  assert_eq(
    pdf_apply_encryption(objs, data, Bytes::make(0, b'\x00'), Map([])),
    1,
  )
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

///|
test "pdf/crypt/aes128-block-vector" {
  let s = pdf_crypt_aes_sbox
  let mut bad = ""
  for i in 0..<256 {
    if i >= 0 && s[i].to_int() < 0 {
      bad = bad
    }
  }
  if s[1].to_int() != 0x7c || s[0x53].to_int() != 0xed || s[0].to_int() != 0x63 {
    fail(
      "sbox: \{s[0].to_int()} \{s[1].to_int()} \{s[0x53].to_int()} \{s[2].to_int()} \{s[3].to_int()}",
    )
  }
  // FIPS-197 C.1 的密钥扩展：w4 = d6aa74fd
  let key = pdf_crypt_hex_bytes("000102030405060708090a0b0c0d0e0f")
  let rk = pdf_crypt_aes_expand(key)
  let w4 = "\{rk[16].to_int()} \{rk[17].to_int()} \{rk[18].to_int()} \{rk[19].to_int()}"
  if rk[16].to_int() != 0xd6 ||
    rk[17].to_int() != 0xaa ||
    rk[18].to_int() != 0x74 ||
    rk[19].to_int() != 0xfd {
    fail("key expand w4=\{w4}")
  }
  let pt = pdf_crypt_hex_bytes("00112233445566778899aabbccddeeff")
  let ct = pdf_crypt_aes_cbc_encrypt(key, Bytes::make(16, b'\x00'), pt)
  let got = pdf_crypt_hex(ct)
  if got != "69c4e0d86a7b0430d8cdb78070b4c55a" {
    fail("AES-128 单块不符: \{got}")
  }
}

///|
test "pdf/crypt/v5-r6-key" {
  let u = pdf_crypt_hex_bytes(
    "695EC2F18A4E80E12BE3EDCC4121347E132A252396BAE17DAAAFC69473C926A89621B5C176C9713F2A535C4968DD10B5",
  )
  let ue = pdf_crypt_hex_bytes(
    "E815A2CD9044E86BDE222DC4D880784DB7278D2452FBA1A7D6D2DF1DBB9B458C",
  )
  let objs : Map[Int32, PdfObj] = Map([])
  let cf = PdfDict(
    Map([
      (
        "StdCF",
        PdfDict(Map([("CFM", PdfName("AESV3")), ("Length", PdfNum(32.0))])),
      ),
    ]),
  )
  let d : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(5.0)),
    ("R", PdfNum(6.0)),
    ("Length", PdfNum(256.0)),
    ("P", PdfNum(-4.0)),
    ("U", PdfStr(u)),
    ("UE", PdfStr(ue)),
    ("CF", cf),
    ("StmF", PdfName("StdCF")),
    ("StrF", PdfName("StdCF")),
  ])
  // 空口令文件密钥（PDF 2.0 /R6，Algorithm 2.B 派生后 AES-256-CBC 解 /UE）
  match pdf_crypt_v5_make(d, objs, 6, Bytes::make(0, b'\x00')) {
    Some(info) => {
      assert_eq(
        pdf_crypt_hex(info.key),
        "8a882ca2871eb3ab53806ee41972d4d53b4200dd9dcf08a73382a0269003e72d",
      )
      assert_eq(info.n, 32)
      assert_eq(info.aes, true)
      assert_eq(info.aes256, true)
    }
    None => fail("v5 make = None")
  }
  // 校验盐写错时必须拒绝（/U[32..40] 换成字节，validation 哈希对不上）
  let bu : Array[Byte] = Array::make(48, b'\x00')
  for i in 0..<48 {
    bu[i] = u[i]
  }
  bu[32] = b'\x01'
  let d2 = d.copy()
  d2.set("U", PdfStr(Bytes::from_array(bu)))
  match pdf_crypt_v5_make(d2, objs, 6, Bytes::make(0, b'\x00')) {
    Some(_) => fail("篡改 validation salt 后不应通过")
    None => ()
  }
  // R5（rev <= 5）走单次 SHA-256，口令哈希与 R6 不同
  let k5 = pdf_crypt_v5_hash(
    Bytes::make(0, b'\x00'),
    pdf_crypt_slice(u, 40, 48),
    Bytes::make(0, b'\x00'),
    5,
  )
  assert_eq(k5.length(), 32)
}

///|
test "pdf/crypt/u-value-r3" {
  // Algorithm 5 的顺序：MD5(padding ‖ /ID[0]) → RC4(文件密钥) → 19 轮递增 key。
  // 常量取自 PyMuPDF 生成的 _build/enc_rc4.pdf。
  let o = pdf_crypt_hex_bytes(
    "566FA873EE33C797CD3B904FDADF814AFA34DF9A38F6ED41B984E2C6DA2AA6F5",
  )
  let id0 = pdf_crypt_hex_bytes("c2b4c28b020dc385c382c2a7c29cc396")
  let u_entry = pdf_crypt_hex_bytes(
    "ed60350cf529af61bb5f339ae0e9841128bf4e5e4e758a4164004e56fffa0108",
  )
  let d : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
    ("R", PdfNum(3.0)),
    ("Length", PdfNum(128.0)),
    ("P", PdfNum(-4.0)),
    ("O", PdfStr(o)),
    ("U", PdfStr(u_entry)),
  ])
  let empty = Bytes::make(0, b'\x00')
  let key = pdf_crypt_key_from_pad(pdf_crypt_pad_pw(empty), o, -4, id0, 3, 16)
  if pdf_crypt_hex(key) != "618f841174775bfade24f0247b38f9b7" {
    fail("filekey 不符: \{pdf_crypt_hex(key)}")
  }
  let u = pdf_crypt_u_value(key, id0, 3)
  if pdf_crypt_hex(pdf_crypt_slice(u, 0, 16)) !=
    "ed60350cf529af61bb5f339ae0e98411" {
    fail("/U 复算不符: \{pdf_crypt_hex(u)}")
  }
  if !pdf_crypt_check_u(d, key, id0, 3) {
    fail("空口令的 /U 校验应通过")
  }
  match pdf_crypt_make(d, id0, Map([]), empty) {
    Some(info) =>
      if pdf_crypt_hex(info.key) != "618f841174775bfade24f0247b38f9b7" {
        fail("make 返回的 key 不符")
      }
    None => fail("空口令应能开")
  }
}

///|
test "pdf/crypt/user-password-path" {
  // 非空用户口令 "secret"：填充串必须从 PAD 第 0 字节接续，否则派生出错 key。
  let o = pdf_crypt_hex_bytes(
    "0DB5855FC5326569E765906CAF64E4429A4C20D6E996FDEF963E9B5080F9E083",
  )
  let id0 = pdf_crypt_hex_bytes("c2b4c28b020dc385c382c2a7c29cc396")
  let u_entry = pdf_crypt_hex_bytes(
    "6819d7063f0c2429e1e0ddf99928889d28bf4e5e4e758a4164004e56fffa0108",
  )
  let d : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
    ("R", PdfNum(3.0)),
    ("Length", PdfNum(128.0)),
    ("P", PdfNum(-4.0)),
    ("O", PdfStr(o)),
    ("U", PdfStr(u_entry)),
  ])
  match pdf_crypt_make(d, id0, Map([]), pdf_password_bytes("secret")) {
    Some(info) =>
      if pdf_crypt_hex(info.key) != "4ec319a3b6a9d3287a245bf084633ff0" {
        fail("secret 派生 key 不符: \{pdf_crypt_hex(info.key)}")
      }
    None => fail("正确口令被拒")
  }
  match pdf_crypt_make(d, id0, Map([]), pdf_password_bytes("wrong")) {
    Some(_) => fail("错口令不应解密成功")
    None => ()
  }
}

///|
test "pdf/crypt/owner-password-path" {
  // Algorithm 7：19 轮 RC4 必须 1 → 19 递增，方向反了 owner 永远解不开。
  let o = pdf_crypt_hex_bytes(
    "566FA873EE33C797CD3B904FDADF814AFA34DF9A38F6ED41B984E2C6DA2AA6F5",
  )
  let id0 = pdf_crypt_hex_bytes("c2b4c28b020dc385c382c2a7c29cc396")
  let u_entry = pdf_crypt_hex_bytes(
    "ed60350cf529af61bb5f339ae0e9841128bf4e5e4e758a4164004e56fffa0108",
  )
  let d : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
    ("R", PdfNum(3.0)),
    ("Length", PdfNum(128.0)),
    ("P", PdfNum(-4.0)),
    ("O", PdfStr(o)),
    ("U", PdfStr(u_entry)),
  ])
  match pdf_crypt_make(d, id0, Map([]), pdf_password_bytes("owner")) {
    Some(info) =>
      if pdf_crypt_hex(info.key) != "618f841174775bfade24f0247b38f9b7" {
        fail(
          "owner 解出的 user pad 应回到空口令 key: \{pdf_crypt_hex(info.key)}",
        )
      }
    None => fail("owner 口令应能开")
  }
}

///|
test "pdf/crypt/v5-owner-path" {
  // R6 owner 路径：k0 必须把 /U 的 48 字节一起哈希，漏了就只有 user 路径能过。
  let o = pdf_crypt_hex_bytes(
    "DF86D5D2D024510D44B218E0F0B3FEBAFAB20390384D06B757445625C235191E3E5F011725EC54EBF658A4EC5BD21D1A",
  )
  let u_entry = pdf_crypt_hex_bytes(
    "808DFFAF5F6EB415DDCD3D9A0E1E5F1650B8C848C336780CE929DE4480F8EAABC8469F23936B8AD75808EEC40FD2437D",
  )
  let ue = pdf_crypt_hex_bytes(
    "218D5B2AF324AFA59B636D3631DD8B2220A67345DC9AE0AB60B393615DC564BE",
  )
  let oe = pdf_crypt_hex_bytes(
    "350942909D16DD2E25208C41F04B8169AAC4458DE8B32C1D249611853BA30A5E",
  )
  let cfd : Map[String, PdfObj] = Map([
    ("CFM", PdfName("AESV3")),
    ("Length", PdfNum(32.0)),
  ])
  let cf : Map[String, PdfObj] = Map([("StdCF", PdfDict(cfd))])
  let d : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(5.0)),
    ("R", PdfNum(6.0)),
    ("Length", PdfNum(256.0)),
    ("P", PdfNum(-4.0)),
    ("O", PdfStr(o)),
    ("U", PdfStr(u_entry)),
    ("OE", PdfStr(oe)),
    ("UE", PdfStr(ue)),
    ("StmF", PdfName("StdCF")),
    ("CF", PdfDict(cf)),
  ])
  match
    pdf_crypt_make(
      d,
      Bytes::make(0, b'\x00'),
      Map([]),
      pdf_password_bytes("owner"),
    ) {
    Some(info) =>
      if info.key.length() != 32 {
        fail("owner 文件密钥应为 32 字节")
      }
    None => fail("R6 owner 口令应能开")
  }
  match
    pdf_crypt_make(
      d,
      Bytes::make(0, b'\x00'),
      Map([]),
      pdf_password_bytes("nope"),
    ) {
    Some(_) => fail("R6 错口令不应通过")
    None => ()
  }
}

///|
test "pdf/crypt/password-utf8" {
  let b = pdf_password_bytes("中文")
  if b.length() != 6 {
    fail("UTF-8 编码长度应为 6")
  }
  if pdf_crypt_hex(b) != "e4b8ade69687" {
    fail("UTF-8 字节不符: \{pdf_crypt_hex(b)}")
  }
}

///|

///|
/// 三态转码号，便于测试里直接比数字（priv enum 不对外，wbtest 里也不引入 Eq impl）。
fn pdf_crypt_shape_code(s : PdfCryptShape) -> Int32 {
  match s {
    CryptUsable => 0
    CryptUnsupported => 2
    CryptBroken => 5
  }
}

///|
test "pdf/crypt/shape-classify" {
  let ok : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
    ("R", PdfNum(3.0)),
    ("Length", PdfNum(128.0)),
    ("O", PdfStr(Bytes::make(32, b'\x00'))),
    ("U", PdfStr(Bytes::make(32, b'\x00'))),
  ])
  if pdf_crypt_shape_code(pdf_crypt_classify(ok)) != 0 {
    fail("Standard V2/R3 应判为可用")
  }
  let rsa : Map[String, PdfObj] = Map([("Filter", PdfName("Adobe.PubSec"))])
  if pdf_crypt_shape_code(pdf_crypt_classify(rsa)) != 2 {
    fail("非 Standard 应判为不支持算法")
  }
  let r7 : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(5.0)),
    ("R", PdfNum(7.0)),
    ("O", PdfStr(Bytes::make(48, b'\x00'))),
  ])
  if pdf_crypt_shape_code(pdf_crypt_classify(r7)) != 2 {
    fail("R=7 应判为不支持算法")
  }
  // 结构项不对是「文件坏了」，不能报成「算法不支持」
  let short_len : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
    ("R", PdfNum(3.0)),
    ("Length", PdfNum(20.0)),
    ("O", PdfStr(Bytes::make(32, b'\x00'))),
    ("U", PdfStr(Bytes::make(32, b'\x00'))),
  ])
  if pdf_crypt_shape_code(pdf_crypt_classify(short_len)) != 5 {
    fail("Length=20 应判为字典损坏")
  }
  let no_o : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
    ("R", PdfNum(3.0)),
  ])
  if pdf_crypt_shape_code(pdf_crypt_classify(no_o)) != 5 {
    fail("缺 /O 应判为字典损坏")
  }
  // V5：/U 少于 48 字节、缺 /UE 或 /OE 都算字典坏
  let v5_short_u : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(5.0)),
    ("R", PdfNum(6.0)),
    ("O", PdfStr(Bytes::make(48, b'\x00'))),
    ("U", PdfStr(Bytes::make(40, b'\x00'))),
    ("UE", PdfStr(Bytes::make(32, b'\x00'))),
    ("OE", PdfStr(Bytes::make(32, b'\x00'))),
  ])
  if pdf_crypt_shape_code(pdf_crypt_classify(v5_short_u)) != 5 {
    fail("V5 的 /U 不足 48 字节应判为字典损坏")
  }
  let v5_no_ue : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(5.0)),
    ("R", PdfNum(6.0)),
    ("O", PdfStr(Bytes::make(48, b'\x00'))),
    ("U", PdfStr(Bytes::make(48, b'\x00'))),
    ("OE", PdfStr(Bytes::make(32, b'\x00'))),
  ])
  if pdf_crypt_shape_code(pdf_crypt_classify(v5_no_ue)) != 5 {
    fail("V5 缺 /UE 应判为字典损坏")
  }
  let v5_ok : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(5.0)),
    ("R", PdfNum(6.0)),
    ("O", PdfStr(Bytes::make(48, b'\x00'))),
    ("U", PdfStr(Bytes::make(48, b'\x00'))),
    ("UE", PdfStr(Bytes::make(32, b'\x00'))),
    ("OE", PdfStr(Bytes::make(32, b'\x00'))),
  ])
  if pdf_crypt_shape_code(pdf_crypt_classify(v5_ok)) != 0 {
    fail("V5 结构完整应判为可用")
  }
}

///|
/// 用 enc_rc4 的常量造一个只有 trailer 的最小文件：验证「空口令 → 1，错口令 → 3」的状态码分流。
test "pdf/crypt/apply-status-split" {
  let o = "566FA873EE33C797CD3B904FDADF814AFA34DF9A38F6ED41B984E2C6DA2AA6F5"
  let u = "ED60350CF529AF61BB5F339AE0E9841128BF4E5E4E758A4164004E56FFFA0108"
  let i0 = "C2B4C28B020DC385C382C2A7C29CC396"
  let i1 = "B61636ACFF45ABF0BCBFF48D792B68B7"
  let s = "%PDF-1.4\ntrailer\n<< /Encrypt << /Filter /Standard /V 2 /R 3 /Length 128 /P -4 /O <" +
    o +
    "> /U <" +
    u +
    "> >> /ID [<" +
    i0 +
    "> <" +
    i1 +
    ">] >>\n%%EOF"
  let data = pdf_password_bytes(s)
  let empty_objs : Map[Int32, PdfObj] = Map([])
  let st_ok = pdf_apply_encryption(
    empty_objs,
    data,
    Bytes::make(0, b'\x00'),
    Map([]),
  )
  if st_ok != 1 {
    fail("空口令应解成 1，实得 \{st_ok}")
  }
  let st_bad = pdf_apply_encryption(
    empty_objs,
    data,
    pdf_password_bytes("wrong"),
    Map([]),
  )
  if st_bad != 3 {
    fail("错口令应返回 3（口令错），实得 \{st_bad}")
  }
}

///|
/// pypdf 写文件时把 `/P` 写成无符号 4294967292（= -4）；`Double → Int32` 会饱和成 2147483647，
/// 派生 seed 里的 4 字节变成 ffffff7f，中文口令就解不开。这里钉死无符号 32 位的归一化。
test "pdf/crypt/p-unsigned-32" {
  let o = pdf_crypt_hex_bytes(
    "FDF6278D2D03DB0826A6066AA990E41A25895A133114885F159998A11CCEDB0C",
  )
  let u = pdf_crypt_hex_bytes(
    "7A3966AF84C713D71E4031801E474AF628BF4E5E4E758A4164004E56FFFA0108",
  )
  let id0 = pdf_crypt_hex_bytes("27AF29039645E072F5669682DB0DE736")
  let d : Map[String, PdfObj] = Map([
    ("Filter", PdfName("Standard")),
    ("V", PdfNum(2.0)),
    ("R", PdfNum(3.0)),
    ("Length", PdfNum(128.0)),
    ("P", PdfNum(4294967292.0)),
    ("O", PdfStr(o)),
    ("U", PdfStr(u)),
  ])
  let pbytes = pdf_crypt_hex(pdf_crypt_p_bytes(pdf_crypt_int(d, "P", 0)))
  if pbytes != "fcffffff" {
    fail("/P 4294967292 应归一化为 -4（fcffffff），实得 \{pbytes}")
  }
  match pdf_crypt_make(d, id0, Map([]), pdf_password_bytes("中文口令")) {
    Some(info) =>
      if pdf_crypt_hex(info.key) != "58378d0678cc136bad39db87079f8407" {
        fail("中文口令派生 filekey 不符: \{pdf_crypt_hex(info.key)}")
      }
    None => fail("中文口令 + 无符号 /P 应能开")
  }
}

///|
/// `/Perms` 自检：用文件密钥 AES-256-ECB 造 16 字节，`[0..4]` 是 `/P` 小端、`[8..12]` 是 `Tadb`。
/// 三种情形都要分清：造对了通过、密文被翻一位失败、明文里的 P 与字典不符失败。
test "pdf/crypt/perms-check" {
  let fk = pdf_crypt_hex_bytes(
    "8a882ca2871eb3ab53806ee41972d4d53b4200dd9dcf08a73382a0269003e72d",
  )
  let zero16 = Bytes::make(16, b'\x00')
  let base : Array[Byte] = [
    b'\xfc', b'\xff', b'\xff', b'\xff', b'\xff', b'\xff', b'\xff', b'\xff', b'\x54',
    b'\x61', b'\x64', b'\x62', b'\x54', b'\x22', b'\x33', b'\x44',
  ]
  let seal = fn(plain : Array[Byte]) -> Bytes {
    pdf_crypt_aes_cbc_encrypt(fk, zero16, Bytes::from_array(plain))
  }
  let d : Map[String, PdfObj] = Map([
    ("Perms", PdfStr(seal(base))),
    ("P", PdfNum(-4.0)),
  ])
  if !pdf_crypt_check_perms(d, fk, -4) {
    fail("自造的 /Perms 应通过自检")
  }
  // P 与字典不符 → 失败
  if pdf_crypt_check_perms(d, fk, -44) {
    fail("/P 与 /Perms 不符时不应通过")
  }
  // 密文翻一位 → 整块乱掉 → 失败
  let enc = seal(base)
  let bad : Array[Byte] = []
  for i in 0..<enc.length() {
    bad.push(if i == 3 { (enc[i].to_int() ^ 1).to_byte() } else { enc[i] })
  }
  let d2 : Map[String, PdfObj] = Map([
    ("Perms", PdfStr(Bytes::from_array(bad))),
    ("P", PdfNum(-4.0)),
  ])
  if pdf_crypt_check_perms(d2, fk, -4) {
    fail("密文被改过的 /Perms 不应通过")
  }
  // 缺 /Perms → 放行（老样本无从校验）
  let d3 : Map[String, PdfObj] = Map([("P", PdfNum(-4.0))])
  if !pdf_crypt_check_perms(d3, fk, -4) {
    fail("缺 /Perms 时不应误判")
  }
  // [4..8] 规范值恒为四个 0xFF，少一个 FF 就是被动过
  let ff : Array[Byte] = []
  for i in 0..<16 {
    ff.push(if i == 5 { b'\xFE' } else { base[i] })
  }
  let d4 : Map[String, PdfObj] = Map([
    ("Perms", PdfStr(seal(ff))),
    ("P", PdfNum(-4.0)),
  ])
  if pdf_crypt_check_perms(d4, fk, -4) {
    fail("/Perms 的 [4..8] 不是全 FF 时不应通过")
  }
  // [12] 各家写法不一（MuPDF 实测不是 T/F），只记录不校验
  let badflag : Array[Byte] = []
  for i in 0..<16 {
    badflag.push(if i == 12 { b'\x58' } else { base[i] })
  }
  let d5 : Map[String, PdfObj] = Map([
    ("Perms", PdfStr(seal(badflag))),
    ("P", PdfNum(-4.0)),
  ])
  if !pdf_crypt_check_perms(d5, fk, -4) {
    fail("/Perms 的 [12] 不参与校验，不该因此拒绝")
  }
  // 'F'（元数据不加密）也必须放行
  let flag_f : Array[Byte] = []
  for i in 0..<16 {
    flag_f.push(if i == 12 { b'\x46' } else { base[i] })
  }
  let d6 : Map[String, PdfObj] = Map([
    ("Perms", PdfStr(seal(flag_f))),
    ("P", PdfNum(-4.0)),
  ])
  if !pdf_crypt_check_perms(d6, fk, -4) {
    fail("/Perms 的 [12] 为 F 时应通过")
  }
}

///|
test "error/permission-tampered-code" {
  let e = @types.image_error_from_load(
    @types.LoadError::DecodeFailed(
      "PDF：权限校验失败——/Perms 与 /P 不一致",
    ),
  )
  if e.code() != "decode/permission_tampered" {
    fail(
      "权限被改应投影成 decode/permission_tampered，实得 \{e.code()}",
    )
  }
  if !@types.image_error_hint(e.code()).contains("篡改") {
    fail("hint 应提到篡改")
  }
  // 口令错不能被这条分支吃掉
  let pw = @types.image_error_from_load(
    @types.LoadError::DecodeFailed("PDF：口令错误或缺失"),
  )
  if pw.code() != "decode/password_required" {
    fail("口令错不应被误判成权限问题: \{pw.code()}")
  }
}

///|
/// FIPS-197 C.2 / C.3：AES-192 与 AES-256 的已知答案向量。
/// 之前 `pdf_crypt_aes_expand` 写死了 16 字节密钥，32 字节会被静默截断成 AES-128，
/// 而 2.B 只用 128 位，所以这个错一直藏着；`/Perms` 校验（AES-256-ECB）才把它逼出来。
test "pdf/crypt/aes192-256-kat" {
  let pt = pdf_crypt_hex_bytes("00112233445566778899aabbccddeeff")
  let cases = [
    (
      "000102030405060708090a0b0c0d0e0f1011121314151617", "dda97ca4864cdfe06eaf70a0ec0d7191",
    ),
    (
      "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f", "8ea2b7ca516745bfeafc49904b496089",
    ),
  ]
  for c in cases {
    let key = pdf_crypt_hex_bytes(c.0)
    let rk = pdf_crypt_aes_expand(key)
    if rk.length() != 16 * (key.length() / 4 + 7) {
      fail("轮密钥长度不对: \{rk.length()}")
    }
    let st : Array[Byte] = Array::make(16, b'\x00')
    for i in 0..<16 {
      st[i] = pt[i]
    }
    pdf_crypt_aes_block(st, rk)
    let got = pdf_crypt_hex(Bytes::from_array(st))
    if got != c.1 {
      fail("AES-\{key.length() * 8} 向量不符: \{got} != \{c.1}")
    }
  }
}
