#!/usr/bin/env node
// S30 英文字符识别基准门禁：跑 `imgtool ocrbench`，把准确率卡在下限。
//
// 这个脚本守的是**链路一致性**，不是"随便一张图都能认"：
// 样本由 `glyph_bank.render_glyph`（与模板同字库、同几何、同极性）渲染，
// 每类 3 档倍率 × 2 档退化 = 216 个样本，判对的条件是"只切出一个字符且值等于标签"。
// 因此它挡住的是模板/样本链路漂移（字库改了没同步、极性反了、连通域又被切碎），
// 而不是帮我们宣称"真实照片 OCR 准确率"。
//
// 用法：
//   node scripts/check_ocr_accuracy.mjs              # 校验（CI 用，默认下限 0.85）
//   node scripts/check_ocr_accuracy.mjs --min 0.9    # 改下限
//   node scripts/check_ocr_accuracy.mjs --verbose    # 打印逐字符命中与混淆对

import { execFileSync } from "node:child_process";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const verbose = args.includes("--verbose");
let min = 0.85;
for (let i = 0; i < args.length; i += 1) {
  if (args[i] === "--min" && args[i + 1]) min = Number(args[i + 1]);
}

const exe = resolveImgtool(ROOT);

function runBench() {
  // 不带上限：失败时回执仍带完整 per_char，由脚本决定怎么判
  const out = execFileSync(exe, ["ocrbench", "--min", "0.01"], {
    cwd: ROOT,
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
  });
  const last = out.trim().split("\n").filter(Boolean).pop() ?? "";
  return JSON.parse(last);
}

let report;
try {
  report = runBench();
} catch (e) {
  console.log("=== ocr accuracy: FAIL · imgtool ocrbench 执行失败 ===");
  console.log(String(e.stdout ?? e.message).trim().split("\n").slice(-3).join("\n"));
  process.exit(1);
}

const acc = Number(report.accuracy);
const pass = acc >= min;

if (verbose) {
  console.log(
    `cases ${report.cases} · hits ${report.hits} · acc ${acc} · clean ${report.clean_accuracy} · degraded ${report.degraded_accuracy}`,
  );
  const weak = (report.per_char ?? []).filter((c) => c.hits < c.total);
  if (weak.length) {
    console.log("未满分的字符：");
    for (const c of weak) console.log(`  ${c.label}  ${c.hits}/${c.total}`);
  }
  if ((report.confusion ?? []).length) {
    console.log("混淆对：");
    for (const c of report.confusion) console.log(`  ${c.expect} → ${c.got}  ×${c.count}`);
  }
}

const verdict = pass ? "PASS" : "FAIL";
console.log(
  `=== ocr accuracy: ${verdict} · ${report.hits}/${report.cases} 样本 · acc ${acc} · 下限 ${min} · clean ${report.clean_accuracy} / degraded ${report.degraded_accuracy} ===`,
);
process.exit(pass ? 0 : 1);
