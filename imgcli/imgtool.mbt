///|
type Out = Map[String, @json.Json]

///|
/// # imgtool — 可被脚本 / MCP / agent 调用的图像命令行
///
/// 设计原则：
/// 1. 参数走 argv，结果走 stdout 的**单行 JSON**，错误也走 JSON；
/// 2. 所有解码走 `decode_with_limits`，因此 `--mem-budget` 在分配前生效；
/// 3. 失败统一输出 `{ok:false, code, message, hint}` 并以退出码 1 结束。

///|
fn jstr(s : String) -> @json.Json {
  @json.Json::string(s)
}

///|
fn jnum(n : Int32) -> @json.Json {
  @json.Json::number(n.to_double())
}

///|
fn jbool(b : Bool) -> @json.Json {
  @json.Json::boolean(b)
}

///|
fn format_name(f : @types.ImageFormat) -> String {
  match f {
    @types.ImageFormat::Png => "png"
    @types.ImageFormat::Jpeg => "jpeg"
    @types.ImageFormat::Bmp => "bmp"
    @types.ImageFormat::Gif => "gif"
    @types.ImageFormat::Webp => "webp"
    @types.ImageFormat::Qoi => "qoi"
    @types.ImageFormat::Pnm => "pnm"
    @types.ImageFormat::Tga => "tga"
    @types.ImageFormat::Hdr => "hdr"
    @types.ImageFormat::Psd => "psd"
    @types.ImageFormat::Unknown => "unknown"
    @types.ImageFormat::Tiff => "tiff"
    @types.ImageFormat::Ico => "ico"
    @types.ImageFormat::Cur => "cur"
    @types.ImageFormat::Icns => "icns"
    @types.ImageFormat::Apng => "apng"
    @types.ImageFormat::Avif => "avif"
    @types.ImageFormat::Heif => "heif"
    @types.ImageFormat::JpegXl => "jpeg-xl"
    @types.ImageFormat::.. => "unknown"
  }
}

///|
fn parse_format(s : String) -> @types.ImageFormat raise @types.ImageError {
  match s {
    "png" => @types.ImageFormat::Png
    "jpeg" | "jpg" => @types.ImageFormat::Jpeg
    "bmp" => @types.ImageFormat::Bmp
    "webp" => @types.ImageFormat::Webp
    "qoi" => @types.ImageFormat::Qoi
    "pnm" | "ppm" => @types.ImageFormat::Pnm
    "tga" => @types.ImageFormat::Tga
    "gif" => @types.ImageFormat::Gif
    _ =>
      raise @types.ImageError::Process(
        @types.ErrorCode::InvalidArgument,
        "不支持的输出格式: \{s}（可用 png/jpeg/bmp/webp/qoi/pnm/tga/gif）",
      )
  }
}

///|
/// 是否为 CLI 能写出的格式（读得进但写不出的容器如 TIFF/ICO 不参与输出推断）。
fn is_writable_format(f : @types.ImageFormat) -> Bool {
  match f {
    @types.ImageFormat::Png
    | @types.ImageFormat::Jpeg
    | @types.ImageFormat::Bmp
    | @types.ImageFormat::Webp
    | @types.ImageFormat::Qoi
    | @types.ImageFormat::Pnm
    | @types.ImageFormat::Tga
    | @types.ImageFormat::Gif => true
    _ => false
  }
}

///|
/// 按输出文件扩展名推断格式（大小写不敏感）。写不出或不认识的扩展名返回 None。
///
/// 这条是 S07 dogfood 的第一号 friction：`decode a.png b.jpg` 早先恒写 PNG，
/// 下游拿到 `.jpg` 里装着 PNG 字节，再被别的工具按扩展名当 JPEG 读就会报错。
fn format_from_ext(path : String) -> @types.ImageFormat? {
  let lower = path.to_lower()
  let table : Array[(String, @types.ImageFormat)] = [
    (".png", @types.ImageFormat::Png),
    (".jpg", @types.ImageFormat::Jpeg),
    (".jpeg", @types.ImageFormat::Jpeg),
    (".jpe", @types.ImageFormat::Jpeg),
    (".webp", @types.ImageFormat::Webp),
    (".bmp", @types.ImageFormat::Bmp),
    (".qoi", @types.ImageFormat::Qoi),
    (".pnm", @types.ImageFormat::Pnm),
    (".ppm", @types.ImageFormat::Pnm),
    (".pgm", @types.ImageFormat::Pnm),
    (".tga", @types.ImageFormat::Tga),
    (".gif", @types.ImageFormat::Gif),
  ]
  let mut i = 0
  while i < table.length() {
    let (ext, fmt) = table[i]
    if lower.has_suffix(ext) {
      return Some(fmt)
    }
    i += 1
  }
  None
}

///|
/// 决定输出格式，优先级：`--format`（显式，`auto` 视为未指定）> 输出扩展名 > `fallback`。
fn out_format(
  flags : Flags,
  dst : String,
  fallback : @types.ImageFormat,
) -> @types.ImageFormat raise @types.ImageError {
  match flags.values.get("format") {
    Some(f) => if f != "auto" { return parse_format(f) }
    None => ()
  }
  match format_from_ext(dst) {
    Some(f) => f
    None => fallback
  }
}

///|
/// 读源字节并给出「原样另存时该用的格式」：源格式可写就沿用，否则退回 PNG。
/// 注意入参是字节而不是路径——源可能是 stdin，只能读一次。
fn src_out_format(data : Bytes) -> @types.ImageFormat {
  writable_format_of(data)
}

///|
/// 极简 flag 解析：位置参数收集 + `--key value` 表。
struct Flags {
  positional : Array[String]
  values : Map[String, String]
}

///|
pub fn parse_flags(args : Array[String]) -> Flags {
  let pos : Array[String] = []
  let vals : Map[String, String] = Map([])
  let mut i = 0
  while i < args.length() {
    let a = args[i]
    if a.has_prefix("--") {
      let key = match a.strip_prefix("--") {
        Some(rest) => rest.to_owned()
        None => a
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        vals[key] = args[i + 1]
        i += 2
      } else {
        vals[key] = "true"
        i += 1
      }
    } else {
      pos.push(a)
      i += 1
    }
  }
  { positional: pos, values: vals, }
}

///|
fn Flags::int(self : Flags, key : String, default : Int32) -> Int32 {
  match self.values.get(key) {
    Some(v) => @string.parse_int(v) catch { _ => default }
    None => default
  }
}

///|
/// 布尔 flag：`--all`（无值会被记成 "true"）、`--all 1`、`--all 0` 都认。
/// 早先直接走 `int("all", 0)`，裸 `--all` 解析失败被吞成 0——文档写了 `--all` 却不生效。
fn Flags::on(self : Flags, key : String) -> Bool {
  match self.values.get(key) {
    Some(v) =>
      if v == "true" || v == "1" || v == "yes" {
        true
      } else if v == "0" || v == "false" || v == "no" {
        false
      } else {
        (@string.parse_int(v) catch { _ => 0 }) > 0
      }
    None => false
  }
}

