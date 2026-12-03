#!/usr/bin/env node
// check-modules.mjs — 按模块分批跑 `moon check`，避免全仓四目标检查把内存打满
//
// 用法：
//   node scripts/check-modules.mjs                  # 等价 moon check --deny-warn --target all，但按模块串行
//   node scripts/check-modules.mjs --target=native
//   node scripts/check-modules.mjs --modules=image.codec
//
// 与 test-modules.mjs 同一套分组：组 = 一个 moon 模块，组内多包走 `moon check -p a -p b`。

import { spawnSync } from 'node:child_process';
import { readdirSync, readFileSync, statSync, writeFileSync, mkdirSync } from 'node:fs';
import { join, relative, basename } from 'node:path';

const ROOT = process.cwd();
const SKIP = new Set(['_build', '.mooncakes', '.git', 'node_modules', '.deveco', '.arts', '_coverage']);
const PACKAGE_FILES = new Set(['moon.pkg', 'moon.pkg.json']);

const args = process.argv.slice(2);
const opt = k => {
  const hit = args.find(a => a.startsWith(`--${k}=`));
  return hit ? hit.split('=').slice(1).join('=') : undefined;
};
const target = opt('target') ?? 'all';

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

function scan() {
  const out = [];
  const walk = dir => {
    if (SKIP.has(basename(dir))) return;
    let entries = [];
    try {
      entries = readdirSync(dir);
    } catch {
      return;
    }
    if (entries.some(e => PACKAGE_FILES.has(e))) {
      let modDir = dir;
      while (modDir !== ROOT) {
        const hasMod = ['moon.mod', 'moon.mod.json'].some(f => {
          try {
            return statSync(join(modDir, f)).isFile();
          } catch {
            return false;
          }
        });
        if (hasMod) break;
        modDir = join(modDir, '..');
      }
      const mod = modName(modDir);
      if (mod) {
        const rel = relative(modDir, dir).replace(/\\/g, '/');
        const dirRel = relative(ROOT, dir).replace(/\\/g, '/') || '.';
        out.push({ module: modDir === ROOT ? '.' : basename(modDir), pkg: rel ? `${mod}/${rel}` : mod, dir: dirRel });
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

const pkgs = scan();
const filter = opt('modules');
const groups = new Map();
for (const p of pkgs) {
  if (filter && !filter.split(',').includes(p.module)) continue;
  if (!groups.has(p.module)) groups.set(p.module, []);
  groups.get(p.module).push(p.dir);
}
if (!groups.size) {
  console.error('没有匹配到模块');
  process.exit(1);
}

mkdirSync(join(ROOT, '_build', 'checklogs'), { recursive: true });
const failed = [];
const done = [];
for (const [mod, list] of groups) {
  const t0 = Date.now();
  // moon check 的 -p 是目录（--package-path 只能给一次），所以组内逐目录串行
  let text = '';
  let ok = true;
  for (const dir of list) {
    const r = spawnSync('moon', ['check', '--deny-warn', '--target', target, '-p', dir], {
      cwd: ROOT,
      encoding: 'utf8',
      maxBuffer: 64 * 1024 * 1024,
    });
    text += `${r.stdout ?? ''}${r.stderr ?? ''}`;
    if ((r.status ?? 1) !== 0) {
      ok = false;
      break;
    }
  }
  writeFileSync(join(ROOT, '_build', 'checklogs', `${mod.replace(/[^\w.-]/g, '_')}.log`), text, 'utf8');
  const secs = Math.round((Date.now() - t0) / 100) / 10;
  if (!ok) failed.push(mod);
  done.push({ module: mod, ok, seconds: secs, packages: list.length });
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${mod.padEnd(16)} ${list.length} 包 · ${secs}s`);
  if (!ok) console.log(text.trim().split('\n').slice(-12).join('\n'));
}

console.log(JSON.stringify({ schema: 'check-modules@1', target, ok: failed.length === 0, failed, groups: done }, null, 2));
process.exit(failed.length ? 1 : 0);
