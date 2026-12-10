#!/usr/bin/env node
// PDF 里 DCT 图像的 `/Decode` 门禁（S44 / GAP-60）。
//
// 两个正向：
//   g46 四分量 CMYK —— JPEG 样本「没按 Adobe 惯例倒置」（老式写法），PDF 用
//       `/Decode [1 0 1 0 1 0 1 0]` 翻回正片。参考件是 Pillow 解同一枚 JPEG 后在
//       CMYK 域翻回来导出的 PPM：JPEG 量化噪声两边一致，所以要求**逐字节相同**。
//   g47 一维灰度 —— `DeviceGray` + `/Decode [1 0]`，参考件是 MuPDF 渲染的 PPM。
//       灰度没有色彩转换，两条实现必然一致，所以同样是容差 0。
// 一个负向：
//   g46 的同一枚 JPEG、去掉 `/Decode` —— 必须与原参考件明显不同（否则说明
//   `/Decode` 分支根本没生效，两条路径都能「通过」等于没验）。
//
// 为什么不拿 MuPDF 当 CMYK 的参考：MuPDF 对 DCT 四分量按「样本即实色油墨」处理
// （不解 Adobe 倒置），与 libjpeg/Pillow 口径相反，两边的 CMYK→RGB 也一个走 ICC、
// 一个走乘积公式；拿它当参考只能得到「谁更负片」的结论，钉不住像素。

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = process.cwd();
const DIR = path.join(ROOT, "benchmarks/golden");
const REF = path.join(DIR, "pdf_dct_decode");

// [样本名, 期望张数, 允许单通道最大差]
const POSITIVE = [
  ["g46_pdf_dct_cmyk_decode", 1, 0],
  ["g47_pdf_dct_gray_decode", 1, 0],
];

// [样本名, 参照的正向样本, 要求的最小最大差]
const NEGATIVE = [["g46_pdf_dct_cmyk_nodecode", "g46_pdf_dct_cmyk_decode", 100]];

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

function pixel(img, x, y) {
  if (img.channels === 3) {
    const o = (y * img.w + x) * 3;
    return [img.data[o], img.data[o + 1], img.data[o + 2]];
  }
  const v = img.data[y * img.w + x];
  return [v, v, v];
}

// 解一份 PDF 的第 0 张图为 PNM，返回解析结果
function renderOurs(exe, pdf, outDir) {
  fs.mkdirSync(outDir, { recursive: true });
  const stats = JSON.parse(
    execFileSync(exe, ["pdf", pdf, outDir, "--all"], {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
    }),
  );
  const pngs = fs.readdirSync(outDir).filter((f) => f.endsWith(".png")).sort();
  if (pngs.length === 0) throw new Error("未导出任何图");
  const pnm = path.join(outDir, "out.pnm");
  execFileSync(exe, ["convert", path.join(outDir, pngs[0]), pnm, "--format", "pnm"], {
    stdio: ["ignore", "pipe", "pipe"],
  });
  return { img: parsePnm(fs.readFileSync(pnm)), images: stats.images };
}

function compare(a, b) {
  if (a.w !== b.w || a.h !== b.h) return { maxDiff: Infinity, over: Infinity };
  let maxDiff = 0;
  let over = 0;
  for (let y = 0; y < a.h; y++) {
    for (let x = 0; x < a.w; x++) {
      const pa = pixel(a, x, y);
      const pb = pixel(b, x, y);
      for (let c = 0; c < 3; c++) {
        const d = Math.abs(pa[c] - pb[c]);
        if (d > maxDiff) maxDiff = d;
        over += d;
      }
    }
  }
  return { maxDiff, over };
}

function main() {
  const verbose = process.argv.includes("--verbose");
  const exe = resolveImgtool(ROOT);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "pdfdctgate-"));
  let failed = 0;
  const rows = [];
  const rendered = new Map();

  for (const [name, expect, tol] of POSITIVE) {
    const pdf = path.join(DIR, `${name}.pdf`);
    const refPath = path.join(REF, `${name}.ppm`);
    if (!fs.existsSync(pdf) || !fs.existsSync(refPath)) {
      rows.push(`${name} 缺少样本或参考件`);
      failed++;
      continue;
    }
    let got;
    try {
      got = renderOurs(exe, pdf, path.join(tmp, name));
    } catch (e) {
      rows.push(`${name} imgtool 失败: ${String(e.message).split("\n")[0]}`);
      failed++;
      continue;
    }
    rendered.set(name, got.img);
    const ref = parsePnm(fs.readFileSync(refPath));
    const { maxDiff } = compare(got.img, ref);
    const ok = maxDiff <= tol && got.images === expect;
    rows.push(
      `${name}  张数=${got.img.w}x${got.img.h}（${got.images} 张） maxdiff=${maxDiff} 容差=${tol} ${ok ? "ok" : "FAIL"}`,
    );
    if (!ok) failed++;
  }

  for (const [name, refName, minDiff] of NEGATIVE) {
    const pdf = path.join(DIR, `${name}.pdf`);
    const ref = rendered.get(refName);
    if (!fs.existsSync(pdf) || !ref) {
      rows.push(`${name} 缺少样本或正向对照`);
      failed++;
      continue;
    }
    let got;
    try {
      got = renderOurs(exe, pdf, path.join(tmp, name));
    } catch (e) {
      rows.push(`${name} imgtool 失败: ${String(e.message).split("\n")[0]}`);
      failed++;
      continue;
    }
    const { maxDiff } = compare(got.img, ref);
    const ok = maxDiff >= minDiff;
    rows.push(`${name}  去掉 /Decode 后 maxdiff=${maxDiff}（要求 ≥${minDiff}） ${ok ? "ok" : "FAIL"}`);
    if (!ok) failed++;
  }

  fs.rmSync(tmp, { recursive: true, force: true });
  if (verbose) for (const r of rows) console.log(`  ${r}`);
  const total = POSITIVE.length + NEGATIVE.length;
  const pass = failed === 0;
  console.log(
    `=== pdf dct decode: ${pass ? "PASS" : "FAIL"} · ${total - failed}/${total}（2 正向逐字节：CMYK 对 Pillow / 灰度对 MuPDF；1 负向：去掉 /Decode 必须不同） ===`,
  );
  process.exit(pass ? 0 : 1);
}

main();