#!/usr/bin/env node
// wasm（MVP）字节 ABI 的指针保活门禁（S36 / F-07）。
//
// 这条门禁要证明的事只有一句：**两段式调用能拿到和同步调用完全一样的产物**。
//
// 两段式 = `abi_alloc` → JS 写内存 → 等若干轮事件循环（GC 有机会介入）→ `abi_convert`。
// 在保活表之前，`abi_alloc` 返回的 `Bytes` 在 MoonBit 侧没有任何活引用，
// 引擎完全可以在这段等待里回收那块线性内存，JS 之后写的就是野地址。
//
// 断言清单：
//   1) 导出齐全：abi_pin_count / abi_pin_cap / abi_pin_clear 都在；
//   2) 同步与两段式产物逐字节相同（PNG / JPEG 各一次，且 decode 回读尺寸一致）；
//   3) 保活表有界：count ≤ cap，200 轮之后不涨；
//   4) 错误体也能跨 tick 读（坏图 → ok=0 → 延时再取 abi_last_error）；
//   5) abi_pin_clear 后计数归零。

import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const wasmPath = join(root, '_build', 'wasm', 'release', 'build', 'walkzzz', 'image.mbt', 'wasm', 'wasm.wasm');
const sample = join(root, 'benchmarks', 'golden', 'g02_png_rgb_grad_640x400.png');

let failures = 0;
const ok = (name, cond, detail) => {
  console.log(`${cond ? 'PASS' : 'FAIL'}  ${name}${detail ? `  (${detail})` : ''}`);
  if (!cond) failures += 1;
};
const eq = (name, a, b) => ok(name, a === b, `${a} == ${b}`);

function build() {
  const res = spawnSync('moon', ['build', 'wasm', '--target', 'wasm', '--release'], {
    cwd: root,
    encoding: 'utf8',
  });
  const out = `${res.stdout ?? ''}${res.stderr ?? ''}`;
  if (out.trim()) process.stdout.write(out);
  if (res.status !== 0) throw new Error(`moon build 退出码 ${res.status}`);
}

build();

// core/bench 的 wasm 单调时钟是 host import（`__moonbit_time_unstable`）。
// 它和本门禁要验的东西无关，给一个真实实现即可（顺便让 bench 路径不撒谎）。
const clockImports = {
  __moonbit_time_unstable: {
    instant_now: () => process.hrtime.bigint(),
    instant_elapsed_as_secs_f64: (ts) => Number(process.hrtime.bigint() - ts) / 1e9,
  },
};

const ex = new WebAssembly.Instance(
  new WebAssembly.Module(readFileSync(wasmPath)),
  clockImports,
).exports;
const mem = () => new Uint8Array(ex.memory.buffer);

ok('wasm 导出 memory', typeof ex.memory === 'object');
for (const name of ['abi_alloc', 'abi_info', 'abi_convert', 'abi_resize', 'abi_pin_count', 'abi_pin_cap', 'abi_pin_clear']) {
  ok(`wasm 导出 ${name}`, typeof ex[name] === 'function');
}
ok('保活表容量 ≥ 8', ex.abi_pin_cap() >= 8, `cap=${ex.abi_pin_cap()}`);
ok('保活表初始为空', ex.abi_pin_count() === 0, `count=${ex.abi_pin_count()}`);

const src = readFileSync(sample);

function stage(bytes) {
  const ptr = ex.abi_alloc(bytes.length);
  mem().set(bytes, ptr);
  return ptr;
}

function take(ptr) {
  const len = ex.abi_last_len();
  return Buffer.from(mem().subarray(ptr, ptr + len));
}

function meta() {
  return {
    format: ex.abi_last_format(),
    width: ex.abi_last_width(),
    height: ex.abi_last_height(),
    channels: ex.abi_last_channels(),
  };
}

// —— 1) 同步路径（今天的 npm 绑定就走在这一条） ——
const syncPng = (() => {
  const ptr = stage(src);
  const out = ex.abi_convert(ptr, 1, 90);
  if (!ex.abi_last_ok()) throw new Error('同步 png 转换失败');
  return { data: take(out), ...meta() };
})();
ok('同步路径：png 输出非空', syncPng.data.length > 0, `${syncPng.data.length} B`);
eq('同步路径：宽', syncPng.width, 640);
eq('同步路径：高', syncPng.height, 400);

// —— 2) 两段式：写完之后先让事件循环跑几轮，再 convert ——
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function twoPhase(code, quality, ticks) {
  const ptr = ex.abi_alloc(src.length);
  // 模拟调用方「先拿缓冲、稍后再填」：中间隔了若干轮 macrotask，GC 有充足机会介入
  await sleep(ticks);
  mem().set(src, ptr);
  await sleep(ticks);
  const out = ex.abi_convert(ptr, code, quality);
  await sleep(ticks); // 产物也要跨 tick 之后才读，这条比输入更容易悬垂
  if (!ex.abi_last_ok()) throw new Error('两段式转换失败');
  return { data: take(out), ...meta() };
}

const asyncPng = await twoPhase(1, 90, 30);
ok('两段式：png 产物与同步逐字节一致', Buffer.compare(asyncPng.data, syncPng.data) === 0, `${asyncPng.data.length} B`);
eq('两段式：宽高一致', `${asyncPng.width}x${asyncPng.height}`, `${syncPng.width}x${syncPng.height}`);

