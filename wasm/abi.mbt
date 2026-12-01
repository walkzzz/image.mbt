///|
/// # wasm（MVP）字节 ABI 导出层（S12）
///
/// 为什么单独一层：wasm-gc 的字符串常量是 `(ref extern)` 全局导入，Node 侧无法提供
/// 非空 externref 全局，只能在 MoonBit 自己的 host 里实例化。wasm（MVP）没有这个问题：
/// 线性内存可导出，`Bytes` 参数/返回值就是内存里的 i32 指针，JS 直接读写。
///
/// 约定：
/// - 输入：先调 `abi_alloc(n)` 拿到指针，把原始字节写进导出内存的同地址；
/// - 输出：函数返回 `Bytes`（= 指针），长度用 `abi_last_len()` 取，数据从同一地址读；
/// - 元信息：`abi_last_ok/format/width/height/channels`；
/// - 错误：`abi_last_ok()==0`，`abi_last_error()` 返回 UTF-8 的 `code\nmessage\nhint`。
///
/// 本文件只在 `--target wasm` 下编译，不影响其它目标。
#cfg(target="wasm")
priv struct AbiState {
  mut ok : Int32
  mut format : Int32
  mut width : Int32
  mut height : Int32
  mut channels : Int32
  mut len : Int32
  mut error : String
}

///|
#cfg(target="wasm")
let state : AbiState = {
  ok: 0,
  format: 0,
  width: 0,
  height: 0,
  channels: 0,
  len: 0,
  error: "",
}

///|
#cfg(target="wasm")
fn empty_bytes() -> Bytes {
  Bytes::make(0, b'\x00')
}

///|
/// 指针保活表的容量。8 足够覆盖「一条链上最多同时存在几块缓冲」：
/// 输入 1 块 + 若干中间输出（错误体、元信息体），再留几块给调用方自己 staging。
#cfg(target="wasm")
const ABI_PIN_CAP : Int32 = 8

///|
/// 指针保活表（F-07）。
///
/// 为什么需要：wasm（MVP）导出的 `Bytes` 只给 JS 一个线性内存地址，MoonBit 侧一旦
/// 没有活引用，GC 可以在任意点回收这块内存，地址随即悬垂。同步调用里踩不到这个坑
/// （`abi_alloc` 与 `abi_convert` 在同一个 tick 内），但两段式调用
/// （alloc → 写入 → 等一轮事件循环 → convert）必然踩到，S36 就是为这条路径补的。
///
/// 策略是环形保留最近 `ABI_PIN_CAP` 块：满了覆盖最老的一块，因此
/// 「能保证有效的窗口」= 最近 8 次分配，可用 `abi_pin_count()` 观测，不会无限涨。
#cfg(target="wasm")
priv struct PinTable {
  items : Array[Bytes]
  mut next : Int32
}

///|
#cfg(target="wasm")
let pin_table : PinTable = { items: [], next: 0, }

///|
#cfg(target="wasm")
fn pin_keep(b : Bytes) -> Unit {
  if pin_table.items.length() < ABI_PIN_CAP.to_int() {
    pin_table.items.push(b)
  } else {
    pin_table.items[pin_table.next.to_int()] = b
    pin_table.next = (pin_table.next + 1) % ABI_PIN_CAP
  }
}

///|
/// 保活表当前持有几块（上限 `abi_pin_cap`）。给调用方/门禁一个可观测信号，
/// 免得「有没有保活」只能靠读源码。
#cfg(target="wasm")
#export_name("abi_pin_count")
pub fn abi_pin_count() -> Int32 {
  pin_table.items.length().to_int()
}

///|
#cfg(target="wasm")
#export_name("abi_pin_cap")
pub fn abi_pin_cap() -> Int32 {
  ABI_PIN_CAP
}

///|
/// 显式清空保活表。清空后**先前拿到的地址立即失效**——只在调用方确认
/// 手上一块都不再用时调用（例如一次批处理收尾）。
#cfg(target="wasm")
#export_name("abi_pin_clear")
pub fn abi_pin_clear() -> Unit {
  pin_table.items.clear()
  pin_table.next = 0
}

///|
/// 两段式调用的显式句柄表 —— F-07 的正解。
///
/// `abi_alloc` 的保活窗口只有最近 8 块（环形覆盖），够覆盖一条同步链，
/// 但挡不住「拿缓冲 → 去渲染/发网络 → 回来再写」这类跨业务的等待：
/// 中间插进来的分配会把这个窗口里的旧块挤出去。
///
/// 句柄表换一种交换方式：`abi_stage(n)` 返回**句柄**（不是地址），
/// `abi_stage_ptr(h)` 把句柄换成当前地址，`abi_stage_release(h)` 显式释放。
/// 表不设上限、也不自动淘汰，代价写在契约里：**不 release 就一直占着内存**，
/// 与 malloc/free 同责，但不会悄悄失效。
#cfg(target="wasm")
priv struct StageTable {
  items : Array[Bytes?]
}

