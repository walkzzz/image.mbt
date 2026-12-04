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
  // 填充串从 PAD 的第 0 字节接续（不是从 take 处对齐）
  for i in take..<32 {
    out.push(pdf_crypt_pad[i - take])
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
  // V5（R5/R6，AESV3）：对象密钥就是文件密钥本身，不再按对象号派生
  aes256 : Bool
  // R5/R6 的 `/Perms` 用文件密钥解不开或与 `/P` 不符 → 权限字段被改过
  perms_bad : Bool
}

///|
/// 数值取 32 位有符号视图：`/P` 允许写成无符号形式（`4294967292` 就是 `-4`），
/// 直接 `Double → Int32` 会饱和成 `2147483647`，派生 seed 里的 4 字节就错了。
fn pdf_crypt_u32(v : Double) -> Int32 {
  let raw = v.to_int64() & 0xFFFFFFFFL
  let signed = if raw >= 0x80000000L { raw - 0x100000000L } else { raw }
  signed.to_int()
}

///|
fn pdf_crypt_int(d : Map[String, PdfObj], key : String, dflt : Int32) -> Int32 {
  match d.get(key) {
    Some(PdfNum(v)) => pdf_crypt_u32(v)
    _ => dflt
  }
}

///|

///|
fn pdf_crypt_xtime(x : Int32) -> Int32 {
  let x2 = (x << 1) & 0xff
  if x >= 0x80 {
    x2 ^ 0x1b
  } else {
    x2
  }
}

///|
let pdf_crypt_aes_sbox : FixedArray[Byte] = [
  b'\x63', b'\x7c', b'\x77', b'\x7b', b'\xf2', b'\x6b', b'\x6f', b'\xc5', b'\x30',
  b'\x01', b'\x67', b'\x2b', b'\xfe', b'\xd7', b'\xab', b'\x76', b'\xca', b'\x82',
  b'\xc9', b'\x7d', b'\xfa', b'\x59', b'\x47', b'\xf0', b'\xad', b'\xd4', b'\xa2',
  b'\xaf', b'\x9c', b'\xa4', b'\x72', b'\xc0', b'\xb7', b'\xfd', b'\x93', b'\x26',
  b'\x36', b'\x3f', b'\xf7', b'\xcc', b'\x34', b'\xa5', b'\xe5', b'\xf1', b'\x71',
  b'\xd8', b'\x31', b'\x15', b'\x04', b'\xc7', b'\x23', b'\xc3', b'\x18', b'\x96',
  b'\x05', b'\x9a', b'\x07', b'\x12', b'\x80', b'\xe2', b'\xeb', b'\x27', b'\xb2',
  b'\x75', b'\x09', b'\x83', b'\x2c', b'\x1a', b'\x1b', b'\x6e', b'\x5a', b'\xa0',
  b'\x52', b'\x3b', b'\xd6', b'\xb3', b'\x29', b'\xe3', b'\x2f', b'\x84', b'\x53',
  b'\xd1', b'\x00', b'\xed', b'\x20', b'\xfc', b'\xb1', b'\x5b', b'\x6a', b'\xcb',
  b'\xbe', b'\x39', b'\x4a', b'\x4c', b'\x58', b'\xcf', b'\xd0', b'\xef', b'\xaa',
  b'\xfb', b'\x43', b'\x4d', b'\x33', b'\x85', b'\x45', b'\xf9', b'\x02', b'\x7f',
  b'\x50', b'\x3c', b'\x9f', b'\xa8', b'\x51', b'\xa3', b'\x40', b'\x8f', b'\x92',
  b'\x9d', b'\x38', b'\xf5', b'\xbc', b'\xb6', b'\xda', b'\x21', b'\x10', b'\xff',
  b'\xf3', b'\xd2', b'\xcd', b'\x0c', b'\x13', b'\xec', b'\x5f', b'\x97', b'\x44',
  b'\x17', b'\xc4', b'\xa7', b'\x7e', b'\x3d', b'\x64', b'\x5d', b'\x19', b'\x73',
  b'\x60', b'\x81', b'\x4f', b'\xdc', b'\x22', b'\x2a', b'\x90', b'\x88', b'\x46',
  b'\xee', b'\xb8', b'\x14', b'\xde', b'\x5e', b'\x0b', b'\xdb', b'\xe0', b'\x32',
  b'\x3a', b'\x0a', b'\x49', b'\x06', b'\x24', b'\x5c', b'\xc2', b'\xd3', b'\xac',
  b'\x62', b'\x91', b'\x95', b'\xe4', b'\x79', b'\xe7', b'\xc8', b'\x37', b'\x6d',
  b'\x8d', b'\xd5', b'\x4e', b'\xa9', b'\x6c', b'\x56', b'\xf4', b'\xea', b'\x65',
  b'\x7a', b'\xae', b'\x08', b'\xba', b'\x78', b'\x25', b'\x2e', b'\x1c', b'\xa6',
  b'\xb4', b'\xc6', b'\xe8', b'\xdd', b'\x74', b'\x1f', b'\x4b', b'\xbd', b'\x8b',
  b'\x8a', b'\x70', b'\x3e', b'\xb5', b'\x66', b'\x48', b'\x03', b'\xf6', b'\x0e',
  b'\x61', b'\x35', b'\x57', b'\xb9', b'\x86', b'\xc1', b'\x1d', b'\x9e', b'\xe1',
  b'\xf8', b'\x98', b'\x11', b'\x69', b'\xd9', b'\x8e', b'\x94', b'\x9b', b'\x1e',
  b'\x87', b'\xe9', b'\xce', b'\x55', b'\x28', b'\xdf', b'\x8c', b'\xa1', b'\x89',
  b'\x0d', b'\xbf', b'\xe6', b'\x42', b'\x68', b'\x41', b'\x99', b'\x2d', b'\x0f',
  b'\xb0', b'\x54', b'\xbb', b'\x16',
]

