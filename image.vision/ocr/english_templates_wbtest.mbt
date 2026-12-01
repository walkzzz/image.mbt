// S30 白盒：内建 5×7 字库、渲染器、模板集合。
//
// 这里的核心断言是「36 类两两点阵不同」——旧实现里 `0/O`、`1/I`、`2/Z`、`4/A`、`5/S`
// 共用同一形状，天生不可区分；字库改独立之后这条才立得住。

///|
fn eot_key(rows : Array[Int32]) -> String {
  let mut k = ""
  for r in rows {
    k = k + r.to_string() + ";"
  }
  k
}

///|
test "eot: 字库 36 类全部有独立点阵" {
  assert_true(glyph_count() == 36)
  let seen : Map[String, Bool] = Map([])
  let mut n = 0
  for code in 48..<58 {
    match code.to_char() {
      Some(ch) =>
        match glyph_rows(ch) {
          Some(rows) => {
            seen[eot_key(rows)] = true
            n += 1
          }
          None => assert_true(false)
        }
      None => assert_true(false)
    }
  }
  for code in 65..<91 {
    match code.to_char() {
      Some(ch) =>
        match glyph_rows(ch) {
          Some(rows) => {
            seen[eot_key(rows)] = true
            n += 1
          }
          None => assert_true(false)
        }
      None => assert_true(false)
    }
  }
  assert_true(n == 36)
  assert_true(seen.length() == 36)
  // 点阵形状是 5 bit，越界 bit 会露馅
  match glyph_rows('A') {
    Some(rows) => {
      assert_true(rows.length() == 7)
      for r in rows {
        assert_true(r >= 0 && r < 32)
      }
    }
    None => assert_true(false)
  }
  // 小写折叠到大写：'a' 与 'A' 同一份点阵
  match (glyph_rows('a'), glyph_rows('A')) {
    (Some(a), Some(u)) => assert_true(eot_key(a) == eot_key(u))
    _ => assert_true(false)
  }
  // 库外字符拒绝建模板
  assert_true(!glyph_known('Ω'))
  assert_true(!glyph_known(' '))
  assert_true(glyph_known('z'))
}

///|
test "eot: render_glyph 的尺寸与墨迹包围盒" {
  match render_glyph('A', scale=3, margin=4) {
    Some(img) => {
      // (5 + 2*4) * 3 = 39 宽，(7 + 2*4) * 3 = 45 高
      assert_true(img.width == 39)
      assert_true(img.height == 45)
      assert_true(img.channels == 1)
      let (bx, by, bw, bh) = glyph_ink_box(img)
      // 圆点渲染（半径 0.9 单元）比实心方块多探出 0.4*s：左/上边界从 12 进到 11，
      // 宽高从 15×21 扩到 17×23（小字号下仍远小于 39×45 的画布）
      assert_true(bx == 11 && by == 11)
      assert_true(bw == 17 && bh == 23)
    }
    None => assert_true(false)
  }
  // 库外字符不给图
  match render_glyph('~', scale=2, margin=0) {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
}

///|
test "eot: 模板集合覆盖 36 类 × 3 倍率" {
  let tmpl = generate_english_templates()
  assert_true(tmpl.length() == 108)
  let labels : Map[String, Bool] = Map([])
  for t in tmpl {
    let (label, features) = t
    labels[label] = true
    assert_true(features.length() == 64)
    let mut sum = 0.0
    for v in features {
      sum += v
    }
    assert_true(sum > 0.0)
  }
  assert_true(labels.length() == 36)
  // 区分大小写时小写各占一个标签（字库仍折叠到大写）
  let cs = generate_english_templates(case_sensitive=true)
  assert_true(cs.length() == 186)
}

///|
test "eot: 不同字符的模板特征互不相同" {
  let tmpl = generate_english_templates(scales=[4])
  let uniq : Map[String, Bool] = Map([])
  for t in tmpl {
    let (_label, f) = t
    let mut k = ""
    for v in f {
      k = k + v.to_string() + ","
    }
    uniq[k] = true
  }
  assert_true(uniq.length() == 36)
}
