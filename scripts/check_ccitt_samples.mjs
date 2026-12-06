#!/usr/bin/env node
// CCITT（TIFF Compression=3 / Group 3，1D）外部一致性门禁。
//
// 参考件是 Pillow（libtiff）解出来的位图，存成「每像素 1 字节 0/255」的 raw；
// 这里用 imgtool 解同一批 .tiff，导出灰度 PGM，逐字节比。差一个像素就算失败。
// g30 是 G4 负向样本：不要求解，只要求**明确报错**（不许静默出图）。

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = process.cwd();
const DIR = path.join(ROOT, "benchmarks/golden");
const REF = path.join(DIR, "ccitt");

// [样本名, 参考件名]；g37 与 g27 是同一幅图，但位流按 FillOrder=2 写的（每字节位反转），
// 所以参考件直接复用 g27 的 raw —— 这条同时钉住 tag 266 的读取与反转时机。
const POSITIVE = [
  ["g27_tiff_ccitt_g3_128x64", "g27_tiff_ccitt_g3_128x64"],
  ["g28_tiff_ccitt_g3_200x96", "g28_tiff_ccitt_g3_200x96"],
  ["g29_tiff_ccitt_g3_1728x16", "g29_tiff_ccitt_g3_1728x16"],
  ["g31_tiff_ccitt_g3_64x48", "g31_tiff_ccitt_g3_64x48"],
  ["g37_tiff_ccitt_fill2_128x64", "g27_tiff_ccitt_g3_128x64"],
  ["g30_tiff_ccitt_g4_128x64", "g30_tiff_ccitt_g4_128x64"],
];
// 负向：G4 的 T6Options 未压缩模式（bit1）必须明确拒绝，而不是猜着解
const NEGATIVE = "g38_tiff_ccitt_g4_uncompressed_128x64";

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
  return { w: fields[0], h: fields[1], data: buf.subarray(i + 1) };
}

function main() {
  const verbose = process.argv.includes("--verbose");
  const exe = resolveImgtool(ROOT);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "ccittgate-"));
  let failed = 0;
  const rows = [];
  for (const [name, refName] of POSITIVE) {
    const src = path.join(DIR, `${name}.tiff`);
    const refPath = path.join(REF, `${refName}.raw`);
    if (!fs.existsSync(src) || !fs.existsSync(refPath)) {
      rows.push(`${name} 缺少样本或参考件`);
      failed++;
      continue;
    }
    const out = path.join(tmp, `${name}.pnm`);
    try {
      execFileSync(exe, ["convert", src, out, "--format", "pnm"], {
        encoding: "utf8",
        stdio: ["ignore", "pipe", "pipe"],
      });
    } catch (e) {
      rows.push(`${name} imgtool 失败: ${String(e.message).split("\n")[0]}`);
      failed++;
      continue;
    }
    const want = fs.readFileSync(refPath);
    const got = parsePnm(fs.readFileSync(out)).data;
    let diff = 0;
    let first = -1;
    if (want.length !== got.length) {
      diff = -1;
    } else {
      for (let i = 0; i < want.length; i++) {
        if (want[i] !== got[i]) {
          diff++;
          if (first < 0) first = i;
        }
      }
    }
    rows.push(
      `${name}  ${want.length ? `${Math.round(want.length / 1)} 字节` : ""}  diff=${diff}` +
        (diff === 0 ? "" : `  首个差异 #${first}`),
    );
    if (diff !== 0) failed++;
  }
  // 负向：G4 必须报错，且错误信息点明 CCITT
  {
    const src = path.join(DIR, `${NEGATIVE}.tiff`);
    const out = path.join(tmp, `${NEGATIVE}.pnm`);
    let ok = false;
    let msg = "";
    try {
      execFileSync(exe, ["convert", src, out, "--format", "pnm"], {
        encoding: "utf8",
        stdio: ["ignore", "pipe", "pipe"],
      });
    } catch (e) {
      ok = true;
      msg = `${e.stdout || ""}${e.stderr || ""}`;
    }
    const mentions = /CCITT|compression/i.test(msg);
    rows.push(`${NEGATIVE}  G4 应报错  ${ok ? "已拒绝" : "竟然解出来了"}/${mentions ? "信息含 CCITT" : "信息未提 CCITT"}`);
    if (!ok || !mentions) failed++;
  }
  fs.rmSync(tmp, { recursive: true, force: true });
  if (verbose) for (const r of rows) console.log(`  ${r}`);
  const total = POSITIVE.length + 1;
  const pass = failed === 0;
  console.log(
    `=== ccitt samples: ${pass ? "PASS" : "FAIL"} · ${total - failed}/${total}（${POSITIVE.length} 正向逐字节，含 1 个 FillOrder=2；1 负向） ===`,
  );
  process.exit(pass ? 0 : 1);
}

main();
