///|
/// PDF 交叉引用层（S38 / M14）白盒：经典表、增量覆盖、释放条目、对象流、预测器。
fn pdf_x_pad10(v : Int32) -> String {
  let s = v.to_string()
  let mut out = ""
  for _ in 0..<(10 - s.length()) {
    out = out + "0"
  }
  out + s
}

///|
/// 一行 7 字节的 xref 流条目（`/W [1 4 2]`）。
fn pdf_x_row(t : Int32, f2 : Int32, f3 : Int32) -> Array[Byte] {
  [
    t.to_byte(),
    ((f2 >> 24) & 255).to_byte(),
    ((f2 >> 16) & 255).to_byte(),
    ((f2 >> 8) & 255).to_byte(),
    (f2 & 255).to_byte(),
    ((f3 >> 8) & 255).to_byte(),
    (f3 & 255).to_byte(),
  ]
}

///|
test "pdf/xref/startxref-missing" {
  let data = pdf_t_utf8(
    "%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n",
  )
  assert_eq(pdf_xref_start(data), -1)
  let (entries, trailer) = pdf_xref_chain(data)
  assert_eq(entries.length(), 0)
  assert_eq(trailer.length(), 0)
}

///|
test "pdf/xref/classic-table" {
  let head = "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /V 7 >>\nendobj\n"
  let body_at = head.length()
  let xref_at = head.length()
  let tail = "xref\n0 2\n0000000000 65535 f \n" +
    pdf_x_pad10(body_at) +
    " 00000 n \ntrailer\n<< /Size 2 /Root 1 0 R >>\nstartxref\n" +
    xref_at.to_string() +
    "\n%%EOF\n"
  let doc = pdf_t_utf8(head + tail)
  assert_eq(pdf_xref_start(doc), xref_at)
  let (entries, trailer) = pdf_xref_chain(doc)
  assert_eq(entries.length(), 2)
  match entries.get(0) {
    Some(XFree) => ()
    _ => abort("对象 0 应当是释放条目")
  }
  match entries.get(1) {
    Some(XOff(off)) => assert_eq(off, body_at)
    _ => abort("对象 1 应当指向文件偏移")
  }
  match trailer.get("Root") {
    Some(PdfRef(n)) => assert_eq(n, 1)
    _ => abort("trailer 应当有 /Root")
  }
  // 走完 xref 之后对象 1 仍然可读
  let (objs, _) = pdf_scan_objects(doc, b"") catch {
    _ => abort("扫描失败")
  }
  match objs.get(1) {
    Some(o) => assert_eq(pdf_dict_int(pdf_dict_of(o), "V"), 7)
    None => abort("对象 1 缺失")
  }
}

///|
/// 增量更新：同一对象号出现两次，只有 `/Prev` 链里最新那份算数。
test "pdf/xref/incremental-newest-wins" {
  let head = "%PDF-1.4\n1 0 obj\n<< /V 1 >>\nendobj\n"
  let xref_a = head.length()
  let tail_a = "xref\n0 2\n0000000000 65535 f \n" +
    pdf_x_pad10(head.length()) +
    " 00000 n \ntrailer\n<< /Size 2 /Root 1 0 R >>\nstartxref\n" +
    xref_a.to_string() +
    "\n%%EOF\n"
  let base = pdf_t_utf8(head + tail_a)
  // 追加：对象 1 的新版本 + 只列它自己的一段 xref，/Prev 指回老段
  let upd = "1 0 obj\n<< /V 2 >>\nendobj\n"
  let upd_at = base.length()
  let xref_b = upd_at + upd.length()
  let tail_b = "xref\n1 1\n" +
    pdf_x_pad10(upd_at) +
    " 00000 n \ntrailer\n<< /Size 2 /Root 1 0 R /Prev " +
    xref_a.to_string() +
    " >>\nstartxref\n" +
    xref_b.to_string() +
    "\n%%EOF\n"
  let doc = pdf_t_concat(base, pdf_t_utf8(upd + tail_b))
  assert_eq(pdf_xref_start(doc), xref_b)
  let (entries, _) = pdf_xref_chain(doc)
  match entries.get(1) {
    Some(XOff(off)) => assert_eq(off, upd_at)
    _ => abort("增量段应当覆盖对象 1 的偏移")
  }
  let (objs, _) = pdf_scan_objects(doc, b"") catch {
    _ => abort("扫描失败")
  }
  match objs.get(1) {
    Some(o) => assert_eq(pdf_dict_int(pdf_dict_of(o), "V"), 2)
    None => abort("对象 1 缺失")
  }
}