///|
fn Flags::has(self : Flags, key : String) -> Bool {
  self.values.contains(key)
}

///|
fn Flags::str(self : Flags, key : String, default : String) -> String {
  match self.values.get(key) {
    Some(v) => v
    None => default
  }
}

///|
fn Flags::float(self : Flags, key : String, default : Float) -> Float {
  match self.values.get(key) {
    Some(v) =>
      Float::from_double(@string.parse_double(v)) catch {
        _ => default
      }
    None => default
  }
}

///|
pub fn limits_of(flags : Flags) -> @types.DecodeLimits {
  let base = @types.DecodeLimits::default_limits()
  let budget = flags.int("mem-budget", 0)
  let mut l = base
  if budget > 0 {
    let b = budget.to_int64()
    l = { max_pixels: b / 8L, max_bytes: b, max_ms: base.max_ms, }
  }
  if flags.has("max-pixels") {
    l = {
      max_pixels: flags.int("max-pixels", 0).to_int64(),
      max_bytes: l.max_bytes,
      max_ms: l.max_ms,
    }
  }
  if flags.has("max-ms") {
    l = {
      max_pixels: l.max_pixels,
      max_bytes: l.max_bytes,
      max_ms: flags.int("max-ms", 0).to_int64(),
    }
  }
  l
}

///|

///|
fn result(pairs : Out) -> Out {
  pairs["ok"] = jbool(true)
  pairs
}

///|
/// `pdf` — 把扫描件 PDF 里每页的图像导成 PNG（S38 / M1）。
///
/// `imgtool pdf in.pdf out_dir [--max-pages N] [--page N] [--password PW]`：落盘 `out_dir/page-1.png`…；省掉 out_dir 只回报统计。
/// `--max-pages` 默认 10，超过的部分不读。
fn cmd_pdf(flags : Flags) -> Out raise @types.ImageError {
  let src = flags.positional[0]
  let out_dir = if flags.positional.length() > 1 {
    flags.positional[1]
  } else {
    ""
  }
  let input = read_bytes(src)
  // `--password` 给加密 PDF 的口令；不给就试空口令（绝大多数扫描件是空用户口令）。
  let pw = @codec.pdf_password_bytes(flags.str("password", ""))
  let pages = @codec.pdf_page_count_pw(input, pw)
  let max = {
    let m = flags.int("max-pages", 10)
    if m <= 0 {
      10
    } else {
      m
    }
  }
  // 先走页树（M2）：页归属与页内「最大图」都对；拿不到页树再退回按对象顺序。
  let all = flags.on("all")
  let by_tree = if all {
    @codec.pdf_page_images_all_pw(input, max, pw) catch {
      e => raise @types.image_error_from_load(e)
    }
  } else {
    @codec.pdf_page_images_by_tree_pw(input, max, pw) catch {
      e => raise @types.image_error_from_load(e)
    }
  }
  let imgs = if by_tree.length() > 0 {
    by_tree
  } else {
    @codec.pdf_page_images_limited_pw(input, max, pw) catch {
      e => raise @types.image_error_from_load(e)
    }
  }
  let mut files = ""
  let mut exported = 0
  let mut cur_page = 0
  let mut seq = 0
  if out_dir != "" {
    ensure_dir(out_dir)
  }
  // `--page N` 只导出第 N 页（1 起）；不给则导出全部。
  let only = flags.int("page", 0)
  for im in imgs {
    if only > 0 && im.page != only {
      continue
    }
    if im.page != cur_page {
      cur_page = im.page
      seq = 0
    }
    seq = seq + 1
    if out_dir != "" {
      let img : @types.Image = {
        width: im.width,
        height: im.height,
        channels: im.channels,
        data: im.data,
      }
      let name = if seq == 1 {
        "page-\{im.page}.png"
      } else {
        "page-\{im.page}-\{seq}.png"
      }
      write_bytes("\{out_dir}/\{name}", @codec.encode_png_pure(img))
      files = if files == "" { name } else { "\{files},\{name}" }
      exported = exported + 1
    }
  }
  result({
    "src": jstr(src),
    "pdf_pages": jnum(pages),
    "images": jnum(imgs.length()),
    "exported": jnum(exported),
    "files": jstr(files),
  })
}

///|
/// `info` — 只读头部，不整图解码，超大图也能秒回；`-` 读 stdin。
fn cmd_info(flags : Flags) -> Out raise @types.ImageError {
  let path = flags.positional[0]
  let bytes = src_bytes(path)
  let (w, h) = @lib.check_decode_budget(bytes, limits_of(flags))
  result({
    "path": jstr(path),
    "format": jstr(format_name(@lib.detect_format(bytes))),
    "width": jnum(w.to_int()),
    "height": jnum(h.to_int()),
    "bytes": jnum(bytes.length().to_int()),
  })
}

///|
/// `resize` — `--width/--height` + `--mode cover|contain`。
fn cmd_resize(flags : Flags) -> Out raise @types.ImageError {
  let src = flags.positional[0]
  let dst = flags.positional[1]
  let w = flags.int("width", 0)
  let h = flags.int("height", 0)
  if w <= 0 || h <= 0 {
    raise @types.ImageError::Process(
      @types.ErrorCode::InvalidArgument,
      "resize 需要正整数 --width 与 --height（当前 \{w}x\{h}）",
    )
  }
  let input = src_bytes(src)
  let img = @lib.decode_with_limits(input, limits_of(flags))
  let mode = flags.str("mode", "cover")
  let out = try {
    if mode == "contain" {
      let fill : Array[Byte] = []
      for _ in 0..<img.channels {
        fill.push(b'\xff')
      }
      @transform.resize_to_contain(img, w, h, fill)
    } else {
      @transform.resize_to_cover(img, w, h)
    }
  } catch {
    e => raise @types.image_error_from_load(e)
  }
  let fmt = out_format(flags, dst, src_out_format(input))
  let quality = quality_of(flags)
  let data = encode_image(out, fmt, quality)
  let dry = flags.has("dry-run")
  match budget_gate(src, dst, fmt, data, flags.int("max-bytes", 0), dry) {
    Some(b) => return b
    None => ()
  }
  let to_stdout = emit_bytes(dst, data, dry)
  result({
    "src": jstr(src),
    "dst": jstr(dst),
    "width": jnum(out.width),
    "height": jnum(out.height),
    "channels": jnum(out.channels),
    "mode": jstr(mode),
    "format": jstr(format_name(fmt)),
    "bytes": jnum(data.length().to_int()),
    "dry_run": jbool(dry),
    "wrote": jbool(!dry),
    "to_stdout": jbool(to_stdout),
  })
}

