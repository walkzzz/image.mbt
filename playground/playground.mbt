///|
/// 浏览器演示导出层（JavaScript 后端）。
/// 只使用 f64 / Int32 / String 参数，PNG 以十六进制字符串跨边界，避免复杂 ABI。
let hex_chars : Array[Char] = [
  '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f',
]

///|
fn hex_value(c : Char) -> Int32 {
  if c >= '0' && c <= '9' {
    c.to_int() - '0'.to_int()
  } else if c >= 'a' && c <= 'f' {
    c.to_int() - 'a'.to_int() + 10
  } else if c >= 'A' && c <= 'F' {
    c.to_int() - 'A'.to_int() + 10
  } else {
    0
  }
}

///|
fn bytes_to_hex(data : Bytes) -> String {
  let out = StringBuilder()
  for i in 0..<data.length() {
    let value = data[i].to_int()
    out.write_char(hex_chars[(value >> 4) & 0xF])
    out.write_char(hex_chars[value & 0xF])
  }
  out.to_string()
}

///|
fn hex_to_bytes(hex : String) -> Bytes {
  let chars = hex.to_array()
  let count = chars.length() / 2
  let data : Array[Byte] = Array::make(count, b'\x00')
  for i in 0..<count {
    let hi = hex_value(chars[i * 2])
    let lo = hex_value(chars[i * 2 + 1])
    data[i] = ((hi << 4) | lo).to_byte()
  }
  Bytes::from_array(data)
}

///|
#export_name("img_version")
pub fn img_version() -> String {
  "0.1.100"
}

///|
/// 文本 → QR PNG（hex）。返回空串表示无法生成（空文本 / 超出 v5-L 容量）。
/// 注意：QR 静区按 ISO 18004 用 4 模块，调用方传参会被夹到 ≥4。
#export_name("img_qr_png_hex")
pub fn img_qr_png_hex(
  text : String,
  module_px : Int32,
  quiet_zone : Int32,
) -> String {
  let payload = @encoding/utf8.encode(text)
  if payload.length() == 0 || !@testgen.qr_fits(payload) {
    return ""
  }
  let qz = if quiet_zone < 4 { 4 } else { quiet_zone }
  let image = @testgen.render_qr(payload, module_px~, quiet_zone=qz)
  bytes_to_hex(@lib.encode_png(image))
}

///|
/// 版本 1..5-L 的上限（字节），供 UI 提示「最多 N 字节 / UTF-8 中文约 3 字/字节」。
#export_name("img_qr_max_bytes")
pub fn img_qr_max_bytes() -> Int32 {
  @testgen.qr_max_bytes()
}

///|
/// 文本 → QR → 亮度 / 方框模糊 → PNG（hex）。
#export_name("img_qr_filter_png_hex")
pub fn img_qr_filter_png_hex(
  text : String,
  brightness : Int32,
  blur_radius : Int32,
) -> String {
  try {
    let payload = @encoding/utf8.encode(text)
    if payload.length() == 0 || !@testgen.qr_fits(payload) {
      ""
    } else {
      let image = @testgen.render_qr(payload, module_px=6, quiet_zone=4)
      let bright = @color.adjust_brightness(image, brightness)
      let filtered = @filter.box_blur(bright, blur_radius)
      bytes_to_hex(@lib.encode_png(filtered))
    }
  } catch {
    _ => ""
  }
}

///|
/// PNG（hex）→ 摘要：尺寸、通道、格式、字节数。
#export_name("img_png_summary")
pub fn img_png_summary(png_hex : String) -> String {
  if png_hex.length() == 0 {
    return ""
  }
  @lib.get_image_summary(hex_to_bytes(png_hex)) catch {
    _ => ""
  }
}

///|
/// 演示用的固定图：480×300，左上纯色块（看 8×8 块边界）、其余双向渐变。
fn pg_demo_image() -> @types.Image {
  let w : Int32 = 480
  let h : Int32 = 300
  let data : Array[Byte] = []
  for y in 0..<h {
    for x in 0..<w {
      if x < 96 && y < 72 {
        data.push((214).to_byte())
        data.push((44).to_byte())
        data.push((92).to_byte())
      } else {
        let bx = x * 255 / w
        let by = y * 255 / h
        data.push(((bx + by / 3) % 256).to_byte())
        data.push(((by * 2 + x % 17) % 256).to_byte())
        data.push(((x + y) % 64 + 40).to_byte())
      }
    }
  }
  @types.Image::{
    width: w,
    height: h,
    channels: 3,
    data: Bytes::from_array(data),
  }
}

