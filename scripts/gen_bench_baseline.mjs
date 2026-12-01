#!/usr/bin/env node
// 采集基准基线：9 轮 × 3 iters → p10/p50/p90 写进 `benchmarks/bench_baseline.json`。
//
// 计时全部来自 `imgtool bench` 的**进程内**计时（decode_us / encode[fmt].us / resize.us），
// 不含进程启动与 IO，重复调用 CLI 不会被进程开销污染。
import fs from "node:fs";
import path from "node:path";
import { BASELINE, BAND, CASES, ITERS, ROOT, fingerprint, measure } from "./bench_cases.mjs";

const ROUNDS = 9;

const modText = fs.readFileSync(path.join(ROOT, "moon.mod"), "utf8");
const version = modText.match(/version\s*=\s*"([^"]+)"/)[1];

const cases = {};
for (const c of CASES) {
  const q = measure(c, ROUNDS);
  cases[c.id] = {
    sample: c.sample,
    metric: c.metric,
    format: c.format ?? null,
    width: c.width ?? null,
    height: c.height ?? null,
    us: q,
  };
  console.log(
    `  ${c.id.padEnd(30)} p50 ${q.p50.toFixed(2)} us  (p10 ${q.p10.toFixed(2)} / p90 ${q.p90.toFixed(2)})`,
  );
}

const payload = { schema: "bench@1", version, band_ratio: BAND, iters: ITERS, rounds: ROUNDS, fingerprint: fingerprint(), cases };
fs.writeFileSync(BASELINE, JSON.stringify(payload, null, 2) + "\n", "utf8");
console.log(
  `\n已写入 ${path.relative(ROOT, BASELINE)}：${Object.keys(cases).length} 项 / 带宽 ${BAND}× / ${ROUNDS} 轮 × ${ITERS} iters`,
);
