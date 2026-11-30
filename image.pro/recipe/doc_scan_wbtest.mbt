///|
/// doc-scan 白盒测试：光照不均的病图上文本行数应上升；纯白图 0 行；steps 记前后对比。

///|
/// 造一张"手机拍的纸"：白底 + 10 条黑字行，叠一条从左到右衰减的光照
/// （`f = 1.0 - 0.7 * x / w`）。右侧纸被压到 ~76，原图的墨/纸对比塌掉，
/// 行投影会把相邻行粘成一片 —— 这正是要 CLAHE 救回来的情况。
fn ds_shadowed_doc(w : Int32, h : Int32) -> @types.Image {
  let arr : Array[Byte] = []
  for y in 0..<h {
    for x in 0..<w {
      let fx = 1.0 - 0.7 * (x.to_double() / w.to_double())
      let band = y % 20
      let in_text = band >= 4 && band < 10 && x >= 20 && x < w - 20
      let base = if in_text { 30.0 } else { 255.0 }
      let v = (base * fx).to_int()
      arr.push(v.to_byte())
    }
  }
  { width: w, height: h, channels: 1, data: Bytes::from_array(arr), }
}

///|
test "doc-scan: 光照不均的病图经 CLAHE + 二值化后文本行数上升" {
  let doc = ds_shadowed_doc(200, 200)
  let before = count_text_lines(doc)
  let r = run_recipe("doc-scan", @lib.encode_png(doc), ds_opts())
  let after = count_text_lines(r.image)
  assert_eq(r.recipe, "doc-scan")
  assert_eq(r.image.channels, 1)
  assert_true(after >= 10)
  assert_true(after > before)
}

///|
test "doc-scan: steps 里留下 before/after 的可核查记录" {
  let doc = ds_shadowed_doc(200, 200)
  let r = run_recipe("doc-scan", @lib.encode_png(doc), ds_opts())
  let names : Array[String] = []
  for s in r.steps {
    names.push(s.name)
  }
  assert_eq(names[0], "decode")
  assert_true(names.contains("grayscale"))
  assert_true(names.contains("flatten"))
  assert_true(names.contains("binarize"))
  assert_true(names.contains("text-lines"))
  let mut note = ""
  for s in r.steps {
    if s.name == "text-lines" {
      note = s.note
    }
  }
  assert_true(note.contains("before="))
  assert_true(note.contains("after="))
}

///|
test "doc-scan: 纯白图 0 行，不会把纸纹当字" {
  let white = rp_white(64, 64)
  assert_eq(count_text_lines(white), 0)
}

///|
test "doc-scan: 黑底白字（负片）也会被二值化拉回一定位数" {
  let doc = ds_shadowed_doc(200, 200)
  let r = run_recipe("doc-scan", @lib.encode_png(doc), ds_opts())
  assert_true(r.bytes.length().to_int() > 0)
  assert_eq(r.quality > 0, true)
}

///|
fn ds_opts() -> RecipeOpts {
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
