///|
/// # code-intake：把图里的条码 / 二维码解成结构化记录
///
/// 与另外三条 Recipe 不同的是它**不改像素**：`RecipeResult.bytes` 原样返回输入字节，
/// `codes` 才是产物。这样 CLI / MCP / wasm 三个出口拿到的是同一份记录，
/// 不需要各自再调一次 `image.codec/barcode`。

///|
/// 一条命中记录。`kind` 用短名（`ean13` / `upca` / `code128` / `qrcode` / `unknown`），
/// 而不是枚举，方便直接落 JSON。
pub(all) struct CodeHit {
  kind : String
  data : String
  confidence : Double
  x : Int32
  y : Int32
  width : Int32
  height : Int32
}

///|
fn barcode_kind_name(t : @barcode.BarcodeType) -> String {
  match t {
    @barcode.BarcodeType::Ean13 => "ean13"
    @barcode.BarcodeType::UpcA => "upca"
    @barcode.BarcodeType::Code128 => "code128"
    @barcode.BarcodeType::QrCode => "qrcode"
    @barcode.BarcodeType::Unknown => "unknown"
    @barcode.BarcodeType::.. => "unknown"
  }
}

///|
/// 解码后的图 → 结构化记录。顺序沿用 `decode_barcode` 的返回顺序（不重排、不去重）：
/// 同图多个码全部保留，调用方按坐标自行判定主次。
pub fn scan_codes(img : @types.Image) -> Array[CodeHit] raise @types.ImageError {
  let found = @barcode.decode_barcode(img) catch {
    e => raise @types.image_error_from_load(e)
  }
  let out : Array[CodeHit] = []
  for r in found {
    out.push({
      kind: barcode_kind_name(r.barcode_type),
      data: r.data,
      confidence: r.confidence,
      x: r.x,
      y: r.y,
      width: r.width,
      height: r.height,
    })
  }
  out
}

///|
/// Recipe 入口：解码 → 扫描 → 记步。不做编码，也不吃 `RecipeOpts` 的任何字段。
fn recipe_code_intake(
  data : Bytes,
  opts : RecipeOpts,
) -> RecipeResult raise @types.ImageError {
  ignore(opts)
  let steps : Array[StepRec] = []
  let img = step_decode(data, steps)
  let codes = scan_codes(img)
  steps.push({
    name: "scan",
    note: "hits=\{codes.length()}",
    width: img.width,
    height: img.height,
    bytes: -1,
    ms: seg_ms(),
  })
  {
    recipe: "code-intake",
    image: img,
    bytes: data,
    format: @lib.detect_format(data),
    steps,
    quality: 0,
    redacted: 0,
    blurred: false,
    codes,
  }
}
