/// # S44：PDF 图像 `/Decode` 在 DCT 样本域生效（GAP-60）
///
/// 三组断言，分别钉住三件不同的事：
/// 1. 映射函数本身的取值（恒等 / 反相 / 白点压缩 / 夹取 / 退化区间）。
/// 2. 四分量路径的**映射点**：必须在 CMYK 合成之前。合成后再反相 RGB 是另一个函数，
///    两者在 K≠255 的像素上必然分叉，用具体三元组把它钉住。
/// 3. 端到端：`decode_jpeg_mapped(…, [1 0])` 与 `decode_jpeg_pure` 逐字节互补；
///    恒等映射与不足长度的映射都必须原样退回（否则「没有 /Decode」的字节会漂）。

///|
/// 构造 1/3 分量头部（全 1 采样因子），只驱动平面组装，不经过熵解码
fn dct_t_header(nc : Int32, w : Int32, h : Int32, adobe : Int32) -> JpegHeader {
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
    num_components: nc,
    quant_tables: qt,
    huff_dc: dc,
    huff_ac: ac,
    component_h: Array::make(4, 1),
    component_v: Array::make(4, 1),
    component_qt: Array::make(4, 0),
    restart_interval: 0,
    scan_comp_idx: Array::make(4, 0),
    scan_dc_table: Array::make(4, 0),
    scan_ac_table: Array::make(4, 0),
    scan_ns: nc,
    entropy_start: 0,
    progressive: false,
    scans: [],
    adobe_transform: adobe,
  }
}

///|
test "pdf/dct-decode: 样本域映射取值" {
  // 恒等
  assert_eq(jpeg_decode_sample(0, 0.0, 1.0), 0)
  assert_eq(jpeg_decode_sample(255, 0.0, 1.0), 255)
  // 反相
  assert_eq(jpeg_decode_sample(0, 1.0, 0.0), 255)
  assert_eq(jpeg_decode_sample(255, 1.0, 0.0), 0)
  // 白点压缩：[0 0.5] 把 0–127.5 拉满
  assert_eq(jpeg_decode_sample(0, 0.0, 0.5), 0)
  assert_eq(jpeg_decode_sample(128, 0.0, 0.5), 255)
  // 夹取：落在区间外的样本压到端点
  assert_eq(jpeg_decode_sample(10, 0.5, 1.0), 0)
  assert_eq(jpeg_decode_sample(250, 0.0, 0.2), 255)
  // 四舍五入（+0.5）而不是截断
  assert_eq(jpeg_decode_sample(64, 0.0, 0.5), 128)
}

///|
test "pdf/dct-decode: 倒置域与实色域互翻" {
  // Adobe 倒置：v_inv=255 表示无墨（实色 0）。反相映射后实色 255 → 倒置 0（满墨）。
  assert_eq(jpeg_map_inverted(255, 1.0, 0.0), 0)
  assert_eq(jpeg_map_inverted(0, 1.0, 0.0), 255)
  // 恒等映射必须原样返回（不能因为来回翻而掉 1）
  for v in 0..<=255 {
    assert_eq(jpeg_map_inverted(v, 0.0, 1.0), v)
  }
  // 越界样本先夹取再映射，不会溢出成负值
  assert_eq(jpeg_map_inverted(-40, 0.0, 1.0), 0)
  assert_eq(jpeg_map_inverted(300, 0.0, 1.0), 255)
}

///|
test "pdf/dct-decode: 恒等判定" {
  assert_true(jpeg_decode_is_identity([0.0, 1.0, 0.0, 1.0]))
  assert_false(jpeg_decode_is_identity([0.0, 1.0, 1.0, 0.0]))
  assert_false(jpeg_decode_is_identity([0.0, 0.5]))
  // 空数组视为恒等（调用方随后会按长度不足退回原样解码）
  assert_true(jpeg_decode_is_identity([]))
}

///|
test "pdf/dct-decode: 四分量映射在合成之前" {
  // 2×2：白、青、只有 K 的墨、半墨混色（样本是 Adobe 倒置的油墨量）
  let hd = jpeg_t_header4(2, 2, [1, 1, 1, 1], [1, 1, 1, 1], 0)
  let c : Array[Int32] = [255, 0, 255, 0]
  let m : Array[Int32] = [255, 255, 255, 128]
  let yv : Array[Int32] = [255, 255, 255, 255]
  let k : Array[Int32] = [255, 255, 0, 64]
  let planes : Array[Array[Int32]] = [c, m, yv, k]
  let pw : Array[Int32] = [2, 2, 2, 2]
  let plain = jpeg_planes_to_rgb(hd, planes, pw, 1, 1)
  let inverted = jpeg_planes_to_rgb(
    hd,
    planes,
    pw,
    1,
    1,
    sample_map=Some([1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0]),
  )
  // 白（四通道都无墨）反相 → 全满墨 → 黑
  assert_eq(inverted.data[0], b'\x00')
  assert_eq(inverted.data[1], b'\x00')
  assert_eq(inverted.data[2], b'\x00')
  // 青（C 满墨）反相 → C 归零但 K 变满墨，乘积仍是黑的
  assert_eq(plain.data[4], b'\xFF')
  assert_eq(inverted.data[3], b'\x00')
  assert_eq(inverted.data[4], b'\x00')
  assert_eq(inverted.data[5], b'\x00')
  // 只有 K 的墨：反相后 K 归零、CMY 满墨 → 仍是黑（原样也是黑）
  assert_eq(inverted.data[6], b'\x00')
  assert_eq(inverted.data[8], b'\x00')
  // 半墨混色：这是「映射早于合成」的指纹。
  // 样本（倒置）C=0 M=128 Y=255 K=64 → 原样合成 (0, 32, 64)；
  // 反相后实色 C=0 M=128 Y=255 K=64 再翻回倒置，合成 (191, 95, 0)。
  // 若先合成 (0,32,64) 再反相 RGB，会得到 (255, 223, 191)——三者互不相等。
  assert_eq(plain.data[9], b'\x00')
  assert_eq(plain.data[10], b'\x20')
  assert_eq(plain.data[11], b'\x40')
  assert_eq(inverted.data[9], b'\xBF')
  assert_eq(inverted.data[10], b'\x5F')
  assert_eq(inverted.data[11], b'\x00')
  // 至少 2/3 的字节被改写过（防止映射分支退化成空操作）
  let mut changed = 0
  for i in 0..<12 {
    if plain.data[i] != inverted.data[i] {
      changed += 1
    }
  }
  assert_true(changed >= 6)
}

