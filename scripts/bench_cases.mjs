#!/usr/bin/env node
// 基准项定义与采集逻辑：`gen_bench_baseline.mjs` 与 `check_bench.mjs` 共用，
// 保证"采集的项"和"校验的项"同一份代码，不会各写一套。
import { execSync, spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { resolveImgtool } from "./imgtool_path.mjs";

export const ROOT = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
export const GOLDEN = path.join(ROOT, "benchmarks", "golden");
export const BASELINE = path.join(ROOT, "benchmarks", "bench_baseline.json");

export const ITERS = 3;
export const BAND = 2.0;

export const CASES = [
  { id: "decode_png_grad_640x400", sample: "g02_png_rgb_grad_640x400.png", metric: "decode" },
  { id: "decode_png_noise_256x256", sample: "g05_png_noise_256x256.png", metric: "decode" },
  { id: "decode_jpeg_photo_1280x720", sample: "g07_jpeg_photo_1280x720.jpg", metric: "decode" },
  { id: "decode_webp_lossless_1024x576", sample: "g15_webp_lossless_1024x576.webp", metric: "decode" },
  { id: "encode_png_grad_640x400", sample: "g02_png_rgb_grad_640x400.png", metric: "encode", format: "png" },
  { id: "encode_jpeg_grad_640x400", sample: "g02_png_rgb_grad_640x400.png", metric: "encode", format: "jpeg" },
  { id: "encode_webp_grad_640x400", sample: "g02_png_rgb_grad_640x400.png", metric: "encode", format: "webp" },
  { id: "resize_640x400_to_1280x800", sample: "g02_png_rgb_grad_640x400.png", metric: "resize", width: 1280, height: 800 },
  { id: "resize_512x512_to_128x128", sample: "g03_png_rgba_alpha_512x512.png", metric: "resize", width: 128, height: 128 },
];

export function fingerprint() {
  let moon = "unknown";
  try {
    moon = execSync("moon version", { encoding: "utf8", timeout: 20000 }).trim().split(/\r?\n/)[0];
  } catch {
    moon = "unknown";
  }
  let binary_bytes = -1;
  try {
    binary_bytes = fs.statSync(resolveImgtool(ROOT)).size;
  } catch {
    binary_bytes = -1;
  }
  return {
    os: process.platform,
    arch: process.arch,
    cpu: (os.cpus()[0] || {}).model || "unknown",
    cores: os.cpus().length,
    total_mem_gb: Math.round((os.totalmem() / 2 ** 30) * 10) / 10,
    node: process.version,
    moon,
    target: "native-release",
    binary_bytes,
  };
}

export function runCase(c) {
  const args = ["bench", path.join(GOLDEN, c.sample), "--iters", String(ITERS)];
  if (c.metric === "encode") args.push("--formats", c.format);
  if (c.metric === "resize") args.push("--width", String(c.width), "--height", String(c.height));
  const r = spawnSync(resolveImgtool(ROOT), args, { encoding: "utf8", timeout: 120000 });
  const line = (r.stdout || "").trim().split(/\r?\n/).filter(Boolean).pop() || "";
  let json = null;
  try {
    json = JSON.parse(line);
  } catch {
    throw new Error(`${c.id}: 无法解析 bench 输出：${line.slice(0, 160)}`);
  }
  if (!json || json.ok !== true) throw new Error(`${c.id}: bench 失败：${line.slice(0, 160)}`);
  const us =
    c.metric === "decode"
      ? json.decode_us
      : c.metric === "encode"
        ? json.encode?.[c.format]?.us
        : json.resize?.us;
  if (typeof us !== "number" || !(us >= 0)) throw new Error(`${c.id}: 指标缺失 (${c.metric})`);
  return us;
}

function quantile(sorted, q) {
  const pos = (sorted.length - 1) * q;
  const lo = Math.floor(pos);
  const hi = Math.ceil(pos);
  return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
}

export function measure(c, rounds) {
  const xs = [];
  for (let i = 0; i < rounds; i += 1) xs.push(runCase(c));
  xs.sort((a, b) => a - b);
  return {
    p10: round2(quantile(xs, 0.1)),
    p50: round2(quantile(xs, 0.5)),
    p90: round2(quantile(xs, 0.9)),
  };
}

export function round2(v) {
  return Math.round(v * 100) / 100;
}
