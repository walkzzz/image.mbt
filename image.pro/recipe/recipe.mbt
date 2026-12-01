///|
/// # Recipe 层：一次调用完成一件业务事
///
/// 本包其余文件是「零实现的再导出」，只有本文件有实现。放这里的原因：
/// Recipe 天然需要 codec（编解码）+ process（算子）两头，而 `image.pro` 是唯一
/// 已经同时依赖两边的入口包；四个出口（CLI / wasm / MCP / 页面）都能直接用。
///
/// 与 Primitive 的区别是**输入输出都是业务语义**（字节进、字节出）；
/// 与 CLI 的区别是**不碰文件系统**，所以库包四目标（native/wasm-gc/js/wasm）都能编。

///|
/// 运行参数。数值型约束一律用 0 表示"不启用"，避免 Option 在四个出口的 ABI 上各写一套。
pub(all) struct RecipeOpts {
  format : @types.ImageFormat
  longest : Int32
  max_bytes : Int32
  quality : Int32
  block : Int32
  /// strict 档全图模糊半径；0 表示按 `max(2, block)` 推导。
  blur_radius : Int32
  policy : String
  regions : Array[@types.Region]
}

///|
/// 默认参数：不约束最长边与体积、质量 85、打码块 8、policy=standard、无区域。
pub fn RecipeOpts::new() -> RecipeOpts {
  {
    format: @types.ImageFormat::Unknown,
    longest: 0,
    max_bytes: 0,
    quality: 85,
    block: 8,
    blur_radius: 0,
    policy: "standard",
    regions: [],
  }
}

///|
/// 一步回执。`bytes` 为该步产物的字节数，非编码步填 -1；`width/height` 同理由 -1 占位。
/// `ms` 是"从上一次打点到这一步结束"的墙钟毫秒，计划层（`plan_recipe`）填 -1（没真跑）。
pub(all) struct StepRec {
  name : String
  note : String
  width : Int32
  height : Int32
  bytes : Int32
  ms : Double
}

///|
/// 一次执行里的"上一个打点"。Recipe 全程同步单线程，所以用包级 Ref 而不是给 30 处
/// `steps.push` 各加两个参数：每处只多一行 `ms: seg_ms(),`。
let rc_seg : Ref[@bench.Timestamp?] = { val: None, }

///|
fn rc_seg_start() -> Unit {
  rc_seg.val = Some(@bench.monotonic_clock_start())
}

///|
/// 距上一次打点（或 `rc_seg_start`）的毫秒数，并把打点推进到现在。
/// `monotonic_clock_end` 给微秒，这里除以 1000。
fn seg_ms() -> Double {
  let now = @bench.monotonic_clock_start()
  let us = match rc_seg.val {
    Some(t) => @bench.monotonic_clock_end(t)
    None => 0.0
  }
  rc_seg.val = Some(now)
  us / 1000.0
}

///|
/// 执行回执：最终像素 + 编码字节 + 逐步记录。
/// `redacted` / `blurred` 只有 sanitize 有语义，其余 Recipe 恒为 0 / false；
/// `codes` 只有 code-intake 有语义，其余 Recipe 为空数组。
pub(all) struct RecipeResult {
  recipe : String
  image : @types.Image
  bytes : Bytes
  format : @types.ImageFormat
  steps : Array[StepRec]
  quality : Int32
  redacted : Int32
  blurred : Bool
  codes : Array[CodeHit]
}

///|
/// 已注册的 Recipe 名，顺序即文档顺序。
pub fn recipe_names() -> Array[String] {
  [
    "sanitize", "thumb", "avatar", "code-intake", "thumb-batch", "doc-scan", "ecom-white",
    "redact-id",
  ]
}