///|
/// 释放条目：老段里对象还在文件里，但新段把它标成 `f`，就不能再被看到。
test "pdf/xref/free-entry-hides-object" {
  let head = "%PDF-1.4\n1 0 obj\n<< /V 1 >>\nendobj\n2 0 obj\n<< /V 9 >>\nendobj\n"
  let at1 = 9
  let at2 = 9 + 26
  let xref_a = head.length()
  let tail_a = "xref\n0 3\n0000000000 65535 f \n" +
    pdf_x_pad10(at1) +
    " 00000 n \n" +
    pdf_x_pad10(at2) +
    " 00000 n \ntrailer\n<< /Size 3 /Root 1 0 R >>\nstartxref\n" +
    xref_a.to_string() +
    "\n%%EOF\n"
  let base = pdf_t_utf8(head + tail_a)
  let xref_b = base.length()
  let tail_b = "xref\n2 1\n0000000000 00001 f \ntrailer\n<< /Size 3 /Root 1 0 R /Prev " +
    xref_a.to_string() +
    " >>\nstartxref\n" +
    xref_b.to_string() +
    "\n%%EOF\n"
  let doc = pdf_t_concat(base, pdf_t_utf8(tail_b))
  let (entries, _) = pdf_xref_chain(doc)
  match entries.get(2) {
    Some(XFree) => ()
    _ => abort("对象 2 应当被标成释放")
  }
  let (objs, _) = pdf_scan_objects(doc, b"") catch {
    _ => abort("扫描失败")
  }
  assert_eq(objs.contains(2), false)
  match objs.get(1) {
    Some(_) => ()
    None => abort("对象 1 不应当被连坐")
  }
}

///|
/// 对象流：页树对象全在 `/Type /ObjStm` 里，xref 流用 type 2 指向它。
test "pdf/xref/objstm-expand" {
  let o1 = "<</Type/Catalog/Pages 2 0 R>>"
  let o2 = "<</Type/Pages/Kids[]/Count 0>>"
  let hdr = "1 0 2 " + (o1.length() + 1).to_string() + " "
  let payload = pdf_t_utf8(hdr + o1 + " " + o2)
  let z = pdf_t_zlib_stored(payload)
  let head = "%PDF-1.5\n3 0 obj\n<</Type/ObjStm/N 2/First " +
    hdr.length().to_string() +
    "/Filter/FlateDecode/Length " +
    z.length().to_string() +
    ">>\nstream\n"
  let off3 = head.length()
  let mid = pdf_t_concat(pdf_t_utf8(head), z)
  let mid2 = pdf_t_concat(mid, pdf_t_utf8("\nendstream\nendobj\n"))
  let off4 = mid2.length()
  let rows : Array[Byte] = []
  for
    r in [
      pdf_x_row(0, 0, 0),
      pdf_x_row(2, 3, 0),
      pdf_x_row(2, 3, 1),
      pdf_x_row(1, off3, 0),
      pdf_x_row(1, off4, 0),
    ] {
    for b in r {
      rows.push(b)
    }
  }
  let zx = pdf_t_zlib_stored(Bytes::from_array(rows))
  let xhead = "4 0 obj\n<</Type/XRef/Size 5/W[1 4 2]/Root 1 0 R/Filter/FlateDecode/Length " +
    zx.length().to_string() +
    ">>\nstream\n"
  let doc = pdf_t_concat(
    pdf_t_concat(mid2, pdf_t_utf8(xhead)),
    pdf_t_concat(
      zx,
      pdf_t_utf8(
        "\nendstream\nendobj\nstartxref\n" + off4.to_string() + "\n%%EOF\n",
      ),
    ),
  )
  let (entries, _) = pdf_xref_chain(doc)
  assert_eq(entries.length(), 5)
  match entries.get(1) {
    Some(XStm(stm)) => assert_eq(stm, 3)
    _ => abort("对象 1 应当指向对象流 3")
  }
  // 全文扫描看不到对象 1/2（它们在流里），必须靠对象流展开补回来
  let (objs, _) = pdf_scan_objects(doc, b"") catch {
    _ => abort("扫描失败")
  }
  match objs.get(1) {
    Some(o) => assert_eq(pdf_dict_name(pdf_dict_of(o), "Type"), "Catalog")
    None => abort("对象 1 未能从对象流解出")
  }
  match objs.get(2) {
    Some(o) => assert_eq(pdf_dict_name(pdf_dict_of(o), "Type"), "Pages")
    None => abort("对象 2 未能从对象流解出")
  }
}

