///|
/// PDF 容器（S38 / M1）白盒测试。样本全部用字节拼出来，不依赖外部文件。
fn pdf_t_utf8(s : String) -> Bytes {
  @encoding/utf8.encode(s)
}

///|
fn pdf_t_concat(a : Bytes, b : Bytes) -> Bytes {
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
/// zlib 的 stored 块：不压缩，只做封装，用来喂 `/FlateDecode`。
fn pdf_t_zlib_stored(raw : Bytes) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'\x78')
  out.push(b'\x01')
  out.push(b'\x01')
  let len = raw.length()
  out.push((len % 256).to_byte())
  out.push((len / 256 % 256).to_byte())
  let nlen = 65535 - len
  out.push((nlen % 256).to_byte())
  out.push((nlen / 256 % 256).to_byte())
  for i in 0..<len {
    out.push(raw[i])
  }
  let ad = @util.adler32(raw)
  out.push(((ad >> 24) & 255).to_byte())
  out.push(((ad >> 16) & 255).to_byte())
  out.push(((ad >> 8) & 255).to_byte())
  out.push((ad & 255).to_byte())
  Bytes::from_array(out)
}

///|
/// 造一个只有一张图像 XObject 的 PDF（不写 xref，扫描法不依赖它）。
fn pdf_t_doc(dict : String, payload : Bytes) -> Bytes {
  let head = pdf_t_utf8(
    "%PDF-1.4\n4 0 obj\n<< /Type /XObject /Subtype /Image " +
    dict +
    " >>\nstream\n",
  )
  let tail = pdf_t_utf8(
    "\nendstream\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n",
  )
  pdf_t_concat(pdf_t_concat(head, payload), tail)
}

///|
test "pdf/png-unpredict: none" {
  // row_len = 2，每行 1+2 字节，4 字节只够一行。
  let raw : Array[Byte] = [b'\x00', b'\x10', b'\x20']
  let out = pdf_png_unpredict(Bytes::from_array(raw), 2, 1, 8)
  assert_eq(out.length(), 2)
  assert_eq(out[0].to_int(), 16)
  assert_eq(out[1].to_int(), 32)
}

///|
test "pdf/png-unpredict: sub / up / average / paeth" {
  // 2×2 灰度：第一行 filter=1(Sub)，第二行 filter=2(Up)。
  let raw : Array[Byte] = [b'\x01', b'\x0a', b'\x0a', b'\x02', b'\x05', b'\x05']
  let out = pdf_png_unpredict(Bytes::from_array(raw), 2, 1, 8)
  // Sub 行：10, 10+10=20；Up 行：5+10=15, 5+20=25
  assert_eq(out[0].to_int(), 10)
  assert_eq(out[1].to_int(), 20)
  assert_eq(out[2].to_int(), 15)
  assert_eq(out[3].to_int(), 25)
  // Average（filter=3）：left/2 + up
  let raw_avg : Array[Byte] = [b'\x03', b'\x08', b'\x08']
  let avg = pdf_png_unpredict(Bytes::from_array(raw_avg), 2, 1, 8)
  assert_eq(avg[0].to_int(), 8)
  assert_eq(avg[1].to_int(), 12)
  // Paeth（filter=4）在首行退化成一阶左差分。
  let raw_paeth : Array[Byte] = [b'\x04', b'\x04', b'\x04']
  let paeth = pdf_png_unpredict(Bytes::from_array(raw_paeth), 2, 1, 8)
  assert_eq(paeth[0].to_int(), 4)
  assert_eq(paeth[1].to_int(), 8)
}

///|
test "pdf/page-count: 一个页对象" {
  let payload : Array[Byte] = []
  let doc = pdf_t_doc(
    "/Width 4 /Height 4 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 0",
    Bytes::from_array(payload),
  )
  assert_eq(pdf_page_count(doc), 0)
  assert_eq(pdf_image_count(doc), 1)
}