///|
/// `crop` — `--x/--y/--width/--height`，越界直接拒绝（不静默裁剪）。
fn cmd_crop(flags : Flags) -> Out raise @types.ImageError {
  let src = flags.positional[0]
  let dst = flags.positional[1]
  let input = src_bytes(src)
  let img = @lib.decode_with_limits(input, limits_of(flags))
  let x = flags.int("x", 0)
  let y = flags.int("y", 0)
  let w = flags.int("width", 0)
  let h = flags.int("height", 0)
  let out = @transform.crop(img, x, y, w, h) catch {
    e => raise @types.image_error_from_load(e)
  }
  let fmt = out_format(flags, dst, src_out_format(input))
  let quality = quality_of(flags)
  let data = encode_image(out, fmt, quality)
  let dry = flags.has("dry-run")
  match budget_gate(src, dst, fmt, data, flags.int("max-bytes", 0), dry) {
    Some(b) => return b
    None => ()
  }
  let to_stdout = emit_bytes(dst, data, dry)
  result({
    "src": jstr(src),
    "dst": jstr(dst),
    "x": jnum(x),
    "y": jnum(y),
    "width": jnum(out.width),
    "height": jnum(out.height),
    "format": jstr(format_name(fmt)),
    "bytes": jnum(data.length().to_int()),
    "dry_run": jbool(dry),
    "wrote": jbool(!dry),
    "to_stdout": jbool(to_stdout),
  })
}

///|
/// `analyze` — 尺寸/通道/均值/极值/标准差，供 agent 判断过曝、全黑、低对比。
fn cmd_analyze(flags : Flags) -> Out raise @types.ImageError {
  let src = flags.positional[0]
  let bytes_in = src_bytes(src)
  let img = @lib.decode_with_limits(bytes_in, limits_of(flags))
  let ch = img.channels
  let n = img.width * img.height
  let sums : Array[Double] = Array::make(4, 0.0)
  let mins : Array[Int32] = [255, 255, 255, 255]
  let maxs : Array[Int32] = [0, 0, 0, 0]
  let sq : Array[Double] = Array::make(4, 0.0)
  for i in 0..<n {
    for c in 0..<ch {
      let v = img.data[i * ch + c].to_int()
      sums[c] += v.to_double()
      if v < mins[c] {
        mins[c] = v
      }
      if v > maxs[c] {
        maxs[c] = v
      }
      sq[c] += v.to_double() * v.to_double()
    }
  }
  let mean_json : Array[@json.Json] = []
  let std_json : Array[@json.Json] = []
  let min_json : Array[@json.Json] = []
  let max_json : Array[@json.Json] = []
  for c in 0..<ch {
    let m = sums[c] / n.to_double()
    mean_json.push(@json.Json::number(m))
    let variance = sq[c] / n.to_double() - m * m
    std_json.push(
      @json.Json::number(if variance > 0.0 { variance.sqrt() } else { 0.0 }),
    )
    min_json.push(jnum(mins[c]))
    max_json.push(jnum(maxs[c]))
  }
  result({
    "path": jstr(src),
    "format": jstr(format_name(@lib.detect_format(bytes_in))),
    "width": jnum(img.width),
    "height": jnum(img.height),
    "channels": jnum(ch),
    "mean": @json.Json::array(mean_json),
    "std": @json.Json::array(std_json),
    "min": @json.Json::array(min_json),
    "max": @json.Json::array(max_json),
  })
}

///|
/// `sanitize` — 三档脱敏（metadata / standard / strict）。
/// 实现委托给库层 `image.pro/recipe` 的 `sanitize` Recipe：CLI 只负责参数解析与落盘，
/// 打码/模糊/重编码不再在 CLI 里各写一份（S24 收口）。
fn cmd_sanitize(flags : Flags) -> Out raise @types.ImageError {
  let src = flags.positional[0]
  let dst = flags.positional[1]
  let input = src_bytes(src)
  // Recipe 内部解码不带 limits，先按 CLI 的像素/字节上限守卫一次，避免绕过 --max-pixels。
  ignore(@lib.decode_with_limits(input, limits_of(flags)))
  let policy = flags.str("policy", "metadata")
  // 格式优先级：`--format` > 输出扩展名 > policy 默认（strict 强制 png，其余沿用源格式能写的那支）。
  // 早先只有 `--format` 与「源格式」两条路，`sanitize a.jpg out.png` 会写出 JPEG 字节，
  // 下游按扩展名当 PNG 读就炸——这是 S07 dogfood 的第四号 friction。
  let base = if policy == "strict" {
    @types.ImageFormat::Png
  } else {
    match @lib.detect_format(input) {
      @types.ImageFormat::Jpeg => @types.ImageFormat::Jpeg
      @types.ImageFormat::Webp => @types.ImageFormat::Webp
      _ => @types.ImageFormat::Png
    }
  }
  let fmt = out_format(flags, dst, base)
  let raw_regions = match flags.values.get("regions") {
    Some(v) => v
    None =>
      match flags.values.get("region") {
        Some(v) => v
        None => ""
      }
  }
  let opts : @recipe.RecipeOpts = {
    format: fmt,
    longest: 0,
    max_bytes: 0,
    quality: flags.int("quality", 90),
    block: flags.int("block", 12),
    blur_radius: flags.int("blur", 8),
    policy,
    regions: to_type_regions(parse_regions(raw_regions)),
  }
  let res = @recipe.run_recipe("sanitize", input, opts)
  let dry = flags.has("dry-run")
  match
    budget_gate(src, dst, res.format, res.bytes, flags.int("max-bytes", 0), dry) {
    Some(b) => return b
    None => ()
  }
  let to_stdout = emit_bytes(dst, res.bytes, dry)
  let hits = metadata_hits(res.bytes)
  let mut hit_text = ""
  for h in hits {
    if hit_text.length() > 0 {
      hit_text = hit_text + ";"
    }
    hit_text = hit_text + h
  }
  result({
    "src": jstr(src),
    "dst": jstr(dst),
    "policy": jstr(policy),
    "format": jstr(format_name(res.format)),
    "bytes": jnum(res.bytes.length().to_int()),
    "regions_redacted": jnum(res.redacted),
    "blurred": jbool(res.blurred),
    "metadata_free": jbool(hits.length() == 0),
    "metadata_hits": jstr(hit_text),
    "dry_run": jbool(dry),
    "wrote": jbool(!dry),
    "to_stdout": jbool(to_stdout),
  })
}

///|
pub fn contains_ascii(data : Bytes, needle : String) -> Bool {
  let n = needle.length()
  let m = data.length()
  if n == 0 || m < n {
    return false
  }
  let mut i = 0
  while i <= m - n {
    let mut hit = true
    let mut j = 0
    while j < n {
      if data[i + j].to_int() != needle.at(j).to_int() {
        hit = false
        break
      }
      j += 1
    }
    if hit {
      return true
    }
    i += 1
  }
  false
}

