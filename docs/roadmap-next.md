# 分层扩展评估与远期计划（S23–S40）

> 基线：0.1.52 / 7,493 测试 / 39,953 of 44,344 = 90.03% / 11 个模块 / 83 包 / golden 26 张
> 制定：2026-11-30 | 承 [roadmap.md](roadmap.md)（S01–S22 已完成，第 6 节止于 S22）
> 产能假设沿用 roadmap 第 1 节：**单人 1 Sprint = 5 人日**，超载砍交付物不改日期，一 Sprint 一主目标。

## 0. 结论先行

三条，按确定性排序：

1. **最大的空间不在算法，在 Recipe 层。** 11 个模块共 90+ 算子，落到 "一次调用完成一件业务事" 的只有 `sanitize` 与 `previews` 两条；其余全是 Primitive。这是"能力很强但用不上"的唯一结构性原因，也是本计划三分之二的投入方向。
2. **真正需要新写算法的只有 4 处**：形态学任意核、TIFF Huffman 块、OCR 模板匹配、VP8 lossy 重写。前三处工程量各 ≤5 人日，第四处 4–6 周且必须单独立项。
3. **条件性扩展有 3 处被外部卡住**：CMYK/YCCK + 算术编码（无授权样本）、Windows `moon prove`（上游 `\\?\` 缺陷）、wasm 指针保活（只在异步往返时才需要）。这三处不排期，写死触发条件。

## 1. 分层盘点

| 层 | 模块 | 子目录 | 产物形态 | Primitive | Recipe | Product |
|---|---|---|---|---|---|---|
| L0 地基 | `image.core` | 4 | 类型、限额、错误码、流式接口 | 完备 | 无 | — |
| L1 编解码 | `image.codec` | 7（barcode / codec / color / lib / meta / util + 根） | 18 格式读写、元数据、色彩、条码 | 完备（除 F-02、TIFF Huffman） | `best_format` 算半个 | CLI `convert` |
| L1 算子 | `image.process` | 11（color / detection / edge / enhance / feature / filter / frequency / segment / stereo3d / transform） | 90+ 算子 | 完备但形态固定（形态学只 3×3） | 无 | CLI `filter` / `resize` / `crop` |
| L2 影像 | `image.photography` | 12（advanced_imaging / compression / computational_imaging / fusion / inpainting / neural_rendering / photo_enhance / quality / stitch / style_transfer / superres） | 成像链路 | 有算子，缺质量判据 | 无 | 无 |
| L2 视觉 | `image.vision` | 13（aoci / face_recognition / fieldimg / imgir / intelligent_vision / ocr / pose_estimation / scene_understanding / slam / spatiotemporal / video / vlm_multimodal） | 检测 / OCR / 码识别 | 有，OCR 模板匹配准确率无证据（289/348） | 无 | 无 |
| L3 领域 | `image.domain` | 17（agent_kit / encryption / forensics / medical / performance / pipeline / production_utils / registration / remote_sensing / retrieval / self_evolve / util / watermark） | 领域算子 | 有 | 无 | 无 |
| L4 场景 | `image.doc` / `media` / `commerce` / `pro` | 0（生成物） | 再导出入口包 | — | 无 | 半边：只做再导出 |
| L5 出口 | `imgcli` / `npm` / `bindings/dart` / `playground` + MCP | — | CLI 9 功能命令、wasm 字节 ABI、Dart 进程 ABI、Pages 4 卡、MCP 6 工具 | — | — | 已成型，但工具数少、无 HTTP |

一句话读法：**L0–L2 是"有零件"，L3–L4 是"有分类"，L5 是"有门"，中间那层"整机"缺着。**

## 2. 扩展可能性矩阵

五类方向逐层判定：**● 有空间** / **◐ 条件性** / **○ 否决或不变**。

| 层 | Recipe 化（多算子一次调用） | 质量指标（可复核数字） | 格式/算子补全 | 出口扩展 | 工程化（取消/预算/流式） |
|---|---|---|---|---|---|
| core | ○ 不该有业务归组 | — | ○ 类型已稳 | — | ● `max_ms` 中断（GAP-31） |
| codec | ● 格式嗅探 + 自动最优导出 | ● 各格式往返的 PSNR/体积对照 | ◐ F-02（需授权样本）；● TIFF Huffman | ● 解码限额前置校验 | ● 区域解码已成型，流式仍非增量（GAP-3） |
| process | ● **主战场**：链式算子成 Recipe | ● 每算子 golden + 阈值 | ● 形态学任意核 | — | ● 分块处理 + 内存峰值 |
| photography | ● 缝合 / 超分 / 降噪 / 去阴影 | ● **缺口最大**：无 PSNR/SSIM 口径 | ○ 不新增算子（roadmap 已定） | — | ○ 依赖 process 的分块 |
| vision | ● 条码/二维码入库、文档 OCR | ◐ OCR 准确率需真实字形样本 | ◐ QR v6+/M/Q/H（GAP-48 边界） | ● 视觉结果 → JSON 结构化 | ○ |
| domain | ● 医学"查看与测量"、遥感、取证 | ◐ 红线约束下只做可测项 | ○ 不做诊断/不做识别 | ● 领域回执字段化 | ○ |
| 场景包 | ● **应由 Recipe 反推包边界** | ● 每包 ≥3 条 golden | ○ 不再拆包（7→11 已收口） | ● 包 = 一组 Recipe 的命名空间 | ○ |
| 出口 | — | — | — | ● HTTP 服务（唯一缺的出口） | ● Recipe 级 `--dry-run` + 预算 |

三条判定说明：

- **photography 与 vision 的质量指标是真空白。** 现在 90.03% 覆盖率说的是"行被执行"，不是"结果正确"。缝合、超分、OCR 都没有可对外承诺的数字，因此它们不能被写进 README 的能力表，只能算"有实现"。
- **codec 的 F-02 不是工程量问题，是素材授权问题。** CMYK/YCCK 的 progressive 样本必须能随库分发，否则写了也只能写死样本、无法进基准集，等于不可核查。
- **出口只差 HTTP 一个。** CLI / wasm / Dart / MCP / Pages 都在，HTTP 不在；而 HTTP 恰恰是把 Recipe 变成"服务"的最后一米。

## 3. 阶段 A：Recipe 层成型（S23–S28，约 30 人日）

目标：让"一次调用完成一件业务事"成为库里的一等公民，而不是散落在 CLI 里的胶水。

### S23 Recipe 运行时骨架

> **状态：已完成（0.1.52，2026-11-30）。** 实际落地与初稿有两处偏差，记在此处而不是重写计划：
> ① 包位置从 `image.domain/recipe` 改到 **`image.pro/recipe`**——实测 `moon.pkg` 无法引用「模块根包」（仓库里从无先例，
> 别名解析失败），改成子包后路径明确、别名稳定；`image.pro` 又是唯一同时依赖 codec 与 process 的入口包。
> ② 首批实现是 `sanitize` / `thumb` / `avatar` 三条**基础** Recipe（骨架验证用），S24 的五条业务 Recipe 不变。
> 附带把块均值打码下沉为算子 `@filter.redact_blocks`，让库与 CLI 共用一份实现。

- **交付**：Recipe 注册表（`recipe_names` / `recipe_about`）、执行器 `run_recipe(name, bytes, opts)`、
  参数 `RecipeOpts`、逐步回执 `StepRec`（名字 / 尺寸 / 字节）、结果 `RecipeResult`。
- **已完成的三条**：
  - `sanitize`：policy `metadata|standard|strict`，区域块均值打码，strict 追加全图模糊；
  - `thumb`：最长边等比缩小；给了体积上限且质量到底仍超时，按 4/5 缩长边重试（≤5 轮）——
    "缩到装得下"是 Recipe 语义，不是让调用方自己循环；
  - `avatar`：中心方形裁切 + 缩到指定边长。
- **验收（实测）**：三条在 native 下产出正确尺寸与字节；`steps[]` 与 CLI 回执同源；
  未知名字报 `invalid_argument` 并列可用名；预算不可满足报 `limit_bytes` 且带真实地板体积。
  白盒 10 条 + CLI 3 条，全量 7,493 全绿。
- **风险（已发生）**：预算语义若另起一套会与 `budget_gate` 漂移 → 已复用 `encode_fit` 二分与 `LimitBytes`，
  未新造错误码。

### S24 五条 P0 Recipe

> **前置收口已完成（0.1.53，2026-11-30）**：CLI `sanitize` 整体委托库层 `image.pro/recipe`，删掉 `imgcli` 里
> `clamp_region` / `redact_region` / `redact_all` / `blur_whole` / `SanitizeResult` / `sanitize_image` 约 150 行重复实现；
> `RecipeOpts` 补 `blur_radius`（保住 CLI `--blur` 语义）、`RecipeResult` 补 `redacted` / `blurred`；顺手补 5 条覆盖测试。测试 7,493 → 7,497（native）。

> **`code-intake` 已落地（0.1.54，2026-11-30）**：`image.pro/recipe` 新增 `scan_codes` / `CodeHit`，
> `RecipeResult` 补 `codes[]`，CLI `recipe code-intake <in> [out]` 输出 `codes[]`（`out` 可省，不改像素）。
> 验收偏差：仓库 `benchmarks/golden` 的 26 张里**没有码样本**，改用测试内最小 EAN-13 渲染器造真图，
> 解出 `5901234123457`、校验位通过、confidence 0.95。**原本的局限已闭环（0.1.55）**：起始符检测改为
> 黑/白/黑三段游程等宽推模块宽（`start_guard_candidates`），2/3/4 倍模块的图都解得出，见 `known-gaps.md` GAP-57。
> **`thumb-batch` 已落地（0.1.56，2026-11-30）**：`recipe_thumb_batch` + `pub fn run_thumb_batch(inputs, opts)`，批量回执 `items[] / total_in_bytes / total_out_bytes / peak_frame_pixels`（峰值按单张最大帧算，不留解码帧）；CLI `recipe thumb-batch <in...> --out-dir --suffix --dry-run`，不给 `--out-dir` 只回执不落盘。
> **`doc-scan` 已落地（0.1.57，2026-11-30）**：`image.pro/recipe/doc_scan.mbt` 灰度 → CLAHE → 自适应高斯二值化，新增 `pub fn count_text_lines`（行投影数墨行段，采样步长 2）；`steps` 里 `text-lines` 记 `before/after`。实测光照不均的病图 `before=1 → after=10`，产图纯黑白。
> **`ecom-white` 已落地（0.1.58，2026-12-01）**：`image.pro/recipe/ecom_white.mbt` 边框估背景 → 距离掩膜 → 最大连通域 → 闭运算 + `erode` 收缩 → 硬判白底合成 → 居中方补；新增 `pub fn border_white_mean` / `halo_pixels` 两个验收口径。实测 240×180 蓝底商品图 → 240×240 纯白底，`border_white_mean ≥250`、`halo_pixels == 0`，尘点全清。
> **`redact-id` 已落地（0.1.59，2026-12-01）**：`image.pro/recipe/redact_id.mbt` 复用 `scan_codes` 自动命中 + `opts.regions` 手工框，实心黑覆盖（不可逆）；新增 `pub fn solid_fill` / `diff_pixels` / `solid_pixels` 三个验收口径；解码器只报一条扫描线，本 Recipe 用「条纹行扩展」把框拉到整条码高（实测 190×40 全覆盖）。**S24 五条 P0 全部落地。**

| Recipe | 步骤 | 验收（可核查） |
|---|---|---|
| `redact-id` 证件票据脱敏 ✅ 0.1.59 | 读 → 自动命中条码区（条纹行扩高）→ 实心黑覆盖 → 编码 | `diff_pixels` 区内全不同、`solid_pixels` ≥ 码区面积；无目标走 `nothing-to-redact` |
| `ecom-white` 电商白底 ✅ 0.1.58 | 读 → 边框估背景 → 距离掩膜 → 最大连通域 → 掩膜收缩 → 白底合成 → 方补 | `border_white_mean ≥250`、`halo_pixels == 0`（硬判合成，边界无混色） |
| `thumb-batch` 批量缩略 ✅ 0.1.56 | 读 → 最长边约束 → 编码 → 体积上限 | 逐张回执 `src_*` → `w/h` 与 `bytes`，峰值按单张最大帧；单张形态与 `thumb` 字节数一致 |
| `doc-scan` 文档拍照 ✅ 0.1.57 | 读 → CLAHE 去光照 → 自适应二值化 → 编码 | `text-lines` 记 `before/after`；病图实测 1 → 10；产图 1 通道纯黑白 |
| `code-intake` 码入库 ✅ 0.1.54 | 读 → 条码/二维码定位解码 → JSON | 合成 EAN-13 解出 `5901234123457`、校验位通过 |

- **验收**：五条各带 golden + 失败模式文档（roadmap §10 的"三件套"），且每条至少 1 条 dogfood 记录。

### S25–S28 三条出口 + 一条收口

| Sprint | 交付 | 验收 |
|---|---|---|
| S25 ✅ | CLI `imgtool recipe <name> [--key=value]`，`--dry-run` 只出步骤计划、`--preview` 真跑不写 | 八条 Recipe 全可 `--dry-run`（0.1.60）；计划阶段给不出 `budget/*`，退出码只可能是 0 / 1 |
| S26 ✅ | MCP 工具 6 → 13（八条 Recipe 全覆盖，schema 稳定，每条带 `dry_run` 计划档） | 13 个工具在 stdio 下可枚举、可调用（smoke 43 条全绿）；`--mem-budget` 透传 |
| S27 ✅ | Pages 每 Recipe 一张卡（参数滑杆 + 步骤耗时条） | 5 张卡可跑；步骤耗时与 CLI 回执同源 |
| S28 ✅ | Recipe 索引页 `docs/recipes.md`（由注册表生成，禁止手写） | `check_recipes.mjs` 双向比对，手写漂移即红灯 |

> **MCP 工具 6 → 13 已落地（0.1.61，2026-12-01）**：`mcp/server.mjs` 用 `recipeTool()` 统一生成 7 条 Recipe 工具
> （`thumb` / `avatar` / `code_intake` / `doc_scan` / `ecom_white` / `redact_id` / `thumb_batch`），参数即 Recipe 标志位，
> 与库层注册表同源。每条都给 `dry_run:true` 只出计划（不解码、不落盘），直接复用 S25 的 `plan_recipe`。
> 顺带补了 CLI Recipe 回执的两条验收口径 `redacted` / `blurred`——此前 `RecipeResult` 有这两个字段但 CLI 没透出，
> `redact-id` 的块数只能从 `steps` 里读 note。smoke 从 27 条扩到 43 条（工具枚举、7 条 Recipe 的正路与计划档、缺参与非法边界）。
> **`--dry-run` 计划层已落地（0.1.60，2026-12-01）**：`image.pro/recipe/plan.mbt` 新增 `pub fn plan_recipe(name, data, opts)`，
> 只走 `@lib.get_image_info` 解析容器头、不解一个像素，回 `PlanStep[]`（步骤名与 `StepRec.name` 同源）、`out_width/out_height`、
> `decode_pixels`、`peak_frame_bytes`、`budget_axis`。CLI 把 `--dry-run` 改成**计划**语义（毫秒级、`mode:"plan"`），
> 旧"真跑不写"改名 `--preview`（`mode:"preview"`，回执带真实 `bytes`）。刻意不做两件事：不估输出字节、不判 `--max-bytes` 可满足性
> ——字节轴只能执行期反解，计划只标 `solve:"runtime"`，因此 `--dry-run` 的退出码恒为 0 或 1，与 `budget/*`（2）互不重叠。
> 白盒 12 条（thumb/avatar/code-intake/doc-scan/ecom-white/redact-id/sanitize/thumb-batch 的尺寸与步骤链、非法 policy 与未知 recipe 必 raise），
> CLI 3 条端到端（plan / 带 max-bytes 只标轴 / preview 不写盘）。
> **Pages 五张 Recipe 卡已落地（0.1.62，2026-12-01）**：`StepRec` 加 `ms`（墙钟毫秒，`@bench.monotonic_clock` 打点，
> wasm/js 后端同样有值），30 处 `steps.push` 统一用包里一个计时游标 `seg_ms()`，`run_recipe` 入口重置。CLI 回执的 `steps[]` 直接透出 `ms`。
> `playground` 新增 `img_recipe_run(name, longest, quality, block)`：内部造 480×300 样图跑真 Recipe，回 JSON（`steps[].ms` + 输出 PNG hex），
> 页面 5 张卡（`thumb` / `avatar` / `doc-scan` / `ecom-white` / `sanitize`，每条一个滑杆）按 `ms` 比例铺彩条——页面自己不计时。
> `moonx scripts/pages/recipe_parity.mbtx` 在 wasm 后端复核"每步都有 ms、合计为正"，与 CLI 同一份实现；`check_pages` 从 70 涨到 81 项。
> 顺带修正：sanitize 卡在页面里显式走 `strict` 档（默认 standard 无 regions 时只做重编码，看不出效果）。

> **Recipe 索引页已落地（0.1.62，2026-12-01）**：`scripts/gen_recipes.mjs` 跑 `imgtool recipes` 拿名字与用途、
> 再对每条跑 `imgtool recipe <name> --dry-run` 拿计划步骤链与输出尺寸（`thumb-batch` 走 `items[0]`），
> 生成 `docs/recipes.md` 的 8 行表格（用途 / 步骤链 / 输出 / 解码像素 / Pages / MCP 工具）。
> `scripts/check_recipes.mjs` 7 项：生成物漂移给首个差异行号、注册表与表格名字集合双向相等、表格无重名、
> 每条都有 MCP 工具、Pages 覆盖 5 张卡、`cli.md` 与 README 都链进来（否则成孤岛）。已接入 `check_release_ready.mjs`。

## 4. 阶段 B：质量与可复算（S29–S34，约 30 人日）

目标：把"有实现"变成"有承诺"。

| Sprint | 交付 | 验收 |
|---|---|---|
| S29 ✅ | 质量口径：PSNR / 窗口 SSIM / 体积比三件，`photo` 与 `vision` 各挂 3 条 golden | 每个指标有复现命令与阈值；退化 >阈值 的用例进 CI |
| S30 ✅ | OCR 模板匹配专项（GAP-22）：修极性、修连通域、换内建 5×7 字库，落 `imgtool ocrbench` 与准确率门禁 | 216 样本（36 类 × 3 倍率 × 2 退化）全对；下限 0.85 进 CI；口径与「不承诺」部分写进 `docs/ocr.md` |
| S31 ✅ | 形态学任意核（GAP-4）+ TIFF Huffman 块 | 5×5 / 7×7 核与参考实现逐字节一致（6/6）；CCITT G3 四个正向样本逐字节 0 差异 + G4 明确拒绝 |
| S32 | CMYK/YCCK + 算术编码（F-02）**前置：授权样本** | 无样本则只做 4 分量拒绝语义加固（报 `decode/unsupported_format` 不再误判） |
| S33 ✅ | 取消与超时（GAP-31）：分块循环插入让出点，`max_ms` 真中断 | 6000² 图 `max_ms=200` 在 300ms 内返回 `budget/limit_time`（20 亿像素的 20000² 图不做样本，理由见 `docs/timeout.md`） |
| S34 ✅ | 外部可复算基准：bench 结果入 JSON + 方差带 | `node scripts/check_bench.mjs` 9 项 p50 落在 2× 带宽内（比值判，跨机器可用）；超带自动打印环境指纹 diff（`moon bench` 走的是官方 harness，本仓统一用 `imgtool bench` 的进程内计时，理由见 `docs/bench_recompute.md`） |

**S29 落地（0.1.63）**

- 库层：`image.photography/quality/quality_report.mbt` 给 `QualityThreshold` / `QualityReport` /
  `compute_volume_ratio` / `compute_ssim_windowed` / `evaluate_quality` / `quality_verdict` /
  `quality_report_to_string`。默认阈值 30 dB / 0.95 / 1.0（体积比上限 1.0 表示“不许变大”）。
- 窗口 SSIM 的记账语义已实测校正：全局版遇局部塌陷会塌到 `1e-3` 量级（坏块拖走整图均值/方差），
  窗口版只让受影响块降分 → **判定用窗口版**，全局版留作对照（写进库注释与白盒断言，不是口径口号）。
- CLI：`imgtool quality <ref> <cand>`（阈值可覆盖，数字截 1e-3）+ `imgtool vision <in> <out> --op ...`
  （vision 侧管道首次进 CLI，五个 op 全复用 `image.vision/ocr`）。
- golden：`scripts/quality/golden.json` 6 条（photo 3 / vision 3），`scripts/check_quality_golden.mjs` 判退化
  （psnr ≤0.5 dB、ssim ≤0.01、ratio ≤1.05 倍），`--update` 重采基线；接进 `check_release_ready.mjs` 第 17 项。
- 复现命令与阈值表进 `docs/quality.md`（README zh/en 文档表已链入）。

**S30 落地（0.1.64）**

- 根因不是距离度量，是链路错：①**极性反了**——`segment_by_connected_components` 与
  `extract_char_features_english` 都以 `>128` 记墨，而真实图多为白底黑字，于是整片背景被当成字、
  字变成孔洞（实测清晰 `A` 被切成 8 段、输出空串）；②**连通域没有等价标签合并**——只取左/上邻标签、
  不做 union，带斜笔画的 `2`/`Z`/`N` 被切成 6 段，块状字母却没事，这才是 289/348 卡住的真因。
- 库层：`ocr_prepare_ink` 做极性归一（少数派当墨）+ 二值快路径（中间灰占比 ≤5% 时跳过
  `ocr_preprocess`，否则 `document_enhance`/`deskew`/`sauvola` 会把干净图削掉一半）；
  `segment_by_connected_components` 第一遍加并查集；`complete_char_segmentation` 空图返回 `[]` 不再抛错。
- 字库：新增 `glyph_bank.mbt`（0-9 + A-Z 各自独立 5×7 点阵，数字 `0` 用带内斜版本与 `O` 区分）；
  `render_glyph` 用**圆点**渲染（半径 0.9 单元）让对角笔画真正连通；`generate_english_templates`
  改为按字库渲染，每字符每倍率一份（36×3 / 62×3）。
- 基准：`ocr_letter_bench` 216 样本（36 类 × 3 倍率 × 2 退化，退化 = 重采样 0.75 + 3×3 模糊 + ±8 噪声，
  确定性 LCG），判对条件是「只切出一个字符且等于标签」。0.1.64 上 `216/216`。
- CLI / 门禁：`imgtool ocrbench [--min]`（失败不 raise，照常回 `per_char`/`confusion` +
  `exit_code=1`）；`scripts/check_ocr_accuracy.mjs --min 0.85` 进 `check_release_ready.mjs` 第 18 项。
- 口径与不承诺项（真实照片字体/透视/粘连、小写字形库、中文链）写进 `docs/ocr.md`。


**S31 落地（0.1.65）**

- `image.codec/codec/tiff_ccitt_tables.mbt` 由 `scripts/proto/gen_ccitt_table.py` 从 RFC 804 的
  Table 1a/1b/2a/2b/3 直接生成，195 条 `[run, code, len]`，黑白 makeup 分表。
- 新建 `tiff_ccitt.mbt`：`ccitt_bits` / `ccitt_read_code` / `ccitt_read_run` / `ccitt_decode_row` /
  `ccitt_skip_eol` / `ccitt_decode_strip` / `ccitt_emit_run` / `tiff_ccitt1d_encode` /
  `tiff_ccitt1d_decode` / `tiff_ccitt1d_bits`。
- `decode_tiff_pure` 在 8-bit 门槛**之前**插入 Compression=2/3 分支：1-bit 单通道、strip 逐段解、
  `Photometric` 决定极性；压缩白名单文案更新为「无压缩 (1)、CCITT 1D (2)、Group 3 (3)、LZW (5)、
  PackBits (32773)、Deflate (8)」。
- 两个硬坑（详见 `docs/tiff_ccitt_summary.md`）：极性不能固定成「黑=0」（要按 Photometric）；
  G3 的行数据**不**字节对齐，EOL 紧贴末位，只有 Compression=2 才按行对齐。
- 形态学复查：`erode_custom` / `dilate_custom` 本就支持任意核（GAP-4 那半是文档过时），
  补的是 `imgtool filter --op erode|dilate|open|close --ksize N` 与逐字节验收。
- 门禁：`scripts/check_ccitt_samples.mjs`（4 正向 + 1 负向）、`scripts/check_morph_golden.mjs`
  （6 组核）接进 `check_release_ready`，成为第 19、20 项。

**S33 落地（0.1.66）**

- `image.core/types/cancel.mbt`：`CancelToken`（共享取消位）、`Deadline`（时间上限 + 取消位，
  每 16 次 tick 才读一次时钟）、`deadline_guard(deadline?, phase)`（让出点 + 当场抛，
  消息带 `budget/limit_time` / `cancelled`）。`Deadline` 自身不抛错，各包保留自己的 `raise` 集合。
- 让出点接线：`zlib_inflate` 的 block 循环 + `inflate_block_data` 每 4096 个符号、`decode_png_pure`
  每行、`decode_pnm_pure` 每 64 KiB；`decode_with_limits` 从 `limits.max_ms` 建 `Deadline` 并透传。
- `image_error_from_load` 加两条分类：`budget/limit_time` → `Budget(LimitTime, _)`，`cancelled` → `Cancelled(_)`。
- `imgtool` 新增全局 `--max-ms N`（`<=0` 不限时，默认 10000），help 与预算段同步。
- 门禁 `scripts/check_timeout.mjs`（5 条：不限时成功 / 200ms 命中且 ≤400ms / 50ms 命中 /
  小图不误杀 / 默认预算成功）接进 `check_release_ready`，成为第 21 项。

**S34 落地（0.1.67）**

- `benchmarks/bench_baseline.json`（`bench@1`）：9 项 p10/p50/p90 + 带宽 + 采集时的环境指纹。
- `scripts/bench_cases.mjs`：基准项定义与采集逻辑的唯一来源，`gen` 与 `check` 共用，
  杜绝「基线里有、校验时不跑」的错位。
- `scripts/gen_bench_baseline.mjs` 采集（9 轮 × 3 iters），`scripts/check_bench.mjs` 校验
  （5 轮取 p50，比值判 `measured/baseline ∈ [0.5, 2.0]`）。
- 超带时自动打印逐字段环境指纹 diff（os / arch / cpu / cores / mem / node / moon / target /
  binary_bytes），一眼分出「回归」还是「换机器」。
- 门禁 `check_bench.mjs` 接进 `check_release_ready`，成为第 22 项。

**S35 落地（0.1.69）**

- `imgcli/serve_run.mbt`（native only）：`async/http` 的 `Server::run_forever(handler, max_connections=max_conn)`，
  4 条路由 + `@recipe.run_recipe(name, bytes, opts)` 直接复用 Recipe 执行链（请求体进、字节出，不落盘）。
- 同步入口用 `@async.run_async_main` 驱动，`imgtool` 其余子命令仍是纯同步路径。
- `--max-ms` 只做**事后判定**：Recipe 链路没有 `Deadline` 参数，超时把成功降级成 `422 budget/limit_time`；
  这条降级写进 `--plan` 的 `missing` 字段，不靠文档口口相传。
- `scripts/check_serve.mjs`：34 项端到端（起真进程、发真请求），含并发 4 同时在飞、小预算服务回 413、
  坏图回 `decode/*`。就绪判定用 `/healthz` 探活而非 stdout —— native stdout 块缓冲，拿日志当信号会偶发失败。
- 两个实测坑：`Addr::parse("127.0.0.1:8730")` 可用（第一版失败是字符串插值写坏成了字面 `{port}`）；
  `RecipeOpts` 字段不可变，只能用 `{ ..opts, field: v }` 结构更新逐项叠加。
- **覆盖率保卫战**：监听代码整体不可测会把总覆盖率从 90.02% 拉到 89.9%（下穿门禁）。两步解决——
  `serve_run` 拆成 `serve_bind` / `serve_loop` / `listen_json`（决策与 IO 分离），`serve_handle` 的 `--max-ms`
  降级抽成纯函数 `build_reply`；同时给 `playground/playground.mbt`（Pages 演示层，此前 124 行零覆盖）补了
  4 组白盒测试。结果是 41,578 / 46,122 = 90.15%，且新增断言测的都是真实路径。
- 口径数字：native 7,645 / wasm-gc·js·wasm 各 7,596；`release-ready` 24 项（新增第 24 `serve` 端到端）。

**S35 命令面落地（0.1.68）**

- 契约冻结为 `serve@1`：[docs/serve_contract.md](serve_contract.md) 写人读版，
  `imgtool serve --plan` 输出机器读版，两者是同一张表的两个视图。
- 4 条路由（`GET /healthz`、`GET /version`、`GET /recipes`、`POST /recipe/:name`）、
  6 个 query 参数（与 CLI flags **同名同义**）、8 个状态码、9 个响应头、3 条进程退出码。
- 失败体与 CLI 完全同形 `{ok:false, code, message, hint}`，同一个解析器通吃 CLI 与 HTTP。
- `imgcli/serve_contract.mbt`（契约常量 + 列表 + plan JSON）、`imgcli/serve.mbt`
  （`cmd_serve`：`--plan` 输出契约；其余参数先做范围校验再报 `serve/not_implemented`）。
  为什么不先起空壳服务：空壳的每条行为都是「还没想清楚」的默认值，客户端接进来就当契约用了。
- 门禁 `scripts/check_serve_contract.mjs`（67 项：路由集合固定、状态码全覆盖、
  默认监听口径、文档 ⇄ plan 不漂移、未实现状态显式、`--port/--max-conn` 越界先报
  `invalid_argument`）接进 `check_release_ready`，成为第 23 项。


## 5. 阶段 C：工程化与外延（S35–S40，约 30 人日）

| Sprint | 交付 | 验收 |
|---|---|---|
| S35 ✅ | HTTP 服务（`POST /recipe/:name`，单图 → 单图/JSON） | `serve@1` 已落地（0.1.69）：4 路由全通、并发 4 全 200、413/405/404/400 各一次反向（`scripts/check_serve.mjs` 34 项）；`--max-ms` 为事后判定（Recipe 链路无 `Deadline`），已在 `--plan` 的 `missing` 字段写明 |
| S36 ✅ | wasm ABI 指针保活表（F-07，0.1.70） | 环形 pin 表（窗口 8）+ 显式句柄（无上限）；两段式产物与同步逐字节一致，句柄过 300 轮压力不失效；`check_wasm_abi` 38 项 + wasm 白盒 7 项 |
| S37 ✅ | VP8 lossy 决策（GAP-25/27） | **结论：不做，保持显式拒绝**。30 样本实测「解码不报错但像素 99–100% 错」，根因是非标准 16 位 bool 窗口；`decode_webp_pure` 已改 `unsupported_format`。要支持需重写 bool 解码（4–6 周，独立立项 + 四档里程碑），见 docs/vp8-lossy-decision.md |
| S38 ✅ | 文档容器只读（PDF 页 → Image，不做编辑） | **M1–M23 落地**：对象全文扫描（不解析 xref）+ Flate/Predictor 15/DCT + `imgtool pdf`；M2 页树与页内最大图归属；M3 TIFF `Predictor 2`、1/2/4 位展开、`/SMask` alpha；M4 链式滤镜（ASCII85/ASCIIHex）、`/Indexed` 调色板、`/Decode` 反相、CLI `--page`；M5 `/LZWDecode` 与 `/Mask` 颜色键；M6 stencil 蒙版、页级 `/Rotate`、16 位分量；M7 `/Rotate` 父树继承、一页多图、stencil `/Decode` 反相；M8 `/CCITTFaxDecode`（G3 一维 + G4 二维，含 `/BlackIs1`）；M9 `/RunLengthDecode`；M10 Standard security handler（空口令 RC4 40/128 + AES-128）、`/Decode` 通用区间映射、`/ColorSpace` 间接引用，52 项白盒 + e2e；M11 AES-256（`/V 5` `/R 5`–`/R 6`，Algorithm 2.B + `/UE`）、算法 2.B 换库内表驱动 AES-128（20.61s → 1.06s），54 项白盒 + e2e |
| S39 | 流式真增量（GAP-3）：bit reader 做成可暂停状态机 | 边下边解在 3 段喂入下与整解逐字节一致（progressive 已有此形态，推广到 PNG/WebP） |
| S40 | 0.2.0 决策点 | 按"装得上/跑得动/错得清楚/我在用"四条判据投票；不达标则继续 0.1.x |

## 6. 阻塞与前置（不排期，写死触发条件）

| 项 | 阻塞事实 | 触发才立项 |
|---|---|---|
| F-02 CMYK/YCCK + 算术编码 | 无可分发的印刷类样本 | 拿到授权样本 |
| GAP-15 / F-09 Windows `moon prove` / `coverage analyze` | 上游 `\\?\` canonicalize 缺陷 | 上游修复 |
| F-07 / GAP-51 wasm 指针保活 | pin 表为防御性契约（mutation 不可证伪）；长链路请用句柄 | 0.1.70 已交付（见 docs/wasm_abi.md） |
| GAP-11 OS 矩阵 | 官方安装脚本无 Windows 包（403） | 官方提供包 |
| GAP-30 MCP 无路径沙箱 | 依赖进程权限 | 接不可信输入前必须解决 |

## 7. 产能与节奏

- 18 个 Sprint × 5 人日 = **90 人日**，单人约 18 周；S28 / S34 / S40 是三个收口窗口，各发一次 11 环。
- 每个 Sprint 的测试预算：**新增代码行数 ≤ 新增测试覆盖行数**。理由：0.1.51 覆盖率 90.03%，门槛 90%，余量只有 45 行（F-08）。超了就先补测试再写功能。
- 一 Sprint 一主目标。S24 五条 Recipe 视为一个整体目标，S25–S27 三条出口各算一个。

## 8. 与现行 roadmap 的关系

| 项 | 处理 |
|---|---|
| [roadmap.md](roadmap.md) 第 5、6 节（S01–S22） | 不动，作历史 |
| [roadmap.md](roadmap.md) 第 8 节不做清单 | 继承，本计划未放开任何一条 |
| [roadmap.md](roadmap.md) §11 冻结遗留 F-01…F-11 | F-01/F-03/F-04/F-05/F-06/F-11 已关；F-02/F-07/F-08/F-09/F-10 转入本计划第 6 节 |
| 本计划新增 S23–S40 | 新开编号，S23 起连续，不回填 |

## 9. 判据（每个 Sprint 必须同时满足）

沿用 [roadmap.md](roadmap.md) §1 四条，不改口径：

1. **装得上**：`moon add walkzzz/image.mbt` 后 5 分钟出图；registry = README 徽章 = Pages 可用。
2. **跑得动**：1MP 编辑 ≤100ms 量级；20000² 不 OOM。
3. **错得清楚**：稳定错误码 + 建议动作，不 panic、不空返回。
4. **我自己在用**：每 Sprint ≥1 条 dogfood 记录，无记录视为未完成。

### M12（0.1.84）口令支持

- 加密 PDF 的三类真实样本 × 三种口令组合全部端到端对像素：空口令（RC4 128 / AES-128 / AES-256）、
  `secret`（用户口令）、`owner`（owner 口令），8/8 导出像素与明文一致。
- 错口令（legacy 的 `/U` 不匹配、R6 的 salt 校验不匹配）统一走 `UnsupportedFormat`。
- 白盒 850 条：`pdf/crypt/u-value-r3`、`user-password-path`、`owner-password-path`、`v5-owner-path`、`password-utf8`。

### M13（0.1.85–0.1.87）加密面的错误语义与权限自检

- **状态码三分再扩到四位**：`0` 未加密 / `1` 解开 / `2` 方式不支持 / `3` 口令错 / `4` 权限字段被改；
  对应稳定码 `password_required` 与 `permission_tampered`，不再统一压在 `unsupported_format` 里。
- **`/P` 无符号写法**：pypdf 把 `/P` 写成 `4294967292`（= `-4`），`Double → Int32` 饱和会让派生 seed 的
  4 字节变 `ffffff7f`；`pdf_crypt_u32` 归一化后中文口令才能开。
- **`/Perms` 自检（R5/R6）**：AES-256-ECB 解 16 字节，核 `Tadb` 魔数与 `/P` 小端；篡改一位即拒绝，
  原样本零误伤。
- **AES 密钥扩展泛化**：顺带修掉 `pdf_crypt_aes_expand` 只支持 AES-128（32 字节密钥被静默截断）的既有缺陷，
  FIPS-197 C.2 / C.3 向量钉死。

### M14（0.1.88）交叉引用链与对象流

- **xref 权威 + 扫描兜底**：`startxref → /Prev` 全链解析，经典表与 xref 流（`/W`、`/Index`、`/Predictor 12`）
  都认，`/XRefStm` 混合条目并进来；新段覆盖旧段，`f` 释放条目生效。
- **对象流 `/Type /ObjStm` 展开**：`/N` + `/First` 切表，在**解密之后**展开（载荷本身是加密流），
  并按权威表核对避免旧流顶掉新版本。现代写出端把页树压进对象流的文件，之前只能读成「页数 0」。
- **加密 trailer 取链首**：多份 trailer 的增量/混合文件不再读到旧段。
- 样本 xr_base / xr_incr / xr_free / xr_objstm / xr_objstm_pred，pypdf + MuPDF 双向对照，像素逐值一致；
  白盒 +8（`pdf/xref/*`）。

### M15（0.1.89）间接 `/Length` 与「加密 + 对象流」

`/Length 12 0 R` 先按 `endstream` 切、对象齐后按真值重切（解密前一次、对象流展开后一次）；
AES-256 + `/ObjStm` + `/Type /XRef` 三件套端到端通过。

### M16（0.1.90）跨代对象

对象头 `N G obj` 的代（generation）参与对象密钥派生，gen>0 的流不再解出等长乱码。

### M17（0.1.91）`/Perms` 位校验与释放对象兜底

`/Perms` 补四个 `FF` 的硬校验（`[12]` 的 T/F 因生产者不统一而不校验）；
被 xref 标 free 却仍被引用的对象按「有引用才捡回」处理。

### M23（0.1.97）TIFF Group 4（T.6 二维）

- **复用的判断**：PDF 侧 `/CCITTFaxDecode K<0` 早就有 `pdf_ccitt_g4_row`（T.6 V/H/P 三模式、
  参考行寻 b1/b2），同一包内 TIFF 之前却一直把 Compression=4 拒掉——G4 缺的不是算法，是接线。
- 新增 `ccitt_g4_strip(data, width, height)`：每个 strip 独立、首行以全白参考行起步
  （`has_prev = false`），行缓冲是「1 = 白」的打包字节，输出时翻成「1 = 黑」的布尔图。
  解不动即停、已解出的行保留（与 1D 路径同口径）。
- `decode_tiff_pure` 的 CCITT 分支从 `2 / 3` 扩到 `2 / 3 / 4`；G3 仍走逐行 1D，
  G4 走「整 strip 一次解」，因为它必须共享参考行状态。
- `T6Options`（tag 293）bit1 = 未压缩模式的样本明确报 `UnsupportedFormat`。
- **验证**：g30（128×64 G4，Pillow/libtiff 编码）与参考件逐像素 0 差异；参考件由
  Pillow 与 MuPDF 两个独立解码器互比 0 差异（注意 MuPDF 的 `get_pixmap()` 默认按 DPI 缩放，
  要用 `pymupdf.Pixmap(path)` 直读才是 1:1）。门禁从 5 正向扩到 6 正向。
- 白盒 9 条（`tiff_g4_wbtest.mbt`）手写 T.4 码字：V0 链、H（白 4 + 黑 4）、
  V0 复制上一行（证明参考行状态真的在推进）、空位流、截断保留已解行、width 非 8 倍数、
  TIFF 端到端、FillOrder=2 等价、T6Options 拒绝。
- **白盒踩到的坑**：第一版「H 模式」只断言「左半无黑 + 右半无白」，整行全白也能通过，
  等于没测；改成两个方向都计数才抓出「V0 只推进到 b1、需要两个 V0 才复现整行」。
  另：Photometric=1（BlackIsZero）下「CCITT 白」对应的亮度是 0，测试样本统一用
  Photometric=0（传真件常态）避免语义绕。

### M22（0.1.96）TIFF `FillOrder=2`（GAP-58 收口）

- 问题形态：传真机/部分扫描库把每个字节按 LSB-first 写，`FillOrder=2` 就是这层声明。
  按 MSB-first 读会整页位流错位——出的是乱块而非报错，最坏的失败形态。
- 入口统一读 tag 266：缺省 1；`2` 生效；其它值 `UnsupportedFormat("TIFF FillOrder 只支持 1 / 2")`。
  CCITT（Compression 2/3）分支消费它：`ccitt_decode_strip(tiff_reverse_bits(strip), …)`。
- 非 CCITT 压缩下声明 `FillOrder=2` 明确拒绝（GAP-62）——8-bit 位反转没有真实样本可对拍，
  宁可报错也不按位序 1 静默解错。
- 样本 `g37_tiff_ccitt_fill2_128x64.tiff` 从 g27 **整份重建**（位流逐字节位反转 + IFD 升序重排 +
  插 tag 266 + next-IFD 归零），Pillow/libtiff 独立验证 maxdiff=0；修复前 8192 像素错 5658，
  修复后与 g27 参考位图 diff=0。
- 白盒 9 条（`tiff_fillorder_wbtest.mbt`）：反转端点/对合/空输入、两条 tag 解出同像素、
  缺 tag 等价于 1、声明 2 但位流未反转必不同（防分支退化成空操作）、非法值拒绝、
  G3 带 EOL 同样对齐、8-bit 拒绝不静默。
- 门禁 `check_ccitt_samples.mjs` 4 正向 → 5 正向（g37 复用 g27 参考件）。

### M21（0.1.95）内联图像 `BI … ID … EI`

`pdf.mbt` 首次引入内容流解析：`/Contents`（含数组）按内容流滤镜解码，词法扫 `BI`→键值→`ID`→载荷→`EI`，
键缩写（`/CS` `/W` `/H` `/BPC` `/F` `/DP` `/D` `/IM` `/I`）展开，`/G` `/RGB` `/CMYK` 归一；
`pdf_decode_image` 拆出 `pdf_decode_image_core(dict, payload)` 供 XObject 与内联图共用。
三个样本（无滤镜 / Flate / 一页两张）对照 MuPDF 1:1 渲染逐像素为 0，门禁
`scripts/check_pdf_inline_samples.mjs` 接进 `check_release_ready`（27 项）。
顺带修掉裸 `--all` 被 `int()` 吞成 0 的老坑（`Flags::on`）。

### M20（0.1.94）JPEG 四分量 CMYK / YCCK

`jpeg_parse_header` 解析 APP14 取 `adobe_transform`（-1/0/2），`jpeg_cmyk_to_rgb` 按倒置油墨量
`r = C·K/255` 合成、YCCK 先 YCbCr 再取补；baseline 与 progressive 四分量共用同一条平面管线。
两个样本（4:4:4 / 4:2:0）对照 Pillow 逐字节相同，PDF DCTDecode 端到端像素一致；
门禁 `scripts/check_jpeg_cmyk_samples.mjs` 接进 `check_release_ready`（27 项）。

### M19（0.1.93）专色与 ICCBased 调色板底

`/Separation` / 单分量 `/DeviceN` + `/FunctionType 2` 色调变换落地（自带 ln/exp，误差 <1/255）；
多分量与非法替代空间改报明确错误；`/Indexed` 底色空间统一走 `pdf_cs_channels`，`ICCBased N=1|3` 可读。

### M18（0.1.92）加密字典畸形细分

`pdf_crypt_classify` 三态（可用/算法不支持/字典损坏），状态码新增 5，稳定码 `encrypt_dict_corrupt`；
`/O` 截断、`/Length` 越界、V5 缺 `/UE`/`/OE` 三类畸形样本端到端统一报字典损坏，合法样本像素不变。