///|
test "pdf/dct-decode: 四分量恒等映射与无映射逐字节相同" {
  let hd = jpeg_t_header4(2, 1, [1, 1, 1, 1], [1, 1, 1, 1], 0)
  let planes : Array[Array[Int32]] = [
    [200, 10],
    [40, 250],
    [90, 128],
    [255, 64],
  ]
  let pw : Array[Int32] = [2, 2, 2, 2]
  let plain = jpeg_planes_to_rgb(hd, planes, pw, 1, 1)
  let identity = jpeg_planes_to_rgb(
    hd,
    planes,
    pw,
    1,
    1,
    sample_map=Some([0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0]),
  )
  assert_eq(identity.data, plain.data)
  // 长度不足 8 的映射按「无映射」处理，不能半套生效
  let short = jpeg_planes_to_rgb(
    hd,
    planes,
    pw,
    1,
    1,
    sample_map=Some([0.0, 1.0, 1.0, 0.0]),
  )
  assert_eq(short.data, plain.data)
}

///|
test "pdf/dct-decode: 灰度与三分量映射" {
  // 灰度：映射直接作用在样本上
  let hd1 = dct_t_header(1, 2, 1, -1)
  let img1 = jpeg_planes_to_rgb(
    hd1,
    [[0, 255]],
    [2],
    1,
    1,
    sample_map=Some([1.0, 0.0]),
  )
  assert_eq(img1.data[0], b'\xFF')
  assert_eq(img1.data[1], b'\xFF')
  assert_eq(img1.data[2], b'\xFF')
  assert_eq(img1.data[3], b'\x00')
  // 三分量：映射作用在 RGB 输出上（不是 JPEG 内部的 YCbCr）。
  // 取灰 (128,128,128)：YCbCr→RGB 得中性灰，反相后仍是中性灰（155 左右）。
  let hd3 = dct_t_header(3, 1, 1, -1)
  let plain3 = jpeg_planes_to_rgb(hd3, [[128], [128], [128]], [1, 1, 1], 1, 1)
  let img3 = jpeg_planes_to_rgb(
    hd3,
    [[128], [128], [128]],
    [1, 1, 1],
    1,
    1,
    sample_map=Some([1.0, 0.0, 1.0, 0.0, 1.0, 0.0]),
  )
  let r = img3.data[0].to_int()
  let g3 = img3.data[1].to_int()
  let b3 = img3.data[2].to_int()
  assert_eq(r, g3)
  assert_eq(g3, b3)
  for c in 0..<3 {
    assert_eq(img3.data[c].to_int(), 255 - plain3.data[c].to_int())
  }
}

///|
test "pdf/dct-decode: 端到端与 decode_jpeg_pure 互补" {
  let img : @types.Image = {
    width: 8,
    height: 8,
    channels: 3,
    data: Bytes::from_array(Array::make(8 * 8 * 3, b'\x80')),
  }
  let jpg = encode_jpeg_pure(img) catch { e => abort("encode failed: \{e}") }
  let plain = decode_jpeg_pure(jpg) catch { e => abort("decode failed: \{e}") }
  let inverted = decode_jpeg_mapped(jpg, [1.0, 0.0, 1.0, 0.0, 1.0, 0.0]) catch {
    e => abort("mapped decode failed: \{e}")
  }
  assert_eq(inverted.width, plain.width)
  assert_eq(inverted.channels, 3)
  for i in 0..<plain.data.length() {
    let want = 255 - plain.data[i].to_int()
    assert_eq(inverted.data[i].to_int(), want, msg="像素 \{i} 不互补")
  }
  // 恒等映射必须与 plain 完全一致
  let same = decode_jpeg_mapped(jpg, [0.0, 1.0, 0.0, 1.0, 0.0, 1.0]) catch {
    e => abort("identity decode failed: \{e}")
  }
  assert_eq(same.data, plain.data)
  // 长度不足（只给 2 个值，三通道需要 6 个）→ 退回原样
  let short = decode_jpeg_mapped(jpg, [1.0, 0.0]) catch {
    e => abort("short map decode failed: \{e}")
  }
  assert_eq(short.data, plain.data)
}

///|
test "pdf/dct-decode: /Decode 字典取值" {
  // 数组 → 逐值展开
  let d : Map[String, PdfObj] = Map([
    ("Decode", PdfArr([PdfNum(1.0), PdfNum(0.0), PdfNum(0.0), PdfNum(1.0)])),
  ])
  let arr = pdf_decode_doubles(d)
  assert_eq(arr.length(), 4)
  assert_eq(arr[0], 1.0)
  assert_eq(arr[1], 0.0)
  // 缺失 / 不是数组 → 空数组（调用方据此走原样解码）
  assert_eq(pdf_decode_doubles(Map([])).length(), 0)
  let d2 : Map[String, PdfObj] = Map([("Decode", PdfName("Bogus"))])
  assert_eq(pdf_decode_doubles(d2).length(), 0)
}
