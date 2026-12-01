#!/usr/bin/env node
// 展示页门禁：构建 playground.js、验证导出与语义、检查页面结构与模块链接、核对口径数字。

import { existsSync, copyFileSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { spawnSync } from "node:child_process";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const DOCS = join(ROOT, "docs");
const INDEX = join(DOCS, "index.html");
const APP = join(DOCS, "app.js");
const CSS = join(DOCS, "style.css");
const JS_BUILD = join(
  ROOT,
  "_build/js/release/build/walkzzz/image.mbt/playground/playground.js",
);
const JS_DOCS = join(DOCS, "playground.js");

let failures = 0;
let checks = 0;
function check(name, ok, detail) {
  checks += 1;
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? `  (${detail})` : ""}`);
  if (!ok) failures += 1;
}

check("docs/index.html exists", existsSync(INDEX));
if (!existsSync(INDEX)) process.exit(1);

const html = readFileSync(INDEX, "utf8");
const appJs = readFileSync(APP, "utf8");
const css = readFileSync(CSS, "utf8");

check("index.html mentions image.mbt + 18 种格式", html.includes("image.mbt") && html.includes("18 种"));
check("index.html loads app.js / style.css", html.includes("app.js") && html.includes("style.css"));
check("app.js imports playground.js", appJs.includes('from "./playground.js"'));

const sections = ["features", "demo", "start", "api", "quality", "docs"];
check(
  "分区锚点齐全",
  sections.every((id) => html.includes(`id="${id}"`) && html.includes(`href="#${id}"`)),
  sections.join(", "),
);
check("顶部导航存在", html.includes('class="nav"'));

const hooks = [
  "hero-qr",
  "hero-version",
  "hero-exports",
  "hero-size",
  "hero-status",
  "qr-text",
  "qr-module",
  "qr-img",
  "qr-out",
  "filter-text",
  "filter-brightness",
  "filter-blur",
  "filter-img",
  "filter-out",
  "summary-out",
];
for (const id of hooks) check(`演示钩子: ${id}`, html.includes(`id="${id}"`));
for (const run of ["qr", "filter", "summary"]) {
  check(`演示动作: data-run=${run}`, html.includes(`data-run="${run}"`));
}

check("主题切换按钮", html.includes('id="theme-toggle"'));
check("主题持久化", appJs.includes("image-mbt-theme") && appJs.includes("localStorage"));
check("深浅主题样式", css.includes("[data-theme='dark']"));
check("无外链 CDN 静态资源", !/https?:\/\/[^"']+\.(css|js)(\?|")/.test(html));
check(
  "Open Graph 信息",
  ["og:title", "og:description", "og:url"].every((key) => html.includes(key)),
);

const moduleLinks = [...html.matchAll(/blob\/main\/([^")\s]+)\/README\.md/g)].map(
  (match) => match[1],
);
check(
  "模块链接 ≥ 10 且文件存在",
  moduleLinks.length >= 10 && moduleLinks.every((pkg) => existsSync(join(ROOT, pkg, "README.md"))),
  `${moduleLinks.length} 个链接`,
);
check(
  "6 个顶层模块均有文档入口",
  [
    "image.core",
    "image.codec",
    "image.process",
    "image.photography",
    "image.vision",
    "image.domain",
  ].every((pkg) => html.includes(`${pkg}/README.md`) || html.includes(`${pkg}/README.md`)),
);

const moonVersion =
  readFileSync(join(ROOT, "moon.mod"), "utf8").match(/version = "([^"]+)"/)?.[1] ?? "";
check("页面版本 = moon.mod", moonVersion.length > 0 && html.includes(`v${moonVersion}`), moonVersion);

const readme = readFileSync(join(ROOT, "README.md"), "utf8");
const badgeTests = Number(
  (readme.match(/badge\/tests-([\d_]+)/)?.[1] ?? "").replace(/_/g, ""),
);
const badgeCoverage = readme.match(/badge\/coverage-([\d.]+)/)?.[1] ?? "";
const badgePackages = Number(readme.match(/badge\/packages-(\d+)/)?.[1] ?? 0);
check(
  "页面每后端测试数 = README",
  badgeTests > 0 && html.includes(`${badgeTests} × 4`),
  `README=${badgeTests}`,
);
check(
  "页面四后端合计",
  badgeTests > 0 && html.includes(String(badgeTests * 4)),
  String(badgeTests * 4),
);
check(
  "页面覆盖率 = README",
  badgeCoverage.length > 0 && html.includes(`覆盖率 ${badgeCoverage}%`),
  badgeCoverage,
);
check("页面包数 = README", badgePackages > 0 && html.includes(String(badgePackages)), String(badgePackages));
check("页面变异 12 / 12", html.includes("12 / 12"));

const build = spawnSync("moon", ["build", "--target", "js", "--release", "playground"], {
  cwd: ROOT,
  encoding: "utf8",
  shell: process.platform === "win32",
  timeout: 1800000,
});
check("build playground js", build.status === 0, (build.stderr ?? "").slice(0, 300));
if (build.status !== 0) process.exit(1);
check("playground.js build exists", existsSync(JS_BUILD));
if (!existsSync(JS_BUILD)) process.exit(1);

copyFileSync(JS_BUILD, JS_DOCS);
check("docs/playground.js exists", existsSync(JS_DOCS));

const mod = await import(pathToFileURL(JS_DOCS).href);
for (const name of [
  "img_version",
  "img_qr_png_hex",
  "img_qr_filter_png_hex",
  "img_png_summary",
  "img_partial_demo",
  "img_partial_scan",
  "img_partial_plan",
  "img_budget",
  "img_partial_plan_at",
  "img_recipe_run",
]) {
  check(`export: ${name}`, typeof mod[name] === "function");
}

// 一趟出表 + 挑档：与 CLI `previews --partial-plan --max-bytes` 同构
const parsePlanAt = (bytes) => {
  try {
    return JSON.parse(mod.img_partial_plan_at(bytes));
  } catch {
    return null;
  }
};
const atNoLimit = parsePlanAt(400000);
const atSmall = parsePlanAt(4000);
check(
  "plan_at 一趟同时给表与挑档",
  Boolean(atNoLimit && atNoLimit.budget && atNoLimit.budget.plan_derived === true),
  atNoLimit && atNoLimit.budget ? atNoLimit.budget.scan_no : null,
);
check(
  "plan_at 走字节轴",
  Boolean(atNoLimit && atNoLimit.budget_axis === undefined && atNoLimit.budget.budget_axis === "bytes"),
  atNoLimit && atNoLimit.budget ? atNoLimit.budget.budget_axis : null,
);
const atRows = atNoLimit && Array.isArray(atNoLimit.plan) ? atNoLimit.plan : [];
check(
  "plan_at 每档带 fit 布尔",
  atRows.length > 0 && atRows.every((r) => typeof r.fit === "boolean"),
  `${atRows.length} rows`,
);
check(
  "plan_at 挑档与代价表一致",
  Boolean(atNoLimit && atNoLimit.budget.scan_no === atRows[atRows.length - 1].scan),
  atNoLimit && atNoLimit.budget ? atNoLimit.budget.scan_no : null,
);
check(
  "plan_at 预算不够时不给假答案",
  Boolean(atSmall && atSmall.budget && atSmall.budget.fit === false && atSmall.budget.scan_no === 0),
  atSmall && atSmall.budget ? `${atSmall.budget.scan_no}/${atSmall.budget.png_bytes}` : null,
);
check(
  "plan_at 不可满足仍给参考帧 hex",
  Boolean(atSmall && typeof atSmall.hex === "string" && atSmall.hex.length > 100),
  atSmall ? atSmall.hex.length : 0,
);

check("img_version = moon.mod", mod.img_version() === moonVersion, mod.img_version());
const qr = mod.img_qr_png_hex("hello", 4, 2);
// 体积不设硬阈值：QR 图像分辨率小、调色板化后 300B 级就够（旧阈值 >1000 是错的）。
check(
  "QR 生成 PNG（签名 + IEND + 可解析）",
  qr.startsWith("89504e47") && qr.endsWith("49454e44ae426082") && qr.length > 200,
  `${qr.length} hex chars`,
);
const summary = mod.img_png_summary(qr);
check(
  "PNG 摘要含格式与尺寸",
  summary.includes("PNG") && /\d+x\d+/.test(summary),
  summary,
);
const filtered = mod.img_qr_filter_png_hex("hello", 30, 1);
check(
  "滤镜输出为有效 PNG 且与原图不同",
  filtered.startsWith("89504e47") && filtered !== qr,
  `${filtered.length} hex chars`,
);
const dark = mod.img_qr_filter_png_hex("hello", -100, 3);
check("滤镜参数生效（不同结果）", dark !== filtered && dark !== qr);

// 半扫描滑杆：一次调用回结构化帧（png + 停点读数），字节越多成型帧越大
const parsePartial = (pct) => {
  try {
    return JSON.parse(mod.img_partial_demo(pct));
  } catch {
    return null;
  }
};
const p10 = parsePartial(10);
const p90 = parsePartial(90);
check(
  "半扫描 10% 返回结构化帧（PNG 签名）",
  Boolean(p10) && typeof p10.png === "string" && p10.png.startsWith("89504e47") && p10.png.length > 400,
  p10 ? `${p10.png.length} hex chars` : "null",
);
check(
  "半扫描停点读数自洽",
  Boolean(p10) &&
    p10.scan >= 0 &&
    p10.total > 0 &&
    p10.done <= p10.total &&
    p10.fed > 0 &&
    p10.fed < p10.jpeg &&
    typeof p10.stuck === "boolean",
  p10 ? `scan=${p10.scan} ${p10.done}/${p10.total} fed=${p10.fed}/${p10.jpeg} stuck=${p10.stuck}` : "null",
);
check(
  "半扫描进度影响成型帧",
  Boolean(p90) && Boolean(p10) && p90.png !== p10.png && p90.png.length > p10.png.length,
  p10 && p90 ? `${p10.png.length} → ${p90.png.length} hex chars` : "null",
);

// 按扫描停：停在扫描边界（scan_complete），且扫描数决定上限
const parseScan = (k) => {
  try {
    return JSON.parse(mod.img_partial_scan(k));
  } catch {
    return null;
  }
};
const s1 = parseScan(1);
check(
  "按扫描停 k=1 为有效 PNG 且报告扫描总数",
  Boolean(s1) && s1.png.startsWith("89504e47") && s1.scans > 1 && s1.complete === true,
  s1 ? `scans=${s1.scans} ${s1.done}/${s1.total}` : "null",
);
const sLast = s1 ? parseScan(s1.scans) : null;
check(
  "解完全部扫描 = 整帧（帧不同于第 1 条）",
  Boolean(s1) && Boolean(sLast) && sLast.png !== s1.png && sLast.png.length > s1.png.length,
  s1 && sLast ? `${s1.png.length} → ${sLast.png.length} hex chars` : "null",
);

// 停点代价表：K=1..总数，字节位置与帧体积都要单调
let plan = null;
try {
  plan = JSON.parse(mod.img_partial_plan());
} catch {
  plan = null;
}
const planRows = plan && Array.isArray(plan.plan) ? plan.plan : [];
check(
  "停点代价表覆盖全部扫描",
  planRows.length === (s1 ? s1.scans : 0) && planRows.length > 1 && planRows[0].scan === 1,
  plan ? `${planRows.length} rows / scans=${plan.scans} / jpeg=${plan.jpeg}` : "null",
);
let monotone = planRows.length > 1;
for (let i = 1; i < planRows.length; i++) {
  if (!(planRows[i].bytes >= planRows[i - 1].bytes)) monotone = false;
  if (!(planRows[i].png >= planRows[i - 1].png)) monotone = false;
}
check(
  "代价表字节与帧体积单调不减",
  monotone && planRows[planRows.length - 1].png === sLast.png.length / 2,
  planRows.length ? `${planRows[0].bytes}B/${planRows[0].png}B → ${planRows[planRows.length - 1].bytes}B/${planRows[planRows.length - 1].png}B` : "null",
);


// 预算反解：体积 → 停点，必须和代价表对齐（同一图同一参数，结果确定）
const parseBudget = (kb) => {
  try {
    return JSON.parse(mod.img_budget(kb));
  } catch {
    return null;
  }
};
const b120 = parseBudget(120);
const expect120 = planRows.filter((r) => r.png <= 120 * 1024).pop();
check(
  "预算反解 120KB 命中代价表档位",
  Boolean(b120) &&
    Boolean(expect120) &&
    b120.scan === expect120.scan &&
    b120.png === expect120.png &&
    b120.fit === true &&
    typeof b120.hex === "string" &&
    b120.hex.startsWith("89504e47"),
  b120 ? `budget 120KB → K${b120.scan} ${b120.png}B / expect K${expect120 ? expect120.scan : "?"}` : "null",
);
const b8 = parseBudget(8);
check(
  "预算反解 8KB 退化为最小档且标记 fit=false",
  Boolean(b8) && b8.fit === false && b8.scan === 1 && planRows.length > 0 && b8.png === planRows[0].png,
  b8 ? `budget 8KB → K${b8.scan} ${b8.png}B fit=${b8.fit}` : "null",
);
const b300 = parseBudget(300);
check(
  "预算反解 300KB 一路解到底",
  Boolean(b300) && b300.fit === true && b300.scan === planRows.length && planRows.length > 1,
  b300 ? `budget 300KB → K${b300.scan}/${planRows.length} ${b300.png}B` : "null",
);
// Recipe 五张卡：回执结构、尺寸语义、步骤链稳定性（ms 由库里 StepRec 给，页面不自计时）
const parseRecipe = (name, longest, quality, block) => {
  try {
    return JSON.parse(mod.img_recipe_run(name, longest, quality, block));
  } catch {
    return null;
  }
};
const RECIPES = [
  ["thumb", 128, 85, 8],
  ["avatar", 160, 85, 8],
  ["doc-scan", 0, 85, 8],
  ["ecom-white", 0, 85, 24],
  ["sanitize", 0, 85, 16],
];
const cardCount = (html.match(/class="recipe-card"/g) ?? []).length;
check(
  "页面 5 张 Recipe 卡 + 步骤条钩子",
  cardCount === 5 &&
    RECIPES.every(([n]) => html.includes(`data-recipe="${n}"`)) &&
    html.includes("step-bar") &&
    html.includes("rc-meta"),
  `${cardCount} cards`,
);
check(
  "app.js 绑定 recipe 动作与回执",
  appJs.includes("img_recipe_run") && appJs.includes("renderStepBar") && appJs.includes("dataset.recipe"),
);

const outs = new Map(RECIPES.map(([n, l, q, b]) => [n, parseRecipe(n, l, q, b)]));
const allRecipes = [...outs.values()];
check(
  "五条 Recipe 全部可跑（PNG 签名 + 多步）",
  allRecipes.every(
    (o) =>
      o &&
      o.ok === true &&
      typeof o.png === "string" &&
      o.png.startsWith("89504e47") &&
      Array.isArray(o.steps) &&
      o.steps.length > 1 &&
      o.steps.every((step) => typeof step.ms === "number" && step.ms >= 0),
  ),
  [...outs.entries()].map(([n, o]) => (o ? `${n}:${o.steps.length}步` : `${n}:null`)).join(" "),
);
check(
  "total_ms = Σ steps[].ms（页面读数与 CLI 同源）",
  allRecipes.every(
    (o) => o && Math.abs(o.steps.reduce((acc, step) => acc + step.ms, 0) - o.total_ms) <= o.steps.length * 0.01 + 0.01,
  ),
  allRecipes.filter(Boolean).map((o) => `${o.recipe}:${o.total_ms}`).join(" "),
);
const thumbOut = outs.get("thumb");
check(
  "thumb 最长边生效",
  Boolean(thumbOut) && thumbOut.w === 128 && thumbOut.h === 80,
  thumbOut ? `${thumbOut.w}x${thumbOut.h}` : "null",
);
const avatarOut = outs.get("avatar");
check(
  "avatar 输出正方形且边长 = 滑杆",
  Boolean(avatarOut) && avatarOut.w === avatarOut.h && avatarOut.w === 160,
  avatarOut ? `${avatarOut.w}x${avatarOut.h}` : "null",
);
const docOut = outs.get("doc-scan");
check(
  "doc-scan 落 1 通道",
  Boolean(docOut) && docOut.ch === 1,
  docOut ? `${docOut.ch}ch ${docOut.format}` : "null",
);
const ecomOut = outs.get("ecom-white");
check(
  "ecom-white 输出白底方图",
  Boolean(ecomOut) && ecomOut.w === ecomOut.h && ecomOut.w >= 480,
  ecomOut ? `${ecomOut.w}x${ecomOut.h}` : "null",
);
const sanOut = outs.get("sanitize");
check(
  "sanitize 走 strict 档（打码 + 模糊）",
  Boolean(sanOut) && sanOut.steps.some((step) => step.step === "policy" && step.note.includes("blur=true")),
  sanOut ? sanOut.steps.map((step) => step.step).join(">") : "null",
);
const chain = ["doc-scan", "doc-scan"].map((n) => parseRecipe(n, 0, 85, 8));
check(
  "步骤链稳定（同名同序，ms 可抖动）",
  Boolean(chain[0]) &&
    Boolean(chain[1]) &&
    JSON.stringify(chain[0].steps.map((step) => step.step)) ===
      JSON.stringify(chain[1].steps.map((step) => step.step)),
  chain[0] ? chain[0].steps.map((step) => step.step).join(">") : "null",
);

console.log(`\n=== pages check: ${failures === 0 ? "PASS" : `FAIL (${failures})`} · ${checks} checks ===`);
if (failures > 0) process.exit(1);