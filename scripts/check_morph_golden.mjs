#!/usr/bin/env node
// 形态学 5×5 / 7×7 核与参考实现（Pillow 矩形核，clamp-to-edge）逐字节比对。
//
// 参考件由 `scripts/proto/gen_morph_ref.py` 生成，落在 `benchmarks/golden/morph/*.pgm`；
// 这里只负责用 imgtool 跑同样参数、逐字节比 —— 不做容差，差一个字节就算失败。

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = process.cwd();
const SRC = path.join(ROOT, "benchmarks/golden/g21_pgm_gray_192x144.pgm");
const REF_DIR = path.join(ROOT, "benchmarks/golden/morph");

const CASES = [
  { name: "erode5", op: "erode", ksize: 5 },
  { name: "erode7", op: "erode", ksize: 7 },
  { name: "dilate5", op: "dilate", ksize: 5 },
  { name: "dilate7", op: "dilate", ksize: 7 },
  { name: "open5", op: "open", ksize: 5 },
  { name: "close5", op: "close", ksize: 5 },
];

// PNM（P5 灰度 / P6 彩色）：解析头拿到像素起点，之后是裸字节
function parsePnm(buf) {
  if (buf[0] !== 0x50 || (buf[1] !== 0x35 && buf[1] !== 0x36)) {
    throw new Error("不是 PNM P5/P6");
  }
  let i = 2;
  const fields = [];
  while (fields.length < 3) {
    while (buf[i] === 0x20 || buf[i] === 0x0a || buf[i] === 0x0d || buf[i] === 0x09) i++;
    if (buf[i] === 0x23) {
      while (buf[i] !== 0x0a) i++;
      continue;
    }
    let v = 0;
    while (buf[i] >= 0x30 && buf[i] <= 0x39) {
      v = v * 10 + (buf[i] - 0x30);
      i++;
    }
    fields.push(v);
  }
  const [w, h, maxv] = fields;
  if (maxv > 255) throw new Error("只比较 8-bit PNM");
  return { magic: buf[1], w, h, data: buf.subarray(i + 1) };
}

function run(cmd, args) {
  return execFileSync(cmd, args, { encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
}

function main() {
  const verbose = process.argv.includes("--verbose");
  const exe = resolveImgtool(ROOT);
  if (!fs.existsSync(SRC)) {
    console.error(`=== morph golden: FAIL · 缺少源图 ${SRC} ===`);
    process.exit(1);
  }
  if (!fs.existsSync(REF_DIR)) {
    console.error(`=== morph golden: FAIL · 缺少参考目录 ${REF_DIR}（先跑 scripts/proto/gen_morph_ref.py） ===`);
    process.exit(1);
  }
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "morphgold-"));
  let failed = 0;
  const rows = [];
  for (const c of CASES) {
    const refPath = path.join(REF_DIR, `${c.name}.pgm`);
    if (!fs.existsSync(refPath)) {
      rows.push(`${c.name.padEnd(9)} 缺少参考件`);
      failed++;
      continue;
    }
    const outPath = path.join(tmp, `${c.name}.pgm`);
    try {
      run(exe, ["filter", SRC, outPath, "--op", c.op, "--ksize", String(c.ksize)]);
    } catch (e) {
      rows.push(`${c.name.padEnd(9)} imgtool 失败: ${String(e.message).split("\n")[0]}`);
      failed++;
      continue;
    }
    const want = parsePnm(fs.readFileSync(refPath));
    const got = parsePnm(fs.readFileSync(outPath));
    let diff = 0;
    let first = -1;
    if (want.w !== got.w || want.h !== got.h || want.data.length !== got.data.length) {
      diff = -1;
    } else {
      for (let i = 0; i < want.data.length; i++) {
        if (want.data[i] !== got.data[i]) {
          diff++;
          if (first < 0) first = i;
        }
      }
    }
    rows.push(
      `${c.name.padEnd(9)} ${c.op}/${c.ksize}  ${want.w}x${want.h}  diff=${diff}` +
        (diff === 0 ? "" : `  首个差异字节 #${first}`),
    );
    if (diff !== 0) failed++;
  }
  fs.rmSync(tmp, { recursive: true, force: true });
  if (verbose) for (const r of rows) console.log(`  ${r}`);
  const pass = failed === 0;
  console.log(
    `=== morph golden: ${pass ? "PASS" : "FAIL"} · ${CASES.length - failed}/${CASES.length} 核逐字节一致 ===`,
  );
  process.exit(pass ? 0 : 1);
}

main();
