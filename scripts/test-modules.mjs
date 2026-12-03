#!/usr/bin/env node
// test-modules.mjs — 按模块分批跑测试/覆盖率，避免全仓 `moon test` 一次编译链接所有包把内存打爆
//
// 用法：
//   node scripts/test-modules.mjs                          # native 全套，按 12 组串行
//   node scripts/test-modules.mjs --target=wasm-gc
//   node scripts/test-modules.mjs --modules=image.codec,image.core
//   node scripts/test-modules.mjs --coverage               # 逐组带覆盖率，最后合并出 summary
//   node scripts/test-modules.mjs --coverage --check       # 跑完顺带跑覆盖率门槛（min 80.5）
//
// 设计要点：
// 1. 组 = 一个 moom 模块（根模块 + 11 个子模块），组内多包走 `moon test -p a -p b` 一次调用，
//    共享根目录 `_build` 的编译缓存，内存峰值 ≈ 单个模块而不是整个 workspace。
// 2. 全程串行（组间不并行），组内默认 `--no-parallelize`；每组日志落 `_build/testlogs/`。
// 3. `--coverage` 时每组的 `moonbit_coverage_*.txt` 累积在同一 `_build`，跑完统一
//    `moon coverage report -f summary > _build/coverage-summary.txt`。

import { spawnSync } from 'node:child_process';
import { readdirSync, readFileSync, statSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { join, relative, basename } from 'node:path';

const ROOT = process.cwd();
const SKIP = new Set(['_build', '.mooncakes', '.git', 'node_modules', '.deveco', '.arts', '_coverage']);
const PACKAGE_FILES = new Set(['moon.pkg', 'moon.pkg.json']);

const args = process.argv.slice(2);
const opt = k => {
  const hit = args.find(a => a.startsWith(`--${k}=`));
  return hit ? hit.split('=').slice(1).join('=') : undefined;
};
const flag = k => args.includes(`--${k}`);
const target = opt('target') ?? 'native';
const coverage = flag('coverage');
const check = flag('check');
const parallel = flag('parallel'); // 默认串行；显式 --parallel 才放开包内并行

/** 读模块名（`name = "walkzzz/..."`） */
function modName(dir) {
  for (const f of ['moon.mod', 'moon.mod.json']) {
    try {
      const text = readFileSync(join(dir, f), 'utf8');
      const m = text.match(/^\s*"name"\s*:\s*"([^"]+)"/m) ?? text.match(/^\s*name\s*=\s*"([^"]+)"/m);
      if (m) return m[1];
    } catch {}
  }
  return null;
}

/** 扫描所有包目录，返回 { module, pkg, files } 列表 */
function scan() {
  const out = [];
  const walk = dir => {
    const name = basename(dir);
    if (SKIP.has(name)) return;
    let entries = [];
    try {
      entries = readdirSync(dir);
    } catch {
      return;
    }
    const isPkg = entries.some(e => PACKAGE_FILES.has(e));
    if (isPkg) {
      // 归属模块 = 向上找到最近一个带 moon.mod 的目录
      let modDir = dir;
      while (modDir !== ROOT) {
        if (['moon.mod', 'moon.mod.json'].some(f => {
          try {
            return statSync(join(modDir, f)).isFile();
          } catch {
            return false;
          }
        })) {
          break;
        }
        modDir = join(modDir, '..');
      }
      const mod = modName(modDir);
      if (mod) {
        const rel = relative(modDir, dir).replace(/\\/g, '/');
        out.push({ module: modDir === ROOT ? '.' : basename(modDir), pkg: rel ? `${mod}/${rel}` : mod });
      }
    }
    for (const e of entries) {
      const p = join(dir, e);
      try {
        if (statSync(p).isDirectory()) walk(p);
      } catch {}
    }
  };
  walk(ROOT);
  return out;
}

function run(cmdArgs, logFile) {
  const r = spawnSync('moon', cmdArgs, { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
  const text = `${r.stdout ?? ''}${r.stderr ?? ''}`;
  if (logFile) writeFileSync(logFile, text, 'utf8');
  return { status: r.status ?? 1, text };
}

const parseTotal = text => {
  const m = text.match(/Total tests:\s+(\d+),\s+passed:\s+(\d+),\s+failed:\s+(\d+)/);
  return m ? { total: Number(m[1]), passed: Number(m[2]), failed: Number(m[3]) } : null;
};

async function main() {
  const pkgs = scan();
  if (!pkgs.length) {
    console.error('未扫描到任何 moon 包');
    process.exit(1);
  }
  const filter = opt('modules');
  const groups = new Map();
  for (const p of pkgs) {
    if (filter && !filter.split(',').includes(p.module)) continue;
    if (!groups.has(p.module)) groups.set(p.module, []);
    groups.get(p.module).push(p.pkg);
  }
  if (!groups.size) {
    console.error(`--modules=${filter} 没有匹配到模块`);
    process.exit(1);
  }

  mkdirSync(join(ROOT, '_build', 'testlogs'), { recursive: true });
  if (coverage) {
    // 清掉上一轮覆盖文件，避免陈旧数据混进来
    try {
      for (const f of readdirSync(join(ROOT, '_build'))) {
        if (/^moonbit_coverage_.*\.txt$/.test(f)) rmSync(join(ROOT, '_build', f));
      }
    } catch {}
  }

  const summary = [];
  let total = 0;
  let passed = 0;
  let failed = 0;
  const failedGroups = [];

  for (const [mod, list] of groups) {
    const t0 = Date.now();
    process.stdout.write(`[${mod}] ${list.length} 包 … `);
    const cmdArgs = ['test', '--target', target];
    if (coverage) cmdArgs.push('--enable-coverage');
    if (!parallel) cmdArgs.push('--no-parallelize');
    for (const p of list) cmdArgs.push('-p', p);
    const r = run(cmdArgs, join(ROOT, '_build', 'testlogs', `${mod.replace(/[^\w.-]/g, '_')}.log`));
    const s = parseTotal(r.text);
    const secs = Math.round((Date.now() - t0) / 100) / 10;
    if (s) {
      total += s.total;
      passed += s.passed;
      failed += s.failed;
      if (s.failed > 0) failedGroups.push(mod);
      console.log(`tests ${s.total} / failed ${s.failed} · ${secs}s`);
    } else {
      failedGroups.push(mod);
      console.log(`无 Total 行（exit ${r.status}）· ${secs}s · 见 _build/testlogs`);
    }
    summary.push({ module: mod, packages: list.length, seconds: secs, exit: r.status, ...(s ?? {}) });
  }

  if (coverage) {
    process.stdout.write('[coverage] 合并报告 … ');
    const rep = run(['coverage', 'report', '-f', 'summary']);
    writeFileSync(join(ROOT, '_build', 'coverage-summary.txt'), rep.text, 'utf8');
    const m = rep.text.match(/^Total:\s+(\d+)\/(\d+)\s*$/m);
    if (m) {
      const covered = Number(m[1]);
      const lines = Number(m[2]);
      const percent = Number(((covered / lines) * 100).toFixed(2));
      console.log(`${covered}/${lines} = ${percent}%`);
      summary.push({ module: 'COVERAGE', covered, lines, percent });
    } else {
      console.log('未能解析 Total 行（见 _build/coverage-summary.txt）');
      failedGroups.push('coverage');
    }
  }

  const result = { schema: 'test-modules@1', target, coverage, total, passed, failed, failedGroups, groups: summary };
  console.log(JSON.stringify(result, null, 2));

  if (check && coverage) {
    const age = spawnSync('node', ['scripts/check_coverage.mjs', join(ROOT, '_build', 'coverage-summary.txt')], {
      cwd: ROOT,
      encoding: 'utf8',
    });
    process.stdout.write(age.stdout ?? '');
    process.stderr.write(age.stderr ?? '');
    if (age.status !== 0) process.exit(age.status ?? 1);
  }

  process.exit(failed > 0 || failedGroups.length > 0 ? 1 : 0);
}

await main();