///|
/// 对象流里被新版本覆盖的对象不能复活：新段用偏移直指，旧对象流里的同名号必须让位。
test "pdf/xref/objstm-does-not-resurrect" {
  let o1 = "<</Type/Catalog/Pages 2 0 R>>"
  let hdr = "1 0 "
  let payload = pdf_t_utf8(hdr + o1)
  let z = pdf_t_zlib_stored(payload)
  let head = "%PDF-1.4\n3 0 obj\n<</Type/ObjStm/N 1/First " +
    hdr.length().to_string() +
    "/Filter/FlateDecode/Length " +
    z.length().to_string() +
    ">>\nstream\n"
  let off3 = head.length()
  let mid = pdf_t_concat(pdf_t_utf8(head), z)
  let mid2 = pdf_t_concat(mid, pdf_t_utf8("\nendstream\nendobj\n"))
  let xref_a = mid2.length()
  let tail_a = "xref\n0 4\n0000000000 65535 f \n" +
    pdf_x_pad10(0) +
    " 00000 n \n" +
    pdf_x_pad10(0) +
    " 00000 n \n" +
    pdf_x_pad10(off3) +
    " 00000 n \ntrailer\n<< /Size 4 /Root 1 0 R >>\nstartxref\n" +
    xref_a.to_string() +
    "\n%%EOF\n"
  let base = pdf_t_concat(mid2, pdf_t_utf8(tail_a))
  // 新版本：对象 1 直接写在文件里
  let upd = "1 0 obj\n<</Type/Catalog/Pages 2 0 R/V 2>>\nendobj\n"
  let upd_at = base.length()
  let xref_b = upd_at + upd.length()
  let tail_b = "xref\n1 1\n" +
    pdf_x_pad10(upd_at) +
    " 00000 n \ntrailer\n<< /Size 4 /Root 1 0 R /Prev " +
    xref_a.to_string() +
    " >>\nstartxref\n" +
    xref_b.to_string() +
    "\n%%EOF\n"
  let doc = pdf_t_concat(base, pdf_t_utf8(upd + tail_b))
  let (objs, _) = pdf_scan_objects(doc, b"") catch {
    _ => abort("扫描失败")
  }
  match objs.get(1) {
    Some(o) => assert_eq(pdf_dict_int(pdf_dict_of(o), "V"), 2)
    None => abort("对象 1 缺失")
  }
}

///|
/// `/Predictor 12`（PNG Up）的 xref 流：每行加一个 filter 字节，值是与上一行同列的差。
test "pdf/xref/stream-predictor-12" {
  let r0 = pdf_x_row(0, 0, 0)
  let r1 = pdf_x_row(1, 100, 0)
  let enc : Array[Byte] = []
  enc.push(b'\x02')
  for i in 0..<7 {
    enc.push(r0[i])
  }
  enc.push(b'\x02')
  for i in 0..<7 {
    enc.push((r1[i].to_int() - r0[i].to_int()).to_byte())
  }
  let d : Map[String, PdfObj] = Map([])
  d.set("W", PdfArr([PdfNum(1.0), PdfNum(4.0), PdfNum(2.0)]))
  d.set("Size", PdfNum(2.0))
  let parms : Map[String, PdfObj] = Map([])
  parms.set("Predictor", PdfNum(12.0))
  parms.set("Columns", PdfNum(7.0))
  d.set("DecodeParms", PdfDict(parms))
  // 走真实解码路径：先 Flate，再按 Predictor 12 反预测
  d.set("Filter", PdfName("FlateDecode"))
  let raw = pdf_t_zlib_stored(Bytes::from_array(enc))
  let plain = pdf_xref_stream_bytes(d, raw)
  assert_eq(plain.length(), 14)
  let es = pdf_xref_stream_entries(d, plain)
  assert_eq(es.length(), 2)
  match es[0] {
    (id, XFree) => assert_eq(id, 0)
    _ => abort("第 0 行应当是释放")
  }
  match es[1] {
    (id, XOff(off)) => {
      assert_eq(id, 1)
      assert_eq(off, 100)
    }
    _ => abort("第 1 行应当指到偏移 100")
  }
}