///|
pub fn error_json(e : @types.ImageError) -> Out {
  let code = e.code()
  {
    "ok": jbool(false),
    "code": jstr(code),
    "message": jstr(e.message()),
    "hint": jstr(@types.image_error_hint(code)),
  }
}

///|
/// 扫描序号补两位：`1` → `01`，`10` → `10`（便于按文件名排序）
fn pad2(n : Int32) -> String {
  if n < 10 {
    "0" + n.to_string()
  } else {
    n.to_string()
  }
}

///|
/// GIF 动画要求 3 / 4 通道；灰度预览帧就地展开成 RGB。
fn gif_ready(img : @types.Image) -> @types.Image {
  if img.channels != 1 {
    return img
  }
  let n = img.width * img.height
  let out : Array[Byte] = Array::make(n * 3, b'\x00')
  for i in 0..<n {
    let v = img.data[i]
    out[i * 3] = v
    out[i * 3 + 1] = v
    out[i * 3 + 2] = v
  }
  @types.Image::{
    width: img.width,
    height: img.height,
    channels: 3,
    data: Bytes::from_array(out),
  }
}

///|

///|
/// 半扫描探针：只喂前 `pct`% 字节，推进到卡住为止，返回该档的 JSON 描述（含落盘路径）
fn partial_probe(
  input : Bytes,
  pct : Int32,
  dir : String,
  dry : Bool,
) -> Out raise @types.ImageError {
  let part = @codec.jpeg_progressive_partial_open(input) catch {
    e => raise @types.image_error_from_load(e)
  }
  let fed = (input.length() * pct / 100).to_int()
  @codec.jpeg_progressive_partial_feed(part, fed)
  let mut adv = @codec.jpeg_progressive_partial_advance(part, 1000000) catch {
    e => raise @types.image_error_from_load(e)
  }
  while !adv.stuck && !adv.finished {
    adv = @codec.jpeg_progressive_partial_advance(part, 1000000) catch {
      e => raise @types.image_error_from_load(e)
    }
  }
  let img = @codec.jpeg_progressive_partial_image(part)
  let png = encode_image(img, @types.ImageFormat::Png, 0)
  let name = "partial_" + pct.to_string() + "pct.png"
  let path = if dir == "." || dir == "" {
    name
  } else if dir.has_suffix("\\") || dir.has_suffix("/") {
    dir + name
  } else {
    dir + "\\" + name
  }
  if !dry {
    write_bytes(path, png)
  }
  let out : Out = {
    "percent": jnum(pct),
    "fed_bytes": jnum(fed),
    "scan_index": jnum(adv.scan_index),
    "unit_done": jnum(adv.unit_done),
    "unit_total": jnum(adv.unit_total),
    "stuck": jbool(adv.stuck),
    "finished": jbool(adv.finished),
    "path": jstr(path),
    "bytes": jnum(png.length().to_int()),
    "wrote": jbool(!dry),
  }
  out
}

///|
/// 半扫描探针（按扫描停）：字节给足，只解完前 `k` 条扫描就停，落 `partial_scan_<k>.png`
///
/// 与 `partial_probe` 的差别是停点：这里停在**扫描边界**（`scan_complete=true`），
/// 不会落在某条扫描中间，所以同一 K 的产出是确定的。
fn partial_scan_probe(
  input : Bytes,
  k : Int32,
  dir : String,
  dry : Bool,
) -> Out raise @types.ImageError {
  let part = @codec.jpeg_progressive_partial_open(input) catch {
    e => raise @types.image_error_from_load(e)
  }
  let total_scans = @codec.jpeg_progressive_partial_scan_count(part)
  @codec.jpeg_progressive_partial_feed(part, input.length())
  let adv = @codec.jpeg_progressive_partial_advance_to_scan(part, k) catch {
    e => raise @types.image_error_from_load(e)
  }
  let img = @codec.jpeg_progressive_partial_image(part)
  let png = encode_image(img, @types.ImageFormat::Png, 0)
  let name = "partial_scan_" + k.to_string() + ".png"
  let path = if dir == "." || dir == "" {
    name
  } else if dir.has_suffix("\\") || dir.has_suffix("/") {
    dir + name
  } else {
    dir + "\\" + name
  }
  if !dry {
    write_bytes(path, png)
  }
  let out : Out = {
    "scan_no": jnum(k),
    "total_scans": jnum(total_scans),
    "scan_index": jnum(adv.scan_index),
    "unit_done": jnum(adv.unit_done),
    "unit_total": jnum(adv.unit_total),
    "scan_complete": jbool(adv.scan_complete),
    "stuck": jbool(adv.stuck),
    "finished": jbool(adv.finished),
    "path": jstr(path),
    "bytes": jnum(png.length().to_int()),
    "wrote": jbool(!dry),
  }
  out
}

///|
/// 停点代价表：一次 open 逐条推进，记录「解完前 K 条扫描需要多少字节 / 出多大 PNG」
///
/// 一次遍历就把全部 K 档算完（每档只多解一条扫描），比循环调 K 次 CLI 便宜得多。
fn partial_plan(
  input : Bytes,
  budget_bytes : Int32,
) -> (Array[@json.Json], Int32, Int32, Int32) raise @types.ImageError {
  let items : Array[@json.Json] = []
  let part = @codec.jpeg_progressive_partial_open(input) catch {
    e => raise @types.image_error_from_load(e)
  }
  let total = @codec.jpeg_progressive_partial_scan_count(part)
  @codec.jpeg_progressive_partial_feed(part, input.length())
  let total_bytes = input.length().to_int()
  // pick 的三种含义：-1 这条调用没给预算；0 给了预算但一档都装不下；>0 装得下的最深停点。
  // pick_png / pick_used 在不可满足时回落成 K=1 的值，让调用方能直接报「最小成型帧有多大」。
  let mut pick : Int32 = if budget_bytes > 0 { 0 } else { -1 }
  let mut pick_png : Int32 = 0
  let mut pick_used : Int32 = 0
  for k in 1..<(total + 1) {
    let adv = @codec.jpeg_progressive_partial_advance_to_scan(part, k) catch {
      e => raise @types.image_error_from_load(e)
    }
    let used = @codec.jpeg_progressive_partial_bytes_used(part)
    let png = encode_image(
      @codec.jpeg_progressive_partial_image(part),
      @types.ImageFormat::Png,
      0,
    )
    let n = png.length().to_int()
    if k == 1 {
      pick_png = n
      pick_used = used
    }
    if budget_bytes > 0 && n <= budget_bytes {
      pick = k
      pick_png = n
      pick_used = used
    }
    let item : Out = {
      "scan": jnum(k),
      "bytes_used": jnum(used),
      "png_bytes": jnum(n),
      "jpeg_total": jnum(total_bytes),
      "scan_complete": jbool(adv.scan_complete),
      "fit": jbool(budget_bytes <= 0 || n <= budget_bytes),
    }
    items.push(@json.Json::object(item))
  }
  (items, pick, pick_png, pick_used)
}