///|
/// 半扫描暂停演示。
/// 内部造一张 480×300 的图（左上纯色块用来看出 8×8 块边界、其余双向渐变），
/// 编成渐进 JPEG（4:2:0 Q72）后只声明前 `pct`% 字节已收到，推进到卡住为止，
/// 返回 JSON：`{"png":"<hex>","scan":n,"done":n,"total":n,"fed":n,"jpeg":n,
/// "stuck":b,"finished":b}`。同一张图随 pct 增大逐级清晰。
#export_name("img_partial_demo")
pub fn img_partial_demo(pct : Int32) -> String {
  try {
    let img = pg_demo_image()
    let jpg = @codec.encode_jpeg_progressive_420(img, 72)
    let part = @codec.jpeg_progressive_partial_open(jpg)
    let n = if pct < 1 { 1 } else if pct > 99 { 99 } else { pct }
    let fed = jpg.length() * n / 100
    @codec.jpeg_progressive_partial_feed(part, fed)
    let mut adv = @codec.jpeg_progressive_partial_advance(part, 1000000)
    while !adv.stuck && !adv.finished {
      adv = @codec.jpeg_progressive_partial_advance(part, 1000000)
    }
    let png = bytes_to_hex(
      @lib.encode_png(@codec.jpeg_progressive_partial_image(part)),
    )
    "{\"png\":\"" +
    png +
    "\",\"scan\":" +
    adv.scan_index.to_string() +
    ",\"done\":" +
    adv.unit_done.to_string() +
    ",\"total\":" +
    adv.unit_total.to_string() +
    ",\"fed\":" +
    fed.to_string() +
    ",\"jpeg\":" +
    jpg.length().to_string() +
    ",\"stuck\":" +
    (if adv.stuck { "true" } else { "false" }) +
    ",\"finished\":" +
    (if adv.finished { "true" } else { "false" }) +
    "}"
  } catch {
    _ => ""
  }
}

///|
/// 按扫描停的演示：同一张 480×300 图、字节给足，只解完前 `k` 条扫描就停，
/// 返回 JSON：`{"png":"<hex>","scan":k,"scans":n,"done":n,"total":n,"complete":b,
/// "finished":b}`。`scans` 是文件里扫描总条数（UI 用它设滑杆上限）。
#export_name("img_partial_scan")
pub fn img_partial_scan(k : Int32) -> String {
  try {
    let img = pg_demo_image()
    let jpg = @codec.encode_jpeg_progressive_420(img, 72)
    let part = @codec.jpeg_progressive_partial_open(jpg)
    let total_scans = @codec.jpeg_progressive_partial_scan_count(part)
    @codec.jpeg_progressive_partial_feed(part, jpg.length())
    let adv = @codec.jpeg_progressive_partial_advance_to_scan(part, k)
    let png = bytes_to_hex(
      @lib.encode_png(@codec.jpeg_progressive_partial_image(part)),
    )
    "{\"png\":\"" +
    png +
    "\",\"scan\":" +
    k.to_string() +
    ",\"scans\":" +
    total_scans.to_string() +
    ",\"done\":" +
    adv.unit_done.to_string() +
    ",\"total\":" +
    adv.unit_total.to_string() +
    ",\"complete\":" +
    (if adv.scan_complete { "true" } else { "false" }) +
    ",\"finished\":" +
    (if adv.finished { "true" } else { "false" }) +
    "}"
  } catch {
    _ => ""
  }
}

///|
/// 停点代价表：一次遍历算出 K=1..总扫描数 每档的「已消费字节 / 成型帧 PNG 体积」，
/// 返回 JSON：`{"jpeg":n,"scans":n,"plan":[{"scan":1,"bytes":n,"png":n}, ...]}`。
/// 给 Pages 滑杆画刻度用：调用方据此知道「收多少字节能看到多大/多清楚的一帧」。
#export_name("img_partial_plan")
pub fn img_partial_plan() -> String {
  try {
    let img = pg_demo_image()
    let jpg = @codec.encode_jpeg_progressive_420(img, 72)
    let part = @codec.jpeg_progressive_partial_open(jpg)
    let total = @codec.jpeg_progressive_partial_scan_count(part)
    @codec.jpeg_progressive_partial_feed(part, jpg.length())
    let mut plan = ""
    for k in 1..<(total + 1) {
      let _ = @codec.jpeg_progressive_partial_advance_to_scan(part, k)
      let used = @codec.jpeg_progressive_partial_bytes_used(part)
      let png = @lib.encode_png(@codec.jpeg_progressive_partial_image(part))
      if k > 1 {
        plan = plan + ","
      }
      plan = plan +
        "{\"scan\":" +
        k.to_string() +
        ",\"bytes\":" +
        used.to_string() +
        ",\"png\":" +
        png.length().to_string() +
        "}"
    }
    "{\"jpeg\":" +
    jpg.length().to_string() +
    ",\"scans\":" +
    total.to_string() +
    ",\"plan\":[" +
    plan +
    "]}"
  } catch {
    _ => ""
  }
}

