///|
/// 加密字典损坏是一个独立稳定码：可 string 化、可从消息投影、能给 hint。
test "error/encrypt-dict-corrupt-code" {
  if ErrorCode::EncryptDictCorrupt.to_string() != "encrypt_dict_corrupt" {
    fail("稳定码应为 encrypt_dict_corrupt")
  }
  let e = image_error_from_load(
    DecodeFailed(
      "PDF：加密字典不完整——/O、/U、/UE、/OE 或 /Length 缺失/被截断，换口令也打不开，文件本身已损坏",
    ),
  )
  match e {
    Decode(code, m) => {
      if code != ErrorCode::EncryptDictCorrupt {
        fail("应投影为 EncryptDictCorrupt，实得 \{code.to_string()}")
      }
      if !m.contains("加密字典") {
        fail("消息应原样保留")
      }
      let h = image_error_hint(code.to_string())
      if !h.contains("损坏") {
        fail("hint 应提示按损坏文件处理，实得 \{h}")
      }
    }
    _ => fail("应为 Decode 分类")
  }
}

///|
/// 「加密字典」优先于「口令」判定：两类词同时出现时仍归字典损坏（换口令救不了）。
test "error/encrypt-dict-corrupt-priority" {
  let e = image_error_from_load(
    DecodeFailed("PDF：加密字典不完整，请用 --password 提供口令"),
  )
  match e {
    Decode(code, _) =>
      if code != ErrorCode::EncryptDictCorrupt {
        fail("同时含「加密字典」与「口令」时应判字典损坏")
      }
    _ => fail("应为 Decode 分类")
  }
}

///|
/// 只含「口令」的消息仍走老路径，别被新分支抢走。
test "error/password-required-unaffected" {
  match image_error_from_load(DecodeFailed("PDF：口令错误或缺失")) {
    Decode(code, _) =>
      if code != ErrorCode::PasswordRequired {
        fail("口令类消息应仍归 PasswordRequired")
      }
    _ => fail("应为 Decode 分类")
  }
}