///|
test "pdf/raw-rgb: 无滤镜 4x4" {
  let payload : Array[Byte] = []
  for i in 0..<48 {
    payload.push((i * 5 % 256).to_byte())
  }
  let doc = pdf_t_doc(
    "/Width 4 /Height 4 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 48",
    Bytes::from_array(payload),
  )
  let imgs = pdf_page_images(doc) catch {
    e => abort("raw rgb decode failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  let im = imgs[0]
  assert_eq(im.page, 1)
  assert_eq(im.width, 4)
  assert_eq(im.height, 4)
  assert_eq(im.channels, 3)
  assert_eq(im.data.length(), 48)
  assert_eq(im.data[0].to_int(), 0)
  assert_eq(im.data[1].to_int(), 5)
  assert_eq(im.data[10].to_int(), 50)
  assert_eq(im.data[47].to_int(), 235)
}

///|
test "pdf/flate-predictor: 全 0x40 的 4x4" {
  // 首行给绝对值（factor 2 时 up 视为 0），其余三行给 0 差分保持同一行值。
  let rows : Array[Byte] = []
  for r in 0..<4 {
    rows.push(b'\x02')
    for _ in 0..<12 {
      if r == 0 {
        rows.push(b'\x40')
      } else {
        rows.push(b'\x00')
      }
    }
  }
  let flate = pdf_t_zlib_stored(Bytes::from_array(rows))
  let dict = "/Width 4 /Height 4 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode " +
    "/DecodeParms << /Predictor 15 /Columns 4 /Colors 3 /BitsPerComponent 8 >> /Length " +
    flate.length().to_string()
  let doc = pdf_t_doc(dict, flate)
  let imgs = pdf_page_images(doc) catch {
    e => abort("flate decode failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].data.length(), 48)
  for i in 0..<48 {
    assert_eq(imgs[0].data[i].to_int(), 64)
  }
}

///|
test "pdf/dct: JPEG 直通" {
  let px : Array[Byte] = []
  for y in 0..<8 {
    for x in 0..<8 {
      px.push((x * 30).to_byte())
      px.push((y * 30).to_byte())
      px.push(b'\x80')
    }
  }
  let img : @types.Image = {
    width: 8,
    height: 8,
    channels: 3,
    data: Bytes::from_array(px),
  }
  let jpg = encode_jpeg_pure(img) catch { _ => abort("jpeg encode failed") }
  let dict = "/Width 8 /Height 8 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length " +
    jpg.length().to_string()
  let doc = pdf_t_doc(dict, jpg)
  let imgs = pdf_page_images(doc) catch {
    e => abort("dct decode failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].width, 8)
  assert_eq(imgs[0].height, 8)
  assert_eq(imgs[0].channels, 3)
  assert_eq(imgs[0].data.length(), 8 * 8 * 3)
}

///|
test "pdf/unsupported-filter: JPX 明确拒绝" {
  let doc = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /JPXDecode /Length 0",
    Bytes::make(0, b'\x00'),
  )
  let err = try {
    let _ = pdf_page_images(doc)
    ""
  } catch {
    @types.LoadError::UnsupportedFormat(msg) => msg
    e => "other: \{e}"
  }
  assert_true(err.contains("JPXDecode"))
  assert_true(err.contains("Flate"))
}

///|
test "pdf/image-count: 多张时按上限截断" {
  let payload : Array[Byte] = [b'\x10', b'\x20', b'\x30', b'\x40']
  let doc = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 4",
    Bytes::from_array(payload),
  )
  assert_eq(pdf_image_count(doc), 1)
  let imgs = pdf_page_images_limited(doc, 3) catch {
    _ => abort("limited decode failed")
  }
  assert_eq(imgs.length(), 1)
}

///|
test "pdf/parse-number: 负数与小数" {
  let data = pdf_t_utf8("-12.5 -3 7 0.25")
  let (v, p1) = pdf_parse_number(data, 0)
  assert_eq(v, -12.5)
  let (v2, p2) = pdf_parse_number(data, pdf_skip(data, p1))
  assert_eq(v2, -3.0)
  let (v3, p3) = pdf_parse_number(data, pdf_skip(data, p2))
  assert_eq(v3, 7.0)
  let (v4, _) = pdf_parse_number(data, pdf_skip(data, p3))
  assert_eq(v4, 0.25)
}

///|
test "pdf/parse-item: 数组 / 名字 / 字面串 / 十六进制串 / 布尔 / null" {
  let src = pdf_t_utf8("[1 2 /Name (hi) <48656C6C6F> true null]")
  let (o, _) = pdf_parse_item(src, 0, 0) catch {
    _ => abort("array parse failed")
  }
  match o {
    PdfArr(a) => {
      assert_eq(a.length(), 7)
      match a[2] {
        PdfName(n) => assert_eq(n, "Name")
        _ => abort("expect name")
      }
      match a[3] {
        PdfStr(b) => assert_eq(b.length(), 2)
        _ => abort("expect literal string")
      }
      match a[4] {
        PdfStr(b) => assert_eq(b.length(), 5)
        _ => abort("expect hex string")
      }
      match a[5] {
        PdfNum(v) => assert_eq(v, 1.0)
        _ => abort("expect true as 1")
      }
      match a[6] {
        PdfNull => ()
        _ => abort("expect null")
      }
    }
    _ => abort("expect array")
  }
}

///|
test "pdf/parse-item: 未闭合数组报 DecodeFailed" {
  let src = pdf_t_utf8("[1 2 3")
  let err = try {
    let _ = pdf_parse_item(src, 0, 0)
    ""
  } catch {
    @types.LoadError::DecodeFailed(m) => m
    e => "other: \{e}"
  }
  assert_true(err.contains("未闭合"))
}

///|
test "pdf/color-channels: 各色彩空间" {
  assert_eq(pdf_color_channels("DeviceGray"), 1)
  assert_eq(pdf_color_channels("CalGray"), 1)
  assert_eq(pdf_color_channels("DeviceCMYK"), 4)
  assert_eq(pdf_color_channels("DeviceRGB"), 3)
  assert_eq(pdf_color_channels("ICCBased"), 3)
  assert_eq(pdf_color_channels(""), 3)
}

///|
test "pdf/cmyk: 四通道转 RGB" {
  let raw : Array[Byte] = [
    b'\x00', b'\x00', b'\x00', b'\x00', b'\xff', b'\x00', b'\x00', b'\x00',
  ]
  let out = pdf_cmyk_to_rgb(Bytes::from_array(raw))
  assert_eq(out.length(), 6)
  assert_eq(out[0].to_int(), 255)
  assert_eq(out[1].to_int(), 255)
  assert_eq(out[2].to_int(), 255)
  assert_eq(out[3].to_int(), 0)
}

///|
test "pdf/decode-image: 非法位深明确拒绝" {
  let doc = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 32 /Length 4",
    Bytes::make(4, b'\x00'),
  )
  let err = try {
    let _ = pdf_page_images(doc)
    ""
  } catch {
    @types.LoadError::UnsupportedFormat(m) => m
    e => "other: \{e}"
  }
  assert_true(err.contains("只支持 1/2/4/8/16"))
}

///|
test "pdf/decode-image: 尺寸无效与数据不足" {
  let bad_size = pdf_t_doc(
    "/Width 0 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 0",
    Bytes::make(0, b'\x00'),
  )
  let e1 = try {
    let _ = pdf_page_images(bad_size)
    ""
  } catch {
    @types.LoadError::DecodeFailed(m) => m
    e => "other: \{e}"
  }
  assert_true(e1.contains("尺寸无效"))
  let short = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 2",
    Bytes::make(2, b'\x00'),
  )
  let e2 = try {
    let _ = pdf_page_images(short)
    ""
  } catch {
    @types.LoadError::DecodeFailed(m) => m
    e => "other: \{e}"
  }
  assert_true(e2.contains("数据不足"))
}

///|
test "pdf/endstream: 没写 /Length 时按 endstream 切" {
  let head = pdf_t_utf8(
    "%PDF-1.4\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 >>\nstream\n",
  )
  let body : Array[Byte] = [b'\x10', b'\x20', b'\x30', b'\x40']
  let tail = pdf_t_utf8("\nendstream\nendobj\n%%EOF\n")
  let doc = pdf_t_concat(pdf_t_concat(head, Bytes::from_array(body)), tail)
  let imgs = pdf_page_images(doc) catch {
    e => abort("endstream fallback failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].data.length(), 4)
  assert_eq(imgs[0].data[0].to_int(), 16)
}

///|
test "pdf/page-count: 带 Page 对象时计 1" {
  let doc = pdf_t_utf8(
    "%PDF-1.4\n1 0 obj\n<< /Type /Pages /Kids [] /Count 0 >>\nendobj\n2 0 obj\n<< /Type /Page /Parent 1 0 R >>\nendobj\n%%EOF\n",
  )
  assert_eq(pdf_page_count(doc), 1)
}

///|
test "pdf/limited: 非正上限回落到 10" {
  let payload : Array[Byte] = [b'\x10', b'\x20', b'\x30', b'\x40']
  let doc = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 4",
    Bytes::from_array(payload),
  )
  let imgs = pdf_page_images_limited(doc, 0) catch {
    e => abort("limited zero failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
}

///|
fn pdf_t_join(parts : Array[Bytes]) -> Bytes {
  let out : Array[Byte] = []
  for part in parts {
    for i in 0..<part.length() {
      out.push(part[i])
    }
  }
  Bytes::from_array(out)
}

///|
test "pdf/m2: 页树顺序 + 页内取最大图" {
  let p4 : Array[Byte] = [b'\x10', b'\x20', b'\x30', b'\x40']
  let p6 : Array[Byte] = [
    b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06', b'\x07', b'\x08', b'\x09',
  ]
  let p7 : Array[Byte] = [b'\xaa']
  let doc = pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R /Im2 7 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 4 >>\nstream\n",
    ),
    Bytes::from_array(p4),
    pdf_t_utf8(
      "\nendstream\nendobj\n5 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im3 6 0 R >> >> >>\nendobj\n6 0 obj\n<< /Type /XObject /Subtype /Image /Width 3 /Height 3 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 9 >>\nstream\n",
    ),
    Bytes::from_array(p6),
    pdf_t_utf8(
      "\nendstream\nendobj\n7 0 obj\n<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 1 >>\nstream\n",
    ),
    Bytes::from_array(p7),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
  assert_eq(pdf_page_count(doc), 2)
  assert_eq(pdf_image_count(doc), 3)
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("tree decode failed: \{e}")
  }
  assert_eq(imgs.length(), 2)
  assert_eq(imgs[0].page, 1)
  assert_eq(imgs[0].width, 2)
  assert_eq(imgs[0].height, 2)
  assert_eq(imgs[1].page, 2)
  assert_eq(imgs[1].width, 3)
  assert_eq(imgs[1].height, 3)
}

///|
test "pdf/m2: 没有 Catalog 时页树为空、可回退" {
  let payload : Array[Byte] = [b'\x10', b'\x20', b'\x30', b'\x40']
  let doc = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 4",
    Bytes::from_array(payload),
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("tree fallback failed: \{e}")
  }
  assert_eq(imgs.length(), 0)
  // 老路径仍能出图
  let old = pdf_page_images(doc) catch {
    e => abort("legacy path failed: \{e}")
  }
  assert_eq(old.length(), 1)
}

///|
test "pdf/m3: tiff predictor 反差分" {
  // 2 像素 × 2 行 RGB，差分 = 同行减去前一个颜色分量
  let raw : Array[Byte] = [
    b'\x0a', b'\x14', b'\x1e', b'\x1e', b'\x1e', b'\x1e', b'\x46', b'\x50', b'\x5a',
    b'\x1e', b'\x1e', b'\x1e',
  ]
  let out = pdf_tiff_unpredict(Bytes::from_array(raw), 2, 3, 8)
  assert_eq(out.length(), 12)
  assert_eq(out[0].to_int(), 10)
  assert_eq(out[1].to_int(), 20)
  assert_eq(out[2].to_int(), 30)
  assert_eq(out[3].to_int(), 40)
  assert_eq(out[4].to_int(), 50)
  assert_eq(out[5].to_int(), 60)
  assert_eq(out[6].to_int(), 70)
  assert_eq(out[11].to_int(), 120)
}

///|
test "pdf/m3: 位深展开 1/2/4 位" {
  // 1 位：1010_0000 → 255,0,255,0
  let one : Array[Byte] = [b'\xa0']
  let o1 = pdf_expand_bits(Bytes::from_array(one), 4, 1, 1, 1)
  assert_eq(o1.length(), 4)
  assert_eq(o1[0].to_int(), 255)
  assert_eq(o1[1].to_int(), 0)
  assert_eq(o1[2].to_int(), 255)
  assert_eq(o1[3].to_int(), 0)
  // 2 位：00 01 10 11 → 0,85,170,255
  let two : Array[Byte] = [b'\x1b']
  let o2 = pdf_expand_bits(Bytes::from_array(two), 4, 1, 1, 2)
  assert_eq(o2[0].to_int(), 0)
  assert_eq(o2[1].to_int(), 85)
  assert_eq(o2[2].to_int(), 170)
  assert_eq(o2[3].to_int(), 255)
  // 4 位：F0 → 255,0
  let four : Array[Byte] = [b'\xf0']
  let o4 = pdf_expand_bits(Bytes::from_array(four), 2, 1, 1, 4)
  assert_eq(o4[0].to_int(), 255)
  assert_eq(o4[1].to_int(), 0)
}

///|
test "pdf/m3: 端到端 tiff predictor + 1 位分量" {
  let tiff_rows : Array[Byte] = [
    b'\x0a', b'\x14', b'\x1e', b'\x1e', b'\x1e', b'\x1e', b'\x46', b'\x50', b'\x5a',
    b'\x1e', b'\x1e', b'\x1e',
  ]
  let flate = pdf_t_zlib_stored(Bytes::from_array(tiff_rows))
  let dict = "/Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode " +
    "/DecodeParms << /Predictor 2 /Columns 2 /Colors 3 >> /Length " +
    flate.length().to_string()
  let doc = pdf_t_doc(dict, flate)
  let imgs = pdf_page_images(doc) catch { e => abort("tiff e2e failed: \{e}") }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].data[0].to_int(), 10)
  assert_eq(imgs[0].data[11].to_int(), 120)

  // 1 位灰度 2×2：每行 1 字节，1100_0000 / 0000_1100
  let one_bit : Array[Byte] = [b'\xc0', b'\x30']
  let doc1 = pdf_t_doc(
    "/Width 4 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 1 /Length 2",
    Bytes::from_array(one_bit),
  )
  let imgs1 = pdf_page_images(doc1) catch {
    e => abort("1bit e2e failed: \{e}")
  }
  assert_eq(imgs1.length(), 1)
  assert_eq(imgs1[0].channels, 1)
  // 第一行 1100 → 255,255,0,0；第二行 0011 → 0,0,255,255
  assert_eq(imgs1[0].data[0].to_int(), 255)
  assert_eq(imgs1[0].data[1].to_int(), 255)
  assert_eq(imgs1[0].data[2].to_int(), 0)
  assert_eq(imgs1[0].data[6].to_int(), 255)
}

