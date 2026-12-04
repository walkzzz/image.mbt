#!/usr/bin/env node
// PDF 内联图像（BI/ID/EI）外部一致性门禁。
//
// 参考件是 MuPDF（PyMuPDF）把整页按 1:1 渲染出的 PPM P6——页面尺寸就是图像尺寸，
// 所以「一页一张」时渲染结果就是图像本身；「一页两张」时按左右各半切开对照。
// 这条链路和我们的解完全独立（MuPDF 走自己的内容流解释器），能钉住：
// 键缩写、ID 后单空白、EI 边界、无滤镜 / Flate / ASCIIHex、以及一页多图的顺序。

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = process.cwd();
const DIR = path.join(ROOT, "benchmarks/golden");
const REF = path.join(DIR, "pdf_inline");

// [样本名, 期望图像张数, 允许的单通道最大差]
const CASES = [
  ["g34_pdf_inline_raw", 1, 0],
  ["g35_pdf_inline_flate", 1, 0],
  ["g36_pdf_inline_two", 2, 0],
];

function parsePnm(buf) {
  if (buf[0] !== 0x50 || (buf[1] !== 0x35 && buf[1] !== 0x36)) {
    throw new Error("不是 PNM P5/P6");
  }
  const channels = buf[1] === 0x36 ? 3 : 1;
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
  return { w: fields[0], h: fields[1], channels, data: buf.subarray(i + 1) };
}

// 取 PNM 的第 x 列像素的 RGB 三元组（灰度图按 r=g=b 展开）
function pixel(img, x, y) {
  if (img.channels === 3) {
    const o = (y * img.w + x) * 3;
    return [img.data[o], img.data[o + 1], img.data[o + 2]];
  }
  const v = img.data[y * img.w + x];
  return [v, v, v];
}

function main() {
  const verbose = process.argv.includes("--verbose");
  const exe = resolveImgtool(ROOT);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "pdfinlgate-"));
  let failed = 0;
  const rows = [];
  for (const [name, expect, tol] of CASES) {
    const src = path.join(DIR, `${name}.pdf`);
    const refPath = path.join(REF, `${name}.ppm`);
    if (!fs.existsSync(src) || !fs.existsSync(refPath)) {
      rows.push(`${name} 缺少样本或参考件`);
      failed++;
      continue;
    }
    const outDir = path.join(tmp, name);
    fs.mkdirSync(outDir, { recursive: true });
    let stats;
    try {
      stats = JSON.parse(
        execFileSync(exe, ["pdf", src, outDir, "--all"], {
          encoding: "utf8",
          stdio: ["ignore", "pipe", "pipe"],
        }),
      );
    } catch (e) {
      rows.push(`${name} imgtool 失败: ${String(e.message).split("\n")[0]}`);
      failed++;
      continue;
    }
    const files = fs
      .readdirSync(outDir)
      .filter((f) => f.endsWith(".png"))
      .sort((a, b) => {
        const s = (x) => (x.match(/-(\d+)\.png$/) ? Number(x.match(/-(\d+)\.png$/)[1]) : 1);
        return s(a) - s(b);
      });
    if (files.length !== expect) {
      rows.push(`${name} 导出张数 ${files.length} != ${expect}`);
      failed++;
      continue;
    }
    let ref;
    try {
      ref = parsePnm(fs.readFileSync(refPath));
    } catch (e) {
      rows.push(`${name} 参考件解析失败: ${e.message}`);
      failed++;
      continue;
    }
    let caseOk = true;
    const parts = [];
    for (let k = 0; k < files.length; k++) {
      const pnmPath = path.join(outDir, `out-${k}.pnm`);
      try {
        execFileSync(
          exe,
          ["convert", path.join(outDir, files[k]), pnmPath, "--format", "pnm"],
          { stdio: ["ignore", "pipe", "pipe"] },
        );
      } catch (e) {
        parts.push(`#${k} 转 PNM 失败`);
        caseOk = false;
        continue;
      }
      const got = parsePnm(fs.readFileSync(pnmPath));
      const sliceW = Math.floor(ref.w / files.length);
      let maxDiff = 0;
      let over = 0;
      if (got.w !== sliceW || got.h !== ref.h) {
        parts.push(`#${k} 尺寸 ${got.w}x${got.h} != ${sliceW}x${ref.h}`);
        caseOk = false;
        continue;
      }
      for (let y = 0; y < got.h; y++) {
        for (let x = 0; x < got.w; x++) {
          const a = pixel(got, x, y);
          const b = pixel(ref, k * sliceW + x, y);
          for (let c = 0; c < 3; c++) {
            const d = Math.abs(a[c] - b[c]);
            if (d > maxDiff) maxDiff = d;
            if (d > tol) over++;
          }
        }
      }
      parts.push(`#${k} ${got.w}x${got.h} maxdiff=${maxDiff} 超容差=${over}`);
      if (over > 0) caseOk = false;
    }
    rows.push(`${name}  张数=${files.length}（imgtool 报 ${stats.images}）  ${parts.join(" | ")}`);
    if (!caseOk || stats.images !== expect) failed++;
  }
  fs.rmSync(tmp, { recursive: true, force: true });
  if (verbose) for (const r of rows) console.log(`  ${r}`);
  const total = CASES.length;
  const pass = failed === 0;
  console.log(
    `=== pdf inline samples: ${pass ? "PASS" : "FAIL"} · ${total - failed}/${total}（${total} 个内联图样本对照 MuPDF 渲染） ===`,
  );
  process.exit(pass ? 0 : 1);
}

main();
