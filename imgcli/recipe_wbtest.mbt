///|
test "parse_region 解析与拒绝" {
  let r = parse_region("10,20,30,40")
  inspect(r is Some(_), content="true")
  match r {
    Some(v) => inspect(v.to_string(), content="10,20,30,40")
    None => inspect("none", content="none")
  }
  inspect(parse_region("1,2,3") is None, content="true")
  inspect(parse_region("1,2,x,4") is None, content="true")
}

///|
test "metadata_hits 命中签名" {
  let dirty : Bytes = b"\xff\xe1Exif\x00\x00GPSLatitude"
  inspect(metadata_hits(dirty).length(), content="2")
  let clean : Bytes = b"\x89PNG\r\n\x1a\n"
  inspect(metadata_hits(clean).length(), content="0")
}
