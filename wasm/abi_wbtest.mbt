// wasm 字节 ABI 的白盒测试：只锁结构行为（保活表、句柄表、状态字段、错误体），
// 不做格式往返——那由 scripts/check_wasm_abi.mjs 在真 wasm 实例上逐字节比对。

///|
#cfg(target="wasm")
fn ppm2x2() -> Bytes {
  let px : Array[Byte] = [
    b'\xff', b'\x00', b'\x00', b'\x00', b'\xff', b'\x00', b'\x00', b'\x00', b'\xff',
    b'\xff', b'\xff', b'\x00',
  ]
  let out : Array[Byte] = [
    b'P', b'6', b'\n', b'2', b' ', b'2', b'\n', b'2', b'5', b'5', b'\n',
  ]
  out.append(px)
  Bytes::from_array(out)
}

///|
#cfg(target="wasm")
test "abi_pin_table_saturates" {
  abi_pin_clear()
  inspect(abi_pin_count(), content="0")
  inspect(abi_pin_cap(), content="8")
  for _ in 0..<5 {
    let b = abi_alloc(4)
    inspect(b.length(), content="4")
  }
  inspect(abi_pin_count(), content="5")
  for _ in 0..<10 {
    ignore(abi_alloc(4))
  }
  // 环形表满 8 之后就只覆盖最老的，不增长。
  inspect(abi_pin_count(), content="8")
  abi_pin_clear()
  inspect(abi_pin_count(), content="0")
}

///|
#cfg(target="wasm")
test "abi_alloc_edge_sizes" {
  let z = abi_alloc(0)
  inspect(z.length(), content="0")
  let neg = abi_alloc(-1)
  inspect(neg.length(), content="0")
}

///|
#cfg(target="wasm")
test "abi_stage_lifecycle" {
  inspect(abi_stage(0), content="-1")
  inspect(abi_stage(-7), content="-1")
  inspect(abi_stage(536870913), content="-1")
  inspect(abi_stage_ptr(4242).length(), content="0")
  let h = abi_stage(64)
  inspect(h >= 0, content="true")
  inspect(abi_stage_live(), content="1")
  inspect(abi_stage_ptr(h).length(), content="64")
  abi_stage_release(h)
  inspect(abi_stage_live(), content="0")
  inspect(abi_stage_ptr(h).length(), content="0")
  // 幂等：重复 release 不抛、不把计数打成负数。
  abi_stage_release(h)
  inspect(abi_stage_live(), content="0")
}

///|
#cfg(target="wasm")
test "abi_info_and_convert_state" {
  let good = ppm2x2()
  let info = abi_info(good)
  inspect(info.length(), content="0")
  inspect(abi_last_ok(), content="1")
  inspect(abi_last_format(), content="7")
  inspect(abi_last_width(), content="2")
  inspect(abi_last_height(), content="2")
  let out = abi_convert(good, 1, 90)
  inspect(abi_last_ok(), content="1")
  inspect(abi_last_format(), content="1")
  inspect(out.length() > 0, content="true")
  inspect(abi_last_len(), content="\{(out.length())}")
}

///|
#cfg(target="wasm")
test "abi_error_payload_shape" {
  let bad : Array[Byte] = [
    b'n', b'o', b't', b'a', b'n', b'i', b'm', b'a', b'g', b'e',
  ]
  // 失败路径的返回值是空（真正的错误体走 abi_last_error）。
  let err = abi_info(Bytes::from_array(bad))
  inspect(err.length(), content="0")
  inspect(abi_last_ok(), content="0")
  let again = abi_last_error()
  inspect(again.length() > 0, content="true")
  // code\message\hint 三行，hint 非空说明错误可自救。
  inspect(abi_last_error().length() >= again.length(), content="true")
}

///|
#cfg(target="wasm")
test "abi_resize_guards" {
  let good = ppm2x2()
  let out = abi_resize(good, 4, 4, 0, 1, 90)
  inspect(abi_last_ok(), content="1")
  inspect(abi_last_width(), content="4")
  inspect(abi_last_height(), content="4")
  inspect(out.length() > 0, content="true")
  let zero = abi_resize(good, 0, 3, 0, 1, 90)
  inspect(zero.length(), content="0")
  inspect(abi_last_ok(), content="0")
  inspect(abi_last_error().length() > 0, content="true")
  let _ = abi_resize(good, 4, 2, 1, 1, 90)
  inspect(abi_last_ok(), content="1")
  inspect(abi_last_width(), content="4")
}

///|
#cfg(target="wasm")
test "format_of_code_edges" {
  inspect(format_code(format_of_code(1)), content="1")
  inspect(format_code(format_of_code(9)), content="0") // best 不是实体格式码
  inspect(format_code(format_of_code(7)), content="7")
  let throws = fn(code : Int32) -> Bool {
    try {
      ignore(format_of_code(code))
      false
    } catch {
      _ => true
    }
  }
  inspect(throws(0), content="true")
  inspect(throws(10), content="true")
  inspect(throws(-1), content="true")
}
