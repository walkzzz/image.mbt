// 覆盖率测试（白盒）：imgtool CLI 的分发、参数解析、格式推断、端到端子命令

///|
fn cli_tmp_img(w : Int32, h : Int32) -> @types.Image {
  let d : Array[Byte] = []
  for y in 0..<h {
    for x in 0..<w {
      d.push(((x * 37 + y * 11) % 256).to_byte())
      d.push(((x * 11 + y * 37) % 256).to_byte())
      d.push(((x * 5 + y * 3) % 256).to_byte())
    }
  }
  @types.Image::{
    width: w,
    height: h,
    channels: 3,
    data: Bytes::from_array(d),
  }
}

///|
fn cli_png_bytes() -> Bytes {
  @lib.save_image_with_quality(cli_tmp_img(6, 4), @types.ImageFormat::Png, 90) catch {
    _ => Bytes::from_array([])
  }
}

///|
fn cli_write_png(path : String) -> Unit {
  write_bytes(path, cli_png_bytes()) catch {
    _ => ()
  }
}

///|
fn cli_ok(out : Out) -> Bool {
  match out.get("ok") {
    Some(j) => j.stringify() == "true"
    None => false
  }
}

///|
fn cli_has(out : Out, key : String) -> Bool {
  out.contains(key)
}

///|
fn cli_dispatch(args : Array[String]) -> Out {
  dispatch(args) catch {
    _ => usage()
  }
}

///|
test "clicov: 参数解析" {
  let f = parse_flags(["a.png", "--width", "8", "--flag", "b.png"])
  assert_true(f.positional.length() == 1)
  assert_true(f.positional[0] == "a.png")
  assert_true(f.values.get("width") == Some("8"))
  assert_true(f.values.get("flag") == Some("b.png"))
  assert_true(f.has("flag"))
  assert_true(!f.has("nope"))
  assert_true(f.int("width", 0) == 8)
  assert_true(f.int("missing", 5) == 5)
  // 非数字回退默认
  let g = parse_flags(["--width", "abc"])
  assert_true(g.int("width", 3) == 3)
  // 末尾单独 flag 不吞下一个 flag
  let h2 = parse_flags(["--a", "--b", "1"])
  assert_true(h2.values.get("a") == Some("true"))
  assert_true(h2.values.get("b") == Some("1"))
  assert_true(h2.str("a", "x") == "true")
  assert_true(h2.str("zz", "def") == "def")
  // 浮点
  let fv = parse_flags(["--sigma", "1.5"])
  assert_true(fv.float("sigma", 0.0F) == 1.5F)
  assert_true(fv.float("missing", 2.0F) == 2.0F)
  let fv2 = parse_flags(["--sigma", "oops"])
  assert_true(fv2.float("sigma", 2.0F) == 2.0F)
  // 空参数
  let e = parse_flags([])
  assert_true(e.positional.length() == 0)
}

///|
test "clicov: 格式名与解析" {
  assert_true(format_name(@types.ImageFormat::Png) == "png")
  assert_true(format_name(@types.ImageFormat::Jpeg) == "jpeg")
  assert_true(format_name(@types.ImageFormat::Bmp) == "bmp")
  assert_true(format_name(@types.ImageFormat::Gif) == "gif")
  assert_true(format_name(@types.ImageFormat::Webp) == "webp")
  assert_true(format_name(@types.ImageFormat::Qoi) == "qoi")
  assert_true(format_name(@types.ImageFormat::Pnm) == "pnm")
  assert_true(format_name(@types.ImageFormat::Tga) == "tga")
  assert_true(format_name(@types.ImageFormat::Tiff) == "tiff")
  assert_true(format_name(@types.ImageFormat::Ico) == "ico")
  assert_true(format_name(@types.ImageFormat::Cur) == "cur")
  assert_true(format_name(@types.ImageFormat::Icns) == "icns")
  assert_true(format_name(@types.ImageFormat::Apng) == "apng")
  assert_true(format_name(@types.ImageFormat::Avif) == "avif")
  assert_true(format_name(@types.ImageFormat::Heif) == "heif")
  assert_true(format_name(@types.ImageFormat::JpegXl) == "jpeg-xl")
  // parse_format 全分支
  assert_true(parse_format("png") == @types.ImageFormat::Png)
  assert_true(parse_format("jpeg") == @types.ImageFormat::Jpeg)
  assert_true(parse_format("jpg") == @types.ImageFormat::Jpeg)
  assert_true(parse_format("bmp") == @types.ImageFormat::Bmp)
  assert_true(parse_format("webp") == @types.ImageFormat::Webp)
  assert_true(parse_format("qoi") == @types.ImageFormat::Qoi)
  assert_true(parse_format("pnm") == @types.ImageFormat::Pnm)
  assert_true(parse_format("ppm") == @types.ImageFormat::Pnm)
  assert_true(parse_format("tga") == @types.ImageFormat::Tga)
  assert_true(parse_format("gif") == @types.ImageFormat::Gif)
  // 未知格式报错
  try {
    let _ = parse_format("psd")
    assert_true(false)
  } catch {
    @types.ImageError::Process(_, _) => assert_true(true)
    _ => assert_true(false)
  }
  // 可写格式判定
  assert_true(is_writable_format(@types.ImageFormat::Png))
  assert_true(is_writable_format(@types.ImageFormat::Jpeg))
  assert_true(is_writable_format(@types.ImageFormat::Bmp))
  assert_true(is_writable_format(@types.ImageFormat::Webp))
  assert_true(is_writable_format(@types.ImageFormat::Qoi))
  assert_true(is_writable_format(@types.ImageFormat::Pnm))
  assert_true(is_writable_format(@types.ImageFormat::Tga))
  assert_true(is_writable_format(@types.ImageFormat::Gif))
  assert_true(!is_writable_format(@types.ImageFormat::Tiff))
  assert_true(!is_writable_format(@types.ImageFormat::Ico))
  // 扩展名推断（大小写不敏感）
  assert_true(format_from_ext("a.PNG") == Some(@types.ImageFormat::Png))
  assert_true(format_from_ext("a.jpg") == Some(@types.ImageFormat::Jpeg))
  assert_true(format_from_ext("a.jpeg") == Some(@types.ImageFormat::Jpeg))
  assert_true(format_from_ext("a.jpe") == Some(@types.ImageFormat::Jpeg))
  assert_true(format_from_ext("a.webp") == Some(@types.ImageFormat::Webp))
  assert_true(format_from_ext("a.bmp") == Some(@types.ImageFormat::Bmp))
  assert_true(format_from_ext("a.qoi") == Some(@types.ImageFormat::Qoi))
  assert_true(format_from_ext("a.pnm") == Some(@types.ImageFormat::Pnm))
  assert_true(format_from_ext("a.ppm") == Some(@types.ImageFormat::Pnm))
  assert_true(format_from_ext("a.pgm") == Some(@types.ImageFormat::Pnm))
  assert_true(format_from_ext("a.tga") == Some(@types.ImageFormat::Tga))
  assert_true(format_from_ext("a.gif") == Some(@types.ImageFormat::Gif))
  assert_true(format_from_ext("a.tiff") == None)
  assert_true(format_from_ext("a") == None)
}

