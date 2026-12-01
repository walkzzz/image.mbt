#!/usr/bin/env node
// Recipe 索引页生成器：registry → docs/recipes.md。
// 默认写文件；`--check` 只比对（CI / release-ready 用），漂移就非 0 退出。

import { readFileSync, writeFileSync, existsSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { collectRecipes, renderRecipes, mcpName, readSurfaces } from "./recipes_source.mjs";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const OUT = join(ROOT, "docs", "recipes.md");
const CHECK = process.argv.includes("--check");

const version =
  readFileSync(join(ROOT, "moon.mod"), "utf8").match(/version\s*=\s*"([^"]+)"/)?.[1] ?? "";
const rows = collectRecipes(ROOT);
const surfaces = readSurfaces(ROOT);
const pages = new Set(rows.filter((r) => surfaces.html.includes(`data-recipe="${r.name}"`)).map((r) => r.name));
const mcp = new Set(
  rows
    .filter((r) => surfaces.server.includes(`"${mcpName(r.name)}"`))
    .map((r) => mcpName(r.name))
);

const text = renderRecipes(rows, { version, pages, mcp });

if (CHECK) {
  if (!existsSync(OUT)) {
    console.error("FAIL  docs/recipes.md 不存在：先跑 node scripts/gen_recipes.mjs");
    process.exit(1);
  }
  const current = readFileSync(OUT, "utf8");
  if (current !== text) {
    const a = current.split("\n");
    const b = text.split("\n");
    const i = a.findIndex((line, idx) => line !== b[idx]);
    console.error(`FAIL  docs/recipes.md 与注册表不一致（首个差异在第 ${i + 1} 行）`);
    console.error(`   文件 : ${a[i] ?? "<EOF>"}`);
    console.error(`   应为 : ${b[i] ?? "<EOF>"}`);
    console.error("   跑 node scripts/gen_recipes.mjs 重生成");
    process.exit(1);
  }
  console.log(`{"ok":true,"recipes":${rows.length},"version":"${version}"}`);
} else {
  writeFileSync(OUT, text, "utf8");
  console.log(`written docs/recipes.md（${rows.length} 条 · ${version}）`);
}