///|
test "pdf/m3: smask 合成 alpha" {
  let main_px : Array[Byte] = [
    b'\x0a', b'\x14', b'\x1e', b'\x28', b'\x32', b'\x3c', b'\x46', b'\x50', b'\x5a',
    b'\x64', b'\x6e', b'\x78',
  ]
  let mask_px : Array[Byte] = [b'\x00', b'\xff', b'\xff', b'\x00']
  let doc = pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /SMask 5 0 R /Length 12 >>\nstream\n",
    ),
    Bytes::from_array(main_px),
    pdf_t_utf8(
      "\nendstream\nendobj\n5 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 4 >>\nstream\n",
    ),
    Bytes::from_array(mask_px),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("smask failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].channels, 4)
  assert_eq(imgs[0].data.length(), 16)
  assert_eq(imgs[0].data[0].to_int(), 10)
  assert_eq(imgs[0].data[3].to_int(), 0)
  assert_eq(imgs[0].data[7].to_int(), 255)
  assert_eq(imgs[0].data[15].to_int(), 0)
}

///|
test "pdf/m4: ascii85 与 asciihex 解码" {
  // base64.a85encode(bytes([1,2,3,4])) == "!<N?+"
  let a = pdf_ascii85_decode(pdf_t_utf8("!<N?+"))
  assert_eq(a.length(), 4)
  assert_eq(a[0].to_int(), 1)
  assert_eq(a[3].to_int(), 4)
  // z 代表四个零字节
  let z = pdf_ascii85_decode(pdf_t_utf8("zz"))
  assert_eq(z.length(), 8)
  assert_eq(z[0].to_int(), 0)
  // 十六进制，遇 > 结束，奇数位末字节补 0
  let h = pdf_asciihex_decode(pdf_t_utf8("48656C6C6F>"))
  assert_eq(h.length(), 5)
  assert_eq(pdf_ascii(h), "Hello")
  let odd = pdf_asciihex_decode(pdf_t_utf8("F>"))
  assert_eq(odd[0].to_int(), 240)
}

