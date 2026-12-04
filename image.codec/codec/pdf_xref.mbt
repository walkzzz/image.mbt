///|
/// 交叉引用条目：PDF 的「权威对象表」。
/// `XFree` = 该对象号已释放（增量更新里被删掉）；`XOff` = 在文件某偏移处；
/// `XStm` = 压缩在某个对象流（`/Type /ObjStm`）里，`{ (stm, idx) }` 中 idx 是流内序号。
priv enum PdfXRefEntry {
  XFree
  XOff(Int32)
  XStm(Int32)
}

///|
/// 找到最后一个 `startxref` 并解出交叉引用区偏移；没有则返回 -1。
fn pdf_xref_start(data : Bytes) -> Int32 {
  let n = data.length()
  let mut pos = n - 9
  while pos >= 0 {
    if pdf_word_at(data, pos, "startxref") {
      let (v, _) = pdf_parse_number(data, pdf_skip(data, pos + 9))
      if v > 0.0 && v.to_int() < n {
        return v.to_int()
      }
      return -1
    }
    pos = pos - 1
  }
  -1
}

///|
/// 大端定长字段取值（`/W` 描述的列）。宽 0 表示该列缺省，取 `def`。
fn pdf_xref_field(buf : Bytes, pos : Int32, w : Int32, def : Int32) -> Int32 {
  if w <= 0 {
    return def
  }
  let mut v = 0
  for i in 0..<w {
    let idx = pos + i
    if idx >= 0 && idx < buf.length() {
      v = (v << 8) | buf[idx].to_int()
    } else {
      v = v << 8
    }
  }
  v
}

///|
/// xref 流 / 对象流这类「结构流」的解码：Flate / ASCII85 / ASCIIHex / LZW / RunLength，
/// 并支持 `/Predictor 12`（xref 流最常见的 PNG Up 预测）。
fn pdf_xref_stream_bytes(d : Map[String, PdfObj], raw : Bytes) -> Bytes {
  let filters = pdf_filter_names(d)
  let mut payload = raw
  for i in 0..<filters.length() {
    let f = filters[i]
    let parms = pdf_parms_at(d, i)
    if f == "FlateDecode" || f == "Fl" {
      payload = @util.zlib_inflate(payload) catch { _ => payload }
      let pred = pdf_dict_int(parms, "Predictor")
      let cols = pdf_dict_int(parms, "Columns")
      if pred >= 10 && cols > 0 {
        payload = pdf_png_unpredict(payload, cols, 1, 8)
      }
    } else if f == "ASCII85Decode" || f == "A85" {
      payload = pdf_ascii85_decode(payload)
    } else if f == "ASCIIHexDecode" || f == "AHx" {
      payload = pdf_asciihex_decode(payload)
    } else if f == "LZWDecode" || f == "LZW" {
      let early = pdf_dict_int(parms, "EarlyChange")
      payload = pdf_lzw_decode(payload, if early >= 0 { early } else { 1 })
    } else if f == "RunLengthDecode" || f == "RL" {
      payload = pdf_runlength_decode(payload)
    }
  }
  payload
}

///|
/// xref 流条目：按 `/W` 三列切行，`/Index` 给 (起始号, 个数) 对。
fn pdf_xref_stream_entries(
  d : Map[String, PdfObj],
  buf : Bytes,
) -> Array[(Int32, PdfXRefEntry)] {
  let out : Array[(Int32, PdfXRefEntry)] = []
  let w : Array[PdfObj] = match d.get("W") {
    Some(PdfArr(a)) => a
    _ => return out
  }
  if w.length() < 3 {
    return out
  }
  let w0 = pdf_dbl_of(w[0]).to_int()
  let w1 = pdf_dbl_of(w[1]).to_int()
  let w2 = pdf_dbl_of(w[2]).to_int()
  let row = w0 + w1 + w2
  if row <= 0 || w1 <= 0 {
    return out
  }
  let idx : Array[(Int32, Int32)] = []
  match d.get("Index") {
    Some(PdfArr(a)) =>
      for i in 0..<(a.length() / 2) {
        idx.push(
          (pdf_dbl_of(a[i * 2]).to_int(), pdf_dbl_of(a[i * 2 + 1]).to_int()),
        )
      }
    _ => {
      let size = pdf_dict_int(d, "Size")
      idx.push((0, if size > 0 { size } else { 0 }))
    }
  }
  let mut pos = 0
  for pair in idx {
    for k in 0..<pair.1 {
      if pos + row > buf.length() {
        return out
      }
      let t = pdf_xref_field(buf, pos, w0, 1)
      let f2 = pdf_xref_field(buf, pos + w0, w1, 0)
      // 第三列是流内序号（type 2 用），这里整条对象流一次展开，用不上
      ignore(pdf_xref_field(buf, pos + w0 + w1, w2, 0))
      let id = pair.0 + k
      if t == 0 {
        out.push((id, XFree))
      } else if t == 1 {
        out.push((id, XOff(f2)))
      } else if t == 2 {
        out.push((id, XStm(f2)))
      }
      pos = pos + row
    }
  }
  out
}

