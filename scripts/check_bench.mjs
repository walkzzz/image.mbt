#!/usr/bin/env node
// 外部可复算基准：跑同一批项 → 与 `benchmarks/bench_baseline.json` 的 p50 比比值。
//
// 判定：measured_p50 / baseline_p50 ∈ [1/BAND, BAND]（BAND 写在基线里，默认 2）。
// 比值判而非绝对毫秒判，换机器也能用；带宽内只报利用率，超带才 FAIL。
// 超带时自动附**环境指纹对照**：基线采集时的 CPU/OS/moon 与当前机器逐字段 diff，
// 一眼能分出"是回归还是换了机器"。
import fs from "node:fs";
import path from "node:path";
import { BASELINE, CASES, ROOT, fingerprint, measure } from "./bench_cases.mjs";

const ROUNDS = 5;
const VERBOSE = process.argv.includes("--verbose");

if (!fs.existsSync(BASELINE)) {
  console.log(`=== bench check: FAIL · 基线缺失 ${path.relative(ROOT, BASELINE)} ===`);
  process.exit(1);
}
const base = JSON.parse(fs.readFileSync(BASELINE, "utf8"));
const band = base.band_ratio ?? 2;
const cur = fingerprint();

const rows = [];
for (const c of CASES) {
  const b = base.cases[c.id];
  if (!b) {
    rows.push({ id: c.id, ok: false, why: "基线里没有这一项（基线过期，跑 gen_bench_baseline）" });
    continue;
  }
  let q;
  try {
    q = measure(c, ROUNDS);
  } catch (e) {
    rows.push({ id: c.id, ok: false, why: e.message });
    continue;
  }
  const ratio = q.p50 / b.us.p50;
  const ok = ratio >= 1 / band && ratio <= band;
  rows.push({ id: c.id, ok, ratio, measured: q.p50, baseline: b.us.p50, why: "" });
  if (VERBOSE || !ok) {
    const pct = ((ratio - 1) * 100).toFixed(1);
    console.log(
      `  ${ok ? "ok  " : "FAIL"} ${c.id.padEnd(30)} ${q.p50.toFixed(2)} us / 基线 ${b.us.p50.toFixed(2)} us = ${ratio.toFixed(3)}× (${pct}%)`,
    );
  }
}

const bad = rows.filter((r) => !r.ok);

if (bad.length > 0) {
  console.log("\n环境指纹对照（基线 vs 当前）：");
  const keys = ["os", "arch", "cpu", "cores", "total_mem_gb", "node", "moon", "target", "binary_bytes"];
  for (const k of keys) {
    const a = base.fingerprint?.[k];
    const b = cur[k];
    const same = String(a) === String(b);
    console.log(`  ${same ? "=" : "≠"} ${k.padEnd(15)} ${String(a)}${same ? "" : ` → ${b}`}`);
  }
}

const pct = ((rows.length - bad.length) / rows.length) * 100;
console.log(
  `\n=== bench check: ${bad.length === 0 ? "PASS" : "FAIL"} · ${rows.length - bad.length}/${rows.length} 项在 ${band}× 带宽内（${pct.toFixed(0)}%） ===`,
);
process.exit(bad.length === 0 ? 0 : 1);
