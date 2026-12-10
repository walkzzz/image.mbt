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

// ---------------------------------------------------------------------------
// S42：逐格式确认让出点真的插在解码循环里，而不是只在入口判一次。
// 做法：造一张 1200×1200 的源图，转成各格式（结果缓存到 _build/timeout_fmt，
// 第二次跑不再付费）；再用 --max-ms 1 解码，必须当场返回 budget/limit_time。
// 免 --max-ms 也要能成功，作为"没误杀"的反证。
// TIFF / PSD 的 CLI 写侧不支持，TIFF 由本脚本手写（无压缩小端），PSD 只在白盒里验。
// ---------------------------------------------------------------------------
const FMT_DIR = path.join(ROOT, "_build", "timeout_fmt");
const BASE_PPM = path.join(FMT_DIR, "base.ppm");
const FORMATS = ["jpg", "bmp", "qoi", "gif", "webp", "tiff"];

function ensureDir() {
  fs.mkdirSync(FMT_DIR, { recursive: true });
}

function makeBasePpm() {
  if (fs.existsSync(BASE_PPM)) return;
  const w = 1200;
  const h = 1200;
  const buf = Buffer.alloc(w * h * 3);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = (y * w + x) * 3;
      buf[i] = x & 255;
      buf[i + 1] = y & 255;
      buf[i + 2] = (x ^ y) & 255;
    }
  }
  fs.writeFileSync(BASE_PPM, Buffer.concat([Buffer.from(`P6\n${w} ${h}\n255\n`), buf]));
}

// 无压缩、小端、RGB、单 strip、9 个必需 IFD 项
function makeTiff(file, w, h) {
  if (fs.existsSync(file)) return;
  const row = w * 3;
  const px = Buffer.alloc(row * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const i = y * row + x * 3;
      px[i] = x & 255;
      px[i + 1] = y & 255;
      px[i + 2] = (x ^ y) & 255;
    }
  }
  const entries = 9;
  const ifdOffset = 8;
  const ifdSize = 2 + entries * 12 + 4;
  const dataOffset = ifdOffset + ifdSize;
  const head = Buffer.alloc(dataOffset);
  head.write("II", 0, "ascii");
  head.writeUInt16LE(42, 2);
  head.writeUInt32LE(ifdOffset, 4);
  head.writeUInt16LE(entries, ifdOffset);
  let p = ifdOffset + 2;
  const put = (tag, type, count, value) => {
    head.writeUInt16LE(tag, p);
    head.writeUInt16LE(type, p + 2);
    head.writeUInt32LE(count, p + 4);
    head.writeUInt32LE(value, p + 8);
    p += 12;
  };
  put(256, 3, 1, w); // ImageWidth
  put(257, 3, 1, h); // ImageLength
  put(258, 3, 1, 8); // BitsPerSample
  put(259, 3, 1, 1); // Compression = none
  put(262, 3, 1, 2); // Photometric = RGB
  put(273, 4, 1, dataOffset); // StripOffsets
  put(277, 3, 1, 3); // SamplesPerPixel
  put(278, 3, 1, h); // RowsPerStrip
  put(279, 4, 1, px.length); // StripByteCounts
  head.writeUInt32LE(0, p); // 下一个 IFD
  fs.writeFileSync(file, Buffer.concat([head, px]));
}

function ensureFixtures() {
  ensureDir();
  makeBasePpm();
  makeTiff(path.join(FMT_DIR, "base.tiff"), 1200, 1200);
  for (const ext of FORMATS) {
    if (ext === "tiff") continue;
    const dst = path.join(FMT_DIR, `base.${ext}`);
    if (fs.existsSync(dst)) continue;
    const r = run(["convert", BASE_PPM, dst]);
    assert(r.json && r.json.ok === true, `${ext} 造样本失败：${r.raw.slice(0, 160)}`);
  }
}

check("逐格式样本就位（1200×1200，缓存于 _build/timeout_fmt）", () => {
  ensureFixtures();
  const sizes = FORMATS.map((e) => `${e} ${(fs.statSync(path.join(FMT_DIR, `base.${e}`)).size / 1024) | 0}K`);
  return sizes.join(" / ");
});

for (const ext of FORMATS) {
  check(`${ext}: --max-ms 1 → budget/limit_time（解码循环内有让出点）`, () => {
    const src = path.join(FMT_DIR, `base.${ext}`);
    fs.rmSync(OUT, { force: true });
    const r = run(["convert", src, OUT, "--max-ms", "1"]);
    assert(r.json && r.json.ok === false, `${ext} 应被判超时：${r.raw.slice(0, 160)}`);
    assert(
      r.json.code === "budget/limit_time",
      `${ext} code 应为 budget/limit_time，实际 ${r.json.code}`,
    );
    assert(!fs.existsSync(OUT), `${ext} 被中断时不应落盘`);
    const phase = r.json.message.match(/^(.+?) 超出时间预算/)?.[1] ?? "?";
    return `phase=${phase} / wall ${r.wall.toFixed(0)}ms`;
  });

  check(`${ext}: 不给 --max-ms → 仍成功（新让出点不误杀）`, () => {
    const src = path.join(FMT_DIR, `base.${ext}`);
    fs.rmSync(OUT, { force: true });
    const r = run(["convert", src, OUT]);
    assert(r.json && r.json.ok === true, `${ext} 应成功：${r.raw.slice(0, 160)}`);
    assert(r.json.width === 1200 && r.json.height === 1200, `${ext} 尺寸应为 1200×1200`);
    return `wall ${r.wall.toFixed(0)}ms`;
  });
}

fs.rmSync(OUT, { force: true });
const bad = rows.filter((r) => !r.ok);
console.log(
  `\n=== timeout gate: ${bad.length === 0 ? "PASS" : "FAIL"} · ${rows.length - bad.length}/${rows.length} ===`,
);
process.exit(bad.length === 0 ? 0 : 1);