///|
/// 预算反解：给定「成型帧 PNG 的 KB 上限」，反推出最深的可用停点 K。
///
/// 与 `partial_plan` 是同一条链的上下游：plan 正向回答「停在 K 要多少字节、帧多大」，
/// 这条反向回答「我有 N KB 的预算，能解到第几条扫描」。循环里只比较整数体积定 K，
/// 选定后重开一次取出该档帧落盘（重开成本只是头部解析 + 推进到 K）。
fn budget_probe_bytes(
  input : Bytes,
  budget_bytes : Int32,
  dir : String,
  dry : Bool,
) -> Out raise @types.ImageError {
  let part = @codec.jpeg_progressive_partial_open(input) catch {
    e => raise @types.image_error_from_load(e)
  }
  let total = @codec.jpeg_progressive_partial_scan_count(part)
  @codec.jpeg_progressive_partial_feed(part, input.length())
  let mut pick = 1
  let mut pick_png = 0
  for k in 1..<(total + 1) {
    let _ = @codec.jpeg_progressive_partial_advance_to_scan(part, k) catch {
      e => raise @types.image_error_from_load(e)
    }
    let png = encode_image(
      @codec.jpeg_progressive_partial_image(part),
      @types.ImageFormat::Png,
      0,
    )
    let n = png.length().to_int()
    if k == 1 {
      pick_png = n
    }
    if n <= budget_bytes {
      pick = k
      pick_png = n
    }
  }
  // 重开到选定那一档，取出帧并落盘
  let part2 = @codec.jpeg_progressive_partial_open(input) catch {
    e => raise @types.image_error_from_load(e)
  }
  @codec.jpeg_progressive_partial_feed(part2, input.length())
  let _ = @codec.jpeg_progressive_partial_advance_to_scan(part2, pick) catch {
    e => raise @types.image_error_from_load(e)
  }
  let png = encode_image(
    @codec.jpeg_progressive_partial_image(part2),
    @types.ImageFormat::Png,
    0,
  )
  let used = @codec.jpeg_progressive_partial_bytes_used(part2)
  let name = "partial_budget_" + pick.to_string() + ".png"
  let path = if dir == "." || dir == "" {
    name
  } else if dir.has_suffix("\\") || dir.has_suffix("/") {
    dir + name
  } else {
    dir + "\\" + name
  }
  if !dry {
    write_bytes(path, png)
  }
  let out : Out = {
    "budget_kb": jnum(budget_bytes / 1024),
    "budget_bytes": jnum(budget_bytes),
    "scan_no": jnum(pick),
    "total_scans": jnum(total),
    "bytes_used": jnum(used),
    "png_bytes": jnum(png.length().to_int()),
    "headroom_bytes": jnum(budget_bytes - png.length().to_int()),
    "fit": jbool(png.length().to_int() <= budget_bytes && pick_png > 0),
    "path": jstr(path),
    "wrote": jbool(!dry),
  }
  out
}

///|
/// `--budget KB` 的旧入口：KB 是字节轴的粗单位，换算后交给 `budget_probe_bytes`。
fn budget_probe(
  input : Bytes,
  budget_kb : Int32,
  dir : String,
  dry : Bool,
) -> Out raise @types.ImageError {
  budget_probe_bytes(input, budget_kb * 1024, dir, dry)
}