///|
/// xref 坏掉（`startxref` 指向垃圾）时不能整体失败：全文扫描兜底仍然能出图。
test "pdf/xref/broken-startxref-falls-back" {
  let doc = pdf_t_utf8(
    "%PDF-1.4\n5 0 obj\n<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 1 >>\nstream\n\u{80}\nendstream\nendobj\n3 0 obj\n<< /Type /Page /Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>\nendobj\nstartxref\n999999\n%%EOF\n",
  )
  assert_eq(pdf_xref_start(doc), -1)
  let (entries, _) = pdf_xref_chain(doc)
  assert_eq(entries.length(), 0)
  assert_eq(pdf_page_count(doc), 1)
}

///|
/// 半字节 → ASCII（大写十六进制）。
fn pdf_x_nib(v : Int32) -> Byte {
  if v < 10 {
    (48 + v).to_byte()
  } else {
    (55 + v).to_byte()
  }
}

///|
/// 十六进制编码，用来构造 `/ASCIIHexDecode` 的 xref 流。
fn pdf_x_hex(raw : Bytes) -> Bytes {
  let out : Array[Byte] = []
  for b in raw {
    let v = b.to_int()
    out.push(pdf_x_nib((v >> 4) & 15))
    out.push(pdf_x_nib(v & 15))
  }
  out.push(b'>')
  Bytes::from_array(out)
}

///|
/// 混合引用文件：经典表负责普通对象，`/XRefStm` 补压缩对象。
test "pdf/xref/hybrid-xrefstm" {
  let head = "%PDF-1.4\n1 0 obj\n<< /V 1 >>\nendobj\n"
  let at1 = 9
  // 交叉引用流对象（对象 3），内容用 ASCIIHex 包一层
  let rows : Array[Byte] = []
  for r in [pdf_x_row(2, 3, 0)] {
    for b in r {
      rows.push(b)
    }
  }
  let hex = pdf_x_hex(Bytes::from_array(rows))
  let xhead = "3 0 obj\n<</Type/XRef/Size 4/W[1 4 2]/Index[2 1]/Filter/ASCIIHexDecode/Length " +
    hex.length().to_string() +
    ">>\nstream\n"
  let at3 = head.length()
  let mid = pdf_t_concat(pdf_t_utf8(head + xhead), hex)
  let mid2 = pdf_t_concat(mid, pdf_t_utf8("\nendstream\nendobj\n"))
  let xref_at = mid2.length()
  let tail = "xref\n1 1\n" +
    pdf_x_pad10(at1) +
    " 00000 n \ntrailer\n<< /Size 4 /Root 1 0 R /XRefStm " +
    at3.to_string() +
    " >>\nstartxref\n" +
    xref_at.to_string() +
    "\n%%EOF\n"
  let doc = pdf_t_concat(mid2, pdf_t_utf8(tail))
  let (entries, _) = pdf_xref_chain(doc)
  match entries.get(1) {
    Some(XOff(off)) => assert_eq(off, at1)
    _ => abort("表里的对象 1 应当保留")
  }
  match entries.get(2) {
    Some(XStm(stm)) => assert_eq(stm, 3)
    _ => abort("/XRefStm 里的压缩对象 2 应当被并入")
  }
}

///|
/// `/W [0 2 1]`：第一列宽 0 时类型缺省为 1（普通偏移），`/Index` 指定分段。
test "pdf/xref/stream-w0-index" {
  let rows : Array[Byte] = []
  for r in [pdf_x_row(1, 500, 0), pdf_x_row(1, 900, 0)] {
    // 跳过类型列（宽 0），只留 4+2
    for i in 1..<7 {
      rows.push(r[i])
    }
  }
  let z = pdf_t_zlib_stored(Bytes::from_array(rows))
  let d : Map[String, PdfObj] = Map([])
  d.set("W", PdfArr([PdfNum(0.0), PdfNum(4.0), PdfNum(2.0)]))
  d.set("Index", PdfArr([PdfNum(5.0), PdfNum(2.0)]))
  d.set("Filter", PdfName("FlateDecode"))
  let plain = pdf_xref_stream_bytes(d, z)
  let es = pdf_xref_stream_entries(d, plain)
  assert_eq(es.length(), 2)
  match es[0] {
    (id, XOff(off)) => {
      assert_eq(id, 5)
      assert_eq(off, 500)
    }
    _ => abort("宽 0 的类型列应当缺省成 1")
  }
  match es[1] {
    (id, XOff(off)) => {
      assert_eq(id, 6)
      assert_eq(off, 900)
    }
    _ => abort("第二行 id 应当从 /Index 起算")
  }
}