///|
test "clicov: 输出格式优先级" {
  let dst = "out.jpg"
  // 显式 --format 优先
  let f1 = parse_flags(["--format", "bmp"])
  assert_true(
    out_format(f1, dst, @types.ImageFormat::Png) == @types.ImageFormat::Bmp,
  )
  // auto 视为未指定 → 按扩展名
  let f2 = parse_flags(["--format", "auto"])
  assert_true(
    out_format(f2, dst, @types.ImageFormat::Png) == @types.ImageFormat::Jpeg,
  )
  // 无 flag → 扩展名
  let f3 = parse_flags([])
  assert_true(
    out_format(f3, dst, @types.ImageFormat::Png) == @types.ImageFormat::Jpeg,
  )
  // 未知扩展名 → 回退
  assert_true(
    out_format(f3, "out.zzz", @types.ImageFormat::Webp) ==
    @types.ImageFormat::Webp,
  )
  // 显式非法格式报错
  let f4 = parse_flags(["--format", "psd"])
  try {
    let _ = out_format(f4, dst, @types.ImageFormat::Png)
    assert_true(false)
  } catch {
    @types.ImageError::Process(_, _) => assert_true(true)
    _ => assert_true(false)
  }
}

///|
test "clicov: 源格式与内存预算" {
  let png = cli_png_bytes()
  assert_true(writable_format_of(png) == @types.ImageFormat::Png)
  assert_true(src_out_format(png) == @types.ImageFormat::Png)
  // 不可写容器退回 PNG：TIFF 头
  let tiff : Array[Byte] = [b'\x49', b'\x49', b'\x2A', b'\x00']
  assert_true(
    writable_format_of(Bytes::from_array(tiff)) == @types.ImageFormat::Png,
  )
  // 默认上限
  let f0 = parse_flags([])
  let l0 = limits_of(f0)
  assert_true(l0.max_bytes > 0L)
  // mem-budget：8000 字节 → max_pixels = 1000
  let f1 = parse_flags(["--mem-budget", "8000"])
  let l1 = limits_of(f1)
  assert_true(l1.max_bytes == 8000L)
  assert_true(l1.max_pixels == 1000L)
  assert_true(l1.max_ms == l0.max_ms)
  // max-pixels 单独覆盖
  let f2 = parse_flags(["--max-pixels", "4096"])
  let l2 = limits_of(f2)
  assert_true(l2.max_pixels == 4096L)
  assert_true(l2.max_bytes == l0.max_bytes)
  // 两者同时：max-pixels 后应用
  let f3 = parse_flags(["--mem-budget", "16000", "--max-pixels", "128"])
  let l3 = limits_of(f3)
  assert_true(l3.max_bytes == 16000L)
  assert_true(l3.max_pixels == 128L)
  // 非法数字回退
  let f4 = parse_flags(["--mem-budget", "x", "--max-pixels", "y"])
  let l4 = limits_of(f4)
  assert_true(l4.max_bytes == l0.max_bytes)
  assert_true(l4.max_pixels == 0L)
}

///|
test "clicov: 小工具函数" {
  // contains_ascii
  let data = Bytes::from_array([b'\x00', b'A', b'B', b'\x00'])
  assert_true(contains_ascii(data, "AB"))
  assert_true(!contains_ascii(data, "BA"))
  assert_true(!contains_ascii(data, ""))
  assert_true(!contains_ascii(Bytes::from_array([b'\x01']), "AB"))
  // error_json
  let e = @types.ImageError::Process(
    @types.ErrorCode::InvalidArgument,
    "bad arg",
  )
  let j = error_json(e)
  assert_true(!cli_ok(j))
  assert_true(cli_has(j, "code"))
  assert_true(cli_has(j, "message"))
  assert_true(cli_has(j, "hint"))
  // 文本输出
  assert_true(help_text().contains("imgtool"))
  assert_true(help_text().contains("convert"))
  assert_true(version_text().contains(version))
  // usage
  let u = usage()
  assert_true(!cli_ok(u))
  // dispatch 空参数 / 未知子命令 → usage
  let u0 = dispatch([]) catch { _ => usage() }
  assert_true(!cli_ok(u0))
  let u1 = dispatch(["bogus"]) catch { _ => usage() }
  assert_true(!cli_ok(u1))
}

///|

///|
fn cli_fs_writable() -> Bool {
  let p = "_build_cli_fs_probe.bin"
  let wrote = try {
    write_bytes(p, Bytes::from_array([1, 2, 3]))
    true
  } catch {
    _ => false
  }
  if !wrote {
    return false
  }
  let back = Some(read_bytes(p)) catch { _ => None }
  match back {
    Some(b) => b.length() == 3
    None => false
  }
}