///|
/// 密钥扩展，按 Nk = keyLength/4 泛化：16 / 24 / 32 字节分别对应 10 / 12 / 14 轮。
/// 之前只按 16 字节写死（轮密钥 176 字节、10 轮），传 32 字节密钥会静默截断成 AES-128。
fn pdf_crypt_aes_expand(key : Bytes) -> Array[Byte] {
  let s = pdf_crypt_aes_sbox
  let nk = key.length() / 4
  let nr = nk + 6
  let words = 4 * (nr + 1)
  let w : Array[Byte] = Array::make(words * 4, b'\x00')
  for i in 0..<(nk * 4) {
    w[i] = key[i]
  }
  let mut rcon = 1
  let mut i = nk
  while i < words {
    let p = (i - 1) * 4
    let a0 = w[p]
    let mut t0 = w[p]
    let mut t1 = w[p + 1]
    let mut t2 = w[p + 2]
    let mut t3 = w[p + 3]
    if i % nk == 0 {
      // RotWord → SubWord → 异或轮常量
      t0 = (s[t1.to_int()].to_int() ^ rcon).to_byte()
      t1 = s[t2.to_int()]
      t2 = s[t3.to_int()]
      t3 = s[a0.to_int()]
      rcon = pdf_crypt_xtime(rcon)
    } else if nk > 6 && i % nk == 4 {
      // AES-256 特有：i ≡ 4 (mod 8) 时只做 SubWord
      t0 = s[t0.to_int()]
      t1 = s[t1.to_int()]
      t2 = s[t2.to_int()]
      t3 = s[t3.to_int()]
    }
    let q = (i - nk) * 4
    let d = i * 4
    w[d] = (w[q].to_int() ^ t0.to_int()).to_byte()
    w[d + 1] = (w[q + 1].to_int() ^ t1.to_int()).to_byte()
    w[d + 2] = (w[q + 2].to_int() ^ t2.to_int()).to_byte()
    w[d + 3] = (w[q + 3].to_int() ^ t3.to_int()).to_byte()
    i = i + 1
  }
  w
}