///|
/// xref 流缺 `/Length` 时按 `endstream` 切，不能把尾部垃圾吃进载荷。
test "pdf/xref/stream-no-length" {
  let rows : Array[Byte] = []
  for r in [pdf_x_row(1, 42, 0)] {
    for b in r {
      rows.push(b)
    }
  }
  let z = pdf_t_zlib_stored(Bytes::from_array(rows))
  let xhead = "2 0 obj\n<</Type/XRef/Size 3/W[1 4 2]/Index[7 1]/Filter/FlateDecode>>\nstream\n"
  let at2 = "%PDF-1.4\n".length()
  let doc = pdf_t_concat(
    pdf_t_utf8("%PDF-1.4\n" + xhead),
    pdf_t_concat(
      z,
      pdf_t_utf8(
        "\nendstream\nendobj\nstartxref\n" + at2.to_string() + "\n%%EOF\n",
      ),
    ),
  )
  let (entries, _) = pdf_xref_chain(doc)
  match entries.get(7) {
    Some(XOff(off)) => assert_eq(off, 42)
    _ => abort("无 /Length 的 xref 流也应当能解")
  }
}

///|
/// 对象流 `/N` 缺失或越界时安静跳过，不能让整份文档失败。
test "pdf/xref/objstm-malformed" {
  let head = "%PDF-1.4\n3 0 obj\n<</Type/ObjStm/First 0/Length 2>>\nstream\nab\nendstream\nendobj\n"
  let at3 = 9
  let xref_at = head.length()
  let rows : Array[Byte] = []
  for r in [pdf_x_row(2, 3, 0)] {
    for b in r {
      rows.push(b)
    }
  }
  let xhead = "4 0 obj\n<</Type/XRef/Size 5/W[1 4 2]/Index[1 1]/Filter/ASCIIHexDecode/Length " +
    (rows.length() * 2 + 1).to_string() +
    ">>\nstream\n"
  let doc = pdf_t_concat(
    pdf_t_utf8(head + xhead),
    pdf_t_concat(
      pdf_x_hex(Bytes::from_array(rows)),
      pdf_t_utf8(
        "\nendstream\nendobj\nxref\n0 1\n0000000000 65535 f \ntrailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n" +
        xref_at.to_string() +
        "\n%%EOF\n",
      ),
    ),
  )
  let (objs, _) = pdf_scan_objects(doc, b"") catch {
    _ => abort("扫描失败")
  }
  assert_eq(objs.contains(1), false)
  assert_eq(at3, 9)
}

///|
/// 偏移处对象号与 xref 声明不一致时按「条目坏了」处理，绝不把别人的对象塞进去。
test "pdf/xref/load-at-id-mismatch" {
  let doc = pdf_t_utf8("7 0 obj\n<< /V 7 >>\nendobj\n")
  assert_eq(pdf_xref_load_at2(doc, 0, 7) is Some(_), true)
  assert_eq(pdf_xref_load_at2(doc, 0, 8) is None, true)
  assert_eq(pdf_xref_load_at2(doc, 100000, 7) is None, true)
}

///|
/// 经典表用 `\r\n` 断行（不少老写出端就这么写）。
test "pdf/xref/crlf-table" {
  let head = "%PDF-1.4\r\n1 0 obj\r\n<< /V 3 >>\r\nendobj\r\n"
  let xref_at = head.length()
  let tail = "xref\r\n0 2\r\n0000000000 65535 f \r\n" +
    pdf_x_pad10(9) +
    " 00000 n \r\ntrailer\r\n<< /Size 2 /Root 1 0 R >>\r\nstartxref\r\n" +
    xref_at.to_string() +
    "\r\n%%EOF\r\n"
  let doc = pdf_t_utf8(head + tail)
  let (entries, _) = pdf_xref_chain(doc)
  assert_eq(entries.length(), 2)
  match entries.get(1) {
    Some(XOff(off)) => assert_eq(off, 9)
    _ => abort("CRLF 表也要能读")
  }
}