///|
test "pdf/m4: indexed 调色板端到端" {
  let idx : Array[Byte] = [b'\x00', b'\x01', b'\x02', b'\x03']
  let doc = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace [/Indexed /DeviceRGB 3 <FF000000FF000000FFFFFFFFFF>] /BitsPerComponent 8 /Length 4",
    Bytes::from_array(idx),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("indexed failed: \{e}") }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].channels, 3)
  assert_eq(imgs[0].data.length(), 12)
  assert_eq(imgs[0].data[0].to_int(), 255)
  assert_eq(imgs[0].data[1].to_int(), 0)
  assert_eq(imgs[0].data[3].to_int(), 0)
  assert_eq(imgs[0].data[4].to_int(), 255)
  assert_eq(imgs[0].data[8].to_int(), 255)
  assert_eq(imgs[0].data[9].to_int(), 255)
  assert_eq(imgs[0].data[10].to_int(), 255)
}

///|
test "pdf/m4: decode 数组反相" {
  let px : Array[Byte] = [b'\x0a', b'\xc8']
  let doc = pdf_t_doc(
    "/Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Decode [1 0] /Length 2",
    Bytes::from_array(px),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("decode failed: \{e}") }
  assert_eq(imgs[0].data[0].to_int(), 245)
  assert_eq(imgs[0].data[1].to_int(), 55)
}

///|
test "pdf/m4: 链式滤镜 ascii85 + flate" {
  // 2×2 灰度，首层 ASCII85，末层 Flate
  let px : Array[Byte] = [b'\x10', b'\x20', b'\x30', b'\x40']
  let fl = pdf_t_zlib_stored(Bytes::from_array(px))
  let a85 = pdf_ascii85_decode(pdf_t_utf8("!<N?+"))
  // 用 ASCIIHex 包住 flate 字节做链式验证（十六进制比 base85 好构造）
  let hex_body : Array[Byte] = []
  for b in fl {
    let hi = b.to_int() / 16
    let lo = b.to_int() % 16
    hex_body.push(
      if hi < 10 {
        (48 + hi).to_byte()
      } else {
        (55 + hi).to_byte()
      },
    )
    hex_body.push(
      if lo < 10 {
        (48 + lo).to_byte()
      } else {
        (55 + lo).to_byte()
      },
    )
  }
  hex_body.push(b'\x3e')
  let doc = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter [/ASCIIHexDecode /FlateDecode] /Length " +
    Bytes::from_array(hex_body).length().to_string(),
    Bytes::from_array(hex_body),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("chain failed: \{e}") }
  assert_eq(imgs[0].data[0].to_int(), 16)
  assert_eq(imgs[0].data[3].to_int(), 64)
  ignore(a85)
}

///|
test "pdf/m4: indexed 灰度底" {
  let idx : Array[Byte] = [b'\x00', b'\x01', b'\x02', b'\x03']
  let doc = pdf_t_doc(
    "/Width 2 /Height 2 /ColorSpace [/Indexed /DeviceGray 3 <0055AAFF>] /BitsPerComponent 8 /Length 4",
    Bytes::from_array(idx),
  )
  let imgs = pdf_page_images(doc) catch {
    e => abort("indexed gray failed: \{e}")
  }
  assert_eq(imgs[0].channels, 3)
  assert_eq(imgs[0].data[0].to_int(), 0)
  assert_eq(imgs[0].data[3].to_int(), 85)
  assert_eq(imgs[0].data[6].to_int(), 170)
  assert_eq(imgs[0].data[9].to_int(), 255)
}

///|
test "pdf/m4: indexed 缺查找表被拒绝" {
  let doc = pdf_t_doc(
    "/Width 2 /Height 1 /ColorSpace [/Indexed /DeviceRGB] /BitsPerComponent 8 /Length 2",
    Bytes::from_array([b'\x00', b'\x01']),
  )
  let err = try {
    let _ = pdf_page_images(doc)
    ""
  } catch {
    @types.LoadError::UnsupportedFormat(msg) => msg
    e => "other: \{e}"
  }
  assert_true(err.contains("Indexed"))
}

///|
test "pdf/m4: filter 写成字符串" {
  let fl = pdf_t_zlib_stored(Bytes::from_array([b'\x0a', b'\x14']))
  let doc = pdf_t_doc(
    "/Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter (FlateDecode) /Length " +
    fl.length().to_string(),
    fl,
  )
  let imgs = pdf_page_images(doc) catch {
    e => abort("string filter failed: \{e}")
  }
  assert_eq(imgs[0].data[0].to_int(), 10)
  assert_eq(imgs[0].data[1].to_int(), 20)
}

///|
test "pdf/m4: decode 正向不取反" {
  let doc = pdf_t_doc(
    "/Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Decode [0 1] /Length 2",
    Bytes::from_array([b'\x0a', b'\xc8']),
  )
  let imgs = pdf_page_images(doc) catch {
    e => abort("decode fwd failed: \{e}")
  }
  assert_eq(imgs[0].data[0].to_int(), 10)
  assert_eq(imgs[0].data[1].to_int(), 200)
}

///|
test "pdf/m5: lzw 解码" {
  // 码流: clear(256) 1 2 3 eod(257)，各 9 位大端
  let raw : Array[Byte] = [b'\x80', b'\x00', b'\x40', b'\x40', b'\x38', b'\x08']
  let out = pdf_lzw_decode(Bytes::from_array(raw), 1)
  assert_eq(out.length(), 3)
  assert_eq(out[0].to_int(), 1)
  assert_eq(out[1].to_int(), 2)
  assert_eq(out[2].to_int(), 3)
}

///|
test "pdf/m5: lzw 端到端" {
  let raw : Array[Byte] = [b'\x80', b'\x00', b'\x40', b'\x40', b'\x38', b'\x08']
  let doc = pdf_t_doc(
    "/Width 3 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /LZWDecode /Length 6",
    Bytes::from_array(raw),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("lzw e2e failed: \{e}") }
  assert_eq(imgs[0].data[0].to_int(), 1)
  assert_eq(imgs[0].data[2].to_int(), 3)
}

