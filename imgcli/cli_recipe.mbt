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
fn recipe_steps_json(steps : Array[@recipe.StepRec]) -> @json.Json {
  let items : Array[@json.Json] = []
  for s in steps {
    let item : Out = {
      "step": jstr(s.name),
      "note": jstr(s.note),
      "width": jnum(s.width),
      "height": jnum(s.height),
      "bytes": jnum(s.bytes),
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
fn cmd_recipe(flags : Flags) -> Out raise @types.ImageError {
  let pos = flags.positional
  if pos.length() < 2 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "用法: imgtool recipe <sanitize|thumb|avatar|code-intake> <in> [out] [--longest N] [--max-bytes N] [--quality N] [--policy metadata|standard|strict] [--block N] [--region x,y,w,h;...] [--dry-run]",
    )
  }
  let name = pos[0]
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
    block: flags.int("block", 8),
    blur_radius: flags.int("blur", 0),
    policy: flags.str("policy", "standard"),
    regions: to_type_regions(parse_regions(raw_regions)),
  }
  let input = src_bytes(src)
  let res = @recipe.run_recipe(name, input, opts)
  let dry = flags.has("dry-run")
  // code-intake 不改像素：没给 out 就别落盘，给了 out 才写原字节
  let to_stdout = if dst == "" {
    false
  } else {
    emit_bytes(dst, res.bytes, dry)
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
    "dry_run": jbool(dry),
    "wrote": jbool(!dry && dst != ""),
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
