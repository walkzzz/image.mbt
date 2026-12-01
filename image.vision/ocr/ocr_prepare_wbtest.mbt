///|
/// 极性归一 + 连通域并查集的白盒断言（S30 的两处真 bug）。
///
/// 这两条不是"新增特性"，是修既有缺陷的**回归防线**：
/// - `ocr_prepare_ink`：白底黑字进来，出来必须是「墨=亮」，否则整链把背景当字；
/// - `segment_by_connected_components`：带斜笔画的字形必须是一个连通域，
///   旧版没有等价标签合并，`2`/`Z`/`N` 会被切成 6 段。

///|
test "op: 白底黑字反相成墨=亮" {
  let data : Array[Byte] = Array::make(16 * 16, b'\xFF')
  for y in 6..<10 {
    for x in 6..<10 {
      data[y * 16 + x] = b'\x00'
    }
  }
  let img : @types.Image = {
    width: 16,
    height: 16,
    channels: 1,
    data: Bytes::from_array(data),
  }
  let ink = ocr_prepare_ink(img) catch {
    _ => {
      assert_true(false)
      img
    }
  }
  // 墨（原来的黑块）变 255，背景变 0
  assert_eq(ink.data[8 * 16 + 8].to_int(), 255)
  assert_eq(ink.data[0].to_int(), 0)
}

///|
test "op: 黑底白字（字库渲染）保持墨=亮" {
  let img = match render_glyph('H', scale=2, margin=2) {
    Some(i) => i
    None => abort("render_glyph 失败")
  }
  let ink = ocr_prepare_ink(img) catch {
    _ => {
      assert_true(false)
      img
    }
  }
  // 字库图左上角是底（0），中心区域必有墨（255）
  assert_eq(ink.data[0].to_int(), 0)
  let mut ink_px = 0
  for i in 0..<ink.data.length() {
    if ink.data[i].to_int() == 255 {
      ink_px += 1
    }
  }
  assert_true(ink_px > 0)
}

///|
test "op: 纯背景不造墨" {
  let img : @types.Image = {
    width: 8,
    height: 8,
    channels: 1,
    data: Bytes::from_array(Array::make(64, b'\xFF')),
  }
  let ink = ocr_prepare_ink(img) catch {
    _ => {
      assert_true(false)
      img
    }
  }
  let mut ink_px = 0
  for i in 0..<ink.data.length() {
    if ink.data[i].to_int() == 255 {
      ink_px += 1
    }
  }
  assert_eq(ink_px, 0)
}

///|
test "seg: 斜笔画字形是一个连通域（并查集回归）" {
  for ch in ['2', 'Z', 'N', 'A', 'K', 'X'] {
    let img = match render_glyph(ch, scale=4, margin=8) {
      Some(i) => ocr_prepare_ink(i) catch { _ => i }
      None => abort("render_glyph 失败")
    }
    let segs = complete_char_segmentation(
      img,
      min_char_width=5,
      max_char_width=60,
    ) catch {
      _ => []
    }
    assert_eq(segs.length(), 1)
  }
}

///|
test "op: 灰阶渐变图走完整预处理链且不抛错" {
  // 中间灰占比 >5% → 不走二值快路径，进 ocr_preprocess；这里只要求链路能跑通并出墨
  let data : Array[Byte] = []
  for y in 0..<24 {
    for _x in 0..<24 {
      data.push((y * 8).to_byte())
    }
  }
  let img : @types.Image = {
    width: 24,
    height: 24,
    channels: 1,
    data: Bytes::from_array(data),
  }
  let ink = ocr_prepare_ink(img) catch {
    _ => {
      assert_true(false)
      img
    }
  }
  assert_eq(ink.channels, 1)
  // 预处理链（deskew / sauvola）会补边，尺寸只增不减
  assert_true(ink.width >= 24 && ink.height >= 24)
}