///|
/// 预算反解：给「成型帧 PNG 的 KB 上限」，反推最深的可用停点 K，并附该档帧的 hex。
/// 返回 `{"kb":n,"scans":n,"scan":k,"bytes":n,"png":n,"fit":bool,"hex":"…"}`。
/// 与 `img_partial_plan` 互为正反向：那条回答「停在 K 要付多少字节」，这条回答「有 N KB 能到哪」。
#export_name("img_budget")
pub fn img_budget(kb : Int32) -> String {
  try {
    let img = pg_demo_image()
    let jpg = @codec.encode_jpeg_progressive_420(img, 72)
    let part = @codec.jpeg_progressive_partial_open(jpg)
    let total = @codec.jpeg_progressive_partial_scan_count(part)
    @codec.jpeg_progressive_partial_feed(part, jpg.length())
    let limit = (kb * 1024).to_int()
    let mut pick = 1
    let mut pick_png = 0
    for k in 1..<(total + 1) {
      let _ = @codec.jpeg_progressive_partial_advance_to_scan(part, k)
      let png = @lib.encode_png(@codec.jpeg_progressive_partial_image(part))
      let n = png.length().to_int()
      if k == 1 {
        pick_png = n
      }
      if n <= limit {
        pick = k
        pick_png = n
      }
    }
    let part2 = @codec.jpeg_progressive_partial_open(jpg)
    @codec.jpeg_progressive_partial_feed(part2, jpg.length())
    let _ = @codec.jpeg_progressive_partial_advance_to_scan(part2, pick)
    let frame = @lib.encode_png(@codec.jpeg_progressive_partial_image(part2))
    let used = @codec.jpeg_progressive_partial_bytes_used(part2)
    "{\"kb\":" +
    kb.to_string() +
    ",\"scans\":" +
    total.to_string() +
    ",\"scan\":" +
    pick.to_string() +
    ",\"bytes\":" +
    used.to_string() +
    ",\"png\":" +
    frame.length().to_string() +
    ",\"fit\":" +
    (if pick_png <= limit && pick_png > 0 { "true" } else { "false" }) +
    ",\"hex\":\"" +
    bytes_to_hex(frame) +
    "\"}"
  } catch {
    _ => ""
  }
}

///|
/// CLI `previews --partial-plan --max-bytes N` 的 wasm 版：一趟遍历既给每档 `fit`，
/// 又给出「装得下的最深档」和它的帧 hex。字段名与 CLI 对齐（`bytes_used` / `png_bytes` /
/// `budget_axis` / `plan_derived`），页面滑杆因此不必为同一个预算把解码链跑第二遍。
/// 一档都装不下时 `budget.fit=false`、`scan_no=0`，`hex` 退回 K=1 的参考帧。
#export_name("img_partial_plan_at")
pub fn img_partial_plan_at(max_bytes : Int32) -> String {
  try {
    let img = pg_demo_image()
    let jpg = @codec.encode_jpeg_progressive_420(img, 72)
    let part = @codec.jpeg_progressive_partial_open(jpg)
    let total = @codec.jpeg_progressive_partial_scan_count(part)
    @codec.jpeg_progressive_partial_feed(part, jpg.length())
    let mut plan = ""
    let mut pick = 0
    let mut pick_png = 0
    let mut pick_used = 0
    for k in 1..<(total + 1) {
      let _ = @codec.jpeg_progressive_partial_advance_to_scan(part, k)
      let used = @codec.jpeg_progressive_partial_bytes_used(part)
      let png = @lib.encode_png(@codec.jpeg_progressive_partial_image(part))
      let n = png.length().to_int()
      if k == 1 {
        pick_png = n
        pick_used = used
      }
      let fits = n <= max_bytes
      if fits {
        pick = k
        pick_png = n
        pick_used = used
      }
      if k > 1 {
        plan = plan + ","
      }
      plan = plan +
        "{\"scan\":" +
        k.to_string() +
        ",\"bytes_used\":" +
        used.to_string() +
        ",\"png_bytes\":" +
        n.to_string() +
        ",\"fit\":" +
        (if fits { "true" } else { "false" }) +
        "}"
    }
    let shown_k = if pick > 0 { pick } else { 1 }
    let part2 = @codec.jpeg_progressive_partial_open(jpg)
    @codec.jpeg_progressive_partial_feed(part2, jpg.length())
    let _ = @codec.jpeg_progressive_partial_advance_to_scan(part2, shown_k)
    let frame = @lib.encode_png(@codec.jpeg_progressive_partial_image(part2))
    let fit = pick > 0
    "{\"jpeg\":" +
    jpg.length().to_string() +
    ",\"scans\":" +
    total.to_string() +
    ",\"max_bytes\":" +
    max_bytes.to_string() +
    ",\"plan\":[" +
    plan +
    "]," +
    "\"budget\":{\"scan_no\":" +
    pick.to_string() +
    ",\"png_bytes\":" +
    pick_png.to_string() +
    ",\"bytes_used\":" +
    pick_used.to_string() +
    ",\"headroom_bytes\":" +
    (if fit { (max_bytes - pick_png).to_string() } else { "0" }) +
    ",\"fit\":" +
    (if fit { "true" } else { "false" }) +
    ",\"budget_axis\":\"bytes\",\"plan_derived\":true}," +
    "\"hex\":\"" +
    bytes_to_hex(frame) +
    "\"}"
  } catch {
    _ => ""
  }
}