///|
test "pdf/m5: mask 颜色键" {
  let px : Array[Byte] = [b'\xff', b'\xff', b'\xff', b'\x0a', b'\x14', b'\x1e']
  let doc = pdf_t_doc(
    "/Width 2 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Mask [255 255 255] /Length 6",
    Bytes::from_array(px),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("mask failed: \{e}") }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].channels, 4)
  assert_eq(imgs[0].data.length(), 8)
  assert_eq(imgs[0].data[0].to_int(), 255)
  assert_eq(imgs[0].data[3].to_int(), 0)
  assert_eq(imgs[0].data[4].to_int(), 10)
  assert_eq(imgs[0].data[7].to_int(), 255)
}

///|
test "pdf/m5: mask 灰度颜色键" {
  let px : Array[Byte] = [b'\x00', b'\x80', b'\xff']
  let doc = pdf_t_doc(
    "/Width 3 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Mask [0] /Length 3",
    Bytes::from_array(px),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("mask gray failed: \{e}") }
  assert_eq(imgs[0].channels, 2)
  assert_eq(imgs[0].data[1].to_int(), 0)
  assert_eq(imgs[0].data[3].to_int(), 255)
}

///|
test "pdf/m6: 16 位分量降采样" {
  let px : Array[Byte] = [b'\x12', b'\x34', b'\xab', b'\xcd']
  let doc = pdf_t_doc(
    "/Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 16 /Length 4",
    Bytes::from_array(px),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("16bit failed: \{e}") }
  assert_eq(imgs[0].data[0].to_int(), 0x12)
  assert_eq(imgs[0].data[1].to_int(), 0xab)
}

///|
test "pdf/m6: stencil 蒙版合成" {
  let main_px : Array[Byte] = [
    b'\x0a', b'\x14', b'\x1e', b'\x28', b'\x32', b'\x3c',
  ]
  let doc = pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Mask 5 0 R /Length 6 >>\nstream\n",
    ),
    Bytes::from_array(main_px),
    pdf_t_utf8(
      "\nendstream\nendobj\n5 0 obj\n<< /Type /XObject /Subtype /Image /ImageMask true /Width 2 /Height 1 /BitsPerComponent 1 /Length 1 >>\nstream\n",
    ),
    Bytes::from_array([b'\x40']),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
  let imgs = pdf_page_images_by_tree(doc, 5) catch {
    e => abort("stencil failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].channels, 4)
  assert_eq(imgs[0].data.length(), 8)
  assert_eq(imgs[0].data[3].to_int(), 0)
  assert_eq(imgs[0].data[7].to_int(), 255)
}

///|
test "pdf/m6: 页级 rotate 90" {
  let px : Array[Byte] = [b'\x0a', b'\x14', b'\x1e', b'\x28', b'\x32', b'\x3c']
  let doc = pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Rotate 90 /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Length 6 >>\nstream\n",
    ),
    Bytes::from_array(px),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
  let imgs = pdf_page_images_by_tree(doc, 5) catch {
    e => abort("rotate failed: \{e}")
  }
  assert_eq(imgs[0].width, 1)
  assert_eq(imgs[0].height, 2)
  assert_eq(imgs[0].data[0].to_int(), 10)
  assert_eq(imgs[0].data[3].to_int(), 40)
}

///|
test "pdf/m6: 16 位分量降采样取高字节" {
  let px : Array[Byte] = [b'\x00', b'\x10', b'\xff', b'\x00']
  let doc = pdf_t_doc(
    "/Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 16 /Length 4",
    Bytes::from_array(px),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("16bit failed: \{e}") }
  assert_eq(imgs[0].data[0].to_int(), 0)
  assert_eq(imgs[0].data[1].to_int(), 255)
}

///|
test "pdf/m6: mask 指向 stencil 图" {
  let mask_px : Array[Byte] = [b'\xc0']
  let main_px : Array[Byte] = [
    b'\x0a', b'\x14', b'\x1e', b'\x28', b'\x32', b'\x3c', b'\x46', b'\x50', b'\x5a',
    b'\x64', b'\x6e', b'\x78',
  ]
  let doc = pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Mask 5 0 R /Length 12 >>\nstream\n",
    ),
    Bytes::from_array(main_px),
    pdf_t_utf8(
      "\nendstream\nendobj\n5 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ImageMask true /BitsPerComponent 1 /Length 1 >>\nstream\n",
    ),
    Bytes::from_array(mask_px),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("stencil failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].channels, 4)
  // 1 位 1100 → alpha 255,255,0,0
  assert_eq(imgs[0].data[3].to_int(), 255)
  assert_eq(imgs[0].data[7].to_int(), 255)
  assert_eq(imgs[0].data[11].to_int(), 0)
  assert_eq(imgs[0].data[15].to_int(), 0)
}

///|
test "pdf/m6: 页级 rotate 90 白盒路径" {
  let px : Array[Byte] = [b'\x01', b'\x02']
  let doc = pdf_t_doc_rot(
    "/Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 2",
    Bytes::from_array(px),
    90,
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("rotate failed: \{e}")
  }
  assert_eq(imgs[0].width, 1)
  assert_eq(imgs[0].height, 2)
  assert_eq(imgs[0].data[0].to_int(), 1)
  assert_eq(imgs[0].data[1].to_int(), 2)
}

///|
test "pdf/m6: 页级 rotate 180" {
  let px : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04']
  let doc = pdf_t_doc_rot(
    "/Width 2 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 4",
    Bytes::from_array(px),
    180,
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("rotate180 failed: \{e}")
  }
  assert_eq(imgs[0].data[0].to_int(), 4)
  assert_eq(imgs[0].data[3].to_int(), 1)
}

///|
/// 造一页、一张图、带 `/Rotate` 的最小 PDF（页级旋转测试用）。
fn pdf_t_doc_rot(dict_body : String, payload : Bytes, rot : Int32) -> Bytes {
  pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Rotate " +
      rot.to_string() +
      " /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image " +
      dict_body +
      " /Length " +
      payload.length().to_string() +
      " >>\nstream\n",
    ),
    payload,
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
}

///|
fn pdf_t_doc_mask(mask_body : String, mb : Bytes) -> Bytes {
  let px : Array[Byte] = [
    b'\x0a', b'\x14', b'\x1e', b'\x28', b'\x32', b'\x3c', b'\x46', b'\x50', b'\x5a',
    b'\x64', b'\x6e', b'\x78',
  ]
  pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Mask 5 0 R /Length " +
      "12" +
      " >>\nstream\n",
    ),
    Bytes::from_array(px),
    pdf_t_utf8("\nendstream\nendobj\n5 0 obj\n<< " + mask_body + " /Length "),
    pdf_t_utf8(mb.length().to_string()),
    pdf_t_utf8(" >>\nstream\n"),
    mb,
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
}

///|
test "pdf/m6: 页级 rotate 270" {
  let px : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06']
  let doc = pdf_t_doc_rot(
    "/Width 3 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8",
    Bytes::from_array(px),
    270,
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("rotate270 failed: \{e}")
  }
  assert_eq(imgs[0].width, 2)
  assert_eq(imgs[0].height, 3)
  assert_eq(imgs[0].data[0].to_int(), 3)
  assert_eq(imgs[0].data[1].to_int(), 6)
  assert_eq(imgs[0].data[2].to_int(), 2)
  assert_eq(imgs[0].data[5].to_int(), 4)
}