///|
/// 一句话用途；未知名字返回空串（由 `run_recipe` 负责报错）。
pub fn recipe_about(name : String) -> String {
  match name {
    "sanitize" =>
      "剥元数据 + 已知区域块均值打码，输出可外发版本（policy: metadata/standard/strict）"
    "thumb" =>
      "按最长边等比缩小，可选体积上限（超限自动降质量二分）"
    "avatar" => "中心方形裁切后等比缩放，输出正方形头像"
    "code-intake" =>
      "识别图里的条码/二维码，输出结构化记录（不改像素，bytes 原样返回）"
    "thumb-batch" =>
      "多图批量缩略：逐张同一条缩略逻辑，回执给每张尺寸/字节与批量合计（不留解码帧）"
    "doc-scan" =>
      "拍照文档增强：灰度 + CLAHE 去光照 + 自适应二值化，steps 里记文本行数前后对比"
    "ecom-white" =>
      "电商白底图：边框估背景 → 距离掩膜 → 最大连通域 → 掩膜收缩 → 白底合成 → 方形补齐"
    "redact-id" =>
      "证件/票据脱敏：自动命中条码区 + 手工框，实心黑覆盖（不可逆），编码即剥元数据"
    _ => ""
  }
}

///|
/// 该格式是否有质量轴（只有它有，体积二分才成立）。
fn has_quality_axis(fmt : @types.ImageFormat) -> Bool {
  match fmt {
    @types.ImageFormat::Jpeg => true
    @types.ImageFormat::Webp => true
    _ => false
  }
}

///|
/// 按质量编码一次，错误统一转成库错误码。
fn encode_at(
  img : @types.Image,
  fmt : @types.ImageFormat,
  q : Int32,
) -> Bytes raise @types.ImageError {
  @lib.save_image_with_quality(img, fmt, q) catch {
    e => raise @types.image_error_from_load(e)
  }
}

///|
/// 解码 + 记录一步。
fn step_decode(
  data : Bytes,
  steps : Array[StepRec],
) -> @types.Image raise @types.ImageError {
  let img = @lib.load_from_bytes_auto(data) catch {
    e => raise @types.image_error_from_load(e)
  }
  steps.push({
    name: "decode",
    note: "",
    width: img.width,
    height: img.height,
    bytes: -1,
    ms: seg_ms(),
  })
  img
}

