#!/usr/bin/env node
// Recipe 索引页双向比对：注册表 ⇄ docs/recipes.md ⇄ MCP 工具 ⇄ Pages 卡。
//
// 三类红灯：
//   1) 生成物漂移（表格里的用途/步骤链/尺寸与注册表不一致）；
//   2) 名字集合不等（注册表多一条但表格少一行，或表格里出现注册表没有的名字）；
//   3) 出口缺件（有这条 Recipe 但 MCP 没有同名工具、Pages 没有卡）。

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { collectRecipes, renderRecipes, mcpName, readSurfaces } from "./recipes_source.mjs";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const MD = join(ROOT, "docs", "recipes.md");

let failures = 0;
const check = (name, ok, detail) => {
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${detail ? `  (${detail})` : ""}`);
  if (!ok) failures += 1;
};

let md = "";
try {
  md = readFileSync(MD, "utf8");
  check("docs/recipes.md 存在", true, `${md.split("\n").length} 行`);
} catch {
  check("docs/recipes.md 存在", false, "跑 node scripts/gen_recipes.mjs");
  process.exit(1);
}

const version =
  readFileSync(join(ROOT, "moon.mod"), "utf8").match(/version\s*=\s*"([^"]+)"/)?.[1] ?? "";
const rows = collectRecipes(ROOT);
const surfaces = readSurfaces(ROOT);
const pages = new Set(rows.filter((r) => surfaces.html.includes(`data-recipe="${r.name}"`)).map((r) => r.name));
const mcp = new Set(
  rows.filter((r) => surfaces.server.includes(`"${mcpName(r.name)}"`)).map((r) => mcpName(r.name)),
);

// 1) 生成物漂移：整篇比对，首个差异行号直接给出来
const expected = renderRecipes(rows, { version, pages, mcp });
const cur = md.split("\n");
const exp = expected.split("\n");
const diffAt = cur.findIndex((line, i) => line !== exp[i]);
check(
  "生成物与注册表一致",
  diffAt === -1 && cur.length === exp.length,
  diffAt === -1 ? `${rows.length} 条 · ${version}` : `首个差异在第 ${diffAt + 1} 行`,
);

// 2) 名字集合双向相等（表格行以 `| \`name\` |` 开头）
const tableNames = [...md.matchAll(/^\| `([^`]+)` \|/gm)].map((m) => m[1]);
const registryNames = rows.map((r) => r.name);
const sortJoin = (arr) => [...arr].sort().join(",");
check(
  "注册表与表格名字集合相等（双向）",
  sortJoin(tableNames) === sortJoin(registryNames),
  `表 ${tableNames.length} / 注 ${registryNames.length}`,
);
check(
  "表格无重名行",
  new Set(tableNames).size === tableNames.length,
  `${tableNames.length} 行`,
);

// 3) 出口缺件：每条 Recipe 都该有 MCP 工具；页面允许只演一部分（当前 5 条）
const missingMcp = registryNames.filter((n) => !mcp.has(mcpName(n)));
check("每条 Recipe 都有 MCP 工具", missingMcp.length === 0, missingMcp.join(",") || `13 工具口径`);

const pagesMissing = registryNames.filter((n) => !pages.has(n));
check(
  "Pages 卡覆盖 5 条演示",
  pages.size === 5 && pagesMissing.length === registryNames.length - 5,
  `有卡 ${[...pages].join(",")} / 无卡 ${pagesMissing.join(",")}`,
);

// 4) 文档互链：清单页要能从 CLI 文档点进来，避免成为孤岛
const cliDoc = readFileSync(join(ROOT, "docs", "cli.md"), "utf8");
check("cli.md 链到 recipes.md", cliDoc.includes("recipes.md"));

console.log(`\n=== recipes check: ${failures === 0 ? "PASS" : `FAIL (${failures})`} · 7 checks ===`);
if (failures > 0) process.exit(1);