///|
test "pdf/m6: rotate 非法角度保持原图" {
  let px : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06']
  let doc = pdf_t_doc_rot(
    "/Width 3 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8",
    Bytes::from_array(px),
    0,
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("rotate0 failed: \{e}")
  }
  assert_eq(imgs[0].width, 3)
  assert_eq(imgs[0].height, 2)
  assert_eq(imgs[0].data[0].to_int(), 1)
}

///|
test "pdf/m6: stencil 位深超 8 不合成 alpha" {
  let mb : Array[Byte] = [b'\xc0']
  let doc = pdf_t_doc_mask(
    "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ImageMask true /BitsPerComponent 16",
    Bytes::from_array(mb),
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("stencil16 failed: \{e}")
  }
  assert_eq(imgs[0].channels, 3)
  assert_eq(imgs[0].data[0].to_int(), 10)
}

///|
test "pdf/m6: stencil 缺尺寸不合成 alpha" {
  let mb : Array[Byte] = [b'\x01']
  let doc = pdf_t_doc_mask("/Length", Bytes::from_array(mb))
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("stencil nowh failed: \{e}")
  }
  assert_eq(imgs[0].channels, 3)
  assert_eq(imgs[0].data[3].to_int(), 40)
}

///|
test "pdf/m6: stencil 走 ASCIIHexDecode" {
  let hex : Array[Byte] = [b'C', b'0', b'>']
  let doc = pdf_t_doc_mask(
    "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ImageMask true /BitsPerComponent 1 /Filter /ASCIIHexDecode",
    Bytes::from_array(hex),
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("stencil hex failed: \{e}")
  }
  assert_eq(imgs[0].channels, 4)
  assert_eq(imgs[0].data[3].to_int(), 255)
}

///|
test "pdf/m6: stencil 未知滤镜拒绝" {
  let mb : Array[Byte] = [b'\xc0']
  let doc = pdf_t_doc_mask(
    "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ImageMask true /BitsPerComponent 1 /Filter /JPXDecode",
    Bytes::from_array(mb),
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("stencil jpx failed: \{e}")
  }
  assert_eq(imgs[0].channels, 3)
}

///|
test "pdf/m6: stencil 走 ASCII85Decode" {
  let a85 : Array[Byte] = [b'^', b']', b'~', b'>']
  let doc = pdf_t_doc_mask(
    "/Width 2 /Height 2 /ImageMask true /BitsPerComponent 1 /Filter /ASCII85Decode",
    Bytes::from_array(a85),
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("stencil a85 failed: \{e}")
  }
  assert_eq(imgs[0].channels, 4)
  assert_eq(imgs[0].data[3].to_int(), 255)
}

///|
test "pdf/m6: rotate 180 RGB 反转" {
  let px : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x0a', b'\x14', b'\x1e']
  let doc = pdf_t_doc_rot(
    "/Width 2 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8",
    Bytes::from_array(px),
    180,
  )
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("rotate180 failed: \{e}")
  }
  assert_eq(imgs[0].width, 2)
  assert_eq(imgs[0].data[0].to_int(), 10)
  assert_eq(imgs[0].data[3].to_int(), 1)
}

///|
test "pdf/m6: 16 位 RGB 三通道降采样" {
  let px : Array[Byte] = [b'\x11', b'\x11', b'\x22', b'\x22', b'\x33', b'\x33']
  let doc = pdf_t_doc(
    "/Width 1 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 16 /Length 6",
    Bytes::from_array(px),
  )
  let imgs = pdf_page_images(doc) catch { e => abort("16r failed: \{e}") }
  assert_eq(imgs[0].channels, 3)
  assert_eq(imgs[0].data[0].to_int(), 17)
  assert_eq(imgs[0].data[1].to_int(), 34)
  assert_eq(imgs[0].data[2].to_int(), 51)
}

///|
/// 造带父页树 `/Rotate` 的单页 PDF；`page_rot` 给 -1 表示页字典不写 `/Rotate`。
fn pdf_t_doc_rot_parent(
  page_rot : Int32,
  parent_rot : Int32,
  w : Int32,
  h : Int32,
  px : Bytes,
  n : Int32,
) -> Bytes {
  let page_extra = if page_rot >= 0 {
    " /Rotate " + page_rot.to_string()
  } else {
    ""
  }
  pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Rotate " +
      parent_rot.to_string() +
      " /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R" +
      page_extra +
      " /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width " +
      w.to_string() +
      " /Height " +
      h.to_string() +
      " /ColorSpace /DeviceGray /BitsPerComponent 8 /Length " +
      n.to_string() +
      " >>\nstream\n",
    ),
    px,
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
}

///|
test "pdf/m7: 页继承父页树 Rotate" {
  let px : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06']
  let doc = pdf_t_doc_rot_parent(-1, 90, 3, 2, Bytes::from_array(px), 6)
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("inherit failed: \{e}")
  }
  assert_eq(imgs[0].width, 2)
  assert_eq(imgs[0].height, 3)
  assert_eq(imgs[0].data[0].to_int(), 4)
  assert_eq(imgs[0].data[1].to_int(), 1)
  assert_eq(imgs[0].data[5].to_int(), 3)
}

///|
test "pdf/m7: 页自身 Rotate 覆盖父" {
  let px : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06']
  let doc = pdf_t_doc_rot_parent(180, 90, 3, 2, Bytes::from_array(px), 6)
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("override failed: \{e}")
  }
  assert_eq(imgs[0].width, 3)
  assert_eq(imgs[0].height, 2)
  assert_eq(imgs[0].data[0].to_int(), 6)
  assert_eq(imgs[0].data[5].to_int(), 1)
}

///|
test "pdf/m7: 页 Rotate 0 覆盖父 90" {
  let px : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06']
  let doc = pdf_t_doc_rot_parent(0, 90, 3, 2, Bytes::from_array(px), 6)
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("override0 failed: \{e}")
  }
  assert_eq(imgs[0].width, 3)
  assert_eq(imgs[0].height, 2)
  assert_eq(imgs[0].data[0].to_int(), 1)
}

///|
/// 造一页两图的 PDF（4×4 灰度 + 2×1 灰度），用于一页多图导出。
fn pdf_t_doc_two() -> Bytes {
  let big : Array[Byte] = [
    b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06', b'\x07', b'\x08', b'\x09',
    b'\x0a', b'\x0b', b'\x0c', b'\x0d', b'\x0e', b'\x0f', b'\x10',
  ]
  let small : Array[Byte] = [b'\x64', b'\x96']
  pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R /Im2 5 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 4 /Height 4 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 16 >>\nstream\n",
    ),
    Bytes::from_array(big),
    pdf_t_utf8(
      "\nendstream\nendobj\n5 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 2 >>\nstream\n",
    ),
    Bytes::from_array(small),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
}