///|
/// 单块 AES 加密（轮数由轮密钥长度推得），状态按列主序存放（`st[r + 4c]`）。
fn pdf_crypt_aes_block(st : Array[Byte], rk : Array[Byte]) -> Unit {
  let s = pdf_crypt_aes_sbox
  let nr = rk.length() / 16 - 1
  for i in 0..<16 {
    st[i] = (st[i].to_int() ^ rk[i].to_int()).to_byte()
  }
  let tmp : Array[Byte] = Array::make(16, b'\x00')
  for round in 1..<=nr {
    // SubBytes + ShiftRows：第 r 行循环左移 r 位
    for c in 0..<4 {
      for r in 0..<4 {
        tmp[r + 4 * c] = s[st[r + 4 * ((c + r) % 4)].to_int()]
      }
    }
    for i in 0..<16 {
      st[i] = tmp[i]
    }
    if round < nr {
      for c in 0..<4 {
        let o = 4 * c
        let a0 = st[o].to_int()
        let a1 = st[o + 1].to_int()
        let a2 = st[o + 2].to_int()
        let a3 = st[o + 3].to_int()
        let tt = a0 ^ a1 ^ a2 ^ a3
        st[o] = (a0 ^ tt ^ pdf_crypt_xtime(a0 ^ a1)).to_byte()
        st[o + 1] = (a1 ^ tt ^ pdf_crypt_xtime(a1 ^ a2)).to_byte()
        st[o + 2] = (a2 ^ tt ^ pdf_crypt_xtime(a2 ^ a3)).to_byte()
        st[o + 3] = (a3 ^ tt ^ pdf_crypt_xtime(a3 ^ a0)).to_byte()
      }
    }
    let base = round * 16
    for i in 0..<16 {
      st[i] = (st[i].to_int() ^ rk[base + i].to_int()).to_byte()
    }
  }
}

///|
/// CBC 加密（本轮只给 Algorithm 2.B 用，数据长度必须是 16 的倍数）。
fn pdf_crypt_aes_cbc_encrypt(key : Bytes, iv : Bytes, data : Bytes) -> Bytes {
  let rk = pdf_crypt_aes_expand(key)
  let st : Array[Byte] = Array::make(16, b'\x00')
  let prev : Array[Byte] = Array::make(16, b'\x00')
  for i in 0..<16 {
    prev[i] = iv[i]
  }
  let out : Array[Byte] = Array::make(data.length(), b'\x00')
  let mut off = 0
  while off + 16 <= data.length() {
    for i in 0..<16 {
      st[i] = (data[off + i].to_int() ^ prev[i].to_int()).to_byte()
    }
    pdf_crypt_aes_block(st, rk)
    for i in 0..<16 {
      out[off + i] = st[i]
      prev[i] = st[i]
    }
    off = off + 16
  }
  Bytes::from_array(out)
}

///|
fn pdf_crypt_sha256(b : Bytes) -> Bytes {
  pdf_crypt_fa_bytes(@crypto.sha256(b))
}

///|
fn pdf_crypt_sha384(b : Bytes) -> Bytes {
  pdf_crypt_fa_bytes(@crypto.sha384(b))
}

///|
fn pdf_crypt_sha512(b : Bytes) -> Bytes {
  pdf_crypt_fa_bytes(@crypto.sha512(b))
}

