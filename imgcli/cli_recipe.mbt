///|
/// `imgtool recipe <name> <in> <out>` —— Recipe 层的 CLI 出口。
///
/// 与 `sanitize` 子命令的分工：`sanitize` 是这条业务的历史 CLI 实现（自己解码、自己打码、
/// 自己选格式），`recipe` 走库层 `image.pro` 的注册表与执行器，因此 native / wasm / MCP
/// 拿到的步骤回执与 CLI 完全同源。两条并存到 S24 收口，届时 `sanitize` 改为委托。

///|
fn to_type_regions(rs : Array[Region]) -> Array[@types.Region] {
  let out : Array[@types.Region] = []
  for r in rs {
    out.push({ x: r.x, y: r.y, w: r.w, h: r.h, })
  }
  out
}

///|

///|
/// 毫秒截到 1 微秒（三位小数）：`monotonic_clock` 的 Double 带 16 位尾巴，回执里不需要。
fn ms3(v : Double) -> Double {
  let n = (v * 1000.0 + 0.5).to_int()
  n.to_double() / 1000.0
}

///|
fn recipe_steps_json(steps : Array[@recipe.StepRec]) -> @json.Json {
  let items : Array[@json.Json] = []
  for s in steps {
    let item : Out = {
      "step": jstr(s.name),
      "note": jstr(s.note),
      "width": jnum(s.width),
      "height": jnum(s.height),
      "bytes": jnum(s.bytes),
      "ms": @json.Json::number(ms3(s.ms)),
    }
    items.push(@json.Json::object(item))
  }
  @json.Json::array(items)
}

///|
/// `code-intake` 的产物：命中数组。其余 Recipe 恒为空数组，仍照常输出以保持字段稳定。
fn recipe_codes_json(codes : Array[@recipe.CodeHit]) -> @json.Json {
  let items : Array[@json.Json] = []
  for c in codes {
    let item : Out = {
      "kind": jstr(c.kind),
      "data": jstr(c.data),
      "confidence": @json.Json::number(c.confidence),
      "x": jnum(c.x),
      "y": jnum(c.y),
      "width": jnum(c.width),
      "height": jnum(c.height),
    }
    items.push(@json.Json::object(item))
  }
  @json.Json::array(items)
}

///|
fn plan_steps_json(steps : Array[@recipe.PlanStep]) -> @json.Json {
  let items : Array[@json.Json] = []
  for s in steps {
    let item : Out = {
      "step": jstr(s.name),
      "note": jstr(s.note),
      "width": jnum(s.width),
      "height": jnum(s.height),
    }
    items.push(@json.Json::object(item))
  }
  @json.Json::array(items)
}

///|
/// 计划回执：`--dry-run` 的主出口，只读容器头，不解像素。
fn plan_body(p : @recipe.RecipePlan, dst : String) -> Out {
  {
    "src_format": jstr(p.src_format),
    "src_width": jnum(p.src_width),
    "src_height": jnum(p.src_height),
    "src_channels": jnum(p.src_channels),
    "out_width": jnum(p.out_width),
    "out_height": jnum(p.out_height),
    "steps": plan_steps_json(p.steps),
    "step_count": jnum(p.steps.length()),
    "decode_pixels": jnum(p.decode_pixels.to_int()),
    "peak_frame_bytes": jnum(p.peak_frame_bytes.to_int()),
    "budget": @json.Json::object({
      "axis": jstr(p.budget_axis),
      "max_bytes": jnum(p.budget_bytes),
      "solve": jstr(if p.budget_axis == "" { "none" } else { "runtime" }),
      "check": jstr(if p.budget_axis == "" { "none" } else { "deferred" }),
    }),
    "dst": jstr(dst),
    "will_write": jbool(dst != ""),
  }
}