///|
test "pdf/m7: 一页多图按面积降序" {
  let doc = pdf_t_doc_two()
  let imgs = pdf_page_images_all(doc, 10) catch {
    e => abort("multi failed: \{e}")
  }
  assert_eq(imgs.length(), 2)
  assert_eq(imgs[0].page, 1)
  assert_eq(imgs[0].width, 4)
  assert_eq(imgs[0].height, 4)
  assert_eq(imgs[0].data[0].to_int(), 1)
  assert_eq(imgs[1].page, 1)
  assert_eq(imgs[1].width, 2)
  assert_eq(imgs[1].data[0].to_int(), 100)
}

///|
test "pdf/m7: 单图页 in all 模式仍只出一张" {
  let doc = pdf_t_doc_two()
  let single = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("single failed: \{e}")
  }
  assert_eq(single.length(), 1)
  assert_eq(single[0].width, 4)
}

///|
/// 造一张 RGB 图 + 1 位 stencil `/Mask` 的 PDF（与真机样本逐字对齐）。
fn pdf_t_doc_stencil(decode : String) -> Bytes {
  let px : Array[Byte] = [b'\x0a', b'\x14', b'\x1e', b'\x28', b'\x32', b'\x3c']
  pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceRGB /BitsPerComponent 8 /Mask 5 0 R /Length 6 >>\nstream\n",
    ),
    Bytes::from_array(px),
    pdf_t_utf8(
      "\nendstream\nendobj\n5 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /ImageMask true /BitsPerComponent 1" +
      decode +
      " /Length 1 >>\nstream\n",
    ),
    Bytes::from_array([b'\x80']),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
}

///|
test "pdf/m7: stencil Decode [1 0] 反相（对齐真机结构）" {
  let doc = pdf_t_doc_stencil(" /Decode [1 0]")
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("stencil decode failed: \{e}")
  }
  assert_eq(imgs[0].channels, 4)
  assert_eq(imgs[0].data[3].to_int(), 0)
  assert_eq(imgs[0].data[7].to_int(), 255)
}

///|
test "pdf/m7: stencil 无 Decode 不反相（对齐真机结构）" {
  let doc = pdf_t_doc_stencil("")
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("stencil plain failed: \{e}")
  }
  assert_eq(imgs[0].channels, 4)
  assert_eq(imgs[0].data[3].to_int(), 255)
  assert_eq(imgs[0].data[7].to_int(), 0)
}

///|
test "pdf/m7: 无 Catalog 回落读页自身 Rotate" {
  let px : Array[Byte] = [b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06']
  let doc = pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n3 0 obj\n<< /Type /Page /Rotate 90 /Resources << /XObject << /Im1 4 0 R >> >> >>\nendobj\n4 0 obj\n<< /Type /XObject /Subtype /Image /Width 3 /Height 2 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 6 >>\nstream\n",
    ),
    Bytes::from_array(px),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
  let imgs = pdf_page_images_by_tree(doc, 10) catch {
    e => abort("fallback rot failed: \{e}")
  }
  assert_eq(imgs[0].width, 2)
  assert_eq(imgs[0].height, 3)
  assert_eq(imgs[0].data[0].to_int(), 4)
}

///|
/// 造两页 PDF：第 1 页无 XObject，第 2 页一张 2×1 灰度。
fn pdf_t_doc_two_pages() -> Bytes {
  let px : Array[Byte] = [b'\x0a', b'\x14']
  pdf_t_join([
    pdf_t_utf8(
      "%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n5 0 obj\n<< /Type /Page /Parent 2 0 R /Resources << /XObject << /Im1 6 0 R >> >> >>\nendobj\n6 0 obj\n<< /Type /XObject /Subtype /Image /Width 2 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 8 /Length 2 >>\nstream\n",
    ),
    Bytes::from_array(px),
    pdf_t_utf8("\nendstream\nendobj\n%%EOF\n"),
  ])
}

///|
test "pdf/m7: 空页跳过、页码仍按页树计" {
  let doc = pdf_t_doc_two_pages()
  let imgs = pdf_page_images_all(doc, 10) catch {
    e => abort("two pages failed: \{e}")
  }
  assert_eq(imgs.length(), 1)
  assert_eq(imgs[0].page, 2)
  assert_eq(imgs[0].width, 2)
}

///|
test "pdf/m7: all 模式受 max-pages 截断" {
  let doc = pdf_t_doc_two_pages()
  let imgs = pdf_page_images_all(doc, 1) catch {
    e => abort("max1 failed: \{e}")
  }
  assert_eq(imgs.length(), 0)
}

// ===== M8：CCITT G3/G4 解码白盒 =====

///|
test "pdf/ccitt/g4/uniform-white-8x1" {
  let out = pdf_ccitt_decode(b"\xC0", 8, 1, -1, false, 8, 1)
  if out != b"\xFF" {
    fail("G4 全白应解成 0xFF")
  }
}

///|
test "pdf/ccitt/g4/4white-4black-8x1" {
  // H(001) + 白4(1011) + 黑4(011)
  let out = pdf_ccitt_decode(b"\x36\xC0", 8, 1, -1, false, 8, 1)
  if out != b"\xF0" {
    fail("G4 白4黑4 应解成 0xF0")
  }
}

///|
test "pdf/ccitt/g4/same-row-twice-8x2" {
  // 第一行 H 模式，第二行沿用参考行 V0 V0
  let out = pdf_ccitt_decode(b"\x36\xF0", 8, 2, -1, false, 8, 2)
  if out != b"\xF0\xF0" {
    fail("G4 两行相同应解成 0xF0F0")
  }
}

///|
test "pdf/ccitt/g3/1d-4white-4black" {
  // EOL(000000000001) + 白4(1011) + 黑4(011) = 0000000000011011011
  let raw = b"\x00\x1B"
  let out = pdf_ccitt_decode(raw, 8, 1, 0, false, 8, 1)
  if out != b"\xF0" {
    fail("G3 1D 白4黑4 应解成 0xF0")
  }
}

///|
test "pdf/ccitt/g4/black-is1-inverts" {
  let out = pdf_ccitt_decode(b"\x36\xC0", 8, 1, -1, true, 8, 1)
  if out != b"\x0F" {
    fail("BlackIs1 应整幅取反")
  }
}

///|
test "pdf/ccitt/scale-out-width" {
  let out = pdf_ccitt_decode(b"\xC0", 8, 1, -1, false, 16, 1)
  if out != b"\xFF\x00" {
    fail("columns 8 输出到 16 宽应补 0")
  }
}

///|
test "pdf/ccitt/g4/pass-mode-8x2" {
  // 第 1 行 H(白4黑4)，第 2 行 P 跳到 b2 变全白
  let out = pdf_ccitt_decode(b"\x36\xC4", 8, 2, -1, false, 8, 2)
  if out != b"\xF0\xFF" {
    fail("P 模式应把第二行解成全白")
  }
}