///|
/// `previews` — 逐扫描预览帧落成 PNG，可早停、可选合成动画 GIF、可选半扫描暂停出图。
///
/// `imgtool previews <in.jpg> <out-dir> [--every N] [--first N] [--anim out.gif] [--frame-ms N] [--partial-percent N] [--partial-sweep] [--partial-scan K] [--partial-plan] [--budget KB] [--dry-run]`
/// 用扫描游标逐条推进：`--first N` 解到第 N 条就停（只要缩略轮廓时不必解完），
/// 输出 `scan_01.png`…；给了 `--anim` 再把已出的帧编码成循环 GIF（末帧停留 4 倍）；
/// 给了 `--partial-percent N` 再用半扫描推进器只喂前 N% 字节，落到 `partial_<N>pct.png`；
/// 给了 `--partial-sweep` 则按 10/30/50/70/90% 五档各出一张，JSON 顶层 `sweep` 数组逐档汇报；
/// 给了 `--partial-scan K` 则字节给足、只解完前 K 条扫描就停，落到 `partial_scan_<K>.png`
/// （停在扫描边界，与按字节停的 `--partial-percent` 是两条独立的停轴）；
/// 给了 `--budget KB` 则反向求解：在不超过该 KB 的前提下，能解到的最深扫描号，
/// 落到 `partial_budget_<K>.png`，JSON 顶层 `budget` 对象给出 K / 字节 / 体积 / 余量。
fn cmd_previews(flags : Flags) -> Out raise @types.ImageError {
  let src = flags.positional[0]
  let dir = flags.positional[1]
  let every = flags.int("every", 1)
  let first = flags.int("first", 0)
  let anim_path = flags.str("anim", "")
  let frame_ms = flags.int("frame-ms", 250)
  let partial_pct = flags.int("partial-percent", 0)
  let partial_scan = flags.int("partial-scan", 0)
  let sweep = flags.has("partial-sweep")
  let plan = flags.has("partial-plan")
  let budget = flags.int("budget", 0)
  let max_bytes = flags.int("max-bytes", 0)
  let dry = flags.has("dry-run")
  // 同一条预算轴的两种单位，混着给会让「到底按哪个算」变成猜谜
  if budget > 0 && max_bytes > 0 {
    return {
      "ok": jbool(false),
      "code": jstr("process/invalid_argument"),
      "message": jstr(
        "--budget（KB）与 --max-bytes（字节）描同一条预算轴，只能给一个。",
      ),
      "hint": jstr(
        "用 --max-bytes N 更精确；--budget KB 是旧写法，保留只为兼容。",
      ),
    }
  }
  let input = src_bytes(src)
  let stream = @codec.jpeg_progressive_stream_open(input) catch {
    e => raise @types.image_error_from_load(e)
  }
  let total = @codec.jpeg_progressive_stream_remaining(stream)
  let every_n = if every < 1 { 1 } else { every }
  let items : Array[@json.Json] = []
  let anim_imgs : Array[@types.Image] = []
  let anim_delays : Array[Int32] = []
  let mut done = 0
  let mut stopped_early = false
  // 只要半扫描结果时不跑完整逐扫描循环：`--partial-percent` 与 `--first` 同时给才两者都做
  let skip_full = (
      partial_pct > 0 ||
      sweep ||
      partial_scan > 0 ||
      plan ||
      budget > 0 ||
      max_bytes > 0
    ) &&
    first == 0
  if !skip_full {
    while true {
      let next = @codec.jpeg_progressive_stream_step(stream) catch {
        e => raise @types.image_error_from_load(e)
      }
      match next {
        None => break
        Some(p) => {
          done = p.scan_index
          let keep = done % every_n == 0 || done == total
          if keep {
            let name = "scan_" + pad2(p.scan_index) + ".png"
            let path = if dir == "." || dir == "" {
              name
            } else if dir.has_suffix("\\") || dir.has_suffix("/") {
              dir + name
            } else {
              dir + "\\" + name
            }
            let png = encode_image(p.image, @types.ImageFormat::Png, 0)
            if !dry {
              write_bytes(path, png)
            }
            let entry : Out = {
              "scan": jnum(p.scan_index),
              "path": jstr(path),
              "width": jnum(p.image.width),
              "height": jnum(p.image.height),
              "bytes": jnum(png.length().to_int()),
              "wrote": jbool(!dry),
            }
            items.push(@json.Json::object(entry))
            anim_imgs.push(gif_ready(p.image))
            anim_delays.push(frame_ms)
          }
          if first > 0 && done >= first {
            stopped_early = done < total
            break
          }
        }
      }
    }
  }
  let n_frames = anim_imgs.length()
  let mut anim_bytes = 0
  let mut anim_ok = false
  if anim_path != "" && n_frames > 0 {
    // 末帧停留 4 倍，便于看终态
    anim_delays[n_frames - 1] = frame_ms * 4
    let gif = @codec.encode_gif_animation_pure(@types.GifAnimation::{
      frames: anim_imgs,
      delays: anim_delays,
    }) catch {
      e => raise @types.image_error_from_load(e)
    }
    anim_bytes = gif.length().to_int()
    if !dry {
      write_bytes(anim_path, gif)
    }
    anim_ok = true
  }
  let anim_entry : Out = {
    "path": jstr(anim_path),
    "bytes": jnum(anim_bytes),
    "frames": jnum(if anim_ok { n_frames } else { 0 }),
    "frame_ms": jnum(frame_ms),
    "wrote": jbool(anim_ok && !dry),
  }
  // 半扫描暂停：只喂前 N% 字节，推进到卡住为止，落一张当下能成型的帧
  let mut partial_entry : Out = {
    "percent": jnum(0),
    "fed_bytes": jnum(0),
    "scan_index": jnum(0),
    "unit_done": jnum(0),
    "unit_total": jnum(0),
    "stuck": jbool(false),
    "finished": jbool(false),
    "path": jstr(""),
    "bytes": jnum(0),
    "wrote": jbool(false),
  }
  if partial_pct > 0 && partial_pct < 100 {
    partial_entry = partial_probe(input, partial_pct, dir, dry)
  }
  // 按扫描停：字节给足，只解完前 K 条扫描（停在扫描边界，不落在扫描中间）
  let mut partial_scan_entry : Out = {
    "scan_no": jnum(0),
    "total_scans": jnum(0),
    "scan_index": jnum(0),
    "unit_done": jnum(0),
    "unit_total": jnum(0),
    "scan_complete": jbool(false),
    "stuck": jbool(false),
    "finished": jbool(false),
    "path": jstr(""),
    "bytes": jnum(0),
    "wrote": jbool(false),
  }
  if partial_scan > 0 {
    partial_scan_entry = partial_scan_probe(input, partial_scan, dir, dry)
  }
  // 停点代价表：K=1..总扫描数 的字节位置与 PNG 体积（一次遍历算完，不落盘）
  // 给了预算就在同一趟遍历里顺手挑出「装得下的最深停点」，不必为同一个问题把链解第二遍。
  let mut plan_items : Array[@json.Json] = []
  let mut plan_pick : Int32 = -1
  let mut plan_pick_png : Int32 = 0
  let mut plan_pick_used : Int32 = 0
  let plan_budget = if max_bytes > 0 {
    max_bytes
  } else if budget > 0 {
    budget * 1024
  } else {
    0
  }
  if plan {
    let (items2, pk, pk_png, pk_used) = partial_plan(input, plan_budget)
    plan_items = items2
    plan_pick = pk
    plan_pick_png = pk_png
    plan_pick_used = pk_used
  }
  // 预算反解：给成型帧的上限，反推最深的可用停点 K
  let mut budget_entry : Out = {
    "budget_kb": jnum(0),
    "budget_bytes": jnum(0),
    "scan_no": jnum(0),
    "total_scans": jnum(0),
    "bytes_used": jnum(0),
    "png_bytes": jnum(0),
    "headroom_bytes": jnum(0),
    "fit": jbool(false),
    "budget_axis": jstr(""),
    "plan_derived": jbool(false),
    "path": jstr(""),
    "wrote": jbool(false),
  }
  if max_bytes > 0 && plan {
    // plan 已经把每档都算完，直接取结论：省掉第二趟解码
    let fit = plan_pick > 0
    budget_entry = {
      "budget_kb": jnum(0),
      "budget_bytes": jnum(max_bytes),
      "scan_no": jnum(plan_pick),
      "total_scans": jnum(plan_items.length()),
      "bytes_used": jnum(plan_pick_used),
      "png_bytes": jnum(plan_pick_png),
      "headroom_bytes": jnum(if fit { max_bytes - plan_pick_png } else { 0 }),
      "fit": jbool(fit),
      "budget_axis": jstr("bytes"),
      "plan_derived": jbool(true),
      "path": jstr(""),
      "wrote": jbool(false),
    }
  } else if max_bytes > 0 {
    budget_entry = budget_probe_bytes(input, max_bytes, dir, dry)
    budget_entry["budget_axis"] = jstr("bytes")
    // 走字节轴时 budget_kb 只是整除残值，留着会让调用方误读成「用户给了 97KB」
    budget_entry["budget_kb"] = jnum(0)
  } else if budget > 0 {
    budget_entry = budget_probe(input, budget, dir, dry)
    budget_entry["budget_axis"] = jstr("kb")
  }
  // 严格预算：预算不可满足时不静默退回 K=1，而是把结果标成失败并给退出码 2，
  // 让调用方（脚本 / agent）不必解析 JSON 就能判断「这个预算根本给不出帧」。
  let strict = flags.has("budget-strict")
  let budget_fit = match budget_entry.get("fit") {
    Some(@json.Json::True) => true
    _ => false
  }
  // `--max-bytes` 是硬字节轴，天然按严格语义走；`--budget KB` 只有显式 `--budget-strict` 才严格。
  let budget_unsat = if max_bytes > 0 {
    !budget_fit
  } else {
    strict && budget > 0 && !budget_fit
  }
  // 扫掠：固定五档各出一张，用来看「字节进度 → 图像质量」的曲线
  let sweep_items : Array[@json.Json] = []
  if sweep {
    let levels : Array[Int32] = [10, 30, 50, 70, 90]
    for lv in levels {
      sweep_items.push(@json.Json::object(partial_probe(input, lv, dir, dry)))
    }
  }
  let out = result({
    "src": jstr(src),
    "dir": jstr(dir),
    "every": jnum(every),
    "first": jnum(first),
    "last_scan": jnum(done),
    "total_scans": jnum(total),
    "remaining_scans": jnum(@codec.jpeg_progressive_stream_remaining(stream)),
    "stopped_early": jbool(stopped_early),
    "frames": @json.Json::array(items),
    "anim": @json.Json::object(anim_entry),
    "partial": @json.Json::object(partial_entry),
    "partial_scan": @json.Json::object(partial_scan_entry),
    "sweep": @json.Json::array(sweep_items),
    "plan": @json.Json::array(plan_items),
    "budget": @json.Json::object(budget_entry),
    "budget_strict": jbool(strict),
    "dry_run": jbool(dry),
    "wrote": jbool(!dry),
  })
  if budget_unsat {
    out["ok"] = jbool(false)
    out["code"] = jstr("budget/unsatisfiable")
    if max_bytes > 0 {
      // 报「最浅那一档就有多大」：调用方据此决定是抬上限还是改尺寸
      out["min_bytes"] = jnum(plan_pick_png)
      out["max_bytes"] = jnum(max_bytes)
      out["message"] = jstr(
        "最浅成型帧 \{plan_pick_png} 字节仍超过 --max-bytes \{max_bytes}：这条预算给不出任何可显示帧",
      )
      out["hint"] = jstr(
        "抬 --max-bytes 到最浅帧之上（先跑 --partial-plan 看每档 png_bytes），或改用 --partial-percent 按字节停。",
      )
    } else {
      out["message"] = jstr(
        "预算 \{budget} KB 连最短的一条扫描都装不下：这张图的最小成型帧已超过该上限。",
      )
      out["hint"] = jstr(
        "把 --budget 调大（先跑 --partial-plan 看每档帧体积），或去掉 --budget-strict 只取 K=1 参考帧。",
      )
    }
    out["exit_code"] = jnum(2)
  }
  out
}