///|
fn pdf_crypt_eq(a : Bytes, b : Bytes) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
/// Algorithm 2.B（R6）与 R5 的简化版：口令 + 盐 → 32 字节中间密钥。
/// R6 是「再哈希 64 轮以上」的循环，每轮用上一轮结果的前 16/16 字节做 AES-128-CBC
/// 加盐，再用哈希结果前 16 字节之和 mod 3 选 SHA-256/384/512。
fn pdf_crypt_v5_hash(
  pw : Bytes,
  salt : Bytes,
  udata : Bytes,
  rev : Int32,
) -> Bytes {
  // Algorithm 2.B 第一步：SHA-256(口令 ‖ 盐 ‖ udata)，udata 绝不能丢
  let k0 = pdf_crypt_sha256(pdf_crypt_concat(pdf_crypt_concat(pw, salt), udata))
  if rev <= 5 {
    return k0
  }
  let mut k = k0
  let mut round = 0
  let mut go = true
  while go {
    let pl = pw.length()
    let kl = k.length()
    let ul = udata.length()
    let bl = pl + kl + ul
    let k1 : Array[Byte] = Array::make(bl * 64, b'\x00')
    for r in 0..<64 {
      let base = r * bl
      for i in 0..<pl {
        k1[base + i] = pw[i]
      }
      for i in 0..<kl {
        k1[base + pl + i] = k[i]
      }
      for i in 0..<ul {
        k1[base + pl + kl + i] = udata[i]
      }
    }
    let e = pdf_crypt_aes_cbc_encrypt(
      pdf_crypt_slice(k, 0, 16),
      pdf_crypt_slice(k, 16, 32),
      Bytes::from_array(k1),
    )
    let mut sum = 0
    for i in 0..<16 {
      sum = sum + e[i].to_int()
    }
    let m = sum % 3
    k = if m == 0 {
      pdf_crypt_sha256(e)
    } else if m == 1 {
      pdf_crypt_sha384(e)
    } else {
      pdf_crypt_sha512(e)
    }
    round = round + 1
    let last = e[e.length() - 1].to_int()
    // 判据是 i - 32（不是 i - 64），且 K 每轮变长，K1 必须按当前长度拼
    if round >= 64 && last <= round - 32 {
      go = false
    }
  }
  pdf_crypt_slice(k, 0, 32)
}

///|
/// R5/R6 的 `/Perms` 自检：16 字节用文件密钥 AES-256-ECB（单块，等价于 IV 全 0 的 CBC）解，
/// 期望 `[0..4]` 是 `/P` 的小端 4 字节、`[8..12]` 是魔数 `Tadb`、`[4..8]` 是 `FFFFFFFF`。
/// 缺失 `/Perms` 时按「无从校验」放行（规范要求 R5+ 必须有，但旧样本可能没有）。
fn pdf_crypt_check_perms(
  d : Map[String, PdfObj],
  fk : Bytes,
  p : Int32,
) -> Bool {
  let perms = match d.get("Perms") {
    Some(PdfStr(s)) => s
    _ => return true
  }
  if perms.length() < 16 {
    return false
  }
  let zero16 = Bytes::make(16, b'\x00')
  let plain = @crypto.aes_cbc_decrypt(fk, zero16, pdf_crypt_slice(perms, 0, 16)) catch {
    _ => return false
  }
  if plain.length() != 16 {
    return false
  }
  // 魔数：8 = 'T'、9 = 'a'、10 = 'd'、11 = 'b'
  if plain[8] != b'\x54' ||
    plain[9] != b'\x61' ||
    plain[10] != b'\x64' ||
    plain[11] != b'\x62' {
    return false
  }
  // 前 4 字节必须是 /P 的小端表示
  if !pdf_crypt_eq(pdf_crypt_slice(plain, 0, 4), pdf_crypt_p_bytes(p)) {
    return false
  }
  // [4..8] 必须是四个 0xFF：这一段的规范值是固定的，改了就是被动过
  let mut i = 4
  while i < 8 {
    if plain[i] != b'\xFF' {
      return false
    }
    i = i + 1
  }
  // [12] 规范写的是 EncryptMetadata 标记（'T' / 'F'），但实测 MuPDF/PyMuPDF 产出的文件
  // 这一位就不是 T/F，硬查会把合法文件判成「权限被篡改」。这一位不纳入硬校验。
  true
}

