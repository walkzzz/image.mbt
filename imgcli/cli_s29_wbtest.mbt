// S29 白盒：`quality` 与 `vision` 两条 CLI 子命令的端到端回执。

///|
#cfg(target="native")
fn s29_solid(w : Int32, h : Int32, v : Int32) -> @types.Image {
  let d : Array[Byte] = []
  for _ in 0..<(w * h) {
    d.push(v.to_byte())
  }
  @types.Image::{
    width: w,
    height: h,
    channels: 1,
    data: Bytes::from_array(d),
  }
}

///|
#cfg(target="native")
fn s29_write(img : @types.Image, path : String) -> Unit {
  let bytes = encode_image(img, @types.ImageFormat::Png, 0) catch {
    _ => Bytes::from_array([])
  }
  write_bytes(path, bytes) catch {
    _ => ()
  }
}

///|
#cfg(target="native")
test "cli-s29: quality 回执三件齐全" {
  let ref_img = cli_tmp_img(8, 8)
  let ref_p = "_build/s29_ref.png"
  let cand_p = "_build/s29_cand.png"
  s29_write(ref_img, ref_p)
  // 变暗一格：PSNR 掉下来但结构还在
  let dim = @types.Image::{
    width: 8,
    height: 8,
    channels: 3,
    data: Bytes::from_array(
      ref_img.data.to_array().map(b => (b.to_int() / 2).to_byte()),
    ),
  }
  s29_write(dim, cand_p)
  let out = cli_dispatch(["quality", ref_p, cand_p])
  assert_true(cli_ok(out))
  assert_true(cli_has(out, "psnr"))
  assert_true(cli_has(out, "ssim_windowed"))
  assert_true(cli_has(out, "volume_ratio"))
  assert_true(cli_has(out, "verdict"))
  assert_true(cli_has(out, "line"))
  match out.get("verdict") {
    Some(j) => assert_true(j.stringify().contains("fail"))
    None => assert_true(false)
  }
}

///|
#cfg(target="native")
test "cli-s29: quality 同图 pass 且阈值可覆盖" {
  let p = "_build/s29_same.png"
  s29_write(cli_tmp_img(6, 4), p)
  let out = cli_dispatch(["quality", p, p])
  assert_true(cli_ok(out))
  match out.get("pass") {
    Some(j) => assert_true(j.stringify() == "true")
    None => assert_true(false)
  }
  let loose = cli_dispatch([
    "quality", p, p, "--min-psnr", "10", "--min-ssim", "0.5",
  ])
  assert_true(cli_ok(loose))
}

///|
#cfg(target="native")
test "cli-s29: vision gray 输出单通道" {
  let src = "_build/s29_vsrc.png"
  let dst = "_build/s29_vdst.png"
  s29_write(cli_tmp_img(8, 6), src)
  let out = cli_dispatch(["vision", src, dst, "--op", "gray"])
  assert_true(cli_ok(out))
  match out.get("channels") {
    Some(j) => assert_true(j.stringify().has_prefix("1"))
    None => assert_true(false)
  }
}

///|
#cfg(target="native")
test "cli-s29: vision otsu 在单通道上跑通" {
  let src = "_build/s29_otsu.png"
  let dst = "_build/s29_otsu_out.png"
  s29_write(s29_solid(16, 16, 200), src)
  let out = cli_dispatch(["vision", src, dst, "--op", "otsu"])
  assert_true(cli_ok(out))
  assert_true(cli_has(out, "bytes"))
}

///|
#cfg(target="native")
test "cli-s29: vision 未知 op 报 InvalidArgument" {
  let src = "_build/s29_bad.png"
  s29_write(cli_tmp_img(4, 4), src)
  let out = dispatch(["vision", src, "_build/s29_bad_out.png", "--op", "nope"]) catch {
    e =>
      match e {
        @types.ImageError::Process(code, msg) =>
          (
            {
              "ok": jbool(false),
              "code": jstr(code.to_string()),
              "message": jstr(msg),
            } : Out)
        _ => usage()
      }
  }
  assert_true(!cli_ok(out))
  match out.get("code") {
    Some(j) => assert_true(j.stringify().contains("invalid_argument"))
    None => assert_true(false)
  }
}
