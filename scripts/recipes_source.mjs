// recipes_source.mjs — Recipe 索引页的唯一数据源
//
// 索引页禁止手写：名字与用途只认库层 `recipe_names()` / `recipe_about()`（经 `imgtool recipes`），
// 步骤链与尺寸只认 `imgtool recipe <name> --dry-run` 的计划回执。这样注册表加一条 Recipe，
// 索引页必须跟着重生成，否则 `check_recipes.mjs` 红灯。
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { resolveImgtool } from "./imgtool_path.mjs";

export const SAMPLE = "docs/og-cover.png";

function runJson(exe, args, cwd) {
  const out = execFileSync(exe, args, { cwd, encoding: "utf8", maxBuffer: 128 * 1024 * 1024 });
  const last = out.trim().split("\n").filter(Boolean).pop() ?? "";
  return JSON.parse(last);
}

/** 注册表 + 计划回执 → 每条 Recipe 的索引行。 */
export function collectRecipes(root) {
  const exe = resolveImgtool(root);
  const list = runJson(exe, ["recipes"], root);
  return list.recipes.map((r) => {
    const plan = runJson(exe, ["recipe", r.name, SAMPLE, "--dry-run"], root);
    // thumb-batch 的计划回执是 items[]（逐张），其余是顶层 steps[]
    const one = Array.isArray(plan.items) ? plan.items[0] ?? {} : plan;
    return {
      name: r.name,
      about: r.about,
      steps: (one.steps ?? []).map((s) => s.step),
      out: `${one.out_width}×${one.out_height}`,
      decodePixels: one.decode_pixels ?? plan.decode_pixels ?? 0,
      axis: (plan.budget && plan.budget.axis) || plan.budget_solve || "",
    };
  });
}

/** snake_case 是 MCP 工具名与 Pages 卡的约定（`code-intake` → `code_intake`）。 */
export const mcpName = (name) => name.replace(/-/g, "_");

/** 文档文本：确定性输出，同输入必得同字节。 */
export function renderRecipes(rows, { version, pages, mcp }) {
  const header = [
    "# Recipe 索引",
    "",
    "> 生成物，禁止手写：`scripts/gen_recipes.mjs` 从 `image.pro/recipe` 的 `recipe_names()` / `recipe_about()`",
    "> 与 `imgtool recipe <name> --dry-run` 的计划回执派生。注册表加一条 Recipe，这里必须重生成。",
    "> 校验：`node scripts/check_recipes.mjs` —— 生成物漂移、注册表与表格名字集合不等、MCP 工具或 Pages 卡缺一张，都红灯。",
    `> 口径：${version} · ${rows.length} 条 · 样例 \`${SAMPLE}\`（1200×630，3 通道）`,
    "",
    "| Recipe | 用途 | 步骤链（计划） | 输出 | 解码像素 | Pages | MCP 工具 |",
    "|---|---|---|---|---|---|---|",
  ];
  const body = rows.map((r) => {
    const chain = r.steps.map((s) => `\`${s}\``).join(" › ");
    const pagesCell = pages.has(r.name) ? "有卡" : "无";
    const mcpCell = mcp.has(mcpName(r.name)) ? `\`${mcpName(r.name)}\`` : "缺";
    return `| \`${r.name}\` | ${r.about} | ${chain} | ${r.out} | ${r.decodePixels} | ${pagesCell} | ${mcpCell} |`;
  });
  const tail = [
    "",
    "## 用法",
    "",
    "```bash",
    "imgtool recipes                                  # 列注册表（名字 + 用途）",
    "imgtool recipe <name> in.png --dry-run           # 只读容器头出计划，不解码、不落盘",
    "imgtool recipe <name> in.png out.png             # 真跑并落盘",
    "```",
    "",
    "标志全集（`--longest` / `--max-bytes` / `--quality` / `--policy` / `--block` / `--region` / `--preview`）",
    "见 [`docs/cli.md`](cli.md) 的命令表；每条 Recipe 用哪几个由实现决定，不在此重复。",
    "",
  ];
  return header.concat(body, tail).join("\n");
}

/** 从仓库自身读「页面有没有这张卡」「MCP 有没有这条工具」。 */
export function readSurfaces(root) {
  return {
    html: readFileSync(join(root, "docs/index.html"), "utf8"),
    server: readFileSync(join(root, "mcp/server.mjs"), "utf8"),
  };
}
