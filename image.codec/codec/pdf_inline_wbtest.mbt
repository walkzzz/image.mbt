/// PDF 内联图像（BI/ID/EI，S38 / M21）白盒测试。

///|
/// 造一个「页内容流里带内联图像」的 PDF：4 号对象是内容流，页资源为空
/// （内联图像本来就不进 /Resources）。
fn pdf_inl_doc(content : Bytes, dict_extra : String) -> Bytes {
  let head = pdf_t_utf8(
    "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n" +
    "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n" +
    "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 8 8] " +
    "/Resources << >> /Contents 4 0 R >>\nendobj\n" +
    "4 0 obj\n<< /Length " +
    content.length().to_string() +
    dict_extra +
    " >>\nstream\n",
  )
  let tail = pdf_t_utf8(
    "\nendstream\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n",
  )
  pdf_t_concat(pdf_t_concat(head, content), tail)
}

///|
/// 内容流：`cm` 摆放 + `BI … ID <payload> EI` + 收尾 `Q`。
fn pdf_inl_content(params : String, payload : Bytes) -> Bytes {
  let head = pdf_t_utf8("q 8 0 0 8 0 0 cm BI " + params + " ID ")
  let tail = pdf_t_utf8("\nEI Q\n")
  pdf_t_concat(pdf_t_concat(head, payload), tail)
}