///|
/// 解析位于 `off` 的一个交叉引用区（经典表或 xref 流），返回条目与 trailer 字典。
/// 混合文件（`/XRefStm`）由调用方再补一次。
fn pdf_xref_section(
  data : Bytes,
  off : Int32,
) -> (Array[(Int32, PdfXRefEntry)], Map[String, PdfObj]) {
  let n = data.length()
  if off < 0 || off >= n {
    return ([], Map([]))
  }
  let head = pdf_skip(data, off)
  if pdf_word_at(data, head, "xref") {
    let out : Array[(Int32, PdfXRefEntry)] = []
    let mut pos = pdf_skip(data, head + 4)
    while pos < n && !pdf_word_at(data, pos, "trailer") {
      let (s, p1) = pdf_parse_number(data, pos)
      let (c, p2) = pdf_parse_number(data, pdf_skip(data, p1))
      let start = s.to_int()
      let count = c.to_int()
      if count <= 0 || count > 1000000 || start < 0 {
        break
      }
      let mut q = pdf_skip(data, p2)
      for i in 0..<count {
        if q >= n {
          break
        }
        let (o, q1) = pdf_parse_number(data, q)
        let (_, q2) = pdf_parse_number(data, pdf_skip(data, q1))
        let r = pdf_skip(data, q2)
        let kind = if r < n { data[r].to_int() } else { 110 }
        if kind == 102 {
          out.push((start + i, XFree))
        } else {
          out.push((start + i, XOff(o.to_int())))
        }
        // 一行的剩余部分（"n\r\n" / "f\n"，也容忍 19 字节的紧凑写法）
        let mut e = if r < n { r + 1 } else { r }
        while e < n && data[e].to_int() != 10 {
          e = e + 1
        }
        q = pdf_skip(data, if e < n { e + 1 } else { e })
      }
      pos = q
    }
    let mut t : Map[String, PdfObj] = Map([])
    if pdf_word_at(data, pos, "trailer") {
      match pdf_parse_item_safe(data, pdf_skip(data, pos + 7), 0) {
        Some((PdfDict(dd), _)) => t = dd
        _ => ()
      }
    }
    return (out, t)
  }
  // 交叉引用流：`off` 指向 `<id> <gen> obj`
  let lim = if off + 64 < n { off + 64 } else { n }
  let mut h = off
  let mut objw = -1
  while h < lim {
    if pdf_word_at(data, h, "obj") {
      objw = h
      break
    }
    h = h + 1
  }
  if objw < 0 {
    return ([], Map([]))
  }
  let body = pdf_skip(data, objw + 3)
  match pdf_parse_item_safe(data, body, 0) {
    Some((PdfDict(dd), next)) => {
      let p = pdf_skip(data, next)
      if !pdf_word_at(data, p, "stream") {
        return ([], dd)
      }
      let mut start = p + 6
      if start < n && data[start].to_int() == 13 {
        start = start + 1
      }
      if start < n && data[start].to_int() == 10 {
        start = start + 1
      }
      let len = pdf_dict_int(dd, "Length")
      let end = if len >= 0 && start + len <= n {
        start + len
      } else {
        pdf_find_endstream(data, start)
      }
      let plain = pdf_xref_stream_bytes(dd, data[start:end].to_owned())
      (pdf_xref_stream_entries(dd, plain), dd)
    }
    Some((PdfStream(dd, payload), _)) => {
      let plain = pdf_xref_stream_bytes(dd, payload)
      (pdf_xref_stream_entries(dd, plain), dd)
    }
    _ => ([], Map([]))
  }
}

