///|
/// Recipe 的计划层（S25）：只解析容器头，不解像素，给出"会走哪几步、每步出多大"。
///
/// 与 `run_recipe` 的分工：`run_recipe` 真解码真编码，回执里的 `steps` 是**事后记录**
/// （带真实字节数）；`plan_recipe` 只读文件头（`@lib.get_image_info`），回执里是**事前计划**
/// （尺寸是推算值、字节数未知），毫秒级返回，供调用方先看代价再决定跑不跑。
///
/// 刻意不做的两件事：
/// 1. 不估输出字节数。编码体积取决于内容，`quality=N` 对一张纯色图和一张照片不是一个量级，
///    给个拍脑袋的数字比不给更坏——需要真字节就走 `--preview` 或正常执行。
/// 2. 不判 `max_bytes` 是否可满足。字节轴只能执行期反解，计划阶段如实标
///    `budget_axis:"bytes"` + `solve:"runtime"`，不假装能给结论。

///|
/// 计划里的一步：名称与真实执行时的 `StepRec.name` 同源，尺寸是推算值。
pub(all) struct PlanStep {
  name : String
  width : Int32
  height : Int32
  note : String
}

///|
/// 一份 Recipe 计划。`peak_frame_bytes` 是解码后单帧的原始字节数（w×h×channels），
/// 不是编码体积——它回答的是"这一趟要吃掉多少内存"。
pub(all) struct RecipePlan {
  recipe : String
  src_format : String
  src_width : Int32
  src_height : Int32
  src_channels : Int32
  out_width : Int32
  out_height : Int32
  steps : Array[PlanStep]
  decode_pixels : Int64
  peak_frame_bytes : Int64
  budget_axis : String
  budget_bytes : Int32
}

///|
fn pl_step(name : String, w : Int32, h : Int32, note : String) -> PlanStep {
  { name, width: w, height: h, note, }
}

///|
fn pl_fit(w : Int32, h : Int32, longest : Int32) -> (Int32, Int32) {
  if longest <= 0 {
    return (w, h)
  }
  let long = if w >= h { w } else { h }
  if longest >= long {
    return (w, h)
  }
  @transform.thumbnail_dims(w, h, longest)
}

///|
/// 按 `name` 推演步骤。`thumb-batch` 按单张 `thumb` 的计划走（批量只是外层循环）。
pub fn plan_recipe(
  name : String,
  data : Bytes,
  opts : RecipeOpts,
) -> RecipePlan raise @types.ImageError {
  let info = @lib.get_image_info(data) catch {
    e => raise @types.image_error_from_load(e)
  }
  let w = info.width
  let h = info.height
  let ch = if info.channels <= 0 { 3 } else { info.channels }
  let px = w.to_int64() * h.to_int64()
  let frame = px * ch.to_int64()
  let axis = if opts.max_bytes > 0 { "bytes" } else { "" }
  let steps : Array[PlanStep] = []
  let mut ow = w
  let mut oh = h
  steps.push(pl_step("decode", w, h, info.format_name))
  match name {
    "sanitize" => {
      let policy = opts.policy
      if policy != "metadata" && policy != "standard" && policy != "strict" {
        raise @types.ImageError::Process(
          @types.ErrorCode::InvalidArgument,
          "policy 只能是 metadata / standard / strict（收到 \{policy}）",
        )
      }
      let nreg = opts.regions.length()
      steps.push(
        pl_step("policy", -1, -1, policy + " regions=" + nreg.to_string()),
      )
      steps.push(
        pl_step("encode", ow, oh, "quality=" + opts.quality.to_string()),
      )
    }
    "thumb" | "thumb-batch" => {
      let (tw, th) = pl_fit(w, h, opts.longest)
      if tw != w || th != h {
        steps.push(
          pl_step("resize", tw, th, "longest=" + opts.longest.to_string()),
        )
      }
      ow = tw
      oh = th
      let mut note = "quality=" + opts.quality.to_string()
      if opts.max_bytes > 0 {
        note = note +
          " budget=" +
          opts.max_bytes.to_string() +
          " (可能追加 fits-budget 收缩)"
      }
      steps.push(pl_step("encode", ow, oh, note))
    }
    "avatar" => {
      let side = if w < h { w } else { h }
      if side != w || side != h {
        steps.push(pl_step("crop", side, side, "center"))
      }
      let target = if opts.longest <= 0 { 256 } else { opts.longest }
      if target != side {
        steps.push(pl_step("resize", target, target, ""))
      }
      ow = target
      oh = target
      steps.push(
        pl_step("encode", ow, oh, "quality=" + opts.quality.to_string()),
      )
    }
    "code-intake" => {
      // 扫码不改像素，也就不吃 longest：出图恒为原尺寸。
      steps.push(pl_step("scan", w, h, "barcode/qrcode"))
      steps.push(
        pl_step("encode", ow, oh, "quality=" + opts.quality.to_string()),
      )
    }
    "doc-scan" => {
      steps.push(pl_step("grayscale", w, h, ""))
      steps.push(pl_step("flatten", w, h, "clahe tile=8 clip=2.0"))
      steps.push(pl_step("binarize", w, h, "gaussian block=15 c=10"))
      steps.push(pl_step("text-lines", w, h, "行投影计数"))
      let (tw, th) = pl_fit(w, h, opts.longest)
      if tw != w || th != h {
        steps.push(pl_step("resize", tw, th, "binary 后缩，保二值边缘"))
        ow = tw
        oh = th
      }
      steps.push(pl_step("encode", ow, oh, "1 通道"))
    }
    "ecom-white" => {
      steps.push(pl_step("bg-estimate", w, h, "外框 5% 环均值"))
      steps.push(pl_step("mask", w, h, "tol=" + opts.block.to_string()))
      steps.push(pl_step("largest", w, h, "8 连通最大块"))
      steps.push(pl_step("shrink", w, h, "close + erode 1px"))
      steps.push(pl_step("compose", w, h, "硬判白底合成"))
      let side_max = if w >= h { w } else { h }
      steps.push(
        pl_step(
          "pad-square", side_max, side_max, "边长 ≤ max(w,h)，实际取决于前景框",
        ),
      )
      ow = side_max
      oh = side_max
      steps.push(pl_step("encode", ow, oh, "3 通道"))
    }
    "redact-id" => {
      steps.push(pl_step("scan", w, h, "barcode/qrcode"))
      steps.push(pl_step("redact-auto", -1, -1, "命中即整带扩高填黑"))
      if opts.regions.length() > 0 {
        steps.push(
          pl_step(
            "redact-manual",
            -1,
            -1,
            "regions=" + opts.regions.length().to_string(),
          ),
        )
      }
      let (tw, th) = pl_fit(w, h, opts.longest)
      if tw != w || th != h {
        steps.push(pl_step("resize", tw, th, "脱敏后缩"))
        ow = tw
        oh = th
      }
      steps.push(
        pl_step("encode", ow, oh, "quality=" + opts.quality.to_string()),
      )
    }
    _ =>
      raise @types.ImageError::Process(
        @types.ErrorCode::InvalidArgument,
        "未知 recipe：\{name}",
      )
  }
  {
    recipe: name,
    src_format: info.format_name,
    src_width: w,
    src_height: h,
    src_channels: ch,
    out_width: ow,
    out_height: oh,
    steps,
    decode_pixels: px,
    peak_frame_bytes: frame,
    budget_axis: axis,
    budget_bytes: opts.max_bytes,
  }
}