///|
fn cmd_recipe(flags : Flags) -> Out raise @types.ImageError {
  let pos = flags.positional
  if pos.length() < 2 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "用法: imgtool recipe <sanitize|thumb|avatar|code-intake|thumb-batch|doc-scan|ecom-white|redact-id> <in> [out] [--longest N] [--max-bytes N] [--quality N] [--policy metadata|standard|strict] [--block N] [--region x,y,w,h;...] [--dry-run|--preview]",
    )
  }
  let name = pos[0]
  if name == "thumb-batch" {
    return cmd_recipe_batch(pos, flags)
  }
  let src = pos[1]
  let dst = if pos.length() >= 3 { pos[2] } else { "" }
  let raw_regions = match flags.values.get("regions") {
    Some(v) => v
    None =>
      match flags.values.get("region") {
        Some(v) => v
        None => ""
      }
  }
  let opts : @recipe.RecipeOpts = {
    format: out_format(flags, dst, @types.ImageFormat::Unknown),
    longest: flags.int("longest", 0),
    max_bytes: flags.int("max-bytes", 0),
    quality: flags.int("quality", 85),
    block: if name == "ecom-white" {
      flags.int("tol", 36)
    } else {
      flags.int("block", 8)
    },
    blur_radius: flags.int("blur", 0),
    policy: flags.str("policy", "standard"),
    regions: to_type_regions(parse_regions(raw_regions)),
  }
  let input = src_bytes(src)
  let dry = flags.has("dry-run")
  let preview = flags.has("preview")
  // 两种"不落盘"：plan（不解码）与 preview（真跑不写），写盘判定统一走 no_write
  let no_write = dry || preview
  // `--dry-run` 只出计划（毫秒级，不解码）；`--preview` 是"真跑不写"（要真字节就得付解码代价）
  if dry && !preview {
    let p = @recipe.plan_recipe(name, input, opts)
    let plan : Out = plan_body(p, dst)
    plan["recipe"] = jstr(p.recipe)
    plan["about"] = jstr(@recipe.recipe_about(p.recipe))
    plan["src"] = jstr(src)
    plan["mode"] = jstr("plan")
    plan["dry_run"] = jbool(true)
    plan["wrote"] = jbool(false)
    return result(plan)
  }
  let res = @recipe.run_recipe(name, input, opts)
  // code-intake 不改像素：没给 out 就别落盘，给了 out 才写原字节
  let to_stdout = if dst == "" {
    false
  } else {
    emit_bytes(dst, res.bytes, no_write)
  }
  result({
    "recipe": jstr(res.recipe),
    "about": jstr(@recipe.recipe_about(res.recipe)),
    "src": jstr(src),
    "dst": jstr(dst),
    "format": jstr(format_name(res.format)),
    "bytes": jnum(res.bytes.length().to_int()),
    "width": jnum(res.image.width),
    "height": jnum(res.image.height),
    "channels": jnum(res.image.channels),
    "quality": jnum(res.quality),
    "policy": jstr(opts.policy),
    "max_bytes": jnum(opts.max_bytes),
    "steps": recipe_steps_json(res.steps),
    "code_count": jnum(res.codes.length()),
    "codes": recipe_codes_json(res.codes),
    // 脱敏块数与是否整图模糊：sanitize / redact-id 的验收口径，其它 Recipe 恒 0 / false
    "redacted": jnum(res.redacted),
    "blurred": jbool(res.blurred),
    "mode": jstr(if no_write { "preview" } else { "apply" }),
    "dry_run": jbool(no_write),
    "wrote": jbool(!no_write && dst != ""),
    "to_stdout": jbool(to_stdout),
  })
}

///|
/// `imgtool recipes` —— 列出注册表，给 agent 发现能力用（不读文件、不需要输入）。
fn cmd_recipes(_flags : Flags) -> Out {
  let items : Array[@json.Json] = []
  for n in @recipe.recipe_names() {
    let item : Out = { "name": jstr(n), "about": jstr(@recipe.recipe_about(n)) }
    items.push(@json.Json::object(item))
  }
  result({
    "count": jnum(@recipe.recipe_names().length()),
    "recipes": @json.Json::array(items),
  })
}

///|
/// 取路径的文件名主干（去目录、去最后一个扩展名）。批量落盘要按原文件名派生输出名。
fn stem_of(path : String) -> String {
  let n = path.length()
  let mut last_sep = -1
  for i in 0..<n {
    let c = path[i]
    if c == '/' || c == '\\' {
      last_sep = i
    }
  }
  let start = last_sep + 1
  let mut dot = n
  for i in start..<n {
    if path[i] == '.' {
      dot = i
    }
  }
  path[start:dot].to_owned()
}

///|
/// 批量落盘的输出路径：`<out-dir>/<原名主干><suffix>.<ext>`，`out-dir` 为空或是 `.` 时留在当前目录。
fn out_path_of(
  out_dir : String,
  suffix : String,
  name : String,
  ext : String,
) -> String {
  let file = stem_of(name) + suffix + "." + ext
  if out_dir == "." || out_dir == "" {
    file
  } else if out_dir.has_suffix("\\") || out_dir.has_suffix("/") {
    out_dir + file
  } else {
    out_dir + "\\" + file
  }
}