///|
/// 交叉引用区偏移越界、以及 `startxref` 指到文件外时一律当「没有 xref」。
test "pdf/xref/section-out-of-range" {
  let doc = pdf_t_utf8(
    "%PDF-1.4\n1 0 obj\n<< /V 1 >>\nendobj\nstartxref\n99999999\n%%EOF\n",
  )
  assert_eq(pdf_xref_start(doc), -1)
  let (e1, t1) = pdf_xref_section(doc, -1)
  assert_eq(e1.length(), 0)
  assert_eq(t1.length(), 0)
  let (e2, t2) = pdf_xref_section(doc, 100000)
  assert_eq(e2.length(), 0)
  assert_eq(t2.length(), 0)
  // 偏移落在文件里但那里既不是 `xref` 也不是间接对象头
  let (e3, _) = pdf_xref_section(doc, 3)
  assert_eq(e3.length(), 0)
}

///|
/// 偏移处是个普通字典对象（没有 `stream`）时，按「不是 xref 流」处理，条目为空。
test "pdf/xref/section-plain-dict" {
  let head = "%PDF-1.4\n2 0 obj\n<</Type/XRef/Size 3>>\nendobj\n"
  let doc = pdf_t_utf8(head)
  let (entries, trailer) = pdf_xref_section(doc, 9)
  assert_eq(entries.length(), 0)
  assert_eq(pdf_dict_int(trailer, "Size"), 3)
}

///|
/// `/W` 缺失或只有一列时无法切行，返回空而不是错切。
test "pdf/xref/entries-bad-w" {
  let empty : Map[String, PdfObj] = Map([])
  assert_eq(pdf_xref_stream_entries(empty, Bytes::from_array([])).length(), 0)
  let d : Map[String, PdfObj] = Map([])
  d.set("W", PdfArr([PdfNum(1.0), PdfNum(0.0), PdfNum(2.0)]))
  d.set("Size", PdfNum(4.0))
  assert_eq(pdf_xref_stream_entries(d, pdf_t_utf8("abcdef")).length(), 0)
  let d2 : Map[String, PdfObj] = Map([])
  d2.set("W", PdfArr([PdfNum(1.0)]))
  assert_eq(pdf_xref_stream_entries(d2, pdf_t_utf8("abcdef")).length(), 0)
}

///|
/// 最新 trailer 缺键时从老段补齐（真实增量文件常见：新段只写 `/Prev`）。
test "pdf/xref/trailer-fill-from-older" {
  let head = "%PDF-1.4\n1 0 obj\n<< /V 1 >>\nendobj\n"
  let xref_a = head.length()
  let tail_a = "xref\n0 2\n0000000000 65535 f \n" +
    pdf_x_pad10(9) +
    " 00000 n \ntrailer\n<< /Size 2 /Root 1 0 R /ID[<AB><CD>] >>\nstartxref\n" +
    xref_a.to_string() +
    "\n%%EOF\n"
  let base = pdf_t_utf8(head + tail_a)
  let xref_b = base.length()
  let tail_b = "xref\n1 1\n" +
    pdf_x_pad10(9) +
    " 00000 n \ntrailer\n<< /Size 2 /Prev " +
    xref_a.to_string() +
    " >>\nstartxref\n" +
    xref_b.to_string() +
    "\n%%EOF\n"
  let doc = pdf_t_concat(base, pdf_t_utf8(tail_b))
  let (_, trailer) = pdf_xref_chain(doc)
  match trailer.get("Root") {
    Some(PdfRef(n)) => assert_eq(n, 1)
    _ => abort("新段没写 /Root，应当从老段补上")
  }
  assert_eq(trailer.contains("ID"), true)
}

///|
/// 释放条目指向一个本来就不存在的对象、对象流引用缺失时，都只跳过。
test "pdf/xref/apply-missing-ok" {
  let head = "%PDF-1.4\n1 0 obj\n<< /V 1 >>\nendobj\n"
  let xref_a = head.length()
  let tail_a = "xref\n0 2\n0000000000 65535 f \n" +
    pdf_x_pad10(9) +
    " 00000 n \ntrailer\n<< /Size 2 /Root 1 0 R >>\nstartxref\n" +
    xref_a.to_string() +
    "\n%%EOF\n"
  let base = pdf_t_utf8(head + tail_a)
  let xref_b = base.length()
  let tail_b = "xref\n1 1\n0000000000 00001 f \n42 1\n0000000000 00001 f \ntrailer\n<< /Size 43 /Root 1 0 R /Prev " +
    xref_a.to_string() +
    " >>\nstartxref\n" +
    xref_b.to_string() +
    "\n%%EOF\n"
  let doc = pdf_t_concat(base, pdf_t_utf8(tail_b))
  let (entries, _) = pdf_xref_chain(doc)
  match entries.get(42) {
    Some(XFree) => ()
    _ => abort("对象 42 应当被标成释放")
  }
  // 对象 42 从来没出现过，删除必须是空操作
  let (objs, _) = pdf_scan_objects(doc, b"") catch {
    _ => abort("扫描失败")
  }
  assert_eq(objs.contains(1), false)
  assert_eq(objs.contains(42), false)
  // 引用一个不存在的对象流也不能炸
  let entries2 : Map[Int32, PdfXRefEntry] = Map([])
  entries2.set(7, XStm(99))
  let objs2 : Map[Int32, PdfObj] = Map([])
  let order2 : Array[Int32] = []
  pdf_xref_expand_objstm(objs2, order2, entries2, Map([]))
  assert_eq(objs2.length(), 0)
}

