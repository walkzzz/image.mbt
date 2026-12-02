///|
/// `bench_real.mbt` 里的 helper 是 bench 闭包的基础设施，闭包本身不进覆盖率统计；
/// 这个文件用普通 test 把 helper 拉进覆盖率，顺便保证基准构造没偷偷坏掉。
test "make_gradient_shape" {
  let img = make_gradient(64, 32)
  inspect(img.width, content="64")
  inspect(img.height, content="32")
  inspect(img.channels, content="3")
  inspect(img.data.length(), content="6144")
  inspect(img.data[0].to_int(), content="0")
  inspect(img.data[64 * 3 + 1].to_int(), content="1")
}

///|
test "png_roundtrip_dims" {
  let img = make_gradient(64, 32)
  inspect(png_roundtrip(img), content="96")
}

///|
test "codec_len_helpers_positive" {
  let img = make_gradient(32, 32)
  inspect(jpeg_len(img) > 0, content="true")
  inspect(gif_len(img) > 0, content="true")
  inspect(qoi_len(img) > 0, content="true")
  inspect(webp_len(img) > 0, content="true")
}

///|
test "auto_dims_reads_png" {
  let img = make_gradient(16, 8)
  inspect(auto_dims(@lib.encode_png(img)), content="24")
  // 坏字节走 -1 分支，bench 闭包靠它兜底而不是抛。
  let bad : Array[Byte] = [b'n', b'o', b'p']
  inspect(auto_dims(Bytes::from_array(bad)), content="-1")
}
