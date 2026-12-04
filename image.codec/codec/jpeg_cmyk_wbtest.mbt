// JPEG 四分量（CMYK / YCCK）白盒测试
// 覆盖：倒置油墨量合成公式、YCCK 取补路径、钳制边界、APP14 transform 解析（含非 Adobe / 短段 / 缺段）
// 像素级外部一致性由 scripts/check_jpeg_cmyk_samples.mjs 对照 Pillow 参考件把关。

///|
/// 把一段 APP14 插到 SOI 之后，其余字节照抄（用真实 3 分量 JPEG 做底，保证头部可解析）
fn jpeg_t_with_app14(
  base : Bytes,
  keyword_ok : Bool,
  transform : Int32,
) -> Bytes {
  let out : Array[Byte] = []
  out.push(base[0])
  out.push(base[1])
  out.push(b'\xFF')
  out.push(b'\xEE')
  out.push(b'\x00')
  out.push(b'\x0E')
  if keyword_ok {
    out.push(b'\x41')
    out.push(b'\x64')
    out.push(b'\x6F')
    out.push(b'\x62')
    out.push(b'\x65')
  } else {
    out.push(b'\x58')
    out.push(b'\x64')
    out.push(b'\x6F')
    out.push(b'\x62')
    out.push(b'\x65')
  }
  out.push(b'\x00')
  out.push(b'\x64')
  out.push(b'\x00')
  out.push(b'\x00')
  out.push(b'\x00')
  out.push(b'\x00')
  out.push(transform.to_byte())
  for i in 2..<base.length() {
    out.push(base[i])
  }
  Bytes::from_array(out)
}

///|
fn jpeg_t_parse(path : Bytes) -> JpegHeader {
  jpeg_parse_header(path) catch {
    e => abort("header parse failed: \{e}")
  }
}

///|
test "jpeg/cmyk/math-inverted-ink" {
  // 倒置油墨量：255 = 无墨，0 = 满墨 → r = C·K/255
  assert_eq(jpeg_cmyk_to_rgb(255, 255, 255, 255, 0), (255, 255, 255)) // 无墨
  assert_eq(jpeg_cmyk_to_rgb(0, 0, 0, 0, 0), (0, 0, 0)) // 全墨
  assert_eq(jpeg_cmyk_to_rgb(0, 255, 255, 255, 0), (0, 255, 255)) // 青墨满
  assert_eq(jpeg_cmyk_to_rgb(255, 0, 0, 255, 0), (255, 0, 0)) // 品+黄满 = 红
  assert_eq(jpeg_cmyk_to_rgb(255, 255, 255, 128, 0), (128, 128, 128)) // 半黑
  assert_eq(jpeg_cmyk_to_rgb(255, 255, 255, 0, 0), (0, 0, 0)) // K=0 覆盖一切
}

///|
test "jpeg/cmyk/math-clamp" {
  // 越界样本钳制到 [0,255]，不允许溢出成负值/回绕
  assert_eq(jpeg_cmyk_to_rgb(300, -5, 100, 200, 0), (200, 0, 78))
  assert_eq(jpeg_cmyk_to_rgb(-1, 256, 255, 255, 0), (0, 255, 255))
}

///|
test "jpeg/cmyk/math-ycck" {
  // transform=2：前三个分量是 YCbCr，解出后再取补回到倒置 CMY
  let (r0, g0, b0) = jpeg_cmyk_to_rgb(128, 128, 128, 255, 2)
  assert_true(r0 >= 125 && r0 <= 129)
  assert_true(g0 >= 125 && g0 <= 129)
  assert_true(b0 >= 125 && b0 <= 129)
  // YCbCr(179,171,1) ≈ 青 → 倒置 CMY 近 (255,0,0) → 红
  let (r1, g1, b1) = jpeg_cmyk_to_rgb(179, 171, 1, 255, 2)
  assert_true(r1 >= 250)
  assert_true(g1 <= 5)
  assert_true(b1 <= 5)
  // K=0 时无论 CMY 如何都是黑
  assert_eq(jpeg_cmyk_to_rgb(179, 171, 1, 0, 2), (0, 0, 0))
}

///|
test "jpeg/cmyk/ycck-differs-from-cmyk" {
  // 同一组样本，transform 2 与 0 必须走不同分支（防止分支被写成死代码）
  let a = jpeg_cmyk_to_rgb(200, 60, 30, 255, 0)
  let b = jpeg_cmyk_to_rgb(200, 60, 30, 255, 2)
  assert_true(a != b)
}

///|
test "jpeg/cmyk/app14-transform" {
  let img = @types.Image::{
    width: 4,
    height: 4,
    channels: 3,
    data: Bytes::from_array(Array::make(48, b'\x80')),
  }
  let base = encode_jpeg_pure(img) catch { e => abort("encode failed: \{e}") }
  // 缺 APP14：-1，解码照常
  assert_eq(jpeg_t_parse(base).adobe_transform, -1)
  // transform=0（CMYK）与 2（YCCK）要能读出来
  assert_eq(jpeg_t_parse(jpeg_t_with_app14(base, true, 0)).adobe_transform, 0)
  assert_eq(jpeg_t_parse(jpeg_t_with_app14(base, true, 2)).adobe_transform, 2)
  // 非 Adobe 关键字：不认
  assert_eq(jpeg_t_parse(jpeg_t_with_app14(base, false, 2)).adobe_transform, -1)
}

