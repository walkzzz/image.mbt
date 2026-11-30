///|
/// # sanitize Recipe
///
/// 一次调用解决"这张图能发给别人吗"：
/// 1. 元数据：解码后重编码，EXIF/GPS/XMP/ICC/内嵌缩略图都不会进入新容器；
/// 2. 已知区域打码（用户给坐标，不猜测人脸）：块均值替换，保留构图但不可读；
/// 3. 保守模糊：整图 box blur，用于"宁可不可用也别泄露"的场合。
///
/// 三档 policy：
/// - `metadata`：只做 1；
/// - `standard`：1 + 2（给了区域才打码，没给就退化成 metadata）；
/// - `strict`：1 + 2 + 3。

///|
pub struct Region {
  x : Int32
  y : Int32
  w : Int32
  h : Int32
}

///|
pub fn Region::to_string(self : Region) -> String {
  "\{self.x},\{self.y},\{self.w},\{self.h}"
}

///|
/// 解析 `"x,y,w,h"`；非法输入返回 None，由调用方决定报错还是忽略。
pub fn parse_region(s : String) -> Region? {
  let parts = s.split(",")
  let nums : Array[Int32] = []
  for p in parts {
    let t = p.trim()
    if t.length() == 0 {
      return None
    }
    let v = @string.parse_int(t) catch { _ => return None }
    nums.push(v)
  }
  if nums.length() != 4 {
    return None
  }
  Some({ x: nums[0], y: nums[1], w: nums[2], h: nums[3], })
}

///|
/// 解析 `"x,y,w,h;x,y,w,h"` 这种批量写法。
pub fn parse_regions(s : String) -> Array[Region] raise @types.ImageError {
  let out : Array[Region] = []
  for seg in s.split(";") {
    let t = seg.trim()
    if t.length() == 0 {
      continue
    }
    match parse_region(t.to_owned()) {
      Some(r) => out.push(r)
      None =>
        raise @types.ImageError::Process(
          @types.ErrorCode::InvalidArgument,
          "区域格式应为 x,y,w,h（收到: \{t}）",
        )
    }
  }
  out
}

///|
/// 元数据签名：出现在输出容器里就说明没剥干净。
fn metadata_signatures() -> Array[String] {
  [
    "Exif", "GPS", "XMP", "ICC_PROFILE", "Photoshop 3.0", "<x:xmpmeta", "Thumbnail",
  ]
}

///|
/// 返回命中的签名（空数组 = 干净）。
pub fn metadata_hits(data : Bytes) -> Array[String] {
  let hits : Array[String] = []
  for sig in metadata_signatures() {
    if contains_ascii(data, sig) {
      hits.push(sig)
    }
  }
  hits
}
