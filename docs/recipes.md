# Recipe 索引

> 生成物，禁止手写：`scripts/gen_recipes.mjs` 从 `image.pro/recipe` 的 `recipe_names()` / `recipe_about()`
> 与 `imgtool recipe <name> --dry-run` 的计划回执派生。注册表加一条 Recipe，这里必须重生成。
> 校验：`node scripts/check_recipes.mjs` —— 生成物漂移、注册表与表格名字集合不等、MCP 工具或 Pages 卡缺一张，都红灯。
> 口径：0.1.101 · 8 条 · 样例 `docs/og-cover.png`（1200×630，3 通道）

| Recipe | 用途 | 步骤链（计划） | 输出 | 解码像素 | Pages | MCP 工具 |
|---|---|---|---|---|---|---|
| `sanitize` | 剥元数据 + 已知区域块均值打码，输出可外发版本（policy: metadata/standard/strict） | `decode` › `policy` › `encode` | 1200×630 | 756000 | 有卡 | `sanitize` |
| `thumb` | 按最长边等比缩小，可选体积上限（超限自动降质量二分） | `decode` › `encode` | 1200×630 | 756000 | 有卡 | `thumb` |
| `avatar` | 中心方形裁切后等比缩放，输出正方形头像 | `decode` › `crop` › `resize` › `encode` | 256×256 | 756000 | 有卡 | `avatar` |
| `code-intake` | 识别图里的条码/二维码，输出结构化记录（不改像素，bytes 原样返回） | `decode` › `scan` › `encode` | 1200×630 | 756000 | 无 | `code_intake` |
| `thumb-batch` | 多图批量缩略：逐张同一条缩略逻辑，回执给每张尺寸/字节与批量合计（不留解码帧） | `decode` › `encode` | 1200×630 | 756000 | 无 | `thumb_batch` |
| `doc-scan` | 拍照文档增强：灰度 + CLAHE 去光照 + 自适应二值化，steps 里记文本行数前后对比 | `decode` › `grayscale` › `flatten` › `binarize` › `text-lines` › `encode` | 1200×630 | 756000 | 有卡 | `doc_scan` |
| `ecom-white` | 电商白底图：边框估背景 → 距离掩膜 → 最大连通域 → 掩膜收缩 → 白底合成 → 方形补齐 | `decode` › `bg-estimate` › `mask` › `largest` › `shrink` › `compose` › `pad-square` › `encode` | 1200×1200 | 756000 | 有卡 | `ecom_white` |
| `redact-id` | 证件/票据脱敏：自动命中条码区 + 手工框，实心黑覆盖（不可逆），编码即剥元数据 | `decode` › `scan` › `redact-auto` › `encode` | 1200×630 | 756000 | 无 | `redact_id` |

## 用法

```bash
imgtool recipes                                  # 列注册表（名字 + 用途）
imgtool recipe <name> in.png --dry-run           # 只读容器头出计划，不解码、不落盘
imgtool recipe <name> in.png out.png             # 真跑并落盘
```

标志全集（`--longest` / `--max-bytes` / `--quality` / `--policy` / `--block` / `--region` / `--preview`）
见 [`docs/cli.md`](cli.md) 的命令表；每条 Recipe 用哪几个由实现决定，不在此重复。
