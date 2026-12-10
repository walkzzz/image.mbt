# Sprint S41（0.1.98）：TIFF Group 3 二维行 + PDF `/CCITTFaxDecode K>0`

> 承 [roadmap.md](roadmap.md) §12（收尾阶段）：本条属 **A 类「有算法缺接线」**——T.6 二维行解码器早在 0.1.97 前就为 G4 落地并逐像素验证过，缺的只是 G3 那层「EOL 后的 tag 位决定本行 1D 还是 2D」的状态机。
> 制定：2026-12-06 | 基线：0.1.97 / 7,849 测试 / 90.05% / registry `build_status=success`
> 时间盒：5 人日 | 一个主目标，不开第二条战线

## 1. 为什么是这个 Sprint

`known-gaps.md` 里 GAP-63 是唯一一条「算法已在库里、只差外面一层接线」的缺口：

- TIFF `Compression=3` 带 `T4Options`（tag 292）bit0=1 时，行是**混合**的：每行前 1 个 tag 位，`1` = 该行 1D 编码、`0` = 该行 2D 编码，且**首行必须是 1D**；
- PDF `/CCITTFaxDecode` 的 `K>0` 是同一套形状（`K<0` 纯二维 = G4，已做；`K=0` 纯一维 = G3 1D，已做）；
- 二维行解码本体在 `image.codec/codec/pdf.mbt::pdf_ccitt_g4_row`，已被 `g30`（128×64，Pillow + MuPDF 双参考件逐像素 0 差异）验证。

所以本 Sprint 不写新算法，只写**状态机 + 两处接线 + 逐位白盒**。

## 2. 交付物

| # | 交付 | 落点 |
| --- | --- | --- |
| T1 | `ccitt_g3_2d_strip(data, width, height)`：strip 级 G3 混合行解码，返回 `true = 黑` 的布尔图 | `image.codec/codec/tiff_ccitt.mbt` |
| T2 | TIFF 接线：`compression == 3 && (t4_options & 1) != 0` 走 T1，原来那条「2D 行不支持」的 `raise` 删除 | `image.codec/codec/tiff_codec.mbt` |
| T3 | PDF 接线：`k > 0` 分支——逐行「跳 EOL → 读 tag 位 → 1D 走 `pdf_ccitt_line_1d` / 2D 走 `pdf_ccitt_g4_row`」，首行强制 1D | `image.codec/codec/pdf.mbt` |
| T4 | 白盒 `tiff_g3_2d_wbtest.mbt`：V0 / H / P 三种模式各 1 条 + tag 位翻转（同一份位流，tag 改 1 → 结果必须是 1D 行）+ 首行强制 1D + 退化样本（全 1D 行 + `T4Options=1`） | 新文件 |
| T5 | 文档：`CHANGELOG.md` 一条、`known-gaps.md` GAP-63 状态改写、`roadmap.md` §12 状态回写、`docs/tiff_ccitt_summary.md` 补一节 | — |

## 3. 验收判据（可复跑）

```bash
moon check --deny-warn --target all          # 零警告
moon test --target native image.codec        # 新增白盒全绿，旧 CCITT 用例不回归
moon test --target native                    # 全量 7,849+ 全绿
node scripts/check_ccitt_samples.mjs         # 7/7 PASS（g27/g30/g37 不动）
node scripts/check_version.mjs               # 11 模块同号 0.1.98
```

量化判据：

1. **退化等价**：把 g27（G3 1D）的 strip 逐行前置「EOL + tag=1」，`T4Options` 置 1 后解码，结果与 `T4Options=0` 直读**逐字节相同**——证明 tag 位状态机没有把 1D 行读错位。
2. **二维行正确**：8×2 图，第 1 行 1D 全白、第 2 行 2D 用 `V0`（单比特 `1`）编码，解出仍是全白；把第 2 行改成 `H` 模式（1 白 run + 1 黑 run），解出与手写参考逐位一致。
3. **PDF 同构**：同一份位流塞进最小 PDF 的 `/CCITTFaxDecode /K 4`，`pdf_page_image_of` 结果与 TIFF 侧一致。
4. 不回归：`g30`（G4）与 `g27`（G3 1D）仍是 0 差异。

## 4. 风险与已知边界（写在前面）

- **没有 G3 二维的真样本**：Pillow / libtiff 的 `group3` 默认只写 1D 行（`T4Options=0`），公开语料里 2D 行样本稀少。所以本 Sprint 的验证口径是「逐位构造 + 退化等价」，**不宣称像素级外部对拍**——这一点必须写进 CHANGELOG 与 GAP-63，不能含糊。
- **tag 位语义有两种历史实现**：T.4 规定 EOL 之后的 tag 位 `1 = 1D`、`0 = 2D`；个别老文件把 tag 放在行尾。本 Sprint 只做标准形态，行尾形态遇到即报 `DecodeFailed`，不猜。
- **首行 1D 是硬要求**：首行 tag=0（2D）时没有参考行，直接 `DecodeFailed`，不做「拿全白虚拟行顶上」的宽容——G4 那种宽容是因为 G4 本身就按全白起步，G3 不是。

## 5. 收尾回写（R6 / R11）

- `roadmap.md` §12.2 的 S41 行：状态 → commit hash → 数字；
- `known-gaps.md` GAP-63：改为「**已支持（0.1.98）**，真样本对拍待补」并写清验证口径；
- `CHANGELOG.md` `[0.1.98]`：一条，含「没有真样本」的明示；
- 已交付 T1–T5 → 下环依赖：S42（`max_ms` 覆盖）可以独立开工，无前置。

## 6. 交付记录（2026-12-08 收口，commit c8f80d07）

| 项 | 结果 |
| --- | --- |
| T1 | `ccitt_g3_2d_strip` 落在 `tiff_ccitt.mbt`，复用 `pdf_ccitt_g4_row` 做 2D 行，输出 `true = 黑` |
| T2 | `tiff_codec.mbt` 用 `mixed_2d` 分支接线，删掉 `T4Options & 1` 的 `UnsupportedFormat` |
| T3 | `pdf.mbt::pdf_ccitt_decode` 的 `k > 0` 三分支；同时撤掉 `pdf_page_images` 里 `/K > 0` 的拒绝（原拒绝让 T3 成为死代码） |
| T4 | 白盒 `tiff_g3_2d_wbtest.mbt` 9 条 + PDF 侧 2 条；旧用例「G3 2D 必须报错」改写为「必须解出」 |
| T5 | `CHANGELOG [0.1.98]`、GAP-63 状态、roadmap §12 进度、`docs/pdf.md`、`docs/tiff_ccitt_summary.md` |

门禁实跑：

```text
moon check --deny-warn --target all       → EXIT=0（306 tasks）
moon test --target native                 → 7,859 passed / 0 failed
moon test --target wasm                   → 7,817 passed / 0 failed
moon test --target wasm-gc                → 7,810 passed / 0 failed
moon test --target js                     → 7,810 passed / 0 failed
image.codec/codec                          → 941 passed（原 939 + 3 新 − 1 改写）
node scripts/check_ccitt_samples.mjs      → PASS · 7/7（6 正向含 FillOrder=2，1 负向）
node scripts/check_version.mjs            → ok: true，22 项，0.1.98
node scripts/check_docs.mjs               → ok（含 B3 测试数、B10 能力表、B11 场景入口、B13 链接）
```

未做（明写）：G3 2D 真样本对拍 —— 无样本，`check_ccitt_samples` 仍只有 G3 1D / G4 / FillOrder=2；
`docs/performance.md` 重测未跑（本 Sprint 只新增分支、未改既有热路径）。