///|
/// 写盘前的体积预算闸门：`--max-bytes` 约束**输出体积**（解码内存预算走 `--mem-budget`，两者不混）。
/// 超限时不写任何文件，返回带诊断的失败结果（`min_bytes` 真实体积 / `max_bytes` 上限 /
/// `over_bytes` 差多少），并把 `exit_code` 置 2，由 `run_main` 统一映射退出码。
/// 不超限返回 `None`，调用方照常写盘。
fn budget_gate(
  src : String,
  dst : String,
  fmt : @types.ImageFormat,
  data : Bytes,
  max_bytes : Int32,
  dry : Bool,
) -> Out? {
  if max_bytes <= 0 {
    return None
  }
  let n = data.length().to_int()
  if n <= max_bytes {
    return None
  }
  let over = n - max_bytes
  let out : Out = {
    "ok": jbool(false),
    "src": jstr(src),
    "dst": jstr(dst),
    "format": jstr(format_name(fmt)),
    "bytes": jnum(n),
    "min_bytes": jnum(n),
    "max_bytes": jnum(max_bytes),
    "over_bytes": jnum(over),
    "dry_run": jbool(dry),
    "wrote": jbool(false),
    "to_stdout": jbool(false),
    "code": jstr("budget/limit_bytes"),
    "message": jstr(
      "输出体积 \{n} 字节超过 --max-bytes \{max_bytes}（差 \{over}）：未写出任何文件",
    ),
    "hint": jstr(
      "调高 --max-bytes、降 --quality 或先缩尺寸；确认装不下再放弃，别反复重试同一组参数",
    ),
    "exit_code": jnum(2),
  }
  Some(out)
}

///|
/// CLI 版本号（与 `moon.mod` 的 version 由 `scripts/check_version.mjs` 强制对齐）。
pub let version : String = "0.1.101"

///|
/// `imgtool help` / `--help` / `-h` 打印的人类可读用法（不输出 JSON）。
pub fn help_text() -> String {
  "imgtool \{version} — 图像命令行（结果走单行 JSON，错误也走 JSON；退出码 1，预算类不可满足 budget/* 为 2）\n\n" +
  "用法:\n" +
  "  imgtool info     <in>\n" +
  "  imgtool convert  <in> <out> [--format auto|png|jpeg|webp|bmp|qoi|pnm|tga|gif] [--quality 1-100]\n" +
  "                             [--best] [--max-bytes N] [--max-bytes-solve] [--jpeg-progressive] [--jpeg-progressive-420] [--jpeg-progressive-10scan] [--dry-run]\n" +
  "  imgtool resize   <in> <out> --width N --height N [--mode cover|contain] [--format ...] [--max-bytes N] [--dry-run]\n" +
  "  imgtool crop     <in> <out> --x N --y N --width N --height N [--format ...] [--max-bytes N] [--dry-run]\n" +
  "  imgtool filter   <in> <out> --op box|gaussian|sharpen|median|bilateral|nlm|erode|dilate|open|close [--ksize N]\n" +
  "                             [--radius N] [--sigma F] [--amount F] [--ksize N]\n" +
  "                             [--sigma-color F] [--patch N] [--search N] [--h N]\n" +
  "                             [--format ...] [--quality 1-100] [--max-bytes N] [--dry-run]\n" +
  "  imgtool analyze  <in>\n" +
  "  imgtool sanitize <in> <out> [--policy metadata|standard|strict] [--regions \"x,y,w,h;...\"]\n" +
  "                             [--block N] [--blur N] [--format ...] [--quality 1-100] [--max-bytes N] [--dry-run]\n" +
  "  imgtool previews <in.jpg> <out-dir> [--every N] [--first N] [--anim out.gif] [--frame-ms N] [--partial-percent N] [--partial-sweep] [--partial-scan K] [--partial-plan] [--max-bytes N] [--budget KB] [--budget-strict] [--dry-run]\n" +
  "  imgtool recipe   <name> <in> <out> [--longest N] [--max-bytes N] [--quality N] [--policy metadata|standard|strict] [--block N] [--region x,y,w,h;...] [--dry-run]\n" +
  "                              (sanitize 脱敏 / thumb 等比缩 / avatar 中心方裁+缩; 逐步回执见 steps)\n" +
  "  imgtool recipes  (列出已注册 Recipe, 不需要输入文件)\n" +
  "                             （progressive JPEG 逐扫描帧落成 scan_01.png…；--first N 解到第 N 条即停，--anim 合成循环 GIF，\n" +
  "                               --partial-percent N 只喂前 N% 字节做半扫描暂停出图 partial_<N>pct.png，\n" +
  "                               --partial-sweep 按 10/30/50/70/90% 五档各出一张，JSON 的 sweep 数组逐档汇报，\n" +
  "                               --partial-scan K 字节给足、只解完前 K 条扫描 partial_scan_<K>.png，JSON 的 partial_scan 对象，\n" +
  "                               --partial-plan 一次算出 K=1..总数 每档的 bytes_used 与 png_bytes，JSON 的 plan 数组，\n" +
  "                               --budget KB 反向求解：帧体积不超过 KB 时能解到的最深扫描号 partial_budget_<K>.png，\n" +
  "                               --max-bytes N 同一条轴按字节给，且能与 --partial-plan 合并成一趟：plan 每档带 fit，\n" +
  "                                 顶层 budget.scan_no 就是装得下的最深档；连最浅档都装不下即 budget/unsatisfiable + 退出码 2，\n" +
  "                                 与 --budget 同时给会被拒（两种单位描同一条轴），\n" +
  "                               --budget-strict 预算装不下最小帧时不退回 K=1，改为 ok=false + 退出码 2）\n" +
  "  imgtool vision   <in> <out> --op gray|otsu|sauvola|shadow|normalize [--block N] [--kappa F]\n" +
  "  imgtool quality  <ref> <cand> [--min-psnr F] [--min-ssim F] [--max-ratio F] [--window N] [--mem-budget BYTES]\n" +
  "  imgtool ocrbench [--min F]          # 英文字符识别基准：36 类 × 3 倍率 × 2 退化\n" +
  "  imgtool serve [--plan]              # HTTP 命令面契约（serve@1）；--plan 打印契约 JSON\n" +
  "  imgtool bench    <in> [--iters N] [--formats png,jpeg,webp] [--quality 1-100]\n" +
  "                             [--width N --height N]\n" +
  "  imgtool help | version\n\n" +
  "  decode / encode 是 convert 的同义别名（旧的脚本继续可用）。\n\n" +
  "通用:\n" +
  "  <in> / <out> 写 - 表示 stdin / stdout（此时 JSON 结果改走 stderr）\n" +
  "  --format 省略时按**输出扩展名**推断，再无则 PNG（resize/crop 退回源格式）\n" +
  "  --dry-run 只算不写：仍然完整编码，返回体积与格式，但不落盘\n" +
  "  --mem-budget BYTES  解码前设内存上限（含 max_pixels = BYTES/8）\n" +
  "  --max-pixels N      单独限制像素数\n" +
  "  --max-ms N          单次解码的软截止（毫秒；命中在分块循环里当场返回 budget/limit_time，\n" +
  "                      不是跑完才判；<=0 表示不限时，默认 10000）\n"
}

