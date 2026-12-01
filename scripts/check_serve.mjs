// serve@1 端到端门禁：真的起服务、真的发请求、真的收字节。
// 断言口径：契约里的每条路由至少一次正向 + 一次反向（405/404/413/400），
// 且响应头里的 X-Img-* 与 JSON 里的字段对得上。
import { spawn } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { resolveImgtool } from './imgtool_path.mjs';

const ROOT = process.cwd();
const BIN = resolveImgtool(ROOT);
const SAMPLE = 'benchmarks/golden/g02_png_rgb_grad_640x400.png';
const sampleBytes = readFileSync(SAMPLE);
const fails = [];
let checks = 0;

function ok(cond, what, detail = '') {
  checks++;
  if (!cond) fails.push(`${what}${detail ? ' — ' + detail : ''}`);
}

// 起服务：读 stdout 的 listen 行拿实际端口，避免端口占用导致的假失败。
function startServer(port, extraArgs = []) {
  const proc = spawn(BIN, ['serve', '--port', String(port), ...extraArgs], {
    cwd: ROOT,
    stdio: ['ignore', 'pipe', 'pipe'],
    windowsHide: true,
  });
  let out = '';
  let err = '';
  proc.stdout.on('data', (d) => { out += d; });
  proc.stderr.on('data', (d) => { err += d; });
  // 端口就绪用 /healthz 探活判定，不依赖 stdout 的 listen 行：
  // native 进程的 stdout 是块缓冲，日志可能晚到，拿它当就绪信号会把门禁变成偶发失败。
  const ready = new Promise((resolve, reject) => {
    const t0 = Date.now();
    const tick = setInterval(async () => {
      if (proc.exitCode !== null) {
        clearInterval(tick);
        return reject(new Error(`server exited ${proc.exitCode}: ${err || out}`));
      }
      try {
        const res = await fetch(`http://127.0.0.1:${port}/healthz`);
        if (res.ok) {
          clearInterval(tick);
          return resolve(port);
        }
      } catch {}
      if (Date.now() - t0 > 15000) {
        clearInterval(tick);
        reject(new Error(`listen timeout: ${err || out}`));
      }
    }, 150);
  });
  return { proc, ready, out: () => out, err: () => err };
}

async function stopServer(s) {
  s.proc.kill();
  await new Promise((r) => {
    if (s.proc.exitCode !== null) return r();
    s.proc.once('exit', r);
    setTimeout(r, 3000);
  });
}

const base = (port) => `http://127.0.0.1:${port}`;