///|
/// `imgtool recipe thumb-batch <in...> [--out-dir DIR] [--suffix _t]` —— 多图批量缩略。
///
/// 不给 `--out-dir` 就只出回执（不落盘），避免"调一次批量顺手写一堆文件"。
/// 给了则每张落到 `<out-dir>/<原名主干><suffix>.<格式扩展名>`。
/// `--dry-run` 逐张出计划（不落盘、不解像素）；`--preview` 真跑一遍但不写。
fn cmd_recipe_batch(
  pos : Array[String],
  flags : Flags,
) -> Out raise @types.ImageError {
  if pos.length() < 2 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "用法: imgtool recipe thumb-batch <in...> [--out-dir DIR] [--suffix _t] [--longest N] [--max-bytes N] [--quality N] [--format X] [--dry-run|--preview]",
    )
  }
  let out_dir = flags.str("out-dir", "")
  let suffix = flags.str("suffix", "_t")
  let dry = flags.has("dry-run")
  let preview = flags.has("preview")
  // 两种"不落盘"：plan（不解码）与 preview（真跑不写），写盘判定统一走 no_write
  let no_write = dry || preview
  let fmt = out_format(flags, "", @types.ImageFormat::Unknown)
  let opts : @recipe.RecipeOpts = {
    format: fmt,
    longest: flags.int("longest", 0),
    max_bytes: flags.int("max-bytes", 0),
    quality: flags.int("quality", 85),
    block: flags.int("block", 8),
    blur_radius: flags.int("blur", 0),
    policy: flags.str("policy", "standard"),
    regions: [],
  }
  let inputs : Array[(String, Bytes)] = []
  for i in 1..<pos.length() {
    inputs.push((pos[i], src_bytes(pos[i])))
  }
  if dry && !preview {
    // 计划模式：逐张只读头。扩展名在 `--format` 未指定时按 PNG 猜（标 ext_guess）
    let guess = fmt == @types.ImageFormat::Unknown
    let ext0 = if guess { "png" } else { format_name(fmt) }
    let items : Array[@json.Json] = []
    let mut px_sum : Int64 = 0
    let mut px_peak : Int64 = 0
    for inp in inputs {
      let p = @recipe.plan_recipe("thumb", inp.1, opts)
      px_sum = px_sum + p.decode_pixels
      if p.decode_pixels > px_peak {
        px_peak = p.decode_pixels
      }
      let item : Out = {
        "name": jstr(inp.0),
        "out": jstr(out_path_of(out_dir, suffix, inp.0, ext0)),
        "ext_guess": jbool(guess),
        "src_format": jstr(p.src_format),
        "src_width": jnum(p.src_width),
        "src_height": jnum(p.src_height),
        "out_width": jnum(p.out_width),
        "out_height": jnum(p.out_height),
        "steps": plan_steps_json(p.steps),
        "decode_pixels": jnum(p.decode_pixels.to_int()),
      }
      items.push(@json.Json::object(item))
    }
    let plan : Out = {
      "recipe": jstr("thumb-batch"),
      "about": jstr(@recipe.recipe_about("thumb-batch")),
      "mode": jstr("plan"),
      "count": jnum(inputs.length()),
      "out_dir": jstr(out_dir),
      "suffix": jstr(suffix),
      "peak_frame_pixels": jnum(px_peak.to_int()),
      "total_decode_pixels": jnum(px_sum.to_int()),
      "max_bytes": jnum(opts.max_bytes),
      "budget_solve": jstr(if opts.max_bytes > 0 { "runtime" } else { "none" }),
      "items": @json.Json::array(items),
      "dry_run": jbool(true),
      "wrote": jbool(false),
      "written": jnum(0),
      "will_write": jbool(out_dir != ""),
    }
    return result(plan)
  }
  let batch = @recipe.run_thumb_batch(inputs, opts)
  let write = out_dir != "" && !no_write
  if write {
    ensure_dir(out_dir)
  }
  let items : Array[@json.Json] = []
  for it in batch.items {
    let ext = format_name(it.format)
    let path = out_path_of(out_dir, suffix, it.name, ext)
    if write {
      write_bytes(path, it.bytes)
    }
    let item : Out = {
      "name": jstr(it.name),
      "out": jstr(path),
      "format": jstr(ext),
      "width": jnum(it.width),
      "height": jnum(it.height),
      "src_width": jnum(it.src_width),
      "src_height": jnum(it.src_height),
      "quality": jnum(it.quality),
      "bytes": jnum(it.bytes.length().to_int()),
      "steps": recipe_steps_json(it.steps),
    }
    items.push(@json.Json::object(item))
  }
  result({
    "recipe": jstr("thumb-batch"),
    "about": jstr(@recipe.recipe_about("thumb-batch")),
    "mode": jstr(if no_write { "preview" } else { "apply" }),
    "count": jnum(batch.items.length()),
    "out_dir": jstr(out_dir),
    "suffix": jstr(suffix),
    "total_in_bytes": jnum(batch.total_in_bytes),
    "total_out_bytes": jnum(batch.total_out_bytes),
    "peak_frame_pixels": jnum(batch.peak_frame_pixels),
    "items": @json.Json::array(items),
    "dry_run": jbool(no_write),
    "wrote": jbool(write),
    "written": jnum(if write { batch.items.length() } else { 0 }),
  })
}