///|
/// JSON 字符串转义（只处理引号与反斜杠：note 里不会出现控制字符）。
fn pg_json_escape(s : String) -> String {
  let sb = StringBuilder()
  for ch in s.to_array() {
    if ch == '"' || ch == '\\' {
      sb.write_char('\\')
    }
    sb.write_char(ch)
  }
  sb.to_string()
}

///|
/// 毫秒保留两位（`0.123456` → `0.12`），避免页面里的步条读数抖动。
fn pg_ms2(v : Double) -> String {
  let n = (v * 100.0).to_int()
  let ip = n / 100
  let fp = n % 100
  ip.to_string() + "." + (if fp < 10 { "0" } else { "" }) + fp.to_string()
}

///|
/// `steps[]` 的 JSON。字段与 CLI `imgtool recipe` 回执的 `steps[]` 同名（`step`/`note`/
/// `width`/`height`/`bytes`/`ms`），页面渲染与 CLI 读数因此是同一份语义。
fn pg_steps_json(steps : Array[@recipe.StepRec]) -> String {
  let mut out = ""
  for i in 0..<steps.length() {
    let s = steps[i]
    if i > 0 {
      out = out + ","
    }
    out = out +
      "{\"step\":\"" +
      pg_json_escape(s.name) +
      "\",\"note\":\"" +
      pg_json_escape(s.note) +
      "\",\"width\":" +
      s.width.to_string() +
      ",\"height\":" +
      s.height.to_string() +
      ",\"bytes\":" +
      s.bytes.to_string() +
      ",\"ms\":" +
      pg_ms2(s.ms) +
      "}"
  }
  out
}

///|
/// Recipe 演示入口：内部造 480×300 样例图（左上纯色块 + 双向渐变）→ PNG → `run_recipe`。
/// 返回 `{"ok":true,"recipe":..,"w":..,"h":..,"ch":..,"bytes":..,"format":..,"png":"<hex>",
/// "total_ms":..,"steps":[{...}]}`；`ms` 由库里 `StepRec` 直接给出，与 CLI 回执同源。
/// 同样一张图，`thumb` 只缩、`avatar` 先中心裁方、`doc-scan` 走灰度+二值、`ecom-white`
/// 抠主体、`sanitize` 按 policy 打码。
#export_name("img_recipe_run")
pub fn img_recipe_run(
  name : String,
  longest : Int32,
  quality : Int32,
  block : Int32,
) -> String {
  let src = @lib.encode_png(pg_demo_image())
  let base = { ..@recipe.RecipeOpts::new(), longest, quality, block, }
  // 页面这张 sanitize 卡演的是 strict 档（无框时整图打码 + 全图模糊），
  // 默认 standard 在没有 regions 时只做重编码，看不出任何效果。
  let opts = if name == "sanitize" {
    { ..base, policy: "strict", }
  } else {
    base
  }
  let res = Some(@recipe.run_recipe(name, src, opts)) catch { _ => None }
  match res {
    None => ""
    Some(r) => {
      let info = Some(@lib.get_image_info(r.bytes)) catch { _ => None }
      let fmt = match info {
        Some(i) => i.format_name
        None => ""
      }
      let mut total = 0.0
      for s in r.steps {
        total = total + s.ms
      }
      "{\"ok\":true,\"recipe\":\"" +
      pg_json_escape(r.recipe) +
      "\",\"w\":" +
      r.image.width.to_string() +
      ",\"h\":" +
      r.image.height.to_string() +
      ",\"ch\":" +
      r.image.channels.to_string() +
      ",\"bytes\":" +
      r.bytes.length().to_string() +
      ",\"quality\":" +
      r.quality.to_string() +
      ",\"format\":\"" +
      pg_json_escape(fmt) +
      "\",\"total_ms\":" +
      pg_ms2(total) +
      ",\"steps\":[" +
      pg_steps_json(r.steps) +
      "],\"png\":\"" +
      bytes_to_hex(@lib.encode_png(r.image)) +
      "\"}"
    }
  }
}