///|
/// V5（R5/R6，`/CFM /AESV3`）的空口令路径：
/// 用 `/U[40..48]` 当 key salt 算出中间密钥，AES-256-CBC（IV 全 0）解 `/UE` 得文件密钥，
/// 再用 `/U[32..40]` 当 validation salt 复核 `/U` 前 32 字节，确认「空口令确实能开」。
fn pdf_crypt_v5_make(
  d : Map[String, PdfObj],
  objs : Map[Int32, PdfObj],
  rev : Int32,
  pw : Bytes,
) -> PdfCryptInfo? {
  let u = match d.get("U") {
    Some(PdfStr(s)) => s
    _ => return None
  }
  if u.length() < 48 {
    return None
  }
  // 只认 AESV3；缺 /CF 时按惯例当成 StdCF + AESV3
  let stmf = pdf_dict_name(d, "StmF")
  let name = if stmf == "" { "StdCF" } else { stmf }
  let cfd = match d.get("CF") {
    Some(o) => pdf_dict_of(pdf_lookup(objs, o))
    _ => Map([])
  }
  let cfm = match cfd.get(name) {
    Some(o) => pdf_dict_name(pdf_dict_of(o), "CFM")
    _ => ""
  }
  if cfm != "" && cfm != "AESV3" {
    return None
  }
  let zero16 = Bytes::make(16, b'\x00')
  let empty = Bytes::make(0, b'\x00')
  // user 路径：/U[40..48] 作 key salt 解 /UE，再用 /U[32..40] 复核前 32 字节
  let key = pdf_crypt_v5_hash(pw, pdf_crypt_slice(u, 40, 48), empty, rev)
  if key.length() == 32 {
    let chk = pdf_crypt_v5_hash(pw, pdf_crypt_slice(u, 32, 40), empty, rev)
    if pdf_crypt_eq(pdf_crypt_slice(chk, 0, 32), pdf_crypt_slice(u, 0, 32)) {
      match d.get("UE") {
        Some(PdfStr(ue)) =>
          if ue.length() >= 32 {
            let fk = @crypto.aes_cbc_decrypt(
              key,
              zero16,
              pdf_crypt_slice(ue, 0, 32),
            ) catch {
              _ => Bytes::make(0, b'\x00')
            }
            if fk.length() == 32 {
              return Some({
                key: fk,
                n: 32,
                aes: true,
                aes256: true,
                perms_bad: !pdf_crypt_check_perms(
                  d,
                  fk,
                  pdf_crypt_int(d, "P", 0),
                ),
              })
            }
          }
        _ => ()
      }
    }
  }
  // owner 路径：udata 是 /U 的整 48 字节，盐取自 /O，解 /OE 后用 /O 的前 32 字节复核
  let o = match d.get("O") {
    Some(PdfStr(s)) => s
    _ => return None
  }
  if o.length() < 48 {
    return None
  }
  let oe = match d.get("OE") {
    Some(PdfStr(s)) => s
    _ => return None
  }
  if oe.length() < 32 {
    return None
  }
  let udata = pdf_crypt_slice(u, 0, 48)
  let okey = pdf_crypt_v5_hash(pw, pdf_crypt_slice(o, 40, 48), udata, rev)
  if okey.length() != 32 {
    return None
  }
  let ochk = pdf_crypt_v5_hash(pw, pdf_crypt_slice(o, 32, 40), udata, rev)
  if !pdf_crypt_eq(pdf_crypt_slice(ochk, 0, 32), pdf_crypt_slice(o, 0, 32)) {
    return None
  }
  let fk2 = @crypto.aes_cbc_decrypt(okey, zero16, pdf_crypt_slice(oe, 0, 32)) catch {
    _ => return None
  }
  if fk2.length() != 32 {
    return None
  }
  Some({
    key: fk2,
    n: 32,
    aes: true,
    aes256: true,
    perms_bad: !pdf_crypt_check_perms(d, fk2, pdf_crypt_int(d, "P", 0)),
  })
}