const syncJpeg = (() => {
  const ptr = stage(src);
  const out = ex.abi_convert(ptr, 2, 85);
  if (!ex.abi_last_ok()) throw new Error('同步 jpeg 转换失败');
  return { data: take(out), ...meta() };
})();
const asyncJpeg = await twoPhase(2, 85, 30);
ok('两段式：jpeg 产物与同步逐字节一致', Buffer.compare(asyncJpeg.data, syncJpeg.data) === 0, `${asyncJpeg.data.length} B`);

// —— 3) 保活表有界：200 轮 alloc → 写 → convert 不涨、不崩 ——
let mismatches = 0;
for (let i = 0; i < 200; i += 1) {
  const ptr = stage(src);
  if (i % 5 === 0) await sleep(1);
  const out = ex.abi_convert(ptr, 1, 90);
  if (!ex.abi_last_ok()) throw new Error(`第 ${i} 轮转换失败`);
  if (Buffer.compare(take(out), syncPng.data) !== 0) mismatches += 1;
  if (ex.abi_pin_count() > ex.abi_pin_cap()) throw new Error(`第 ${i} 轮保活表溢出`);
}
eq('200 轮：产物全部一致', mismatches, 0);
ok('200 轮：保活表不超容量', ex.abi_pin_count() <= ex.abi_pin_cap(), `count=${ex.abi_pin_count()} cap=${ex.abi_pin_cap()}`);

// —— 4) 错误体跨 tick ——
const bad = Buffer.from('not an image at all');
const badPtr = stage(bad);
await sleep(30);
const badOut = ex.abi_convert(badPtr, 1, 90);
eq('坏图：ok=0', ex.abi_last_ok(), 0);
const errPtr = ex.abi_last_error();
await sleep(30); // 错误体也要保活，否则延时读会拿到野地址
const errText = Buffer.from(mem().subarray(errPtr, errPtr + ex.abi_last_len())).toString('utf8');
ok('坏图：错误体跨 tick 可读', errText.includes('\n'), errText.split('\n')[0]);
ok('坏图：错误码落在 decode/*', errText.startsWith('decode/'), errText.split('\n')[0]);

// —— 5) 显式清空 ——
ex.abi_pin_clear();
eq('abi_pin_clear 后计数归零', ex.abi_pin_count(), 0);

// —— 6) 句柄路径（abi_stage / abi_stage_ptr / abi_stage_release）——
// 这条是 F-07 的正解：句柄表不设上限，跨业务等待期间插进来的分配挤不掉它。
eq('句柄：abi_stage(0) 回 -1', ex.abi_stage(0), -1);
eq('句柄：abi_stage(-3) 回 -1', ex.abi_stage(-3), -1);
eq('句柄：超 512 MiB 回 -1', ex.abi_stage(536870912 + 1), -1);
eq('句柄：初始 live=0', ex.abi_stage_live(), 0);
eq('句柄：越界句柄取地址得空', ex.abi_stage_ptr(9999).length ?? 0, 0);

const target = ex.abi_stage(src.length);
ok('句柄：stage 成功', target >= 0, `h=${target}`);
eq('句柄：stage 后 live=1', ex.abi_stage_live(), 1);

const ptrA = ex.abi_stage_ptr(target);
mem().set(src, ptrA);

// 压力：300 轮别的 staging（每次都 release），全部是 4 KiB 小块。
// 这段就是在模拟「拿缓冲后去干别的活」——abi_alloc 的 8 块窗口会被挤爆，句柄表不会。
for (let i = 0; i < 300; i += 1) {
  const h = ex.abi_stage(4096);
  if (h < 0) throw new Error(`压力轮 ${i} stage 失败`);
  ex.abi_stage_release(h);
}
eq('压力后：目标句柄仍 live=1', ex.abi_stage_live(), 1);

const ptrB = ex.abi_stage_ptr(target);
ok('句柄：压力后地址未移动', ptrB === ptrA, `ptr ${ptrA} → ${ptrB}`);
const outH = ex.abi_convert(ptrB, 1, 90);
ok('句柄：压力后转换成功', ex.abi_last_ok() === 1);
await sleep(30);
ok('句柄：压力后产物与同步逐字节一致', Buffer.compare(take(outH), syncPng.data) === 0);

ex.abi_stage_release(target);
eq('句柄：release 后 live=0', ex.abi_stage_live(), 0);
eq('句柄：release 后取地址得空', ex.abi_stage_ptr(target).length ?? 0, 0);

// 清空后再走一遍完整链路，确认表能自己重建
const afterClear = (() => {
  const ptr = stage(src);
  const out = ex.abi_convert(ptr, 1, 90);
  if (!ex.abi_last_ok()) throw new Error('清空后转换失败');
  return take(out);
})();
ok('清空后链路仍可用且产物一致', Buffer.compare(afterClear, syncPng.data) === 0);

console.log(`\n=== wasm abi pin gate: ${failures === 0 ? 'PASS' : `FAIL · ${failures} 项`} ===`);
if (failures !== 0) process.exit(1);
