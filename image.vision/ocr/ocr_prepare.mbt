///|
/// # 极性归一到「墨 = 亮」（S30）
///
/// 整条英文识别链里，**前景约定是亮像素**：`segment_by_connected_components` 以 `>128` 标记连通域、
/// `extract_char_features_english` 以 `>128` 统计墨密度。而多数真实图像是**白底黑字**（墨是暗的），
/// 直接喂进链路会把整片背景当成一个字、把字当成孔洞——实测 `A` 被切成 8 段，识别结果是空串。
///
/// 这里补上极性归一：先把图转成单通道，再判断"少数派"是哪一侧（墨永远比背景少），
/// 输出一张 `墨=255 / 底=0` 的二值图。
///
/// **快路径**：图像本身已经接近二值（中间灰 `(64,192)` 占比 ≤ 5%）时**不走 `ocr_preprocess`**。
/// 原因是 `ocr_preprocess` 是给真实扫描件设计的（`document_enhance` + `deskew` + `sauvola`），
/// 对已经干净的合成图属于过度处理：实测把一张 84×92 的清晰 `A` 削成顶部一小块。
/// 灰阶图仍走完整预处理链，行为与旧版一致。
pub fn ocr_prepare_ink(
  img : @types.Image,
) -> @types.Image raise @types.LoadError {
  if img.width <= 0 || img.height <= 0 {
    raise @types.LoadError::DecodeFailed(
      "ocr_prepare_ink: 图像尺寸必须大于0",
    )
  }
  let gray = if img.channels == 1 { img } else { to_grayscale_ocr(img) }
  let n = gray.data.length()
  let mut mid = 0
  for i in 0..<n {
    let v = gray.data[i].to_int()
    if v > 64 && v < 192 {
      mid += 1
    }
  }
  // 已经够二值：只做极性归一，压掉预处理链带来的信息损失
  if n > 0 && mid * 20 <= n {
    return ink_from_luminance(gray)
  }
  ink_from_luminance(ocr_preprocess(gray))
}

///|
/// 亮度 → 墨：少数派当墨。`墨=255 / 底=0`。
fn ink_from_luminance(img : @types.Image) -> @types.Image {
  let n = img.data.length()
  let mut dark = 0
  for i in 0..<n {
    if img.data[i].to_int() <= 128 {
      dark += 1
    }
  }
  // dark 少 → 墨是暗的（白底黑字）→ 用 `<=128`；dark 多 → 墨是亮的（黑底白字）→ 用 `>128`
  let ink_is_dark = dark * 2 <= n
  let out : Array[Byte] = Array::make(n, b'\x00')
  for i in 0..<n {
    let v = img.data[i].to_int()
    let is_ink = if ink_is_dark { v <= 128 } else { v > 128 }
    if is_ink {
      out[i] = b'\xFF'
    }
  }
  @types.Image::{
    width: img.width,
    height: img.height,
    channels: 1,
    data: Bytes::from_array(out),
  }
}
