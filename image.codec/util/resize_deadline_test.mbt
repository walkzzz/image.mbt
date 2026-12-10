///|
/// `resize` 的让出点（0.1.99 / S42）：最近邻与双线性两个分支都要在行边界命中
/// 已取消的 deadline，不能整幅算完才判一次。

///|
fn rs42_img() -> @types.Image {
  let data : Array[Byte] = []
  for i in 0..<(8 * 8 * 3) {
    data.push((i * 7).to_byte())
  }
  @types.Image::{
    width: 8,
    height: 8,
    channels: 3,
    data: Bytes::from_array(data),
  }
}

///|
test "S42: resize 最近邻命中 deadline" {
  let d = @types.Deadline::new(0)
  d.cancel()
  try {
    let _ = @util.resize_pure(
      rs42_img(),
      16,
      16,
      filter=@types.ResizeFilter::PointSample,
      deadline=Some(d),
    )
    fail("最近邻分支没有让出点")
  } catch {
    @types.LoadError::DecodeFailed(m) => assert_true(m.contains("cancelled"))
    e => fail("期望 cancelled，实得 \{e}")
  }
}

///|
test "S42: resize 双线性命中 deadline" {
  let d = @types.Deadline::new(0)
  d.cancel()
  try {
    let _ = @util.resize_pure(rs42_img(), 16, 16, deadline=Some(d))
    fail("双线性分支没有让出点")
  } catch {
    @types.LoadError::DecodeFailed(m) => assert_true(m.contains("cancelled"))
    e => fail("期望 cancelled，实得 \{e}")
  }
}

///|
test "S42: resize deadline=None 与不传逐字节相同" {
  let a = @util.resize_pure(rs42_img(), 5, 3)
  let b = @util.resize_pure(rs42_img(), 5, 3, deadline=None)
  assert_true(a.data == b.data)
}