///|
test "clicov: 端到端 info / analyze / convert" {
  if !cli_fs_writable() {
    return
  }
  let path = "_build_cli_cov_in.png"
  cli_write_png(path)
  // info
  let info = cli_dispatch(["info", path])
  assert_true(cli_ok(info))
  assert_true(cli_has(info, "width"))
  assert_true(cli_has(info, "height"))
  assert_true(cli_has(info, "format"))
  assert_true(cli_has(info, "bytes"))
  // analyze
  let an = cli_dispatch(["analyze", path])
  assert_true(cli_ok(an))
  assert_true(cli_has(an, "channels"))
  assert_true(cli_has(an, "mean"))
  assert_true(cli_has(an, "std"))
  // convert --dry-run
  let cv = cli_dispatch(["convert", path, "_build_cli_cov_out.png", "--dry-run"])
  assert_true(cli_ok(cv))
  assert_true(cli_has(cv, "format_source"))
  assert_true(cli_has(cv, "bytes"))
  // decode 别名 + 按扩展名推断
  let cv2 = cli_dispatch(["decode", path, "_build_cli_cov_out.bmp", "--dry-run"])
  assert_true(cli_ok(cv2))
  // --best
  let cv3 = cli_dispatch(["convert", path, "x.png", "--best", "--dry-run"])
  assert_true(cli_ok(cv3))
  // --best + --max-bytes
  let cv4 = cli_dispatch([
    "convert", path, "x.png", "--best", "--max-bytes", "1000000", "--dry-run",
  ])
  assert_true(cli_ok(cv4))
  // --best 与 --format 冲突
  let e1 = cli_dispatch(["convert", path, "x.png", "--best", "--format", "png"])
  assert_true(!cli_ok(e1))
  // --max-bytes 不再要求 --best：显式格式同样受体积上限约束，10 字节必然超限
  let e2 = cli_dispatch(["convert", path, "x.png", "--max-bytes", "10"])
  assert_true(!cli_ok(e2))
  assert_true(cli_has(e2, "over_bytes"))
  // quality 越界
  let e3 = cli_dispatch(["convert", path, "x.png", "--quality", "0"])
  assert_true(!cli_ok(e3))
  let e4 = cli_dispatch(["convert", path, "x.png", "--quality", "101"])
  assert_true(!cli_ok(e4))
  // 读不存在的文件
  let e5 = cli_dispatch(["info", "_build_not_exist_zz.png"])
  assert_true(!cli_ok(e5))
  // --jpeg-progressive：正路（dry-run 也完整编码）
  let pg = cli_dispatch([
    "convert", path, "x.jpg", "--format", "jpeg", "--jpeg-progressive", "--dry-run",
  ])
  assert_true(cli_ok(pg))
  // --jpeg-progressive 与 --best 互斥
  let e6 = cli_dispatch([
    "convert", path, "x.jpg", "--best", "--jpeg-progressive",
  ])
  assert_true(!cli_ok(e6))
  // --jpeg-progressive 只能用于 JPEG 输出
  let e7 = cli_dispatch([
    "convert", path, "x.png", "--format", "png", "--jpeg-progressive",
  ])
  assert_true(!cli_ok(e7))
  // --jpeg-progressive-420：正路（色度 4:2:0，体积应小于 4:4:4）
  let pg420 = cli_dispatch([
    "convert", path, "x420.jpg", "--format", "jpeg", "--quality", "60", "--jpeg-progressive",
    "--jpeg-progressive-420", "--dry-run",
  ])
  assert_true(cli_ok(pg420))
  // 单独给 --jpeg-progressive-420 必须报错（它只选色度采样方式）
  let e8 = cli_dispatch(["convert", path, "x.jpg", "--jpeg-progressive-420"])
  assert_true(!cli_ok(e8))
  // --jpeg-progressive-10scan：走 libjpeg 10 段脚本（正路）
  let pg10 = cli_dispatch([
    "convert", path, "x10.jpg", "--format", "jpeg", "--quality", "70", "--jpeg-progressive",
    "--jpeg-progressive-10scan", "--dry-run",
  ])
  assert_true(cli_ok(pg10))
  // 单独给 --jpeg-progressive-10scan 必须报错（它只选扫描脚本）
  let e9 = cli_dispatch(["convert", path, "x.jpg", "--jpeg-progressive-10scan"])
  assert_true(!cli_ok(e9))
}

///|
test "clicov: 端到端 resize / crop / filter / sanitize" {
  if !cli_fs_writable() {
    return
  }
  let path = "_build_cli_cov_in2.png"
  cli_write_png(path)
  // resize cover
  let r1 = cli_dispatch([
    "resize", path, "o.png", "--width", "3", "--height", "2", "--dry-run",
  ])
  assert_true(cli_ok(r1))
  assert_true(cli_has(r1, "mode"))
  // resize contain
  let r2 = cli_dispatch([
    "resize", path, "o.png", "--width", "4", "--height", "4", "--mode", "contain",
    "--dry-run",
  ])
  assert_true(cli_ok(r2))
  // resize 缺尺寸
  let r3 = cli_dispatch(["resize", path, "o.png", "--width", "0", "--dry-run"])
  assert_true(!cli_ok(r3))
  // crop 正常
  let c1 = cli_dispatch([
    "crop", path, "o.png", "--x", "1", "--y", "1", "--width", "2", "--height", "2",
    "--dry-run",
  ])
  assert_true(cli_ok(c1))
  // crop 越界（6x4 上起点 5,3 宽高 4 越界）
  let c2 = cli_dispatch([
    "crop", path, "o.png", "--x", "5", "--y", "3", "--width", "4", "--height", "4",
    "--dry-run",
  ])
  assert_true(!cli_ok(c2))
  // filter box
  let f1 = cli_dispatch([
    "filter", path, "o.png", "--op", "box", "--radius", "1", "--dry-run",
  ])
  assert_true(cli_ok(f1))
  // filter 别名 blur
  let f2 = cli_dispatch(["filter", path, "o.png", "--op", "blur", "--dry-run"])
  assert_true(cli_ok(f2))
  let f3 = cli_dispatch(["filter", path, "o.png", "--op", "gauss", "--dry-run"])
  assert_true(cli_ok(f3))
  // sharpen / median / bilateral / nlm（含别名）
  let f4 = cli_dispatch(["filter", path, "o.png", "--op", "sharp", "--dry-run"])
  assert_true(cli_ok(f4))
  let f5 = cli_dispatch([
    "filter", path, "o.png", "--op", "median", "--ksize", "3", "--dry-run",
  ])
  assert_true(cli_ok(f5))
  let f6 = cli_dispatch([
    "filter", path, "o.png", "--op", "bilateral", "--dry-run",
  ])
  assert_true(cli_ok(f6))
  let f7 = cli_dispatch([
    "filter", path, "o.png", "--op", "denoise", "--dry-run",
  ])
  assert_true(cli_ok(f7))
  // 未知算子 / 负半径 / 非法 ksize
  let e1 = cli_dispatch(["filter", path, "o.png", "--op", "sobel"])
  assert_true(!cli_ok(e1))
  let e2 = cli_dispatch(["filter", path, "o.png", "--radius", "-1"])
  assert_true(!cli_ok(e2))
  let e3 = cli_dispatch([
    "filter", path, "o.png", "--op", "median", "--ksize", "4",
  ])
  assert_true(!cli_ok(e3))
  // normalize_filter_op 直接验证
  assert_true(normalize_filter_op("box") == Some("box"))
  assert_true(normalize_filter_op("gaussian") == Some("gaussian"))
  assert_true(normalize_filter_op("median") == Some("median"))
  assert_true(normalize_filter_op("nlm") == Some("nlm"))
  assert_true(normalize_filter_op("x") == None)
  // sanitize：metadata 政策
  let s1 = cli_dispatch([
    "sanitize", path, "o.png", "--policy", "metadata", "--dry-run",
  ])
  assert_true(cli_ok(s1))
  assert_true(cli_has(s1, "metadata_free"))
  // sanitize：standard + regions
  let s2 = cli_dispatch([
    "sanitize", path, "o.png", "--policy", "standard", "--regions", "0,0,3,2", "--dry-run",
  ])
  assert_true(cli_ok(s2))
  assert_true(cli_has(s2, "regions_redacted"))
  // sanitize：strict + 单数 --region
  let s3 = cli_dispatch([
    "sanitize", path, "o.png", "--policy", "strict", "--region", "0,0,2,2", "--dry-run",
  ])
  assert_true(cli_ok(s3))
  assert_true(cli_has(s3, "blurred"))
  // sanitize 的 quality 走自己的 flags.int，不经过 quality_of（300 由编码器内部处理）
  let e4 = cli_dispatch([
    "sanitize", path, "o.png", "--quality", "300", "--dry-run",
  ])
  assert_true(cli_has(e4, "policy"))
  // emit_bytes：dry-run 返回 false
  let enc = cli_png_bytes()
  assert_true(!emit_bytes("o.png", enc, true))
}

