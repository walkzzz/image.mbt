#!/usr/bin/env node
// JPEG 四分量（CMYK / YCCK）外部一致性门禁。
//
// 参考件是 Pillow（libjpeg）把同一批 .jpg 解成 RGB 后导出的 PPM P6；
// 这里用 imgtool 解同一批文件导出 PNM，逐像素比。
// 四分量 JPEG 的像素只由「APP14 transform + 倒置油墨量合成」决定，没有 libjpeg 的
// 色度上采样滤窗差异可言（CMYK 分量按采样因子最近邻/三角滤波，两者口径一致），
// 所以要求**逐字节相同**；上采样样本允许每通道 ≤1 的取整差（fancy 滤波的舍入位）。

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = process.cwd();
const DIR = path.join(ROOT, "benchmarks/golden");
const REF = path.join(DIR, "jpeg_cmyk");

// [样本名, 允许的单通道最大差]
const CASES = [
  ["g32_jpeg_cmyk_4x4", 0],
  ["g33_jpeg_cmyk_sub_4x4", 1],
];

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
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "cmykgate-"));
  let failed = 0;
  const rows = [];
  for (const [name, tol] of CASES) {
    const src = path.join(DIR, `${name}.jpg`);
    const refPath = path.join(REF, `${name}.ppm`);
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
    const ref = parsePnm(fs.readFileSync(refPath));
    const got = parsePnm(fs.readFileSync(out));
    let maxDiff = -1;
    let over = 0;
    let first = -1;
    if (ref.data.length !== got.data.length) {
      maxDiff = -1;
      over = -1;
    } else {
      maxDiff = 0;
      for (let i = 0; i < ref.data.length; i++) {
        const d = Math.abs(ref.data[i] - got.data[i]);
        if (d > maxDiff) maxDiff = d;
        if (d > tol) {
          over++;
          if (first < 0) first = i;
        }
      }
    }
    const ok = over === 0;
    rows.push(
      `${name}  ${ref.w}x${ref.h}  maxdiff=${maxDiff}  超容差=${over}` +
        (ok ? "" : `  首个差异 #${first}`),
    );
    if (!ok) failed++;
  }
  fs.rmSync(tmp, { recursive: true, force: true });
  if (verbose) for (const r of rows) console.log(`  ${r}`);
  const total = CASES.length;
  const pass = failed === 0;
  console.log(
    `=== jpeg cmyk samples: ${pass ? "PASS" : "FAIL"} · ${total - failed}/${total}（${total} 个四分量样本对照 Pillow） ===`,
  );
  process.exit(pass ? 0 : 1);
}

main();
