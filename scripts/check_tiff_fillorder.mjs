#!/usr/bin/env node
// TIFF FillOrder=2（非 CCITT）外部一致性门禁（S43 / 收口 GAP-62）。
//
// 参考件是 Pillow（libtiff 12.3）解 g16 得到的 RGB raw；样本由 g16 重写：
// 把每个 strip 的**原始字节**逐个位反转，再在 IFD 里插入 tag 266=2。
// libtiff 读这类文件时先把 strip 原始字节反转回来再解压，所以像素必须与原图逐字节相同。
//
// 三条正向覆盖「无压缩 / PackBits / Deflate」；LZW 不在其中（真实 LZW strip 目前
// 报「初始码长无效」，见 GAP-66，不为它造样本）。
// 两条负向：tag 266 非法值必须明确拒绝；tag 由 2 改成 1 后结果必须与原图不同
// （证明反转分支真的在跑，而不是被优化成空操作）。

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFileSync } from "node:child_process";
import { resolveImgtool } from "./imgtool_path.mjs";

const ROOT = process.cwd();
const DIR = path.join(ROOT, "benchmarks/golden");
const REF = path.join(DIR, "fill2", "g16_ref_256x192.raw");

const POSITIVE = [
  "g43_tiff_fill2_raw_256x192",
  "g44_tiff_fill2_packbits_256x192",
  "g45_tiff_fill2_deflate_256x192",
];

function parsePnm(buf) {
  if (buf[0] !== 0x50 || buf[1] !== 0x36) {
    throw new Error("不是 PNM P6");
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

// 在 IFD 里找 tag 266 的 2 字节内联值位置（小端样本）
function fillOrderValueOffset(buf) {
  if (buf[0] !== 0x49 || buf[1] !== 0x49) return -1;
  const ifd = buf.readUInt32LE(4);
  const n = buf.readUInt16LE(ifd);
  for (let k = 0; k < n; k++) {
    const off = ifd + 2 + k * 12;
    if (buf.readUInt16LE(off) === 266) {
      return { value: buf.readUInt16LE(off + 8), at: off + 8 };
    }
  }
  return -1;
}

function diffCount(want, got) {
  if (want.length !== got.length) return -1;
  let diff = 0;
  for (let i = 0; i < want.length; i++) {
    if (want[i] !== got[i]) diff++;
  }
  return diff;
}

function convert(exe, src, out) {
  execFileSync(exe, ["convert", src, out, "--format", "pnm"], {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "pipe"],
  });
}

function main() {
  const verbose = process.argv.includes("--verbose");
  const exe = resolveImgtool(ROOT);
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "fillordergate-"));
  const rows = [];
  let failed = 0;

  const want = fs.readFileSync(REF);
  for (const name of POSITIVE) {
    const src = path.join(DIR, `${name}.tiff`);
    if (!fs.existsSync(src)) {
      rows.push(`${name} 缺样本`);
      failed++;
      continue;
    }
    const out = path.join(tmp, `${name}.pnm`);
    try {
      convert(exe, src, out);
    } catch (e) {
      rows.push(`${name} imgtool 失败: ${String(e.message).split("\n")[0]}`);
      failed++;
      continue;
    }
    const got = parsePnm(fs.readFileSync(out)).data;
    const diff = diffCount(want, got);
    rows.push(`${name}  ${got.length} 字节  diff=${diff}`);
    if (diff !== 0) failed++;
  }

  // 负向 1：tag 266 = 3（非法值）必须明确拒绝，且信息点出 FillOrder
  {
    const src = path.join(DIR, `${POSITIVE[0]}.tiff`);
    const loc = fillOrderValueOffset(fs.readFileSync(src));
    if (loc === -1 || typeof loc === "number") {
      rows.push("负向：样本里找不到 tag 266");
      failed++;
    } else {
      const buf = fs.readFileSync(src);
      buf.writeUInt16LE(3, loc.at);
      const bad = path.join(tmp, "fillorder3.tiff");
      fs.writeFileSync(bad, buf);
      let rejected = false;
      let msg = "";
      try {
        convert(exe, bad, path.join(tmp, "fillorder3.pnm"));
      } catch (e) {
        rejected = true;
        msg = `${e.stdout || ""}${e.stderr || ""}`;
      }
      const mentions = /FillOrder/i.test(msg);
      rows.push(`负向 tag266=3  ${rejected ? "已拒绝" : "竟然解出来了"}/${mentions ? "信息含 FillOrder" : "信息未提 FillOrder"}`);
      if (!rejected || !mentions) failed++;
    }
  }

  // 负向 2：把 tag 改回 1（位流仍是反转的）→ 结果必须与原图不同
  {
    const src = path.join(DIR, `${POSITIVE[0]}.tiff`);
    const loc = fillOrderValueOffset(fs.readFileSync(src));
    const buf = fs.readFileSync(src);
    buf.writeUInt16LE(1, loc.at);
    const asOne = path.join(tmp, "fillorder1.tiff");
    fs.writeFileSync(asOne, buf);
    const out = path.join(tmp, "fillorder1.pnm");
    try {
      convert(exe, asOne, out);
      const diff = diffCount(want, parsePnm(fs.readFileSync(out)).data);
      rows.push(`负向 tag266=1（位流反转）diff=${diff}（必须 > 0）`);
      if (!(diff > 0)) failed++;
    } catch (e) {
      rows.push(`负向 tag266=1 imgtool 失败: ${String(e.message).split("\n")[0]}`);
      failed++;
    }
  }

  fs.rmSync(tmp, { recursive: true, force: true });
  if (verbose) for (const r of rows) console.log(`  ${r}`);
  const total = POSITIVE.length + 2;
  const pass = failed === 0;
  console.log(
    `=== tiff fillorder: ${pass ? "PASS" : "FAIL"} · ${total - failed}/${total}（${POSITIVE.length} 正向逐字节：raw/PackBits/Deflate；2 负向） ===`,
  );
  process.exit(pass ? 0 : 1);
}

main();