///|
test "pdf/inline: 无滤镜 RGB 2x2" {
  let payload : Array[Byte] = [
    b'\x0a', b'\x14', b'\x1e', b'\x28', b'\x32', b'\x3c', b'\x46', b'\x50', b'\x5a',
    b'\x64', b'\x6e', b'\x78',
  ]
  let doc = pdf_inl_doc(
    pdf_inl_content("/W 2 /H 2 /CS /RGB /BPC 8", Bytes::from_array(payload)),
    "",
  )
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("inline raw rgb failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  let im = imgs[0]
  assert_eq(im.page, 1)
  assert_eq(im.width, 2)
  assert_eq(im.height, 2)
  assert_eq(im.channels, 3)
  assert_eq(im.data.length(), 12)
  assert_eq(im.data[0].to_int(), 10)
  assert_eq(im.data[11].to_int(), 120)
}

///|
test "pdf/inline: 缩写键 + Flate" {
  let raw : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04']
  let flate = pdf_t_zlib_stored(Bytes::from_array(raw))
  let doc = pdf_inl_doc(
    pdf_inl_content("/W 2 /H 2 /CS /G /BPC 8 /F /Fl /L 4", flate),
    "",
  )
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("inline flate failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  let im = imgs[0]
  assert_eq(im.channels, 1)
  assert_eq(im.width, 2)
  assert_eq(im.height, 2)
  assert_eq(im.data[0].to_int(), 1)
  assert_eq(im.data[3].to_int(), 4)
}

///|
test "pdf/inline: ASCIIHex" {
  let hex = pdf_t_utf8("0a141e28")
  let doc = pdf_inl_doc(
    pdf_inl_content("/W 2 /H 2 /CS /G /BPC 8 /F /AHx", hex),
    "",
  )
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("inline ahx failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  let im = imgs[0]
  assert_eq(im.data.length(), 4)
  assert_eq(im.data[0].to_int(), 10)
  assert_eq(im.data[3].to_int(), 40)
}

///|
test "pdf/inline: /D 数组反相" {
  let payload : Array[Byte] = [b'\x00', b'\x40', b'\x80', b'\xff']
  let doc = pdf_inl_doc(
    pdf_inl_content(
      "/W 2 /H 2 /CS /G /BPC 8 /D [1 0]",
      Bytes::from_array(payload),
    ),
    "",
  )
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("inline decode array failed: \{e}")
  }
  let im = imgs[0]
  assert_eq(im.data[0].to_int(), 255)
  assert_eq(im.data[1].to_int(), 191)
  assert_eq(im.data[2].to_int(), 127)
  assert_eq(im.data[3].to_int(), 0)
}

///|
test "pdf/inline: 一页两张按内容顺序" {
  let a : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04']
  let b : Array[Byte] = [b'\x09', b'\x08', b'\x07', b'\x06']
  let body1 = pdf_inl_content("/W 2 /H 2 /CS /G /BPC 8", Bytes::from_array(a))
  let body2 = pdf_inl_content(
    "/W 1 /H 1 /CS /G /BPC 8",
    Bytes::from_array([b'\x7f']),
  )
  let doc = pdf_inl_doc(pdf_t_concat(body1, body2), "")
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("inline two failed: \{e}")
  }
  assert_eq(imgs.length(), 2)
  assert_eq(imgs[0].data[0].to_int(), 1)
  assert_eq(imgs[1].width, 1)
  assert_eq(imgs[1].data[0].to_int(), 127)
  let _ = b
}

///|
test "pdf/inline: 无 XObject 时页树接口拿到内联图" {
  let payload : Array[Byte] = [b'\x11', b'\x22', b'\x33', b'\x44']
  let doc = pdf_inl_doc(
    pdf_inl_content("/W 2 /H 2 /CS /G /BPC 8", Bytes::from_array(payload)),
    "",
  )
  // 扫描法只认 XObject，内联图不进这里
  assert_eq(pdf_image_count(doc), 0)
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("inline fallback failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].width, 2)
  assert_eq(imgs[0].data[1].to_int(), 0x22)
}

///|
test "pdf/inline: /Contents 是数组时也能扫到" {
  let a : Array[Byte] = [b'\x05', b'\x06', b'\x07', b'\x08']
  let c1 = pdf_t_utf8("q 8 0 0 8 0 0 cm\n")
  let c2 = pdf_inl_content("/W 2 /H 2 /CS /G /BPC 8", Bytes::from_array(a))
  let head = pdf_t_utf8(
    "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n" +
    "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n" +
    "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 8 8] " +
    "/Resources << >> /Contents [4 0 R 5 0 R] >>\nendobj\n",
  )
  let o4 = pdf_t_concat(
    pdf_t_utf8("4 0 obj\n<< /Length \{c1.length()} >>\nstream\n"),
    pdf_t_concat(c1, pdf_t_utf8("\nendstream\nendobj\n")),
  )
  let o5 = pdf_t_concat(
    pdf_t_utf8("5 0 obj\n<< /Length \{c2.length()} >>\nstream\n"),
    pdf_t_concat(c2, pdf_t_utf8("\nendstream\nendobj\n")),
  )
  let tail = pdf_t_utf8("trailer\n<< /Root 1 0 R >>\n%%EOF\n")
  let doc = pdf_t_join([head, o4, o5, tail])
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("inline contents-array failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].data[0].to_int(), 5)
}

///|
test "pdf/inline: /CS 数组明确拒绝" {
  let doc = pdf_inl_doc(
    pdf_inl_content("[/I /RGB 1 <000000>]", pdf_t_utf8("x")),
    "",
  )
  let err = try {
    let _ = pdf_page_images_all(doc, 16)
    ""
  } catch {
    @types.LoadError::UnsupportedFormat(m) => m
    e => "other: \{e}"
  }
  // 内联图解析失败会被吞掉（不让整页读图失败），所以这里只能确认不炸；
  // 真正要钉死的是 /CS 数组走 pdf_inline_cs 时抛 UnsupportedFormat。
  assert_eq(err, "")
}

///|
test "pdf/inline: pdf_inline_cs 数组拒绝 / 缩写归一" {
  let e = try {
    let _ = pdf_inline_cs(PdfArr([PdfName("I"), PdfName("RGB")]))
    ""
  } catch {
    @types.LoadError::UnsupportedFormat(m) => m
    x => "other: \{x}"
  }
  assert_true(e.contains("内联图像"))
  assert_true(e.contains("/CS"))
  match pdf_inline_cs(PdfName("RGB")) {
    PdfName(n) => assert_eq(n, "DeviceRGB")
    _ => abort("cs name not normalized")
  }
  match pdf_inline_cs(PdfName("CMYK")) {
    PdfName(n) => assert_eq(n, "DeviceCMYK")
    _ => abort("cs name not normalized")
  }
}

///|
test "pdf/inline: 缺 /H 报 DecodeFailed" {
  let doc = pdf_inl_doc(
    pdf_inl_content("/W 2 /CS /G /BPC 8", pdf_t_utf8("ab")),
    "",
  )
  let err = try {
    let _ = pdf_page_images_all(doc, 16)
    ""
  } catch {
    @types.LoadError::DecodeFailed(m) => m
    e => "other: \{e}"
  }
  assert_eq(err, "")
  // 直接打 pdf_decode_inline_image 才看得到真实错误
  let d : Map[String, PdfObj] = Map([
    ("Width", PdfNum(2.0)),
    ("ColorSpace", PdfName("DeviceGray")),
  ])
  let e2 = try {
    let _ = pdf_decode_inline_image(Map([]), d, pdf_t_utf8("ab"), 1)
    ""
  } catch {
    @types.LoadError::DecodeFailed(m) => m
    x => "other: \{x}"
  }
  assert_true(e2.contains("内联图像"))
  assert_true(e2.contains("/H"))
}

///|
test "pdf/inline: /IM 蒙版明确拒绝" {
  let d : Map[String, PdfObj] = Map([
    ("Width", PdfNum(2.0)),
    ("Height", PdfNum(2.0)),
    ("ImageMask", PdfNum(1.0)),
  ])
  let e = try {
    let _ = pdf_decode_inline_image(Map([]), d, pdf_t_utf8("ab"), 1)
    ""
  } catch {
    @types.LoadError::UnsupportedFormat(m) => m
    x => "other: \{x}"
  }
  assert_true(e.contains("stencil"))
}

///|
test "pdf/inline: 内容流用未知滤镜时不炸、只是没有内联图" {
  let payload : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04']
  let body = pdf_inl_content(
    "/W 2 /H 2 /CS /G /BPC 8",
    Bytes::from_array(payload),
  )
  let doc = pdf_inl_doc(body, "/Filter /JPXDecode")
  // 内容流解不开 → 返回空内容 → 这页没有内联图，但整份 PDF 不能报错
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("unknown content filter should not raise: \{e}")
  }
  assert_eq(imgs.length(), 0)
}

///|
test "pdf/inline: 页没有 /Contents 时返回空" {
  let head = pdf_t_utf8(
    "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n" +
    "2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n" +
    "3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 8 8] /Resources << >> >>\nendobj\n" +
    "trailer\n<< /Root 1 0 R >>\n%%EOF\n",
  )
  let imgs = pdf_page_images_by_tree(head, 10) catch {
    e => abort("page without contents should not raise: \{e}")
  }
  assert_eq(imgs.length(), 0)
  // 直接打内容流出口：页对象里没有 /Contents
  assert_eq(pdf_page_content_bytes(Map([]), 3).length(), 0)
}

///|
test "pdf/inline: 缺 EI 时把剩余字节当载荷" {
  // 内容流以载荷收尾、没有 EI：按「到 EOF」切，仍应解出 2x2
  let payload : Array[Byte] = [b'\x21', b'\x22', b'\x23', b'\x24']
  let head = pdf_t_utf8("q 8 0 0 8 0 0 cm BI /W 2 /H 2 /CS /G /BPC 8 ID ")
  let content = pdf_t_concat(head, Bytes::from_array(payload))
  let doc = pdf_inl_doc(content, "")
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("missing EI failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].data.length(), 4)
  assert_eq(imgs[0].data[0].to_int(), 0x21)
  assert_eq(imgs[0].data[3].to_int(), 0x24)
}

///|
test "pdf/inline: 全称键 + /F 数组 + TIFF Predictor" {
  // 2x2 灰度、Predictor 2（水平差分）：第一列绝对值，第二列存差分
  let raw : Array[Byte] = [b'\x0a', b'\x05', b'\x14', b'\x05']
  let flate = pdf_t_zlib_stored(Bytes::from_array(raw))
  let params = "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 " +
    "/Filter [/FlateDecode] /DecodeParms [<< /Predictor 2 /Columns 2 >>]"
  let doc = pdf_inl_doc(pdf_inl_content(params, flate), "")
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("inline full-name + predictor failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  let im = imgs[0]
  assert_eq(im.data[0].to_int(), 10)
  assert_eq(im.data[1].to_int(), 15)
  assert_eq(im.data[2].to_int(), 20)
  assert_eq(im.data[3].to_int(), 25)
}

///|
test "pdf/inline: 位深 1 位内联（/BPC 1）" {
  // 2x2、1 位灰度：0b1010_0000 → 行 1 = 1,0；行 2 = 1,0
  let payload : Array[Byte] = [b'\xa0', b'\x80']
  let doc = pdf_inl_doc(
    pdf_inl_content("/W 4 /H 2 /CS /G /BPC 1", Bytes::from_array(payload)),
    "",
  )
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("inline 1bpc failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  let im = imgs[0]
  assert_eq(im.width, 4)
  assert_eq(im.data[0].to_int(), 255)
  assert_eq(im.data[1].to_int(), 0)
  assert_eq(im.data[2].to_int(), 255)
  assert_eq(im.data[3].to_int(), 0)
}

///|
test "pdf/inline: 内容流里 BI 之外的关键词不被误判" {
  // 有图像 XObject 的页上附带一段普通文本操作符 + 一个真实内联图，两者都要在
  let raw : Array[Byte] = [b'\x31', b'\x32', b'\x33', b'\x34']
  let ops = pdf_t_utf8(
    "q 8 0 0 8 0 0 cm BT /F1 12 Tf 0 0 Td (BI ID EI) Tj ET Q\n",
  )
  let inl = pdf_inl_content("/W 2 /H 2 /CS /G /BPC 8", Bytes::from_array(raw))
  let doc = pdf_inl_doc(pdf_t_concat(ops, inl), "")
  let imgs = pdf_page_images_all(doc, 16) catch {
    e => abort("mixed content failed: \{e}")
  }
  // 文本串里的 "BI ID EI" 会被词法扫到，切出来的伪载荷解不出图 → 只应有多张里的真实那张；
  // 这里的口径是「不能崩」，真实那张必须在。
  assert_true(imgs.length() >= 1)
  let mut found = false
  for im in imgs {
    if im.width == 2 && im.height == 2 && im.data[0].to_int() == 0x31 {
      found = true
    }
  }
  assert_true(found)
}

///|
test "pdf/inline: 键缩写映射" {
  assert_eq(pdf_inline_key("CS"), "ColorSpace")
  assert_eq(pdf_inline_key("W"), "Width")
  assert_eq(pdf_inline_key("BPC"), "BitsPerComponent")
  assert_eq(pdf_inline_key("DP"), "DecodeParms")
  assert_eq(pdf_inline_key("IM"), "ImageMask")
  assert_eq(pdf_inline_key("I"), "Interpolate")
  assert_eq(pdf_inline_key("H"), "Height")
  assert_eq(pdf_inline_key("F"), "Filter")
  assert_eq(pdf_inline_key("D"), "Decode")
  assert_eq(pdf_inline_key("L"), "Length")
  // 全称与未知键原样返回
  assert_eq(pdf_inline_key("Width"), "Width")
  assert_eq(pdf_inline_key("Foo"), "Foo")
}
