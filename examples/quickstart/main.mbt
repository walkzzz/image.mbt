///| 
/// # Quickstart：下游开发者 5 分钟走通的一条路
///
/// 只用子模块（不碰文件系统，native / wasm-gc / js / wasm 都能跑）：
/// 造图 → WebP 无损编码 → 从字节解码 → 缩放 → PNG 编码 → 再解一次校验像素。
///
/// ```bash
/// moon run examples/quickstart --target native
/// ```
///
/// 这条示例同时是 README「快速上手」代码片段的**编译级保证**：示例改坏、README 就不能这么写。
/// 管道本体拆在 `demo_out()` 里，`main` 只负责打印——这样整条链路能被
/// `quickstart_wbtest.mbt` 拉进覆盖率，而不是永远停在 0/N。

///|
/// 造一张带渐变与色块的 RGB 图（可复现，不依赖随机数）。
fn make_sample(width : Int32, height : Int32) -> @types.Image {
  let data : Array[Byte] = []
  for y in 0..<height {
    for x in 0..<width {
      let r = x * 255 / (width - 1)
      let g = y * 255 / (height - 1)
      let b = if (x / 8 + y / 8) % 2 == 0 { 40 } else { 200 }
      data.push(r.to_byte())
      data.push(g.to_byte())
      data.push(b.to_byte())
    }
  }
  @types.Image::{ width, height, channels: 3, data: Bytes::from_array(data), }
}

///|
/// 只对 RGB 求指纹：解码出来的通道数可能是 4（ARGB 统一出口），而源图是 3，
/// 直接按字节比会把"多出来的 alpha=255"当成像素不一致。
fn pixel_digest(img : @types.Image) -> Int64 {
  let mut h = 0L
  let n = img.width * img.height
  for i in 0..<n {
    let base = i * img.channels
    let r = img.data[base].to_int()
    let g = img.data[base + 1].to_int()
    let b = if img.channels >= 3 { img.data[base + 2].to_int() } else { r }
    h = (h * 16777213L + (r * 65536 + g * 256 + b).to_int64()) % 4294967296L
  }
  h
}

///|
/// 管道的可观测结果。任一步失败返回 `zero_out()`，调用方看 `png_len == 0` 即可。
priv struct DemoOut {
  webp_len : Int32
  dec_w : Int32
  dec_h : Int32
  dec_ch : Int32
  digest_ok : Bool
  resized_w : Int32
  resized_h : Int32
  png_len : Int32
  verify_ok : Bool
}

///|
fn zero_out() -> DemoOut {
  {
    webp_len: 0,
    dec_w: 0,
    dec_h: 0,
    dec_ch: 0,
    digest_ok: false,
    resized_w: 0,
    resized_h: 0,
    png_len: 0,
    verify_ok: false,
  }
}

///|
/// 完整链路：造图 → WebP 无损 → 自动识别解码 → cover 缩放 → PNG → 回读校验。
fn demo_out() -> DemoOut noraise {
  let src = make_sample(64, 48)
  // 1) 编码：WebP 无损（体积小、能逐像素还原）
  let webp : Bytes = @lib.encode_webp_lossless(src) catch {
    _ => return zero_out()
  }
  // 2) 解码：按魔数自动识别格式，不用自己判断 PNG/JPEG/WebP
  let back = @lib.load_from_bytes_auto(webp) catch { _ => return zero_out() }
  // 3) 缩放：cover = 等比铺满后居中裁切
  let small = @transform.resize_to_cover(back, 32, 24) catch {
    _ => return zero_out()
  }
  // 4) 出 PNG（给"必须人人能开"的交换场景）
  let png = @lib.encode_png(small)
  // 5) 再解一次，确认出口产物可读
  let again = @lib.load_from_bytes_auto(png) catch { _ => return zero_out() }
  {
    webp_len: webp.length(),
    dec_w: back.width,
    dec_h: back.height,
    dec_ch: back.channels,
    digest_ok: pixel_digest(back) == pixel_digest(src),
    resized_w: small.width,
    resized_h: small.height,
    png_len: png.length(),
    verify_ok: pixel_digest(again) == pixel_digest(small),
  }
}

///|
fn main {
  let o = demo_out()
  println("sample  64x48 ch=3")
  if o.png_len == 0 {
    println("pipeline failed（看 README 的故障排查一节）")
    return
  }
  println("webp    \{o.webp_len} B")
  println("decode  \{o.dec_w}x\{o.dec_h} ch=\{o.dec_ch}")
  if o.digest_ok {
    println("        WebP 无损往返像素一致（只比 RGB）")
  } else {
    println("!! WebP 往返像素不一致")
  }
  println("resize  \{o.resized_w}x\{o.resized_h}")
  println("png     \{o.png_len} B")
  println("verify  ok=\{o.verify_ok}")
}
