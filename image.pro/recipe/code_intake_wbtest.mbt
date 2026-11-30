///|
/// code-intake 白盒测试：真 EAN-13 位图命中、无码图零命中、注册表入口可达。

///|
/// 标准 EAN-13 编码表（L / G / R 与首位奇偶模式），与 `image.codec/barcode` 解码表同源，
/// 这里自带一份最小编码器，才能造出「真的能解」的图，而不是随便涂几条黑纹。
let rp_ean_l : Array[Array[Int32]] = [
  [0, 0, 0, 1, 1, 0, 1],
  [0, 0, 1, 1, 0, 0, 1],
  [0, 0, 1, 0, 0, 1, 1],
  [0, 1, 1, 1, 1, 0, 1],
  [0, 1, 0, 0, 0, 1, 1],
  [0, 1, 1, 0, 0, 0, 1],
  [0, 1, 0, 1, 1, 1, 1],
  [0, 1, 1, 1, 0, 1, 1],
  [0, 1, 1, 0, 1, 1, 1],
  [0, 0, 0, 1, 0, 1, 1],
]

///|
let rp_ean_g : Array[Array[Int32]] = [
  [0, 1, 0, 0, 1, 1, 1],
  [0, 1, 1, 0, 0, 1, 1],
  [0, 0, 1, 1, 0, 1, 1],
  [0, 1, 0, 0, 0, 0, 1],
  [0, 0, 1, 1, 1, 0, 1],
  [0, 1, 1, 1, 0, 0, 1],
  [0, 0, 0, 0, 1, 0, 1],
  [0, 0, 1, 0, 0, 0, 1],
  [0, 0, 0, 1, 0, 0, 1],
  [0, 0, 1, 0, 1, 1, 1],
]

///|
let rp_ean_r : Array[Array[Int32]] = [
  [1, 1, 1, 0, 0, 1, 0],
  [1, 1, 0, 0, 1, 1, 0],
  [1, 1, 0, 1, 1, 0, 0],
  [1, 0, 0, 0, 0, 1, 0],
  [1, 0, 1, 1, 1, 0, 0],
  [1, 0, 0, 1, 1, 1, 0],
  [1, 0, 1, 0, 0, 0, 0],
  [1, 0, 0, 0, 1, 0, 0],
  [1, 0, 0, 1, 0, 0, 0],
  [1, 1, 1, 0, 1, 0, 0],
]

///|
let rp_ean_parity : Array[Array[Int32]] = [
  [0, 0, 0, 0, 0, 0],
  [0, 0, 1, 0, 1, 1],
  [0, 0, 1, 1, 0, 1],
  [0, 0, 1, 1, 1, 0],
  [0, 1, 0, 0, 1, 1],
  [0, 1, 1, 0, 0, 1],
  [0, 1, 1, 1, 0, 0],
  [0, 1, 0, 1, 0, 1],
  [0, 1, 0, 1, 1, 0],
  [0, 1, 1, 0, 1, 0],
]

///|
/// 按 EAN-13 规则渲染位图：11 模块静区 + 95 模块码 + 7 模块静区，模块宽 2px，条高 40 行。
fn rp_ean13_img() -> @types.Image {
  let digits = "5901234123457"
  let bits : Array[Int32] = []
  for _ in 0..<11 {
    bits.push(0)
  }
  bits.push(1)
  bits.push(0)
  bits.push(1)
  let first = digits[0].to_int() - '0'.to_int()
  for i in 1..<7 {
    let d = digits[i].to_int() - '0'.to_int()
    let code = if rp_ean_parity[first][i - 1] == 1 {
      rp_ean_g[d]
    } else {
      rp_ean_l[d]
    }
    for k in 0..<7 {
      bits.push(code[k])
    }
  }
  for b in [0, 1, 0, 1, 0] {
    bits.push(b)
  }
  for i in 7..<13 {
    let d = digits[i].to_int() - '0'.to_int()
    let code = rp_ean_r[d]
    for k in 0..<7 {
      bits.push(code[k])
    }
  }
  bits.push(1)
  bits.push(0)
  bits.push(1)
  for _ in 0..<7 {
    bits.push(0)
  }
  // 模块宽 1px：`decode_ean13_from_binary` 的起始符检测按 1px 模块硬编码，
  // 放大图（mw>=2）的像素序列里不存在相邻 `1,0,1`，见 known-gaps 的 barcode 条目。
  let mw = 1
  let w = bits.length() * mw
  let h = 60
  let data : Array[Byte] = Array::make(w * h, b'\xFF')
  for y in 10..<50 {
    for i in 0..<bits.length() {
      if bits[i] == 1 {
        for dx in 0..<mw {
          data[y * w + i * mw + dx] = b'\x00'
        }
      }
    }
  }
  { width: w, height: h, channels: 1, data: Bytes::from_array(data), }
}

///|
fn rp_opts() -> RecipeOpts {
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
test "recipe/code-intake: 真 EAN-13 图解出 5901234123457" {
  let src = @lib.encode_png(rp_ean13_img())
  let r = run_recipe("code-intake", src, rp_opts())
  assert_eq(r.recipe, "code-intake")
  assert_true(r.codes.length() >= 1)
  let first = r.codes[0]
  assert_eq(first.kind, "ean13")
  assert_eq(first.data, "5901234123457")
  assert_true(first.confidence > 0.9)
  // 结构化 Recipe 不改像素：图尺寸一致、bytes 原样返回
  assert_eq(r.image.width, 113)
  assert_eq(r.image.height, 60)
  assert_eq(r.bytes.length(), src.length())
  // 最后一步是 scan，note 带命中数
  let last = r.steps[r.steps.length() - 1]
  assert_eq(last.name, "scan")
  assert_eq(last.note, "hits=\{r.codes.length()}")
}

///|
test "recipe/code-intake: 无码渐变图零命中，scan 步仍记录" {
  let src = @lib.encode_png(rp_grad(32, 32, 3))
  let r = run_recipe("code-intake", src, rp_opts())
  assert_eq(r.codes.length(), 0)
  assert_eq(r.steps[r.steps.length() - 1].note, "hits=0")
}

///|
test "recipe/code-intake: 五种码型短名映射齐全" {
  assert_eq(barcode_kind_name(@barcode.BarcodeType::Ean13), "ean13")
  assert_eq(barcode_kind_name(@barcode.BarcodeType::UpcA), "upca")
  assert_eq(barcode_kind_name(@barcode.BarcodeType::Code128), "code128")
  assert_eq(barcode_kind_name(@barcode.BarcodeType::QrCode), "qrcode")
  assert_eq(barcode_kind_name(@barcode.BarcodeType::Unknown), "unknown")
}

///|
test "recipe/code-intake: 空图抛 ImageError 而不是静默返回空数组" {
  let bad : @types.Image = {
    width: 0,
    height: 0,
    channels: 1,
    data: Bytes::from_array([]),
  }
  let mut hit = false
  try {
    let _ = scan_codes(bad)
  } catch {
    _ => hit = true
  }
  assert_true(hit)
}