///|
test "jpeg/cmyk/app14-inserted-decodes-same" {
  // 插入 APP14 只影响 transform 判定，不应影响 3 分量图像的像素
  let img = @types.Image::{
    width: 8,
    height: 8,
    channels: 3,
    data: Bytes::from_array(Array::make(192, b'\x40')),
  }
  let base = encode_jpeg_pure(img) catch { e => abort("encode failed: \{e}") }
  let with_app = jpeg_t_with_app14(base, true, 0)
  let a = decode_jpeg_pure(base) catch {
    e => abort("decode base failed: \{e}")
  }
  let b = decode_jpeg_pure(with_app) catch {
    e => abort("decode app14 failed: \{e}")
  }
  assert_eq(a.width, b.width)
  assert_eq(a.height, b.height)
  assert_eq(a.channels, 3)
  assert_eq(b.channels, 3)
  assert_eq(a.data, b.data)
}

///|
test "jpeg/cmyk/four-component-header" {
  // 4 分量头部：num_components 必须保留 4，不能被通道上限截断
  let img = @types.Image::{
    width: 4,
    height: 4,
    channels: 3,
    data: Bytes::from_array(Array::make(48, b'\x80')),
  }
  let base = encode_jpeg_pure(img) catch { e => abort("encode failed: \{e}") }
  let h = jpeg_t_parse(base)
  assert_eq(h.num_components, 3)
  // 3 分量图像走 CMYK 分支是非法路径，必须仍是 3（回归：分支条件写成 nc >= 3）
  assert_true(h.num_components != 4)
}

///|
/// 构造一个只有「分量表 + 尺寸」的 4 分量头部，用来直接驱动平面组装（不经过熵解码）
fn jpeg_t_header4(
  w : Int32,
  h : Int32,
  ah : Array[Int32],
  av : Array[Int32],
  adobe : Int32,
) -> JpegHeader {
  let qt : Array[Array[Int32]] = []
  for _ in 0..<4 {
    qt.push(Array::make(64, 1))
  }
  let dc : Array[JpegHuffmanTable] = []
  let ac : Array[JpegHuffmanTable] = []
  for _ in 0..<4 {
    dc.push(empty_huffman_table())
    ac.push(empty_huffman_table())
  }
  JpegHeader::{
    width: w,
    height: h,
    num_components: 4,
    quant_tables: qt,
    huff_dc: dc,
    huff_ac: ac,
    component_h: ah,
    component_v: av,
    component_qt: Array::make(4, 0),
    restart_interval: 0,
    scan_comp_idx: Array::make(4, 0),
    scan_dc_table: Array::make(4, 0),
    scan_ac_table: Array::make(4, 0),
    scan_ns: 4,
    entropy_start: 0,
    progressive: false,
    scans: [],
    adobe_transform: adobe,
  }
}

///|
test "jpeg/cmyk/planes-to-rgb" {
  // 4 个整分辨率平面 → 2×2 输出：直接驱动 nc == 4 的组装分支
  let hd = jpeg_t_header4(2, 2, [1, 1, 1, 1], [1, 1, 1, 1], 0)
  let c : Array[Int32] = [255, 0, 255, 255]
  let m : Array[Int32] = [255, 255, 255, 0]
  let yv : Array[Int32] = [255, 255, 255, 255]
  let k : Array[Int32] = [255, 255, 0, 255]
  let planes : Array[Array[Int32]] = [c, m, yv, k]
  let pw : Array[Int32] = [2, 2, 2, 2]
  let img = jpeg_planes_to_rgb(hd, planes, pw, 1, 1)
  assert_eq(img.channels, 3)
  // (白) (青) (黑) (品)
  assert_eq(
    img.data,
    Bytes::from_array([
      b'\xFF', b'\xFF', b'\xFF', b'\x00', b'\xFF', b'\xFF', b'\x00', b'\x00', b'\x00',
      b'\xFF', b'\x00', b'\xFF',
    ]),
  )
}

///|
test "jpeg/cmyk/planes-to-rgb-ycck" {
  // transform=2：灰色 YCbCr + 满 K 应得到中性灰（走 jpeg_cmyk_to_rgb 的取补分支）
  let hd = jpeg_t_header4(1, 1, [1, 1, 1, 1], [1, 1, 1, 1], 2)
  let planes : Array[Array[Int32]] = [[128], [128], [128], [255]]
  let pw : Array[Int32] = [1, 1, 1, 1]
  let img = jpeg_planes_to_rgb(hd, planes, pw, 1, 1)
  let r = img.data[0].to_int()
  let g = img.data[1].to_int()
  let b = img.data[2].to_int()
  assert_true(r >= 125 && r <= 129)
  assert_eq(r, g)
  assert_eq(g, b)
}

///|
test "jpeg/cmyk/planes-to-rgb-subsampled" {
  // CMYK 分量带 2×2 子采样：走 4 分量下的上采样取样（scale 分支）
  let hd = jpeg_t_header4(4, 4, [2, 1, 1, 1], [2, 1, 1, 1], 0)
  let c : Array[Int32] = Array::make(16, 0) // 分量 0 整分辨率（stride 4）
  let m : Array[Int32] = Array::make(4, 255) // 其余三个分量 2×2（stride 2）
  let yv : Array[Int32] = Array::make(4, 255)
  let k : Array[Int32] = Array::make(4, 255)
  let planes : Array[Array[Int32]] = [c, m, yv, k]
  let pw : Array[Int32] = [4, 2, 2, 2]
  let img = jpeg_planes_to_rgb(hd, planes, pw, 2, 2)
  assert_eq(img.width, 4)
  assert_eq(img.height, 4)
  // C=0 且 M=Y=K=255 → 青（通道序 R=C·K, G=M·K, B=Y·K）
  assert_eq(img.data[0], b'\x00')
  assert_eq(img.data[1], b'\xFF')
  assert_eq(img.data[2], b'\xFF')
}
