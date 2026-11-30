///|
/// # 块均值打码
///
/// 区域内每个 `block × block` 单元被自身均值填平。选块均值而不是纯色覆盖的理由：
/// 纯色会让读者以为"那里本来就没东西"，块均值能看出"有个东西但看不出是什么"，
/// 更符合"脱敏"而不是"抹除"的语义。
///
/// 区域先按图边界夹取（负坐标归零、超出部分裁掉）；完全落在图外才报错，
/// 因为调用方通常拿的是检测框或手写坐标，差几个像素不该整单失败。

///|
pub fn redact_blocks(
  img : @types.Image,
  r : @types.Region,
  block : Int32,
) -> @types.Image raise @types.ImageError {
  if r.w <= 0 || r.h <= 0 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "打码区域宽高必须为正（收到 \{r.x},\{r.y},\{r.w},\{r.h}）",
    )
  }
  let x0 = if r.x < 0 { 0 } else { r.x }
  let y0 = if r.y < 0 { 0 } else { r.y }
  let x1 = if r.x + r.w > img.width { img.width } else { r.x + r.w }
  let y1 = if r.y + r.h > img.height { img.height } else { r.y + r.h }
  if x1 <= x0 || y1 <= y0 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "打码区域完全在图外（图 \{img.width}x\{img.height}，区域 \{r.x},\{r.y},\{r.w},\{r.h}）",
    )
  }
  let br = if block < 1 { 1 } else { block }
  let ch = img.channels
  let src = img.data
  let dst : Array[Byte] = []
  for i in 0..<src.length() {
    dst.push(src[i])
  }
  let mut by = y0
  while by < y1 {
    let bh = if by + br > y1 { y1 - by } else { br }
    let mut bx = x0
    while bx < x1 {
      let bw = if bx + br > x1 { x1 - bx } else { br }
      let sums = Array::make(ch, 0)
      for yy in 0..<bh {
        for xx in 0..<bw {
          let off = ((by + yy) * img.width + (bx + xx)) * ch
          for c in 0..<ch {
            sums[c] += src[off + c].to_int()
          }
        }
      }
      let count = bw * bh
      let means : Array[Byte] = []
      for c in 0..<ch {
        means.push((sums[c] / count).to_byte())
      }
      for yy in 0..<bh {
        for xx in 0..<bw {
          let off = ((by + yy) * img.width + (bx + xx)) * ch
          for c in 0..<ch {
            dst[off + c] = means[c]
          }
        }
      }
      bx += bw
    }
    by += bh
  }
  {
    width: img.width,
    height: img.height,
    channels: ch,
    data: Bytes::from_array(dst),
  }
}

///|
/// 全图打码：不给坐标时的保守选择。
pub fn redact_blocks_all(
  img : @types.Image,
  block : Int32,
) -> @types.Image raise @types.ImageError {
  redact_blocks(img, { x: 0, y: 0, w: img.width, h: img.height, }, block)
}