///|
/// Algorithm 2 的核心：已填充好（32 字节）的口令 → 文件密钥。
fn pdf_crypt_key_from_pad(
  pad : Bytes,
  o : Bytes,
  p : Int32,
  id0 : Bytes,
  r : Int32,
  n : Int32,
) -> Bytes {
  let seed = pdf_crypt_concat(
    pdf_crypt_concat(pad, o),
    pdf_crypt_concat(pdf_crypt_p_bytes(p), id0),
  )
  let mut key = pdf_crypt_md5(seed)
  if r >= 3 {
    for _ in 0..<50 {
      key = pdf_crypt_md5(pdf_crypt_slice(key, 0, n))
    }
  }
  pdf_crypt_slice(key, 0, n)
}

///|
/// 密钥每字节 XOR 轮次号（Algorithm 5 / 7 的 19 轮变体）。
fn pdf_crypt_key_xor(key : Bytes, i : Int32) -> Bytes {
  let out : Array[Byte] = Array::make(key.length(), b'\x00')
  for k in 0..<key.length() {
    out[k] = (key[k].to_int() ^ i).to_byte()
  }
  Bytes::from_array(out)
}

///|
/// Algorithm 4 / 5：由文件密钥算出 /U 的可校验片段。
/// 顺序容易写反：先 MD5(padding ‖ /ID[0])，再用文件密钥 RC4，最后 19 轮递增 key。
fn pdf_crypt_u_value(key : Bytes, id0 : Bytes, r : Int32) -> Bytes {
  let pad : Array[Byte] = Array::make(32, b'\x00')
  for i in 0..<32 {
    pad[i] = pdf_crypt_pad[i]
  }
  let padb = Bytes::from_array(pad)
  if r == 2 {
    return pdf_crypt_rc4(pdf_crypt_slice(key, 0, 5), padb)
  }
  let mid = pdf_crypt_md5(pdf_crypt_concat(padb, id0))
  let mut v = pdf_crypt_rc4(key, mid)
  for i in 1..<20 {
    v = pdf_crypt_rc4(pdf_crypt_key_xor(key, i), v)
  }
  v
}

///|
/// Algorithm 6：算出 /U 与字典里的 /U 比对（R3 及以上只比前 16 字节）。
fn pdf_crypt_check_u(
  d : Map[String, PdfObj],
  key : Bytes,
  id0 : Bytes,
  r : Int32,
) -> Bool {
  // 规范要求认证加密的文档必须有 /U；缺失时按「无从校验」放行（老式/合成字典）
  let u = match d.get("U") {
    Some(PdfStr(s)) => s
    _ => return true
  }
  let v = pdf_crypt_u_value(key, id0, r)
  if r == 2 {
    pdf_crypt_eq(v, pdf_crypt_slice(u, 0, 32))
  } else {
    if u.length() < 16 {
      return false
    }
    pdf_crypt_eq(pdf_crypt_slice(v, 0, 16), pdf_crypt_slice(u, 0, 16))
  }
}