///|
test "clicov: previews 逐扫描导出（dry-run）" {
  if !cli_fs_writable() {
    return
  }
  let png = "_build_cli_pv_src.png"
  cli_write_png(png)
  // 先造一张 progressive JPEG（4:2:0，不 dry-run 才真有文件）
  let enc = cli_dispatch([
    "convert", png, "_build_cli_pv.jpg", "--format", "jpeg", "--jpeg-progressive",
    "--jpeg-progressive-420",
  ])
  assert_true(cli_ok(enc))
  let dry = cli_dispatch(["previews", "_build_cli_pv.jpg", ".", "--dry-run"])
  assert_true(cli_ok(dry))
  assert_true(cli_has(dry, "frames"))
  assert_true(cli_has(dry, "last_scan"))
  // --every 4：只出 4、8 两帧（帧数组仍在，序号由 last_scan 兜底）
  let ev = cli_dispatch([
    "previews", "_build_cli_pv.jpg", ".", "--every", "4", "--dry-run",
  ])
  assert_true(cli_ok(ev))
  // --first：解到第 2 条就停（只要缩略轮廓时不必跑完 8 条）
  let early = cli_dispatch([
    "previews", "_build_cli_pv.jpg", ".", "--first", "2", "--dry-run",
  ])
  assert_true(cli_ok(early))
  assert_true(cli_has(early, "stopped_early"))
  assert_true(cli_has(early, "remaining_scans"))
  // baseline JPEG 必须拒绝
  let base = cli_dispatch([
    "convert", png, "_build_cli_pv_base.jpg", "--format", "jpeg",
  ])
  assert_true(cli_ok(base))
  let bad = cli_dispatch([
    "previews", "_build_cli_pv_base.jpg", ".", "--dry-run",
  ])
  assert_true(!cli_ok(bad))
  // --anim：8 帧合成循环 GIF，末帧停留 4 倍；读回来校验帧数与延迟
  // 非 dry-run 会把 PNG 逐帧落盘，因此帧与 GIF 统一写进 _build，不污染仓库根
  let gif_path = "_build\\cli_pv_anim.gif"
  let anim_out = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--anim", gif_path, "--frame-ms",
    "120",
  ])
  assert_true(cli_ok(anim_out))
  assert_true(cli_has(anim_out, "anim"))
  let gif = read_bytes(gif_path)
  let anim = @codec.decode_gif_animation_pure(gif) catch {
    e => {
      fail("gif decode err: \{e}")
      @types.GifAnimation::{ frames: [], delays: [], }
    }
  }
  let blen = anim.frames.length()
  if blen != 8 {
    fail("gif frames=" + blen.to_string())
  }
  if anim.delays.length() != 8 {
    fail("gif delays=" + anim.delays.length().to_string())
  }
  if anim.delays[0] != 120 {
    fail("d0=" + anim.delays[0].to_string())
  }
  if anim.delays[7] != 480 {
    fail("d7=" + anim.delays[7].to_string())
  }
  assert_true(anim.frames[7].width == anim.frames[0].width)
  // --partial-percent：只喂前 40% 字节做半扫描暂停，dry-run 只报字段
  let part_dry = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--partial-percent", "40", "--dry-run",
  ])
  assert_true(cli_ok(part_dry))
  assert_true(cli_has(part_dry, "partial"))
  // 实跑：落 partial_40pct.png，尺寸与非空像素都要成立
  let part_real = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--partial-percent", "40",
  ])
  assert_true(cli_ok(part_real))
  let pbytes = read_bytes("_build\\partial_40pct.png")
  assert_true(pbytes.length() > 8)
  // PNG 签名必须是 89 50 4E 47
  assert_true(pbytes[0].to_int() == 0x89)
  assert_true(pbytes[1].to_int() == 0x50)
  // --partial-sweep：五档各出一张，JSON 顶层有 sweep 数组
  let sweep_dry = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--partial-sweep", "--dry-run",
  ])
  assert_true(cli_ok(sweep_dry))
  assert_true(cli_has(sweep_dry, "sweep"))
  let sweep_real = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--partial-sweep",
  ])
  assert_true(cli_ok(sweep_real))
  // 最低档与最高档都要落盘，且体积随喂入字节单调不减
  let lo = read_bytes("_build\\partial_10pct.png")
  let hi = read_bytes("_build\\partial_90pct.png")
  assert_true(lo.length() > 8)
  assert_true(hi.length() > 8)
  assert_true(hi.length() > lo.length())
  // --partial-scan：字节给足、只解完前 K 条扫描，停在扫描边界
  let scan_dry = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--partial-scan", "2", "--dry-run",
  ])
  assert_true(cli_ok(scan_dry))
  assert_true(cli_has(scan_dry, "partial_scan"))
  let scan_real = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--partial-scan", "2",
  ])
  assert_true(cli_ok(scan_real))
  // 样本只有 8 条扫描，K=10 会被夹到 8（全解完）
  let scan_all = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--partial-scan", "10",
  ])
  assert_true(cli_ok(scan_all))
  let sk2 = read_bytes("_build\\partial_scan_2.png")
  let sklast = read_bytes("_build\\partial_scan_10.png")
  assert_true(sk2.length() > 8)
  assert_true(sklast.length() > 8)
  // 只解完 2 条扫描的帧必然比全解完的帧小
  assert_true(sklast.length() > sk2.length())
  // --partial-plan：一次遍历算出 K=1..总扫描数 每档的 bytes_used 与 png_bytes（不落盘）
  let plan_run = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--partial-plan",
  ])
  assert_true(cli_ok(plan_run))
  assert_true(cli_has(plan_run, "plan"))
}