///|
/// 间接 `/Length`：扫描时只按 `endstream` 切，等 `6 0 R` 的值对象到位后按真值重切。
test "pdf/xref/indirect-length-reslice" {
  // 载荷里自带 "endstream" 字节，按关键字切必然截断
  let payload = pdf_t_utf8("\u{80}endstream" + "AAAAAAAA")
  let head = pdf_t_utf8("%PDF-1.4\n5 0 obj\n<< /Length 6 0 R >>\nstream\n")
  let doc = pdf_t_concat(
    head,
    pdf_t_concat(
      payload,
      pdf_t_utf8("\nendstream\nendobj\n6 0 obj\n17\nendobj\n"),
    ),
  )
  let dd : Map[String, PdfObj] = Map([])
  dd.set("Length", PdfRef(6))
  let objs : Map[Int32, PdfObj] = Map([])
  objs.set(5, PdfStream(dd, pdf_t_utf8("\u{80}endstream")))
  objs.set(6, PdfNum(17.0))
  let pstarts : Map[Int32, Int32] = Map([])
  pstarts.set(5, head.length())
  pdf_resolve_lengths(doc, objs, pstarts)
  match objs.get(5) {
    Some(PdfStream(_, p)) => assert_eq(p.length(), 17)
    _ => abort("对象 5 应当还是流")
  }
}

///|
/// `/Length` 指向的不是数字、或长度越过文件尾时，保持扫描结果不动。
test "pdf/xref/indirect-length-bad-target" {
  let doc = pdf_t_utf8(
    "%PDF-1.4\n5 0 obj\n<< /Length 6 0 R >>\nstream\nabcdefg\nendstream\nendobj\n",
  )
  let dd : Map[String, PdfObj] = Map([])
  dd.set("Length", PdfRef(6))
  let objs : Map[Int32, PdfObj] = Map([])
  objs.set(5, PdfStream(dd, pdf_t_utf8("abcdefg")))
  let pstarts : Map[Int32, Int32] = Map([])
  pstarts.set(5, 40)
  // 6 号缺失
  pdf_resolve_lengths(doc, objs, pstarts)
  match objs.get(5) {
    Some(PdfStream(_, p)) => assert_eq(p.length(), 7)
    _ => abort("缺目标时应当保持原样")
  }
  // 6 号是字典（不是数字）
  objs.set(6, PdfDict(Map([])))
  pdf_resolve_lengths(doc, objs, pstarts)
  match objs.get(5) {
    Some(PdfStream(_, p)) => assert_eq(p.length(), 7)
    _ => abort("目标非数字时应当保持原样")
  }
  // 6 号数字越界
  objs.set(6, PdfNum(100000.0))
  pdf_resolve_lengths(doc, objs, pstarts)
  match objs.get(5) {
    Some(PdfStream(_, p)) => assert_eq(p.length(), 7)
    _ => abort("越界时应当保持原样")
  }
}

///|
/// 对象头 `N G obj` 里的 G 是代（generation）。加密文件的每个流按 `(对象号, 代)` 派生对象密钥，
/// 老实现一律按 0 代算，gen>0 的文件会解出乱码。

///|
/// 对象头 `N G obj` 里的 G 是代（generation）：加密文件按 `(对象号, 代)` 派生对象密钥，
/// 一律按 0 代算就会把 gen>0 的流解成乱码。两段样本由 Python 独立实现（MD5+RC4 手写）
/// 生成，密文相同、只有对象头里的代不同。