///|
#cfg(target="wasm")
let stage_table : StageTable = { items: [], }

///|
/// 单块上限 512 MiB：超过直接回 -1，避免一个手误的句柄把线性内存撑爆。
#cfg(target="wasm")
const ABI_STAGE_MAX : Int32 = 536870912

///|
#cfg(target="wasm")
#export_name("abi_stage")
pub fn abi_stage(n : Int32) -> Int32 {
  if n <= 0 || n > ABI_STAGE_MAX {
    return -1
  }
  let b = Bytes::make(n, b'\x00')
  stage_table.items.push(Some(b))
  stage_table.items.length().to_int() - 1
}

///|
#cfg(target="wasm")
#export_name("abi_stage_ptr")
pub fn abi_stage_ptr(h : Int32) -> Bytes {
  let idx = h.to_int()
  if idx < 0 || idx >= stage_table.items.length() {
    return empty_bytes()
  }
  match stage_table.items[idx] {
    Some(b) => b
    None => empty_bytes()
  }
}

///|
#cfg(target="wasm")
#export_name("abi_stage_release")
pub fn abi_stage_release(h : Int32) -> Unit {
  let idx = h.to_int()
  if idx >= 0 && idx < stage_table.items.length() {
    stage_table.items[idx] = None
  }
}

///|
/// 当前仍未释放的句柄数。给调用方/门禁一个可观测信号：
/// 「我是不是忘了 release」这件事不该只能靠猜。
#cfg(target="wasm")
#export_name("abi_stage_live")
pub fn abi_stage_live() -> Int32 {
  let mut n = 0
  for it in stage_table.items {
    if it is Some(_) {
      n = n + 1
    }
  }
  (n : Int32)
}

///|
#cfg(target="wasm")
fn format_code(f : @types.ImageFormat) -> Int32 {
  match f {
    @types.ImageFormat::Png => 1
    @types.ImageFormat::Jpeg => 2
    @types.ImageFormat::Webp => 3
    @types.ImageFormat::Gif => 4
    @types.ImageFormat::Bmp => 5
    @types.ImageFormat::Qoi => 6
    @types.ImageFormat::Pnm => 7
    @types.ImageFormat::Tga => 8
    _ => 0
  }
}

///|
#cfg(target="wasm")
fn format_of_code(code : Int32) -> @types.ImageFormat raise @types.ImageError {
  match code {
    1 => @types.ImageFormat::Png
    2 => @types.ImageFormat::Jpeg
    3 => @types.ImageFormat::Webp
    4 => @types.ImageFormat::Gif
    5 => @types.ImageFormat::Bmp
    6 => @types.ImageFormat::Qoi
    7 => @types.ImageFormat::Pnm
    8 => @types.ImageFormat::Tga
    9 => @types.ImageFormat::Unknown // 占位，best 走单独分支
    _ =>
      raise @types.ImageError::Process(
        @types.ErrorCode::InvalidArgument,
        "未知格式码: \{code}（可用 1=png 2=jpeg 3=webp 4=gif 5=bmp 6=qoi 7=pnm 8=tga 9=best）",
      )
  }
}

///|
#cfg(target="wasm")
fn set_ok(img : @types.Image, fmt : @types.ImageFormat, size : Int32) -> Unit {
  state.ok = 1
  state.format = format_code(fmt)
  state.width = img.width.to_int()
  state.height = img.height.to_int()
  state.channels = img.channels.to_int()
  state.len = size
  state.error = ""
}

///|
#cfg(target="wasm")
fn set_err(e : @types.ImageError) -> Bytes {
  state.ok = 0
  state.format = 0
  state.width = 0
  state.height = 0
  state.channels = 0
  state.len = 0
  let code = e.code()
  state.error = "\{code}\n\{e.message()}\n\{@types.image_error_hint(code)}"
  empty_bytes()
}

///|
#cfg(target="wasm")
fn encode_payload(
  img : @types.Image,
  code : Int32,
  quality : Int32,
) -> @lib.EncodedImage raise @types.ImageError {
  if code == 9 {
    @lib.encode_best(img, quality)
  } else {
    let fmt = format_of_code(code)
    let data = @lib.save_image_with_quality(img, fmt, quality) catch {
      e => raise @types.image_error_from_load(e)
    }
    { format: fmt, bytes: data, }
  }
}