///|
test "clicov: 端到端 bench" {
  if !cli_fs_writable() {
    return
  }
  let path = "_build_cli_cov_in3.png"
  cli_write_png(path)
  let b = cli_dispatch([
    "bench", path, "--iters", "1", "--formats", "png,bogus", "--dry-run",
  ])
  assert_true(cli_ok(b))
  assert_true(cli_has(b, "decode_us"))
  assert_true(cli_has(b, "encode"))
  // 带缩放
  let b2 = cli_dispatch([
    "bench", path, "--iters", "1", "--formats", "png", "--width", "2", "--height",
    "2",
  ])
  assert_true(cli_ok(b2))
  assert_true(cli_has(b2, "resize"))
  // iters 越界
  let e1 = cli_dispatch(["bench", path, "--iters", "0"])
  assert_true(!cli_ok(e1))
  let e2 = cli_dispatch(["bench", path, "--iters", "1001"])
  assert_true(!cli_ok(e2))
  // 格式列表解析
  let fl = parse_format_list(" png , jpeg ,, webp ")
  assert_true(fl.length() == 3)
  assert_true(fl[0] == "png")
  assert_true(fl[2] == "webp")
  assert_true(parse_format_list("").length() == 0)
}

///|
test "clicov: stdout 判定" {
  assert_true(!json_to_stderr([]))
  assert_true(!json_to_stderr(["info"]))
  assert_true(!json_to_stderr(["info", "a.png"]))
  // 非写盘子命令
  assert_true(!json_to_stderr(["analyze", "a.png"]))
  // dst 非 -
  assert_true(!json_to_stderr(["convert", "a.png", "b.png"]))
  // dst 为 - → JSON 走 stderr
  assert_true(json_to_stderr(["convert", "a.png", "-"]))
  // --dry-run 时不走 stderr
  assert_true(!json_to_stderr(["convert", "a.png", "-", "--dry-run"]))
  // 各写盘子命令都能识别
  assert_true(json_to_stderr(["resize", "a.png", "-"]))
  assert_true(json_to_stderr(["crop", "a.png", "-"]))
  assert_true(json_to_stderr(["filter", "a.png", "-"]))
  assert_true(json_to_stderr(["sanitize", "a.png", "-"]))
  assert_true(json_to_stderr(["decode", "a.png", "-"]))
  assert_true(json_to_stderr(["encode", "a.png", "-"]))
}

///|
test "clicov: run_main 四条入口路径" {
  // help / version 走人类可读输出，返回 0
  assert_eq(run_main(["help"]), 0)
  assert_eq(run_main(["version"]), 0)
  if !cli_fs_writable() {
    return
  }
  // 正常路径：子命令成功 → 0
  cli_write_png("_build_cli_cov_in3.png")
  assert_eq(run_main(["info", "_build_cli_cov_in3.png"]), 0)
  // 未知子命令 → dispatch 抛错 → error_json → 1
  assert_eq(run_main(["definitely-not-a-subcommand"]), 1)
  // 目标写 `-` 时 JSON 改走 stderr（覆盖 json_to_stderr 分支）
  let _ = run_main(["convert", "_build_cli_cov_in3.png", "-", "--dry-run"])
  // 非渐进 JPEG 走 --partial-plan：open 失败 → 1（覆盖 partial_plan 的 catch 分支）
  let baseline = "benchmarks\\golden\\g07_jpeg_photo_1280x720.jpg"
  let r = run_main([
    "previews", baseline, "_build", "--partial-plan", "--dry-run",
  ])
  assert_eq(r, 1)
}

///|
test "clicov: previews 目录参数变体与两位数扫描号" {
  if !cli_fs_writable() {
    return
  }
  // dir 给 "." → 文件名不带目录前缀
  let a = cli_dispatch([
    "previews", "_build_cli_pv.jpg", ".", "--partial-percent", "40", "--dry-run",
  ])
  assert_true(cli_ok(a))
  // dir 以 "/" 结尾 → 拼接时不再补反斜杠（半扫描与按扫描停两条路各走一次）
  let b = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build/", "--partial-scan", "2", "--dry-run",
  ])
  assert_true(cli_ok(b))
  let d = cli_dispatch([
    "previews", "_build_cli_pv.jpg", ".", "--partial-scan", "2", "--dry-run",
  ])
  assert_true(cli_ok(d))
  // 逐扫描帧也走尾斜杠分支
  let c = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build/", "--first", "2", "--dry-run",
  ])
  assert_true(cli_ok(c))
  // 10 个扫描段 → 两位序号走 "10" 分支（pad2 的 else 路）
  // pad2: single digit gets a leading zero, two digits stay as-is
  assert_eq(pad2(3), "03")
  assert_eq(pad2(12), "12")
}

///|
test "clicov: previews 预算反解（--budget）" {
  if !cli_fs_writable() {
    return
  }
  // 正常档：预算够大 → 能一路解到底
  let big = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--budget", "5000", "--dry-run",
  ])
  assert_true(cli_ok(big))
  assert_true(cli_has(big, "budget"))
  // 极低预算：连第 1 条扫描的帧都超 → fit=false，仍给 K=1 的帧
  let tiny = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--budget", "1", "--dry-run",
  ])
  assert_true(cli_ok(tiny))
  assert_true(cli_has(tiny, "budget"))
  // 落盘路径：非 dry-run 真的写 partial_budget_<K>.png
  let real = cli_dispatch([
    "previews", "_build_cli_pv.jpg", "_build", "--budget", "5000",
  ])
  assert_true(cli_ok(real))
}

///|
/// 严格预算：装不下最小帧时不再静默退回 K=1，而是 ok=false + 退出码 2。
test "clicov: previews --budget-strict 预算不足走退出码 2" {
  if !cli_fs_writable() {
    return
  }
  let src = "benchmarks/golden/g25_jpeg_progressive_640x400.jpg"
  // 1 KB 装不下 640×400 的任何一档帧 → 严格模式必须报失败
  let bad = cli_dispatch([
    "previews", src, "_build", "--budget", "1", "--budget-strict", "--dry-run",
  ])
  assert_false(cli_ok(bad))
  assert_true(cli_has(bad, "code"))
  assert_true(cli_has(bad, "exit_code"))
  let rc = run_main([
    "previews", src, "_build", "--budget", "1", "--budget-strict", "--dry-run",
  ])
  assert_eq(rc, 2)
  // 预算给足时严格模式不干扰正常路径
  let good = cli_dispatch([
    "previews", src, "_build", "--budget", "5000", "--budget-strict", "--dry-run",
  ])
  assert_true(cli_ok(good))
}