///|
/// 走 `startxref → /Prev` 链，得到「新覆盖旧」的权威条目表与最新 trailer。
/// `/XRefStm`（混合引用文件）与本段同优先级：表里的偏移优先，流里补压缩对象。
fn pdf_xref_chain(
  data : Bytes,
) -> (Map[Int32, PdfXRefEntry], Map[String, PdfObj]) {
  let entries : Map[Int32, PdfXRefEntry] = Map([])
  let mut trailer : Map[String, PdfObj] = Map([])
  let mut off = pdf_xref_start(data)
  let seen : Array[Int32] = []
  let mut depth = 0
  while off >= 0 && depth < 64 {
    if seen.contains(off) {
      break
    }
    seen.push(off)
    depth = depth + 1
    let (es, t) = pdf_xref_section(data, off)
    for pair in es {
      if !entries.contains(pair.0) {
        entries.set(pair.0, pair.1)
      }
    }
    if trailer.length() == 0 {
      trailer = t
    } else {
      for pair in t {
        if !trailer.contains(pair.0) {
          trailer.set(pair.0, pair.1)
        }
      }
    }
    match t.get("XRefStm") {
      Some(PdfNum(v)) => {
        let (es2, _) = pdf_xref_section(data, v.to_int())
        for pair in es2 {
          if !entries.contains(pair.0) {
            entries.set(pair.0, pair.1)
          }
        }
      }
      _ => ()
    }
    off = match t.get("Prev") {
      Some(PdfNum(v)) => v.to_int()
      _ => -1
    }
  }
  (entries, trailer)
}

///|
/// 供加密层取「最新 trailer」：增量更新文件里旧 trailer 不该被读到。
fn pdf_xref_latest_trailer(data : Bytes) -> Map[String, PdfObj] {
  let (_, t) = pdf_xref_chain(data)
  t
}

///|
/// 同上，另外把「流载荷起点」带出来（非流对象给 -1），供后面按间接 `/Length` 重新切。
fn pdf_xref_load_at2(
  data : Bytes,
  off : Int32,
  want : Int32,
) -> (PdfObj, Int32, Int32)? {
  let n = data.length()
  if off < 0 || off >= n {
    return None
  }
  let (id, p1) = pdf_parse_number(data, pdf_skip(data, off))
  if id.to_int() != want {
    return None
  }
  let (gen, p2) = pdf_parse_number(data, pdf_skip(data, p1))
  let q = pdf_skip(data, p2)
  if !pdf_word_at(data, q, "obj") {
    return None
  }
  match pdf_parse_item_safe(data, pdf_skip(data, q + 3), 0) {
    Some((obj, next)) => Some(pdf_wrap_stream_at(data, obj, next, gen.to_int()))
    None => None
  }
}

///|
/// 同上，并把流载荷起点返回（非流对象返回 -1）。
fn pdf_wrap_stream_pos(
  data : Bytes,
  obj : PdfObj,
  next : Int32,
) -> (PdfObj, Int32) {
  let (o, p, _) = pdf_wrap_stream_at(data, obj, next, 0)
  (o, p)
}

///|
/// 同 `pdf_wrap_stream_pos`，另把对象头里的代（generation）带出来，供解密派生对象密钥。
fn pdf_wrap_stream_at(
  data : Bytes,
  obj : PdfObj,
  next : Int32,
  gen : Int32,
) -> (PdfObj, Int32, Int32) {
  let n = data.length()
  let p = pdf_skip(data, next)
  if !pdf_word_at(data, p, "stream") {
    return (obj, -1, gen)
  }
  let mut start = p + 6
  if start < n && data[start].to_int() == 13 {
    start = start + 1
  }
  if start < n && data[start].to_int() == 10 {
    start = start + 1
  }
  let dd = pdf_dict_of(obj)
  let len = pdf_dict_int(dd, "Length")
  let end = if len >= 0 && start + len <= n {
    start + len
  } else {
    pdf_find_endstream(data, start)
  }
  (PdfStream(dd, data[start:end].to_owned()), start, gen)
}

///|
/// 间接 `/Length`（`/Length 12 0 R`）兜底：扫描时还不知道 12 号对象的值，只能先按 `endstream` 切；
/// 全部对象到位后按真实长度重切一次。载荷里恰好含 `endstream` 字节的流靠这一步才不会截断。
fn pdf_resolve_lengths(
  data : Bytes,
  objs : Map[Int32, PdfObj],
  pstarts : Map[Int32, Int32],
) -> Unit {
  let n = data.length()
  for pair in pstarts {
    if pair.1 < 0 {
      continue
    }
    let (dd, cur) = match objs.get(pair.0) {
      Some(PdfStream(d0, p0)) => (d0, p0)
      _ => continue
    }
    let target = match dd.get("Length") {
      Some(PdfRef(r)) => r
      _ => continue
    }
    let len = match objs.get(target) {
      Some(PdfNum(v)) => v.to_int()
      _ => -1
    }
    if len < 0 || pair.1 + len > n {
      continue
    }
    let fresh = data[pair.1:pair.1 + len].to_owned()
    if fresh.length() != cur.length() {
      objs.set(pair.0, PdfStream(dd, fresh))
    }
  }
}