///|
/// Algorithm 7：用 owner 口令解 /O，得到「已填充的 user 口令」。
/// 拿到它就能按 user 路径派生文件密钥——owner 口令的用途就是替 user 开锁。
fn pdf_crypt_owner_user_pad(
  d : Map[String, PdfObj],
  pw : Bytes,
  r : Int32,
  n : Int32,
) -> Bytes? {
  let o = match d.get("O") {
    Some(PdfStr(s)) => s
    _ => return None
  }
  if o.length() < 32 {
    return None
  }
  let owner_pad = pdf_crypt_pad_pw(pw)
  let mut key = pdf_crypt_md5(owner_pad)
  if r >= 3 {
    for _ in 0..<50 {
      key = pdf_crypt_md5(pdf_crypt_slice(key, 0, n))
    }
  }
  if r == 2 {
    Some(pdf_crypt_rc4(pdf_crypt_slice(key, 0, 5), pdf_crypt_slice(o, 0, 32)))
  } else {
    let k = pdf_crypt_slice(key, 0, n)
    let mut v = pdf_crypt_rc4(k, pdf_crypt_slice(o, 0, 32))
    // Algorithm 7 的 19 轮是 1 → 19 递增，写反了永远解不出来
    for i in 1..<20 {
      v = pdf_crypt_rc4(pdf_crypt_key_xor(k, i), v)
    }
    Some(v)
  }
}

