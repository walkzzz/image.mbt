#!/usr/bin/env node
// 超时真中断验收：`--max-ms` 必须在分块循环里当场返回 budget/limit_time，
// 而不是跑完再看耗时。
//
// 口径：
//   1. 大图 + max_ms=50/200 → code 必须是 budget/limit_time，wall ≤ 400ms
//   2. 大图 + max_ms=0（不限时）→ 必须成功，作为"不是无条件失败"的反证
//   3. 小图 + max_ms=50 → 必须成功，作为"预算够时不受影响"的反证
//   4. 被中断时不落盘
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const BIG = path.join(ROOT, "benchmarks", "golden", "timing_big_flat_6000x6000.png");
const SMALL = path.join(ROOT, "benchmarks", "golden", "g21_pgm_gray_192x144.pgm");
const OUT = path.join(ROOT, "_build", "timeout_probe.pnm");
const VERBOSE = process.argv.includes("--verbose");
const WALL_LIMIT_MS = 400;

function run(args) {
  const exe = resolveImgtool(ROOT);
  const t0 = process.hrtime.bigint();
  const r = spawnSync(exe, args, { encoding: "utf8", timeout: 60000 });
  const wall = Number(process.hrtime.bigint() - t0) / 1e6;
  const line = (r.stdout || "").trim().split(/\r?\n/).filter(Boolean).pop() || "";
  let json = null;
  try {
    json = JSON.parse(line);
  } catch {
    json = null;
  }
  return { wall, json, code: r.status, raw: line };
}

const rows = [];
function check(name, fn) {
  try {
    const detail = fn();
    rows.push({ name, ok: true, detail });
    if (VERBOSE) console.log(`  ok   ${name} — ${detail}`);
  } catch (e) {
    rows.push({ name, ok: false, detail: e.message });
    console.log(`  FAIL ${name} — ${e.message}`);
  }
}

function assert(cond, msg) {
  if (!cond) throw new Error(msg);
}

check("max_ms=0 不限时 → 成功", () => {
  fs.rmSync(OUT, { force: true });
  const r = run(["convert", BIG, OUT, "--max-ms", "0"]);
  assert(r.json && r.json.ok === true, `解码应成功，实际：${r.raw.slice(0, 160)}`);
  assert(r.json.width === 6000 && r.json.height === 6000, "尺寸应为 6000×6000");
  assert(fs.existsSync(OUT), "应落盘");
  return `wall ${r.wall.toFixed(0)}ms`;
});

check("max_ms=200 → budget/limit_time 且 ≤400ms", () => {
  fs.rmSync(OUT, { force: true });
  const r = run(["convert", BIG, OUT, "--max-ms", "200"]);
  assert(r.json && r.json.ok === false, `应失败，实际：${r.raw.slice(0, 160)}`);
  assert(
    r.json && r.json.code === "budget/limit_time",
    `code 应为 budget/limit_time，实际 ${r.json && r.json.code}`,
  );
  assert(r.wall <= WALL_LIMIT_MS, `wall ${r.wall.toFixed(0)}ms 超过 ${WALL_LIMIT_MS}ms`);
  assert(!fs.existsSync(OUT), "被中断时不应落盘");
  return `wall ${r.wall.toFixed(0)}ms / 已用 ${r.json.message.match(/已用 ([0-9.]+) ms/)?.[1] ?? "?"}ms`;
});

check("max_ms=50 → budget/limit_time 且 ≤400ms", () => {
  fs.rmSync(OUT, { force: true });
  const r = run(["convert", BIG, OUT, "--max-ms", "50"]);
  assert(r.json && r.json.code === "budget/limit_time", `code 应为 budget/limit_time，实际：${r.raw.slice(0, 160)}`);
  assert(r.wall <= WALL_LIMIT_MS, `wall ${r.wall.toFixed(0)}ms 超过 ${WALL_LIMIT_MS}ms`);
  return `wall ${r.wall.toFixed(0)}ms`;
});

check("小图 max_ms=50 → 仍成功（预算够时不误杀）", () => {
  fs.rmSync(OUT, { force: true });
  const r = run(["convert", SMALL, OUT, "--max-ms", "50"]);
  assert(r.json && r.json.ok === true, `小图应成功，实际：${r.raw.slice(0, 160)}`);
  assert(fs.existsSync(OUT), "小图应落盘");
  return `wall ${r.wall.toFixed(0)}ms`;
});

check("默认预算（不给 --max-ms）→ 成功", () => {
  fs.rmSync(OUT, { force: true });
  const r = run(["convert", SMALL, OUT]);
  assert(r.json && r.json.ok === true, `默认预算应成功，实际：${r.raw.slice(0, 160)}`);
  return `wall ${r.wall.toFixed(0)}ms`;
});

fs.rmSync(OUT, { force: true });
const bad = rows.filter((r) => !r.ok);
console.log(
  `\n=== timeout gate: ${bad.length === 0 ? "PASS" : "FAIL"} · ${rows.length - bad.length}/${rows.length} ===`,
);
process.exit(bad.length === 0 ? 0 : 1);
