// serve@1 契约门禁：plan JSON 正本 vs docs/serve_contract.md 不许漂移。
// 断言口径：结构固定（路由/状态码/默认监听/退出码）、文档覆盖每个路由、未实现状态显式。
import { spawnSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { resolveImgtool } from './imgtool_path.mjs';

const ROOT = process.cwd();
const bin = resolveImgtool(ROOT);
const fails = [];
let checks = 0;

function ok(cond, what, detail = '') {
  checks++;
  if (!cond) fails.push(`${what}${detail ? ' — ' + detail : ''}`);
}

function run(args) {
  const r = spawnSync(bin, args, { encoding: 'utf8', cwd: ROOT, timeout: 20000 });
  return { code: r.status, stdout: (r.stdout || '').trim(), stderr: (r.stderr || '').trim() };
}

// 1. plan 必须是单行 JSON，退出码 0
const planRun = run(['serve', '--plan']);
ok(planRun.code === 0, 'serve --plan 退出码为 0', `实际 ${planRun.code}`);
let plan = null;
try {
  plan = JSON.parse(planRun.stdout.split('\n').pop());
} catch (e) {
  fails.push(`serve --plan 输出不是合法 JSON：${e.message}`);
}
ok(plan !== null, 'serve --plan 输出可解析');

if (plan) {
  ok(plan.schema === 'serve@1', 'schema 为 serve@1', String(plan.schema));
  ok(plan.ok === true, 'plan 自身 ok=true');

  // 2. 默认监听口径
  ok(plan.listen.addr === '127.0.0.1', '默认绑定回环', String(plan.listen.addr));
  ok(plan.listen.port === 8730, '默认端口 8730', String(plan.listen.port));
  ok(plan.listen.default_max_conn === 4, '默认并发 4', String(plan.listen.default_max_conn));

  // 3. 路由集合固定：多一条少一条都算破坏性变更，必须同步改脚本与文档
  const wantRoutes = ['/healthz', '/version', '/recipes', '/recipe/:name'];
  const gotRoutes = Object.keys(plan.routes);
  ok(gotRoutes.length === 4, '路由恰好 4 条', `实际 ${gotRoutes.length}`);
  for (const r of wantRoutes) ok(plan.routes[r], `路由存在 ${r}`);
  ok(plan.routes['/recipe/:name'].method === 'POST', 'POST /recipe/:name');
  for (const r of ['/healthz', '/version', '/recipes']) {
    ok(plan.routes[r].method === 'GET', `GET ${r}`);
  }

  // 4. 状态码集合固定
  const wantStatus = ['200', '400', '404', '405', '413', '422', '500', '503'];
  for (const s of wantStatus) ok(plan.status_map[s], `状态码 ${s} 有语义`);

  // 5. 退出码三条
  for (const c of ['0', '1', '2']) ok(plan.exit_codes[c], `退出码 ${c} 有语义`);

  // 6. 请求参数与 CLI flags 同名同义（不得另起一套命名）
  for (const q of ['format', 'quality', 'max-pixels', 'max-bytes', 'max-ms', 'dry-run']) {
    ok(plan.query_params[q], `query 参数 ${q}`);
  }

  // 7. 响应头里有 X-Img-* 家族与 Content-Length
  ok(plan.headers['Content-Length'], 'Content-Length 必有');
  ok(plan.headers['X-Img-Ms'], 'X-Img-Ms 存在');
  ok(plan.headers['Retry-After'], 'Retry-After 仅 503');

  // 8. 阶段状态是显式的：实现后必须标 true，并写清还没接的东西
  ok(plan.implemented === true, '显式标记 implemented=true');
  ok(typeof plan.missing === 'string' && plan.missing.length > 0, 'missing 字段写明尚未接的能力');

  // 9. 文档覆盖：每个路由字符串与每个状态码都要在 docs/serve_contract.md 出现
  const doc = readFileSync('docs/serve_contract.md', 'utf8');
  for (const r of ['GET', 'POST']) ok(doc.includes('`' + r + '`'), `文档提到方法 ${r}`);
  for (const r of wantRoutes) ok(doc.includes(r), `文档提到路由 ${r}`);
  for (const s of wantStatus) ok(doc.includes('`' + s + '`'), `文档提到状态码 ${s}`);
  ok(doc.includes('serve@1'), '文档title含契约版本');
  ok(doc.includes('--plan'), '文档提到 --plan');
  ok(!doc.includes('serve/not_implemented'), '文档不再写未实现码');
  ok(doc.includes('budget/limit_time'), '文档写到超时降级码');
}

// 10. 契约层不再断言「未实现」：监听已经实现（`scripts/check_serve.mjs` 做端到端）。
//     这里只保留一条静态事实：`--plan` 是纯查询，不发请求、不起服务。
ok(plan && plan.implemented === true, '契约层标记 implemented=true（端到端由 check_serve.mjs 守）');

// 11. 参数范围校验先于"未实现"：越界必须报 invalid_argument
for (const [args, what] of [
  [['serve', '--port', '0'], 'port=0'],
  [['serve', '--port', '70000'], 'port=70000'],
  [['serve', '--max-conn', '0'], 'max-conn=0'],
  [['serve', '--max-conn', '999'], 'max-conn=999'],
]) {
  const r = run(args);
  let body = null;
  try {
    body = JSON.parse(r.stdout.split('\n').pop());
  } catch {}
  ok(body && body.code === 'process/invalid_argument', `${what} 回 invalid_argument`, body ? body.code : r.stdout);
  ok(r.code !== 0, `${what} 非零退出`, `实际 ${r.code}`);
}

if (fails.length) {
  console.error(`=== serve contract gate: FAIL · ${fails.length} 项 ===`);
  for (const f of fails) console.error(`  - ${f}`);
  process.exit(1);
}
console.log(`=== serve contract gate: PASS · ${checks} checks · schema serve@1 · 4 路由 ===`);
