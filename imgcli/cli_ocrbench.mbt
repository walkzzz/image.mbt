///|
/// `ocrbench` — 英文字符识别基准（S30 的可复算入口）。
///
/// 跑库里 36 类 × 3 档倍率 × 2 档退化 = 216 个样本，回准确率、clean/degraded 分档、
/// 逐字符命中与混淆对（按次数降序，最多 12 对）。
/// `--min` 给阈值（默认 0.85），不达标按普通失败处理（退出码 1），回执里同时带 `accuracy`。
fn cmd_ocrbench(flags : Flags) -> Out raise @types.ImageError {
  let min_acc = flags.dbl("min", 0.85)
  let report = @ocr.ocr_letter_bench() catch {
    e => raise @types.image_error_from_load(e)
  }
  let per_char : Array[@json.Json] = []
  for one in report.per_char {
    per_char.push(
      @json.Json::object({
        "label": jstr(one.label),
        "hits": jnum(one.hits),
        "total": jnum(one.total),
      }),
    )
  }
  let confusion : Array[@json.Json] = []
  for one in report.confusion {
    if confusion.length() >= 12 {
      break
    }
    confusion.push(
      @json.Json::object({
        "expect": jstr(one.expect),
        "got": jstr(one.got),
        "count": jnum(one.count),
      }),
    )
  }
  let out = result({
    "cases": jnum(report.cases),
    "hits": jnum(report.hits),
    "accuracy": q3(report.accuracy),
    "clean_accuracy": q3(report.clean_accuracy),
    "degraded_accuracy": q3(report.degraded_accuracy),
    "min_accuracy": q3(min_acc),
    "per_char": @json.Json::array(per_char),
    "confusion": @json.Json::array(confusion),
  })
  if report.accuracy < min_acc {
    // 不 raise：把 per_char / confusion 一起交给调用方，失败也有可读的回执
    out["ok"] = jbool(false)
    out["code"] = jstr("ocr/accuracy_below_min")
    out["exit_code"] = jnum(1)
  }
  out
}