///|
/// `imgtool version` / `--version` / `-v` 打印版本行（不输出 JSON）。
pub fn version_text() -> String {
  "imgtool \{version} (walkzzz/image.mbt)"
}

///|
fn usage() -> Out {
  {
    "ok": jbool(false),
    "code": jstr("process/invalid_argument"),
    "message": jstr(
      "未知子命令。可用: info convert resize crop pdf filter analyze sanitize bench previews quality vision ocrbench recipes recipe serve help version（decode/encode 为 convert 别名）",
    ),
    "hint": jstr(
      "跑 `imgtool help` 看完整用法；每个子命令都输出单行 JSON；省略 --format 时按输出扩展名推断",
    ),
  }
}

///|
pub fn dispatch(args : Array[String]) -> Out raise @types.ImageError {
  if args.length() == 0 {
    return usage()
  }
  let sub = args[0]
  let rest : Array[String] = []
  for i in 1..<args.length() {
    rest.push(args[i])
  }
  let flags = parse_flags(rest)
  match sub {
    "info" => cmd_info(flags)
    "convert" | "decode" | "encode" => cmd_convert(flags)
    "resize" => cmd_resize(flags)
    "crop" => cmd_crop(flags)
    "pdf" => cmd_pdf(flags)
    "filter" => cmd_filter(flags)
    "analyze" => cmd_analyze(flags)
    "sanitize" => cmd_sanitize(flags)
    "bench" => cmd_bench(flags)
    "previews" => cmd_previews(flags)
    "quality" => cmd_quality(flags)
    "vision" => cmd_vision(flags)
    "ocrbench" => cmd_ocrbench(flags)
    "recipe" => cmd_recipe(flags)
    "recipes" => cmd_recipes(flags)
    "serve" => cmd_serve(flags)
    _ => usage()
  }
}

///|
/// 可注入的入口内核：不读进程 argv、不 `exit`，只返回退出码（0 成功 / 1 失败）。
///
/// 拆出来是为了让 `help` / `version` / 正常 / 失败四条路都能被测试直接跑到——
/// `run()` 里那层 `@env.args()` + `@env.exit()` 在测试进程里既读不准也调不得。
fn run_main(args : Array[String]) -> Int32 {
  // help / version 走人类可读输出（其余子命令一律单行 JSON，方便 agent 解析）。
  // 这两个是 S07 dogfood 的第一号 friction：早先连 `imgtool --help` 都只回一句 JSON 报错。
  let mut want_help = false
  let mut want_version = false
  for a in args {
    if a == "help" || a == "--help" || a == "-h" {
      want_help = true
    }
    if a == "version" || a == "--version" || a == "-v" {
      want_version = true
    }
  }
  if want_help {
    println(help_text())
    return 0
  }
  if want_version {
    println(version_text())
    return 0
  }
  let out = dispatch(args) catch { e => error_json(e) }
  // stdout 已经被二进制占用（dst 写 `-`）时，JSON 结果改走 stderr，
  // 否则 `imgtool convert in.png - | ...` 的管道会把 JSON 混进图片字节。
  let line = @json.Json::object(out).stringify()
  if json_to_stderr(args) {
    eprintln(line)
  } else {
    println(line)
  }
  // `--budget-strict` 预算装不下时结果带 exit_code=2；`budget/*` 家族的失败（含
  // `--best --max-bytes` 压不到目标体积）也统一走 2，调用方按退出码即可分流
  // 「预算类不可满足」与「其它失败（1）」。
  let mut rc : Int32 = 1
  match out.get("ok") {
    Some(@json.Json::True) => rc = 0
    _ =>
      match out.get("code") {
        Some(@json.Json::String(c)) => if c.has_prefix("budget/") { rc = 2 }
        _ => ()
      }
  }
  match out.get("exit_code") {
    Some(@json.Json::Number(d, ..)) => if d > 1.0 { rc = d.to_int() }
    _ => ()
  }
  rc
}

///|
pub fn run() -> Unit {
  let argv = @env.args()
  let args : Array[String] = []
  let mut i = 1
  while i < argv.length() {
    args.push(argv[i])
    i += 1
  }
  let rc = run_main(args)
  if rc != 0 {
    @env.exit(rc)
  }
}