///|
/// 从 `/Encrypt` 字典 + `/ID[0]` 推出文件密钥。
/// 先按 user 口令走（Algorithm 2 + 6），不通过再用 owner 口令（Algorithm 7）；
/// V5（AES-256）走 `pdf_crypt_v5_make` 的对应两条路径。
fn pdf_crypt_make(
  d : Map[String, PdfObj],
  id0 : Bytes,
  objs : Map[Int32, PdfObj],
  pw : Bytes,
) -> PdfCryptInfo? {
  let v = pdf_crypt_int(d, "V", 0)
  let r = pdf_crypt_int(d, "R", 2)
  let length_bits = pdf_crypt_int(d, "Length", 40)
  if v >= 5 || r >= 5 {
    return pdf_crypt_v5_make(d, objs, r, pw)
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
  // 双路径：先当 user 口令，再用 Algorithm 7 当 owner 口令试，任一条 /U 校验通过即认。
  let key = if pdf_crypt_check_u(
      d,
      pdf_crypt_key_from_pad(pdf_crypt_pad_pw(pw), o, p, id0, r, n),
      id0,
      r,
    ) {
    pdf_crypt_key_from_pad(pdf_crypt_pad_pw(pw), o, p, id0, r, n)
  } else {
    match pdf_crypt_owner_user_pad(d, pw, r, n) {
      Some(upad) => {
        let k2 = pdf_crypt_key_from_pad(upad, o, p, id0, r, n)
        if pdf_crypt_check_u(d, k2, id0, r) {
          k2
        } else {
          return None
        }
      }
      None => return None
    }
  }
  let mut aes = false
  if v == 4 || v == 5 {
    let stmf = pdf_dict_name(d, "StmF")
    let cf = match d.get("CF") {
      Some(o) => pdf_dict_of(pdf_lookup(objs, o))
      _ => Map([])
    }
    if stmf == "Identity" {
      return Some({
        key: Bytes::make(0, b'\x00'),
        n: 0,
        aes: false,
        aes256: false,
        perms_bad: false,
      })
    }
    let name = if stmf == "" { "StdCF" } else { stmf }
    let cfd : Map[String, PdfObj] = match cf.get(name) {
      Some(o) => pdf_dict_of(o)
      _ => Map([])
    }
    let cfm = pdf_dict_name(cfd, "CFM")
    aes = cfm == "AESV2" || cfm == "AESV3"
  }
  Some({
    key: pdf_crypt_slice(key, 0, n),
    n,
    aes,
    aes256: false,
    perms_bad: false,
  })
}

///|
/// 单个对象的密钥（AES 走 "sAlT" 变体）。
fn pdf_crypt_obj_key(info : PdfCryptInfo, num : Int32, gen : Int32) -> Bytes {
  if info.n == 0 {
    return Bytes::make(0, b'\x00')
  }
  if info.aes256 {
    return info.key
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
  // 增量更新的文件里有多份 trailer，只有 `startxref → /Prev` 链最新的那份算数。
  let xt = pdf_xref_latest_trailer(data)
  if xt.length() > 0 {
    match xt.get("Encrypt") {
      Some(_) => return xt
      _ => ()
    }
    match xt.get("Root") {
      Some(_) => return xt
      _ => ()
    }
  }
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
/// 加密字典本身是否落在本轮支持的范围内（Standard handler + 支持的 V/R + `/O` 齐备）。
/// handler 认得但口令不通 → 调用方据此把「口令错」与「方式不支持」分开报。

///|
/// 加密字典的三种形态：能试口令 / 算法层面不支持 / 字典本身是坏的。
/// 这三种对调用方的含义完全不同——换工具、换口令、还是直接判坏文件，所以不能压成一个码。
priv enum PdfCryptShape {
  CryptUsable
  CryptUnsupported
  CryptBroken
}

///|
/// 先判「能不能用」，再判「结构是否完整」。判不出来才去试口令。
fn pdf_crypt_classify(d : Map[String, PdfObj]) -> PdfCryptShape {
  if pdf_dict_name(d, "Filter") != "Standard" {
    return CryptUnsupported
  }
  let v = pdf_crypt_int(d, "V", 0)
  let r = pdf_crypt_int(d, "R", 2)
  if r < 2 || r > 6 || v < 1 || v > 5 {
    return CryptUnsupported
  }
  // 结构项缺失/长度不对属于「文件坏了」，不是「算法不支持」
  match d.get("O") {
    Some(PdfStr(o)) => if o.length() < 32 { return CryptBroken }
    _ => return CryptBroken
  }
  if v >= 5 || r >= 5 {
    match d.get("U") {
      Some(PdfStr(u)) => if u.length() < 48 { return CryptBroken }
      _ => return CryptBroken
    }
    let has_ue = match d.get("UE") {
      Some(PdfStr(ue)) => ue.length() >= 32
      _ => false
    }
    let has_oe = match d.get("OE") {
      Some(PdfStr(oe)) => oe.length() >= 32
      _ => false
    }
    if !has_ue || !has_oe {
      return CryptBroken
    }
    return CryptUsable
  }
  let bits = pdf_crypt_int(d, "Length", 40)
  if bits < 40 || bits > 128 {
    return CryptBroken
  }
  match d.get("U") {
    Some(PdfStr(u)) => if u.length() < 32 { return CryptBroken }
    _ => return CryptBroken
  }
  CryptUsable
}

///|
/// 对扫描出的全部对象就地解密。
/// 返回 0 = 文件未加密；1 = 已用 Standard handler 解开；2 = 加密方式不支持；
/// 3 = 方式支持但口令错/缺失；4 = 口令对但 `/Perms` 与 `/P` 不符（权限字段被改过）。
fn pdf_apply_encryption(
  objs : Map[Int32, PdfObj],
  data : Bytes,
  pw : Bytes,
  gens : Map[Int32, Int32],
) -> Int32 {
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
  match pdf_crypt_classify(edict) {
    // 5 = 字典结构坏（/O、/U、/Length 缺失或被截断），与「算法不支持」分开报
    CryptBroken => return 5
    CryptUnsupported => return 2
    CryptUsable => ()
  }
  let id0 = pdf_crypt_id0(trailer)
  let info = match pdf_crypt_make(edict, id0, objs, pw) {
    Some(i) => i
    None => return 3
  }
  if info.n == 0 {
    return 0
  }
  // 权限字段自检失败要显式报，别把「能解但权限被改」当成功吞掉
  if info.perms_bad {
    return 4
  }
  for id in objs.keys() {
    if id != eid {
      match objs.get(id) {
        Some(PdfStream(d, payload)) =>
          if pdf_dict_name(d, "Type") != "XRef" {
            let gen = match gens.get(id) {
              Some(g) => g
              None => 0
            }
            let plain = pdf_crypt_bytes(info, id, gen, payload)
            objs.set(id, PdfStream(d, plain))
          }
        _ => ()
      }
    }
  }
  1
}
