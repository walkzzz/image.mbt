///|
/// `vision` — 文档侧预处理入口（同尺寸，输出不吃缩放）。
///
/// 五个 op 全走 `image.vision/ocr` 与 `image.process/color` 的既有实现，CLI 只做
/// 「多通道先转灰度 → 按 op 分发 → 落盘」三件事。加这条是为了让 vision 侧的
/// 处理管道也能被 `imgtool quality` 同一口径点评（S29 golden 用它）。
fn cmd_vision(flags : Flags) -> Out raise @types.ImageError {
  let src = flags.positional[0]
  let dst = flags.positional[1]
  let input = src_bytes(src)
  let img = @lib.decode_with_limits(input, limits_of(flags))
  let op = flags.str("op", "otsu")
  let gray = if img.channels >= 3 {
    @color.to_grayscale(img) catch {
      e => raise @types.image_error_from_load(e)
    }
  } else {
    img
  }
  let block = flags.int("block", 15)
  let kappa = flags.dbl("kappa", 0.5)
  let out = match op {
    "gray" => gray
    "otsu" =>
      @ocr.otsu_threshold(gray) catch {
        e => raise @types.image_error_from_load(e)
      }
    "sauvola" =>
      @ocr.sauvola_threshold(gray, window_size=block, k=kappa) catch {
        e => raise @types.image_error_from_load(e)
      }
    "shadow" =>
      @ocr.shadow_removal(gray, kernel_size=block) catch {
        e => raise @types.image_error_from_load(e)
      }
    "normalize" =>
      @ocr.background_normalization(gray, kernel_size=block) catch {
        e => raise @types.image_error_from_load(e)
      }
    _ =>
      raise @types.ImageError::Process(
        @types.ErrorCode::InvalidArgument,
        "未知 --op: \{op}（可用 gray/otsu/sauvola/shadow/normalize）",
      )
  }
  let fmt = out_format(flags, dst, writable_format_of(input))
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
    "op": jstr(op),
    "block": jnum(block),
    "channels": jnum(out.channels),
    "width": jnum(out.width),
    "height": jnum(out.height),
    "format": jstr(format_name(fmt)),
    "bytes": jnum(data.length().to_int()),
    "dry_run": jbool(dry),
    "wrote": jbool(!dry),
    "to_stdout": jbool(to_stdout),
  })
}