///|
/// 分配 `n` 字节的输入缓冲，返回其指针（JS 直接往导出内存写）。
#cfg(target="wasm")
#export_name("abi_alloc")
pub fn abi_alloc(n : Int32) -> Bytes {
  if n <= 0 {
    return empty_bytes()
  }
  let b = Bytes::make(n, b'\x00')
  // 关键：这块内存必须由 MoonBit 侧持有，否则两段式调用里 JS 写的是野地址。
  pin_keep(b)
  b
}

///|
#cfg(target="wasm")
#export_name("abi_last_len")
pub fn abi_last_len() -> Int32 {
  state.len
}

///|
#cfg(target="wasm")
#export_name("abi_last_ok")
pub fn abi_last_ok() -> Int32 {
  state.ok
}

///|
#cfg(target="wasm")
#export_name("abi_last_format")
pub fn abi_last_format() -> Int32 {
  state.format
}

///|
#cfg(target="wasm")
#export_name("abi_last_width")
pub fn abi_last_width() -> Int32 {
  state.width
}

///|
#cfg(target="wasm")
#export_name("abi_last_height")
pub fn abi_last_height() -> Int32 {
  state.height
}

///|
#cfg(target="wasm")
#export_name("abi_last_channels")
pub fn abi_last_channels() -> Int32 {
  state.channels
}

///|
#cfg(target="wasm")
fn utf8_bytes(s : String) -> Bytes {
  let out : Array[Byte] = []
  for c in s {
    let cp = c.to_int()
    if cp < 0x80 {
      out.push(cp.to_byte())
    } else if cp < 0x800 {
      out.push((0xC0 | (cp >> 6)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    } else if cp < 0x10000 {
      out.push((0xE0 | (cp >> 12)).to_byte())
      out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    } else {
      out.push((0xF0 | (cp >> 18)).to_byte())
      out.push((0x80 | ((cp >> 12) & 0x3F)).to_byte())
      out.push((0x80 | ((cp >> 6) & 0x3F)).to_byte())
      out.push((0x80 | (cp & 0x3F)).to_byte())
    }
  }
  Bytes::from_array(out)
}

///|
#cfg(target="wasm")
#export_name("abi_last_error")
pub fn abi_last_error() -> Bytes {
  let b = utf8_bytes(state.error)
  state.len = b.length()
  pin_keep(b)
  b
}

///|
/// 格式/尺寸/体积探测。输入为 `abi_alloc` 分配并写入的原始字节。
#cfg(target="wasm")
#export_name("abi_info")
pub fn abi_info(input : Bytes) -> Bytes {
  try {
    let (w, h) = @lib.check_decode_budget(
      input,
      @types.DecodeLimits::default_limits(),
    )
    let fmt = @lib.detect_format(input)
    state.ok = 1
    state.format = format_code(fmt)
    state.width = w.to_int()
    state.height = h.to_int()
    state.channels = 0
    state.len = input.length()
    state.error = ""
    empty_bytes()
  } catch {
    e => set_err(e)
  }
}

///|
/// 解码 + 重新编码，`code` 见 `format_of_code`（9 = best）。
#cfg(target="wasm")
#export_name("abi_convert")
pub fn abi_convert(input : Bytes, code : Int32, quality : Int32) -> Bytes {
  try {
    let img = @lib.decode_with_limits(
      input,
      @types.DecodeLimits::default_limits(),
    )
    let enc = encode_payload(img, code, quality)
    set_ok(img, enc.format, enc.bytes.length())
    pin_keep(enc.bytes)
    enc.bytes
  } catch {
    e => set_err(e)
  }
}

///|
/// 缩放 + 编码。`mode` 0=cover，1=contain（白底填充）。
#cfg(target="wasm")
#export_name("abi_resize")
pub fn abi_resize(
  input : Bytes,
  w : Int32,
  h : Int32,
  mode : Int32,
  code : Int32,
  quality : Int32,
) -> Bytes {
  if w <= 0 || h <= 0 {
    return set_err(
      @types.ImageError::Process(
        @types.ErrorCode::InvalidArgument,
        "resize 需要正整数宽高（收到 \{w}x\{h}）",
      ),
    )
  }
  try {
    let img = @lib.decode_with_limits(
      input,
      @types.DecodeLimits::default_limits(),
    )
    let resized = try {
      if mode == 1 {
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
    let enc = encode_payload(resized, code, quality)
    set_ok(resized, enc.format, enc.bytes.length())
    pin_keep(enc.bytes)
    enc.bytes
  } catch {
    e => set_err(e)
  }
}