///|
/// 对象头 `N G obj` 里的 G 是代（generation）：加密文件按 `(对象号, 代)` 派生对象密钥，
/// 一律按 0 代算就会把 gen>0 的流解成乱码。两段样本由 Python 独立实现（MD5+RC4 手写）
/// 生成，密文相同、只有对象头里的代不同。
test "pdf/xref/gen-from-header" {
  let empty = Bytes::make(0, b'\x00')
  let plain = pdf_crypt_hex_bytes("0050A0F0F0A05000204080C0C0804020")
  let doc3 = pdf_crypt_hex_bytes(
    "255044462D312E340A372033206F626A0A3C3C2F4C656E6774682031363E3E0A73747265616D0A41B9A8132A52F1CB9B5283F7D34271C20A656E6473747265616D0A656E646F626A0A747261696C65720A3C3C2F456E63727970743C3C2F46696C7465722F5374616E646172642F5620322F5220332F4C656E677468203132382F50202D342F4F203C306633663737633261666662656535326534366531666632373032346234353439646233313463366637653435303135656663356338646333626435366130393E2F55203C393737666263313238316239666166326231613766353330383433336238383130303030303030303030303030303030303030303030303030303030303030303E3E3E2F49445B3C30303131323233333434353536363737383839396161626263636464656566663E3C30303131323233333434353536363737383839396161626263636464656566663E5D3E3E0A2525454F460A",
  )
  let doc0 = pdf_crypt_hex_bytes(
    "255044462D312E340A372030206F626A0A3C3C2F4C656E6774682031363E3E0A73747265616D0A41B9A8132A52F1CB9B5283F7D34271C20A656E6473747265616D0A656E646F626A0A747261696C65720A3C3C2F456E63727970743C3C2F46696C7465722F5374616E646172642F5620322F5220332F4C656E677468203132382F50202D342F4F203C306633663737633261666662656535326534366531666632373032346234353439646233313463366637653435303135656663356338646333626435366130393E2F55203C393737666263313238316239666166326231613766353330383433336238383130303030303030303030303030303030303030303030303030303030303030303E3E3E2F49445B3C30303131323233333434353536363737383839396161626263636464656566663E3C30303131323233333434353536363737383839396161626263636464656566663E5D3E3E0A2525454F460A",
  )
  let (objs3, _) = pdf_scan_objects(doc3, empty) catch {
    _ => abort("scan 抛错")
  }
  match objs3.get(7) {
    Some(PdfStream(_, p3)) => assert_eq(p3, plain)
    _ => abort("7 号流缺失")
  }
  // 同一段密文、头里写 0 代：派生出的密钥不同，必然解错——证明代真的被用上了
  let (objs0, _) = pdf_scan_objects(doc0, empty) catch {
    _ => abort("scan 抛错")
  }
  match objs0.get(7) {
    Some(PdfStream(_, p0)) => assert_true(p0 != plain)
    _ => abort("7 号流缺失")
  }
}

///|
/// xref 标了 free、但活对象还引用它：捡回来；没人引用就真删掉。
test "pdf/xref/free-but-referenced" {
  let objs : Map[Int32, PdfObj] = Map([
    (1, PdfDict(Map([("Pages", PdfRef(5))]))),
    (2, PdfDict(Map([("Type", PdfName("Page"))]))),
  ])
  let freed : Map[Int32, PdfObj] = Map([
    (5, PdfDict(Map([("Type", PdfName("Pages")), ("Kids", PdfArr([]))]))),
    // 9 号没人引用，应当继续保持删除
    (9, PdfDict(Map([("Type", PdfName("Page"))]))),
  ])
  pdf_xref_prune_freed(objs, freed)
  assert_true(objs.contains(5))
  assert_true(!objs.contains(9))
  match objs.get(5) {
    Some(o) => assert_eq(pdf_dict_name(pdf_dict_of(o), "Type"), "Pages")
    _ => abort("5 号应被捡回")
  }
}

///|
test "pdf/xref/refers-to-depth" {
  // 嵌套数组 / 字典里的引用要能挖到；超过 32 层就放弃（防止坏文件把栈打穿）
  let deep : PdfObj = PdfArr([PdfArr([PdfDict(Map([("X", PdfRef(42))]))])])
  assert_true(pdf_obj_refers_to(deep, 42, 0))
  assert_true(!pdf_obj_refers_to(deep, 43, 0))
  assert_true(!pdf_obj_refers_to(PdfRef(42), 42, 33))
}