///|
/// 用权威表修正全文扫描的结果：释放的删掉，扫描漏掉的按偏移补读。
fn pdf_xref_apply(
  data : Bytes,
  objs : Map[Int32, PdfObj],
  order : Array[Int32],
  entries : Map[Int32, PdfXRefEntry],
  pstarts : Map[Int32, Int32],
  gens : Map[Int32, Int32],
  freed : Map[Int32, PdfObj],
) -> Unit {
  for pair in entries {
    match pair.1 {
      XFree =>
        match objs.get(pair.0) {
          // 先摘下来但留底：真被活对象引用时还能捡回来，见 pdf_xref_prune_freed
          Some(o) => {
            freed.set(pair.0, o)
            objs.remove(pair.0)
          }
          None => ()
        }
      XOff(off) =>
        if !objs.contains(pair.0) {
          match pdf_xref_load_at2(data, off, pair.0) {
            Some((o, pstart, gen)) => {
              objs.set(pair.0, o)
              gens.set(pair.0, gen)
              if pstart >= 0 {
                pstarts.set(pair.0, pstart)
              }
              order.push(pair.0)
            }
            None => ()
          }
        }
      XStm(_) => ()
    }
  }
}

///|
/// 展开对象流：`/N` 个对象、表头 `/First` 字节。容器对象已在解密之后，这里读到的是明文。
/// 只有权威表里指向本流的对象才写回——旧的、已被新版本覆盖的对象不能复活。
fn pdf_xref_expand_objstm(
  objs : Map[Int32, PdfObj],
  order : Array[Int32],
  entries : Map[Int32, PdfXRefEntry],
  gens : Map[Int32, Int32],
) -> Unit {
  let stms : Array[Int32] = []
  for pair in entries {
    match pair.1 {
      XStm(stm) => if !stms.contains(stm) { stms.push(stm) }
      _ => ()
    }
  }
  for stm in stms {
    let (dd, payload) = match objs.get(stm) {
      Some(PdfStream(d0, p0)) => (d0, p0)
      _ => continue
    }
    let count = pdf_dict_int(dd, "N")
    let first = pdf_dict_int(dd, "First")
    if count <= 0 || first <= 0 || first > payload.length() {
      continue
    }
    let body = pdf_xref_stream_bytes(dd, payload)
    // 表头：`num1 off1 num2 off2 …`；即 `pair[0]` = 对象号、`pair[1]` = 相对 First 的偏移
    let nums : Array[(Int32, Int32)] = []
    let mut pos = 0
    for _ in 0..<count {
      let (a, p1) = pdf_parse_number(body, pos)
      let (b, p2) = pdf_parse_number(body, pdf_skip(body, p1))
      nums.push((a.to_int(), b.to_int()))
      pos = pdf_skip(body, p2)
      if pos >= body.length() || pos >= first {
        break
      }
    }
    for k in 0..<nums.length() {
      let id = nums[k].0
      // 权威表说这个号应该在本流（或表里没提到）才落地
      let ok = if entries.contains(id) {
        match entries.get(id) {
          Some(XStm(s)) => s == stm
          _ => false
        }
      } else {
        true
      }
      if !ok {
        continue
      }
      let at = first + nums[k].1
      if at < 0 || at >= body.length() {
        continue
      }
      match pdf_parse_item_safe(body, at, 0) {
        Some((o, _)) => {
          objs.set(id, o)
          // 压缩对象按规范恒为第 0 代
          gens.set(id, 0)
          order.push(id)
        }
        None => ()
      }
    }
  }
}

///|
/// 被 xref 标成 free 又被活对象引用的对象：坏文件里并不少见（增量更新删了对象却忘了改页树）。
/// 完全按「已删除」处理会静默少页，全按「还在」处理又会让真正的增量删除失效。
/// 折中：只有**被活对象引用**时才把留底的那份捡回来，没人引用就老老实实删掉。
fn pdf_xref_prune_freed(
  objs : Map[Int32, PdfObj],
  freed : Map[Int32, PdfObj],
) -> Unit {
  if freed.length() == 0 {
    return
  }
  for pair in freed {
    let mut used = false
    for live in objs {
      if pdf_obj_refers_to(live.1, pair.0, 0) {
        used = true
      }
    }
    if used {
      objs.set(pair.0, pair.1)
    }
  }
}

///|
/// 深度遍历一个对象里的所有引用，判断有没有指向 `id`。
fn pdf_obj_refers_to(obj : PdfObj, id : Int32, depth : Int32) -> Bool {
  if depth > 32 {
    return false
  }
  match obj {
    PdfRef(r) => r == id
    PdfArr(a) => {
      for item in a {
        if pdf_obj_refers_to(item, id, depth + 1) {
          return true
        }
      }
      false
    }
    PdfDict(d) | PdfStream(d, _) => {
      for kv in d {
        if pdf_obj_refers_to(kv.1, id, depth + 1) {
          return true
        }
      }
      false
    }
    _ => false
  }
}