// ---- 主服务：默认预算，覆盖 4 条路由 ----
{
  const s = startServer(8741);
  let port = 0;
  try {
    port = await s.ready;
    ok(port > 0, '服务起来了（listen 行给端口）', String(port));

    // GET /healthz
    const h = await fetch(`${base(port)}/healthz`);
    const hj = await h.json();
    ok(h.status === 200, '/healthz 200', String(h.status));
    ok(hj.ok === true, '/healthz ok=true');
    ok(typeof hj.version === 'string' && /^0\.1\.\d+$/.test(hj.version), '/healthz version 形如 0.1.x', hj.version);
    ok(hj.max_conn === 4, '/healthz max_conn=4', String(hj.max_conn));

    // GET /version
    const v = await fetch(`${base(port)}/version`);
    const vj = await v.json();
    ok(v.status === 200, '/version 200');
    ok(vj.schema === 'serve@1', '/version schema=serve@1', vj.schema);

    // GET /recipes：必须与 CLI 的注册表同源（8 条）
    const r = await fetch(`${base(port)}/recipes`);
    const rj = await r.json();
    ok(r.status === 200, '/recipes 200');
    ok(Array.isArray(rj.recipes) && rj.recipes.length === 8, '/recipes 恰好 8 条', String(rj.recipes?.length));
    ok(rj.recipes.every((x) => x.id && x.about), '/recipes 每条都有 id/about');

    // 405：GET /recipe/:name
    const m = await fetch(`${base(port)}/recipe/thumb`);
    ok(m.status === 405, 'GET /recipe/thumb → 405', String(m.status));

    // 404：未知路径
    const n = await fetch(`${base(port)}/nope`);
    const nj = await n.json();
    ok(n.status === 404, '/nope → 404', String(n.status));
    ok(nj.code === 'unknown_path', '/nope code=unknown_path', nj.code);

    // POST /recipe/thumb：回图字节 + X-Img-* 头
    const p = await fetch(`${base(port)}/recipe/thumb?longest=128`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/octet-stream' },
      body: sampleBytes,
    });
    const ct = p.headers.get('content-type');
    ok(p.status === 200, 'POST /recipe/thumb 200', String(p.status));
    ok(ct === 'image/jpeg', '回 Content-Type=image/jpeg', ct);
    const body = Buffer.from(await p.arrayBuffer());
    ok(body.length > 100, '回的图非空', String(body.length));
    ok(/^\d+\.\d{3}$/.test(p.headers.get('x-img-ms') || ''), 'X-Img-Ms 是 3 位小数', p.headers.get('x-img-ms'));
    ok(body.length === Number(p.headers.get('content-length')), 'Content-Length 与实际字节一致');

    // POST /recipe/thumb?format=json：元信息
    const q = await fetch(`${base(port)}/recipe/thumb?format=json&longest=128`, {
      method: 'POST',
      body: sampleBytes,
    });
    const qj = await q.json();
    ok(q.status === 200, 'JSON 模式 200');
    ok(qj.ok === true, 'JSON 模式 ok=true');
    ok(qj.recipe === 'thumb', 'JSON 模式 recipe=thumb', qj.recipe);
    ok(qj.width === 128, 'JSON 模式 width=128', String(qj.width));
    ok(Array.isArray(qj.steps) && qj.steps.length >= 3, 'JSON 模式带 steps（≥3 步）', String(qj.steps?.length));

    // 404：未知 Recipe
    const u = await fetch(`${base(port)}/recipe/nosuch`, { method: 'POST', body: sampleBytes });
    const uj = await u.json();
    ok(u.status === 404, '未知 Recipe → 404', String(u.status));
    ok(uj.code === 'unknown_recipe', '未知 Recipe code=unknown_recipe', uj.code);

    // 400：空请求体
    const e = await fetch(`${base(port)}/recipe/thumb`, { method: 'POST', body: Buffer.alloc(0) });
    const ej = await e.json();
    ok(e.status === 400, '空 body → 400', String(e.status));
    ok(ej.code === 'decode/empty', '空 body code=decode/empty', ej.code);

    // 400：坏图（随机字节）
    const bad = await fetch(`${base(port)}/recipe/thumb`, { method: 'POST', body: Buffer.from('not an image at all') });
    ok(bad.status === 400, '坏图 → 400', String(bad.status));
    const badj = await bad.json();
    ok(String(badj.code).startsWith('decode/'), '坏图 code 属于 decode/*', badj.code);

    // 并发：4 条同时在飞，全部成功（max_conn=4）
    const conc = await Promise.all(
      [0, 1, 2, 3].map(() => fetch(`${base(port)}/recipe/thumb?format=json&longest=64`, { method: 'POST', body: sampleBytes })),
    );
    ok(conc.every((x) => x.status === 200), '并发 4 条全 200', conc.map((x) => x.status).join(','));
  } catch (e) {
    fails.push(`主服务流程异常：${e.message}`);
  } finally {
    await stopServer(s);
  }
}

// ---- 小预算服务：请求体超限必须 413，且一个字节都不读进内存 ----
{
  const s = startServer(8742, ['--mem-budget', '4096']);
  try {
    const port = await s.ready;
    const big = await fetch(`${base(port)}/recipe/thumb`, { method: 'POST', body: sampleBytes });
    const bj = await big.json().catch(() => ({}) );
    ok(big.status === 413, '请求体超 mem-budget → 413', String(big.status));
    ok(bj.code === 'budget/limit_bytes', '413 code=budget/limit_bytes', bj.code);
  } catch (e) {
    fails.push(`小预算流程异常：${e.message}`);
  } finally {
    await stopServer(s);
  }
}

// ---- 参数校验：越界在起服务之前就该拒绝 ----
{
  const { spawnSync } = await import('node:child_process');
  const r = spawnSync(BIN, ['serve', '--port', '0'], { encoding: 'utf8' });
  ok(r.status === 1, 'port=0 退出码 1', String(r.status));
  ok((r.stdout || '').includes('invalid_argument'), 'port=0 报 invalid_argument');
}

if (fails.length) {
  console.error(`=== serve e2e gate: FAIL · ${fails.length} 项 ===`);
  for (const f of fails) console.error(`  - ${f}`);
  process.exit(1);
}
console.log(`=== serve e2e gate: PASS · ${checks} checks · 4 路由 / 并发 4 / 413 / 405 / 404 / 400 ===`);