///|
test "pdf/ccitt/g4/empty-stream" {
  let out = pdf_ccitt_decode(Bytes::make(0, b'\x00'), 8, 1, -1, false, 8, 1)
  if out != b"\x00" {
    fail("空流应补齐为全黑占位")
  }
}

///|
test "pdf/ccitt/g4/mode-invalid" {
  // 第 1 行 V0 全白，第 2 行读不到合法模式码
  let out = pdf_ccitt_decode(b"\x80", 8, 2, -1, false, 8, 2)
  if out != b"\xFF\x00" {
    fail("非法模式码应停止解码并补黑")
  }
}

///|
test "pdf/ccitt/g4/overshoot-8x1" {
  // VR3 => a1 = b1(8) + 3 = 11，越界
  let out = pdf_ccitt_decode(b"\x06", 8, 1, -1, false, 8, 1)
  if out != b"\x00" {
    fail("越界的 V 模式应判失败")
  }
}

///|
test "pdf/ccitt/g3/no-eol" {
  // 没有 EOL 前缀时 skip_eol 应回退，再从行首解 1D
  let out = pdf_ccitt_decode(b"\xB6", 8, 1, 0, false, 8, 1)
  if out != b"\xF0" {
    fail("无 EOL 时应回退位偏移")
  }
}

///|
test "pdf/ccitt/g3/run-overflow" {
  // EOL + 白9：单 run 超出列宽
  let out = pdf_ccitt_decode(b"\x00\x1A\x40", 8, 1, 0, false, 8, 1)
  if out != b"\x00" {
    fail("run 超出列宽应判失败")
  }
}

///|
test "pdf/ccitt/columns-default" {
  let out = pdf_ccitt_decode(b"\xC0", 0, 0, -1, false, 8, 1)
  if out != b"\xFF" {
    fail("Columns/Rows 为 0 时应回落到输出宽高")
  }
}

///|
test "pdf/ccitt/image/k-positive-rejected" {
  let doc = pdf_t_doc(
    "/Width 8 /Height 1 /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /CCITTFaxDecode /DecodeParms << /K 1 /Columns 8 /Rows 1 >> /Length 2",
    Bytes::from_array([b'\x00', b'\x00']),
  )
  let err = try {
    let _ = pdf_page_images(doc)
    ""
  } catch {
    @types.LoadError::UnsupportedFormat(msg) => msg
    e => "other: \{e}"
  }
  assert_true(err.contains("CCITTFaxDecode"))
}

///|
test "pdf/ccitt/g4/real-32x8-pillow" {
  // Pillow 生成的 G4 位流（32×8，含 V/H/P 多种模式）；BlackIs1 取真时与原图一致
  let raw = b"\x26\xa0\xd5\x20\xbd\x52\x87\x28\x72\x87\x28\x72\x87\x28\x70\x44\x74\x47\x44\x74\x47\x44\x74\x47\x44\x74\x47\x41\x28\x8c\x58\xc5\x8c\x58\xc5\x93\x50\x6a\x91\x66\x45\x9e\x31\x35\x0a\x00\x20\x02"
  let out = pdf_ccitt_decode(raw, 32, 8, -1, true, 32, 8)
  if out !=
    b"\xff\xff\xff\xff\xff\xff\x00\x00\xaa\xaa\xaa\xaa\x0f\x0f\x0f\x0f\xff\xff\xff\xff\xff\x00\xff\x00\xff\x00\x00\x00\x00\x00\x00\xff" {
    fail("32x8 真实 G4 流解码不一致")
  }
}

///|
test "pdf/runlength/literal-and-eod" {
  // 长度字节 0x02 → 复制其后 3 字节；0x80 → EOD
  let dec = pdf_runlength_decode(b"\x02ABC\x80")
  if dec != b"ABC" {
    fail("literal run 解码不一致")
  }
}

///|
test "pdf/runlength/repeat-run" {
  // 0xFF → 257-255 = 2 次重复 0x41
  let dec = pdf_runlength_decode(b"\xFFA\x80")
  if dec != b"AA" {
    fail("repeat run 解码不一致")
  }
}

///|
test "pdf/runlength/no-eod" {
  // 缺 EOD 时读到流末尾即停
  let dec = pdf_runlength_decode(b"\x00Z")
  if dec != b"Z" {
    fail("无 EOD 时未正确截到流尾")
  }
}

///|
test "pdf/runlength/truncated-literal" {
  // 声明 5 字节但只有 2 字节，只输出可用的部分
  let dec = pdf_runlength_decode(b"\x04AB")
  if dec != b"AB" {
    fail("截断 literal 处理错误")
  }
}

///|
test "pdf/runlength/repeat-at-tail" {
  // 重复码后没有数据字节：跳过，不崩溃
  let dec = pdf_runlength_decode(b"\xFF")
  if dec != b"" {
    fail("重复码缺数据字节时应输出空")
  }
}

///|
test "pdf/runlength/image-1x1" {
  // 1×1 灰度像素 0xC8，整幅仅两个字节
  let doc = pdf_t_doc(
    "/Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray " +
    "/Filter /RunLengthDecode /Length 2",
    b"\x00\xC8",
  )
  let imgs = pdf_page_images(doc)
  if imgs.length() != 1 {
    fail("RLE 图像未解出")
  }
  let im = imgs[0]
  if im.width != 1 || im.height != 1 || im.channels != 1 {
    fail("RLE 图像尺寸/通道不符")
  }
  if im.data != b"\xC8" {
    fail("RLE 图像像素值不符")
  }
}

///|
test "pdf/runlength/image-4x2-uniform" {
  // 4×2 全白（0xFF）：两行各用一个重复码
  let doc = pdf_t_doc(
    "/Width 4 /Height 2 /BitsPerComponent 8 /ColorSpace /DeviceGray " +
    "/Filter [/RunLengthDecode] /Length 4",
    b"\xFD\xFF\xFD\xFF",
  )
  let imgs = pdf_page_images(doc)
  if imgs.length() != 1 {
    fail("RLE 4x2 未解出")
  }
  let im = imgs[0]
  if im.data != b"\xFF\xFF\xFF\xFF\xFF\xFF\xFF\xFF" {
    fail("RLE 4x2 像素不符")
  }
}

///|
test "pdf/runlength/chain-with-flate" {
  // 滤镜链 [Flate, RunLength]：stream 里是 zlib(压缩) 包着的 RLE 段
  let rle = b"\x02ABC\x80"
  let packed = pdf_t_zlib_stored(rle)
  let doc = pdf_t_doc(
    "/Width 3 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray " +
    "/Filter [/FlateDecode /RunLengthDecode] /Length \{packed.length()}",
    packed,
  )
  let imgs = pdf_page_images(doc)
  if imgs.length() != 1 {
    fail("滤镜链未解出图像")
  }
  if imgs[0].data != b"ABC" {
    fail("滤镜链字节不符")
  }
}