///|
/// 编码进预算（纯试算，不写 steps）：先按给定质量编；超限且格式有质量轴时二分降质量。
/// 无质量轴或最低档都超限 → `LimitBytes`，真实体积写进消息（调用方据此换格式或缩尺寸）。
fn encode_fit(
  img : @types.Image,
  fmt : @types.ImageFormat,
  quality : Int32,
  max_bytes : Int32,
) -> (Bytes, Int32) raise @types.ImageError {
  let q0 = if quality <= 0 { 85 } else if quality > 100 { 100 } else { quality }
  let first = encode_at(img, fmt, q0)
  let n0 = first.length().to_int()
  if max_bytes <= 0 || n0 <= max_bytes {
    return (first, q0)
  }
  if !has_quality_axis(fmt) {
    raise @types.ImageError::Process(
      @types.ErrorCode::LimitBytes,
      "该格式无质量轴，\{n0} 字节已超上限 \{max_bytes}：换 jpeg/webp 或先缩尺寸",
    )
  }
  let mut lo = 1
  let mut hi = q0
  let mut best : Bytes? = None
  let mut best_q = 0
  let mut best_n = n0
  while lo <= hi {
    let mid = (lo + hi) / 2
    let b = encode_at(img, fmt, mid)
    let nb = b.length().to_int()
    if nb <= max_bytes {
      best = Some(b)
      best_q = mid
      best_n = nb
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  match best {
    Some(b) => (b, best_q)
    None =>
      raise @types.ImageError::Process(
        @types.ErrorCode::LimitBytes,
        "质量降到 1 仍有 \{best_n} 字节，超过上限 \{max_bytes}：换格式或先缩尺寸",
      )
  }
}

///|
/// 记一步的编码包装：试算成功后把真实质量与体积写进回执。
fn step_encode(
  img : @types.Image,
  fmt : @types.ImageFormat,
  quality : Int32,
  max_bytes : Int32,
  steps : Array[StepRec],
) -> (Bytes, Int32) raise @types.ImageError {
  let (bytes, q) = encode_fit(img, fmt, quality, max_bytes)
  steps.push({
    name: "encode",
    note: "quality=\{q}",
    width: img.width,
    height: img.height,
    bytes: bytes.length().to_int(),
    ms: seg_ms(),
  })
  (bytes, q)
}

///|
/// 最长边等比尺寸；`longest` 为 0 或不小于原图长边时返回原尺寸。
fn fit_longest(img : @types.Image, longest : Int32) -> (Int32, Int32) {
  if longest <= 0 {
    return (img.width, img.height)
  }
  let lw = img.width
  let lh = img.height
  let long = if lw >= lh { lw } else { lh }
  if longest >= long {
    return (lw, lh)
  }
  @transform.thumbnail_dims(lw, lh, longest)
}

///|
/// 编码格式选择：带 alpha 用 png，否则 jpeg；调用方指定（非 Unknown）时优先用指定的。
fn pick_format(
  img : @types.Image,
  want : @types.ImageFormat,
) -> @types.ImageFormat {
  match want {
    @types.ImageFormat::Unknown =>
      if @lib.has_alpha(img) {
        @types.ImageFormat::Png
      } else {
        @types.ImageFormat::Jpeg
      }
    f => f
  }
}

///|
/// sanitize：policy 决定做几步。
/// - metadata：只做重编码（EXIF/GPS/ICC/内嵌缩略图不进新容器）；
/// - standard：有 regions 就把每块打成均值块，没有就等同 metadata；
/// - strict：没有 regions 时全图打码，之后无论是否有区域都追加全图模糊。
fn recipe_sanitize(
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  let steps : Array[StepRec] = []
  let policy = opts.policy
  if policy != "metadata" && policy != "standard" && policy != "strict" {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "policy 只能是 metadata / standard / strict（收到 \{policy}）",
    )
  }
  let mut img = step_decode(data, steps)
  let use_regions = policy == "standard" || policy == "strict"
  let use_blur = policy == "strict"
  let mut redacted = 0
  if use_regions {
    if opts.regions.length() == 0 {
      if use_blur {
        img = @filter.redact_blocks_all(img, opts.block)
        redacted = 1
      }
    } else {
      for r in opts.regions {
        img = @filter.redact_blocks(img, r, opts.block)
        redacted += 1
      }
    }
  }
  if use_blur {
    let radius = if opts.blur_radius > 0 {
      opts.blur_radius
    } else if opts.block < 2 {
      2
    } else {
      opts.block
    }
    img = @filter.box_blur(img, radius) catch {
      e => raise @types.image_error_from_load(e)
    }
  }
  steps.push({
    name: "policy",
    note: "\{policy} regions=\{redacted} blur=\{use_blur}",
    width: -1,
    height: -1,
    bytes: -1,
    ms: seg_ms(),
  })
  let fmt0 = pick_format(img, opts.format)
  let (bytes, q) = step_encode(img, fmt0, opts.quality, opts.max_bytes, steps)
  {
    recipe: "sanitize",
    image: img,
    bytes,
    format: fmt0,
    steps,
    quality: q,
    redacted,
    blurred: use_blur,
    codes: [],
  }
}

///|
/// thumb：只缩不裁，纵横比不变。
fn recipe_thumb(
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  let steps : Array[StepRec] = []
  let mut img = step_decode(data, steps)
  let (tw, th) = fit_longest(img, opts.longest)
  if tw != img.width || th != img.height {
    img = @transform.resize_to_contain(
      img,
      tw,
      th,
      Array::make(img.channels, (255 : Byte)),
    ) catch {
      e => raise @types.image_error_from_load(e)
    }
    steps.push({
      name: "resize",
      note: "",
      width: img.width,
      height: img.height,
      bytes: -1,
      ms: seg_ms(),
    })
  }
  let fmt0 = pick_format(img, opts.format)
  let mut cur = img
  let mut res : (Bytes, Int32)? = None
  let mut tries = 0
  while res is None && tries < 5 {
    let attempt = Some(encode_fit(cur, fmt0, opts.quality, opts.max_bytes)) catch {
      @types.ImageError::Process(@types.ErrorCode::LimitBytes, _) => None
      e => raise e
    }
    match attempt {
      Some(v) => res = Some(v)
      None => {
        // 质量已到底仍装不下：按 4/5 缩长边再来一次（thumb 的语义就是"缩到装得下"）
        if opts.max_bytes <= 0 {
          break
        }
        let side = if cur.width >= cur.height { cur.width } else { cur.height }
        let next = side * 4 / 5
        if next < 16 || next >= side {
          break
        }
        let (nw, nh) = fit_longest(cur, next)
        cur = @transform.resize_to_contain(
          cur,
          nw,
          nh,
          Array::make(cur.channels, (255 : Byte)),
        ) catch {
          e => raise @types.image_error_from_load(e)
        }
        steps.push({
          name: "resize",
          note: "fit-budget",
          width: cur.width,
          height: cur.height,
          bytes: -1,
          ms: seg_ms(),
        })
        tries = tries + 1
      }
    }
  }
  match res {
    Some((b, q0)) => {
      steps.push({
        name: "encode",
        note: "quality=\{q0}",
        width: cur.width,
        height: cur.height,
        bytes: b.length().to_int(),
        ms: seg_ms(),
      })
      {
        recipe: "thumb",
        image: cur,
        bytes: b,
        format: fmt0,
        steps,
        quality: q0,
        redacted: 0,
        blurred: false,
        codes: [],
      }
    }
    None => {
      let n0 = @lib.save_image_with_quality(cur, fmt0, 1) catch {
        e => raise @types.image_error_from_load(e)
      }
      raise @types.ImageError::Process(
        @types.ErrorCode::LimitBytes,
        "缩到 \{cur.width}x\{cur.height} 且质量 1 仍有 \{n0.length().to_int()} 字节，超过上限 \{opts.max_bytes}：换格式或调高上限",
      )
    }
  }
}

///|
/// avatar：先按中心取正方形，再缩到目标边长（`longest` 即边长，0 默认 256）。
fn recipe_avatar(
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  let steps : Array[StepRec] = []
  let mut img = step_decode(data, steps)
  let side = if img.width < img.height { img.width } else { img.height }
  let ox = (img.width - side) / 2
  let oy = (img.height - side) / 2
  if side != img.width || side != img.height {
    img = @transform.crop(img, ox, oy, side, side) catch {
      e => raise @types.image_error_from_load(e)
    }
    steps.push({
      name: "crop",
      note: "center",
      width: side,
      height: side,
      bytes: -1,
      ms: seg_ms(),
    })
  }
  let target = if opts.longest <= 0 { 256 } else { opts.longest }
  if target != side {
    img = @transform.resize_to_cover(img, target, target) catch {
      e => raise @types.image_error_from_load(e)
    }
    steps.push({
      name: "resize",
      note: "",
      width: target,
      height: target,
      bytes: -1,
      ms: seg_ms(),
    })
  }
  let fmt0 = pick_format(img, opts.format)
  let (bytes, q) = step_encode(img, fmt0, opts.quality, opts.max_bytes, steps)
  {
    recipe: "avatar",
    image: img,
    bytes,
    format: fmt0,
    steps,
    quality: q,
    redacted: 0,
    blurred: false,
    codes: [],
  }
}

///|
/// 统一入口：名字 → 实现。未知名字报 `invalid_argument` 并列出可用名，
/// 不返回空结果（空结果会让调用方以为"处理成功了但输出为空"）。
pub fn run_recipe(
  name : String,
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  rc_seg_start()
  match name {
    "sanitize" => recipe_sanitize(data, opts)
    "thumb" => recipe_thumb(data, opts)
    "avatar" => recipe_avatar(data, opts)
    "code-intake" => recipe_code_intake(data, opts)
    "thumb-batch" => recipe_thumb_batch(data, opts)
    "doc-scan" => recipe_doc_scan(data, opts)
    "ecom-white" => recipe_ecom_white(data, opts)
    "redact-id" => recipe_redact_id(data, opts)
    _ => {
      let mut names = ""
      let all = recipe_names()
      for i in 0..<all.length() {
        if i > 0 {
          names = names + ", "
        }
        names = names + all[i]
      }
      raise @types.ImageError::Process(
        @types.ErrorCode::InvalidArgument,
        "未知 recipe: \{name}（可用: \{names}）",
      )
    }
  }
}