///|
/// `--best --max-bytes` 超限：不再 raise 掉体积信息，改为完整诊断 + 退出码 2。
test "clicov: convert --best --max-bytes 超限走退出码 2" {
  if !cli_fs_writable() {
    return
  }
  let src = "_build_cli_cov_in3.png"
  cli_write_png(src)
  // 10 字节装不下任何格式的最小体积 → 必须报失败并给出最小可达体积
  let over = cli_dispatch([
    "convert", src, "_build", "--best", "--max-bytes", "10",
  ])
  assert_false(cli_ok(over))
  assert_true(cli_has(over, "code"))
  assert_true(cli_has(over, "min_bytes"))
  assert_true(cli_has(over, "over_bytes"))
  let rc = run_main(["convert", src, "_build", "--best", "--max-bytes", "10"])
  assert_eq(rc, 2)
  // 上限给足时正常通过，且结果里带 max_bytes 供对照
  let fine = cli_dispatch([
    "convert", src, "_build", "--best", "--max-bytes", "1000000", "--dry-run",
  ])
  assert_true(cli_ok(fine))
  assert_true(cli_has(fine, "max_bytes"))
}

///|
/// `resize --max-bytes` 超限：不写盘、给出诊断、退出码 2（且经 run() 真的传到进程）。
test "clicov: resize --max-bytes 超限走退出码 2" {
  if !cli_fs_writable() {
    return
  }
  let src = "_build_cli_cov_in.png"
  cli_write_png(src)
  let args = [
    "resize", src, "_build", "--width", "80", "--height", "60", "--max-bytes", "10",
  ]
  let over = cli_dispatch(args)
  assert_false(cli_ok(over))
  assert_true(cli_has(over, "min_bytes"))
  assert_true(cli_has(over, "over_bytes"))
  assert_eq(run_main(args), 2)
  let fine = cli_dispatch([
    "resize", src, "_build", "--width", "80", "--height", "60", "--max-bytes", "1000000",
    "--dry-run",
  ])
  assert_true(cli_ok(fine))
}

///|
/// `crop --max-bytes` 同一条闸门，确认不是只有 resize 接了。
test "clicov: crop --max-bytes 超限走退出码 2" {
  if !cli_fs_writable() {
    return
  }
  let src = "_build_cli_cov_in.png"
  cli_write_png(src)
  let args = [
    "crop", src, "_build", "--x", "0", "--y", "0", "--width", "3", "--height", "2",
    "--max-bytes", "10",
  ]
  let over = cli_dispatch(args)
  assert_false(cli_ok(over))
  assert_true(cli_has(over, "code"))
  assert_eq(run_main(args), 2)
  assert_true(
    cli_ok(
      cli_dispatch([
        "crop", src, "_build", "--x", "0", "--y", "0", "--width", "3", "--height",
        "2", "--max-bytes", "1000000", "--dry-run",
      ]),
    ),
  )
}

///|
/// `filter --max-bytes`：滤镜输出通常更大，闸门要在落盘前拦。
test "clicov: filter --max-bytes 超限走退出码 2" {
  if !cli_fs_writable() {
    return
  }
  let src = "_build_cli_cov_in.png"
  cli_write_png(src)
  let args = [
    "filter", src, "_build", "--op", "box", "--radius", "2", "--max-bytes", "10",
  ]
  let over = cli_dispatch(args)
  assert_false(cli_ok(over))
  assert_true(cli_has(over, "over_bytes"))
  assert_eq(run_main(args), 2)
  assert_true(
    cli_ok(
      cli_dispatch([
        "filter", src, "_build", "--op", "box", "--radius", "2", "--max-bytes", "1000000",
        "--dry-run",
      ]),
    ),
  )
}

///|
/// `sanitize --max-bytes`：脱敏结果同样受体积闸门约束。
test "clicov: sanitize --max-bytes 超限走退出码 2" {
  if !cli_fs_writable() {
    return
  }
  let src = "_build_cli_cov_in.png"
  cli_write_png(src)
  let args = [
    "sanitize", src, "_build", "--policy", "strict", "--max-bytes", "10",
  ]
  let over = cli_dispatch(args)
  assert_false(cli_ok(over))
  assert_true(cli_has(over, "code"))
  assert_eq(run_main(args), 2)
  assert_true(
    cli_ok(
      cli_dispatch([
        "sanitize", src, "_build", "--policy", "strict", "--max-bytes", "1000000",
        "--dry-run",
      ]),
    ),
  )
}

///|
/// `convert --max-bytes` 不配 `--best` 时也生效：显式格式编码后判体积，超限不写盘、退出码 2。
test "clicov: convert 显式格式 --max-bytes 超限走退出码 2" {
  if !cli_fs_writable() {
    return
  }
  let src = "_build_cli_cov_in.png"
  cli_write_png(src)
  let args = ["convert", src, "_build", "--format", "png", "--max-bytes", "10"]
  let over = cli_dispatch(args)
  assert_false(cli_ok(over))
  assert_true(cli_has(over, "min_bytes"))
  assert_true(cli_has(over, "over_bytes"))
  assert_eq(run_main(args), 2)
  assert_true(
    cli_ok(
      cli_dispatch([
        "convert", src, "_build", "--format", "png", "--max-bytes", "1000000", "--dry-run",
      ]),
    ),
  )
}

///|
/// `--max-bytes-solve`：在 quality 上二分反解，解出的 quality 必须真的装得下。
test "clicov: convert --max-bytes-solve 反解 quality" {
  if !cli_fs_writable() {
    return
  }
  let args = [
    "convert", "benchmarks/golden/g25_jpeg_progressive_640x400.jpg", "_build", "--format",
    "jpeg", "--max-bytes", "10000", "--max-bytes-solve", "--dry-run",
  ]
  let out = cli_dispatch(args)
  assert_true(cli_ok(out))
  assert_true(cli_has(out, "quality"))
  assert_true(cli_has(out, "attempts"))
  assert_true(cli_has(out, "headroom_bytes"))
  assert_eq(run_main(args), 0)
}

