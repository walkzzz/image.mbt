#!/usr/bin/env node
// S29 质量口径 golden：photo 侧 3 条 + vision 侧 3 条，全部过 `imgtool quality` 同一口径。
//
// 判法是**回归**而不是「与原图比 PSNR」：二值化、灰度化这类管道本来就会大幅改变像素，
// 拿原图当 reference 只能得到无意义的低分。所以：
//   - `imgtool quality <sample> <output>` 仍照常给出 PSNR / SSIM / 体积比；
//   - 真正的门禁是「跟基线比有没有退化」：psnr 掉不超过 `psnr_drop`、窗口 SSIM 掉不超过
//     `ssim_drop`、体积比不超过 `ratio_grow` 倍。
// 基线写在 `scripts/quality/golden.json`，`--update` 才改写（改完必须人工看差异）。
//
// 用法：
//   node scripts/check_quality_golden.mjs            # 校验（CI 用）
//   node scripts/check_quality_golden.mjs --update   # 重新采基线
//   node scripts/check_quality_golden.mjs --verbose  # 打印每条的一行指标

import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const GOLDEN = join(ROOT, "scripts", "quality", "golden.json");
const WORK = join(ROOT, "_build", "quality_golden");

const args = process.argv.slice(2);
const update = args.includes("--update");
const verbose = args.includes("--verbose");

function run(exe, argv) {
  const out = execFileSync(exe, argv, { cwd: ROOT, encoding: "utf8", maxBuffer: 128 * 1024 * 1024 });
  const last = out.trim().split("\n").filter(Boolean).pop() ?? "";
  return JSON.parse(last);
}

const cfg = JSON.parse(readFileSync(GOLDEN, "utf8"));
const exe = resolveImgtool(ROOT);
const sample = join(ROOT, cfg.sample);
mkdirSync(WORK, { recursive: true });

const tol = cfg.tolerance;
let failures = 0;
const rows = [];

for (const one of cfg.cases) {
  const out = join(WORK, one.out);
  const subst = (s) => s.replaceAll("{in}", sample).replaceAll("{out}", out);
  let pipeOk = true;
  for (const step of one.steps) {
    const argv = [step.cmd, ...step.args.map(subst)];
    const res = run(exe, argv);
    if (res.ok !== true) {
      pipeOk = false;
      console.log(`FAIL  ${one.id}  管道命令失败：${step.cmd} ${argv.slice(1).join(" ")}`);
      failures += 1;
      break;
    }
  }
  if (!pipeOk) continue;
  const q = run(exe, ["quality", sample, out, "--window", "8"]);
  if (q.ok !== true) {
    console.log(`FAIL  ${one.id}  quality 回执失败`);
    failures += 1;
    continue;
  }
  const cur = { psnr: q.psnr, ssim: q.ssim_windowed, ratio: q.volume_ratio };
  const base = one.baseline;
  const checks = [
    ["psnr", cur.psnr >= base.psnr - tol.psnr_drop, `${cur.psnr.toFixed(3)} vs ${base.psnr}`],
    ["ssim", cur.ssim >= base.ssim - tol.ssim_drop, `${cur.ssim.toFixed(4)} vs ${base.ssim}`],
    ["ratio", cur.ratio <= base.ratio * tol.ratio_grow, `${cur.ratio.toFixed(4)} vs ${base.ratio}`],
  ];
  const bad = checks.filter(([, ok]) => !ok);
  const tag = bad.length === 0 ? "PASS" : "FAIL";
  if (bad.length > 0) failures += 1;
  console.log(
    `${tag}  ${one.id.padEnd(20)} ${checks.map(([k, ok, d]) => `${k} ${ok ? "ok" : "NG"} ${d}`).join("  ")}`,
  );
  if (verbose || bad.length > 0) console.log(`      ${q.line}`);
  rows.push({ ...one, measured: cur });
}

if (update) {
  const next = { ...cfg, cases: rows.map(({ measured, ...rest }) => ({ ...rest, baseline: measured })) };
  writeFileSync(GOLDEN, JSON.stringify(next, null, 2) + "\n");
  console.log(`\n基线已更新：${GOLDEN}（${rows.length} 条，请人工 review 后再提交）`);
  process.exit(0);
}

const sides = rows.reduce((acc, r) => ({ ...acc, [r.side]: (acc[r.side] ?? 0) + 1 }), {});
console.log(
  `\n=== quality golden: ${failures === 0 ? "PASS" : `FAIL (${failures})`} · ${rows.length}/${cfg.cases.length} 用例 · photo ${sides.photo ?? 0} / vision ${sides.vision ?? 0} ===`,
);
if (failures > 0) process.exit(1);
