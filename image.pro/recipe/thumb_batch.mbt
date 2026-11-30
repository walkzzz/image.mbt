///|
/// # thumb-batch：多图批量缩略
///
/// 与 `thumb` 的区别只在入口形态：`thumb` 一次一张、产物就是那张图；这里一次给 N 张，
/// 逐张走同一条缩略逻辑（`recipe_thumb`），产物是 N 份字节 + 一份批量回执。
///
/// 内存铁律：**不持有解码帧**。每张解完、缩完、编完，`Image` 立刻出作用域交给 GC，
/// `BatchItem` 里只留字节与尺寸元数据；`peak_frame_pixels` 记的是"单张最大帧"，
/// 它不是累计值——所以 N 张的峰值与 1 张同阶，这是批量入口存在的意义。

///|
/// 一张的产物。刻意不含 `Image`：留着它，批量峰值就变成 N 张帧之和。
pub(all) struct BatchItem {
  name : String
  bytes : Bytes
  format : @types.ImageFormat
  width : Int32
  height : Int32
  src_width : Int32
  src_height : Int32
  quality : Int32
  steps : Array[StepRec]
}

///|
/// 批量回执。
pub(all) struct BatchOut {
  items : Array[BatchItem]
  total_in_bytes : Int32
  total_out_bytes : Int32
  peak_frame_pixels : Int32
}

///|
/// 单张形态：注册表里的 `thumb-batch` 就是它，`run_recipe` 与批量入口共用同一段逻辑。
fn recipe_thumb_batch(
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  let r = recipe_thumb(data, opts)
  {
    recipe: "thumb-batch",
    image: r.image,
    bytes: r.bytes,
    format: r.format,
    steps: r.steps,
    quality: r.quality,
    redacted: 0,
    blurred: false,
    codes: [],
  }
}

///|
/// 按 `RecipeOpts` 逐张缩略；任一张失败即整批失败（返回错误，不做部分成功）。
///
/// `opts` 对每张都生效：`longest` 是目标长边、`max_bytes` 是每张的体积上限、
/// `format` 不给则按解码结果推。`name` 只做回执标识（CLI 传文件路径）。
pub fn run_thumb_batch(
  inputs : Array[(String, Bytes)],
  opts : RecipeOpts,
) -> BatchOut raise @types.ImageError {
  let items : Array[BatchItem] = []
  let mut total_in = 0
  let mut total_out = 0
  let mut peak = 0
  for it in inputs {
    let name = it.0
    let data = it.1
    total_in = total_in + data.length().to_int()
    let r = recipe_thumb_batch(data, opts)
    let px = r.image.width * r.image.height
    if px > peak {
      peak = px
    }
    total_out = total_out + r.bytes.length().to_int()
    let src_w = if r.steps.length() > 0 {
      r.steps[0].width
    } else {
      r.image.width
    }
    let src_h = if r.steps.length() > 0 {
      r.steps[0].height
    } else {
      r.image.height
    }
    items.push({
      name,
      bytes: r.bytes,
      format: r.format,
      width: r.image.width,
      height: r.image.height,
      src_width: src_w,
      src_height: src_h,
      quality: r.quality,
      steps: r.steps,
    })
  }
  {
    items,
    total_in_bytes: total_in,
    total_out_bytes: total_out,
    peak_frame_pixels: peak,
  }
}