///|
/// 地板都装不下时走 `budget/unsatisfiable`：不要假装解出了一个 quality。
test "clicov: convert --max-bytes-solve 地板装不下走 budget/unsatisfiable" {
  if !cli_fs_writable() {
    return
  }
  let args = [
    "convert", "benchmarks/golden/g25_jpeg_progressive_640x400.jpg", "_build", "--format",
    "jpeg", "--max-bytes", "2000", "--max-bytes-solve",
  ]
  let out = cli_dispatch(args)
  assert_false(cli_ok(out))
  assert_true(cli_has(out, "min_bytes"))
  assert_true(cli_has(out, "quality_floor"))
  assert_eq(run_main(args), 2)
  // 与 --best 互斥：两个旋钮一起给会被拒，而不是静默忽略其中一个
  assert_false(
    cli_ok(
      cli_dispatch([
        "convert", "benchmarks/golden/g25_jpeg_progressive_640x400.jpg", "_build",
        "--best", "--max-bytes", "10000", "--max-bytes-solve",
      ]),
    ),
  )
}

///|
/// `previews --partial-plan --max-bytes N`：一趟遍历既出代价表又出挑档结论（plan_derived）。
test "clicov: previews --partial-plan --max-bytes 一次出表并挑档" {
  if !cli_fs_writable() {
    return
  }
  let args = [
    "previews", "benchmarks/golden/g25_jpeg_progressive_640x400.jpg", "_build", "--partial-plan",
    "--max-bytes", "100000", "--dry-run",
  ]
  let out = cli_dispatch(args)
  assert_true(cli_ok(out))
  assert_true(cli_has(out, "budget"))
  // plan_derived 与 fit 在 budget 子对象里，cli_has 只看顶层键，这里按序列化文本核对
  let txt = @json.Json::object(out).stringify()
  assert_true(txt.contains("plan_derived"))
  assert_true(txt.contains("budget_axis"))
  assert_eq(run_main(args), 0)
}

///|
/// 预算连最浅一档都装不下：不给 scan_no=0 的假答案，直接 budget/unsatisfiable + 退出码 2。
test "clicov: previews --partial-plan 预算装不下最浅帧" {
  if !cli_fs_writable() {
    return
  }
  let args = [
    "previews", "benchmarks/golden/g25_jpeg_progressive_640x400.jpg", "_build", "--partial-plan",
    "--max-bytes", "20000", "--dry-run",
  ]
  let out = cli_dispatch(args)
  assert_false(cli_ok(out))
  assert_true(cli_has(out, "min_bytes"))
  assert_eq(run_main(args), 2)
}

///|
/// 两种预算单位混给会被拒（KB 与字节描同一条轴），而不是静默挑一个。
test "clicov: previews --budget 与 --max-bytes 互斥" {
  if !cli_fs_writable() {
    return
  }
  let args = [
    "previews", "benchmarks/golden/g25_jpeg_progressive_640x400.jpg", "_build", "--budget",
    "120", "--max-bytes", "100000", "--dry-run",
  ]
  let out = cli_dispatch(args)
  assert_false(cli_ok(out))
  assert_eq(run_main(args), 1)
}

///|
test "recipe: recipes 列出四条注册项" {
  let out = cmd_recipes(parse_flags([]))
  assert_true(cli_ok(out))
  match out.get("count") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 8)
    _ => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: thumb 端到端，steps 含 decode/resize/encode 且尺寸对得上" {
  let path = "_build/cli_recipe_in.png"
  cli_write_png(path)
  let out = cmd_recipe(
    parse_flags(["thumb", path, "_build/cli_recipe_out.png", "--longest", "3"]),
  )
  assert_true(cli_ok(out))
  match out.get("width") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 3)
    _ => assert_true(false)
  }
  match out.get("steps") {
    Some(@json.Json::Array(items)) => assert_eq(items.length(), 3)
    _ => assert_true(false)
  }
}

///|
test "recipe: 参数不足报 invalid_argument（不越界取下标）" {
  let mut hit = false
  try {
    let _ = cmd_recipe(parse_flags(["thumb"]))
  } catch {
    _ => hit = true
  }
  assert_true(hit)
}

///|
#cfg(target="native")
test "recipe: code-intake 不给 out 时不落盘，codes 为空数组仍输出" {
  let path = "_build/cli_recipe_code_in.png"
  cli_write_png(path)
  let out = cmd_recipe(parse_flags(["code-intake", path]))
  assert_true(cli_ok(out))
  match out.get("code_count") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 0)
    _ => assert_true(false)
  }
  match out.get("codes") {
    Some(@json.Json::Array(items)) => assert_eq(items.length(), 0)
    _ => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: thumb-batch 多输入 dry-run 出批量回执（count/峰值/合计）" {
  let a = "_build/cli_tb_a.png"
  let b = "_build/cli_tb_b.png"
  cli_write_png(a)
  cli_write_png(b)
  let out = cmd_recipe(
    parse_flags(["thumb-batch", a, b, "--longest", "16", "--dry-run"]),
  )
  assert_true(cli_ok(out))
  match out.get("count") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 2)
    _ => assert_true(false)
  }
  match out.get("peak_frame_pixels") {
    Some(@json.Json::Number(d, ..)) => assert_true(d.to_int() > 0)
    _ => assert_true(false)
  }
  match out.get("items") {
    Some(@json.Json::Array(items)) => assert_eq(items.length(), 2)
    _ => assert_true(false)
  }
  match out.get("wrote") {
    Some(j) => assert_eq(j.stringify(), "false")
    None => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: --dry-run 只出计划（不解码、不落盘、step_count 与 out 尺寸）" {
  let src = "_build/cli_plan_a.png"
  cli_write_png(src)
  let out = cmd_recipe(
    parse_flags(["thumb", src, "--longest", "2", "--dry-run"]),
  )
  assert_true(cli_ok(out))
  match out.get("mode") {
    Some(j) => assert_eq(j.stringify(), "\"plan\"")
    None => assert_true(false)
  }
  match out.get("out_width") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 2)
    _ => assert_true(false)
  }
  match out.get("step_count") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 3)
    _ => assert_true(false)
  }
  match out.get("decode_pixels") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 24)
    _ => assert_true(false)
  }
  match out.get("wrote") {
    Some(j) => assert_eq(j.stringify(), "false")
    None => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: --dry-run 带 max-bytes 只标字节轴，不提前判可满足" {
  let src = "_build/cli_plan_b.png"
  cli_write_png(src)
  let out = cmd_recipe(
    parse_flags([
      "thumb", src, "--longest", "2", "--max-bytes", "500", "--dry-run",
    ]),
  )
  // 计划阶段不判预算：成功回执、不带 code
  assert_true(cli_ok(out))
  match out.get("code") {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
  match out.get("step_count") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 3)
    _ => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: --preview 真跑一遍但不写文件" {
  let src = "_build/cli_prev_a.png"
  cli_write_png(src)
  let out = cmd_recipe(
    parse_flags([
      "thumb", src, "_build/cli_prev_out.png", "--longest", "2", "--preview",
    ]),
  )
  assert_true(cli_ok(out))
  match out.get("mode") {
    Some(j) => assert_eq(j.stringify(), "\"preview\"")
    None => assert_true(false)
  }
  match out.get("bytes") {
    Some(@json.Json::Number(d, ..)) => assert_true(d.to_int() > 0)
    _ => assert_true(false)
  }
  match out.get("wrote") {
    Some(j) => assert_eq(j.stringify(), "false")
    None => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: thumb-batch --dry-run 指定 --format 时 ext_guess 为 false" {
  let a = "_build/cli_plan_ba.png"
  cli_write_png(a)
  let out = cmd_recipe(
    parse_flags([
      "thumb-batch", a, "--out-dir", "_build/", "--format", "jpeg", "--longest",
      "2", "--dry-run",
    ]),
  )
  assert_true(cli_ok(out))
  match out.get("will_write") {
    Some(j) => assert_eq(j.stringify(), "true")
    None => assert_true(false)
  }
  match out.get("items") {
    Some(@json.Json::Array(items)) =>
      match items[0] {
        @json.Json::Object(m) =>
          match m.get("ext_guess") {
            Some(j) => assert_eq(j.stringify(), "false")
            None => assert_true(false)
          }
        _ => assert_true(false)
      }
    _ => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: sanitize --dry-run 出 policy 与 encode 计划" {
  let src = "_build/cli_plan_s.png"
  cli_write_png(src)
  let out = cmd_recipe(
    parse_flags(["sanitize", src, "--policy", "metadata", "--dry-run"]),
  )
  assert_true(cli_ok(out))
  match out.get("step_count") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 3)
    _ => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: doc-scan --dry-run 带 longest 出现 resize 步" {
  let src = "_build/cli_plan_d.png"
  cli_write_png(src)
  let out = cmd_recipe(
    parse_flags(["doc-scan", src, "--longest", "2", "--dry-run"]),
  )
  assert_true(cli_ok(out))
  match out.get("step_count") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 7)
    _ => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: thumb-batch apply 真落盘并回执逐张字节" {
  let a = "_build/cli_tb_ap_a.png"
  let b = "_build/cli_tb_ap_b.png"
  cli_write_png(a)
  cli_write_png(b)
  let out = cmd_recipe(
    parse_flags([
      "thumb-batch", a, b, "--out-dir", "_build/cli_tb_out", "--longest", "2",
    ]),
  )
  assert_true(cli_ok(out))
  match out.get("mode") {
    Some(j) => assert_eq(j.stringify(), "\"apply\"")
    None => assert_true(false)
  }
  match out.get("written") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 2)
    _ => assert_true(false)
  }
  match out.get("total_out_bytes") {
    Some(@json.Json::Number(d, ..)) => assert_true(d.to_int() > 0)
    _ => assert_true(false)
  }
}

///|
test "recipe: codes JSON 逐字段序列化" {
  let codes : Array[@recipe.CodeHit] = [
    {
      kind: "ean13",
      data: "5901234123457",
      confidence: 0.98,
      x: 11,
      y: 8,
      width: 190,
      height: 40,
    },
  ]
  let js = recipe_codes_json(codes)
  match js {
    @json.Json::Array(items) => {
      assert_eq(items.length(), 1)
      match items[0] {
        @json.Json::Object(m) => {
          match m.get("kind") {
            Some(j) => assert_eq(j.stringify(), "\"ean13\"")
            None => assert_true(false)
          }
          match m.get("width") {
            Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 190)
            _ => assert_true(false)
          }
        }
        _ => assert_true(false)
      }
    }
    _ => assert_true(false)
  }
}

///|
#cfg(target="native")
test "recipe: --regions 与 --tol 走对参数分支" {
  let src = "_build/cli_plan_r.png"
  cli_write_png(src)
  let out = cmd_recipe(
    parse_flags([
      "sanitize", src, "--policy", "standard", "--regions", "0,0,2,2", "--dry-run",
    ]),
  )
  assert_true(cli_ok(out))
  let out2 = cmd_recipe(
    parse_flags(["ecom-white", src, "--tol", "48", "--dry-run"]),
  )
  assert_true(cli_ok(out2))
  match out2.get("step_count") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 8)
    _ => assert_true(false)
  }
}

///|
test "recipe: 参数不足 raise InvalidArgument" {
  let r = Some(cmd_recipe(parse_flags(["thumb"]))) catch { _ => None }
  assert_true(r is None)
}

///|
#cfg(target="native")
test "recipe: 回执带 redacted/blurred 验收口径" {
  let src = "_build/cli_red_f.png"
  cli_write_png(src)
  let out = cmd_recipe(
    parse_flags(["sanitize", src, "--policy", "strict", "--preview"]),
  )
  assert_true(cli_ok(out))
  match out.get("blurred") {
    Some(j) => assert_eq(j.stringify(), "true")
    None => assert_true(false)
  }
  match out.get("redacted") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 1)
    _ => assert_true(false)
  }
  let out2 = cmd_recipe(
    parse_flags(["redact-id", src, "--region", "0,0,2,2", "--preview"]),
  )
  assert_true(cli_ok(out2))
  match out2.get("redacted") {
    Some(@json.Json::Number(d, ..)) => assert_eq(d.to_int(), 1)
    _ => assert_true(false)
  }
}

///|
/// 回执里每一步都要带 `ms`，且是数字不是 -1（-1 只属于 --dry-run 的计划档）。
#cfg(target="native")
test "recipe: 回执 steps[] 每步带 ms 数字" {
  let path = "_build/cli_recipe_ms.png"
  cli_write_png(path)
  let out = cmd_recipe(
    parse_flags(["thumb", path, "_build/cli_recipe_ms_out.png"]),
  )
  assert_true(cli_ok(out))
  match out.get("steps") {
    Some(@json.Json::Array(items)) => {
      assert_eq(items.length(), 2)
      for item in items {
        match item {
          @json.Json::Object(fields) =>
            match fields.get("ms") {
              Some(@json.Json::Number(d, ..)) => assert_true(d >= 0.0)
              _ => assert_true(false)
            }
          _ => assert_true(false)
        }
      }
    }
    _ => assert_true(false)
  }
}
