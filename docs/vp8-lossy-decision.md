# VP8 lossy 决策（S37 / GAP-25 / F-06）

状态：**已出结论（2026-12-02）** · 决策 = 不做，保持显式拒绝 · 复跑 `python scripts/proto/vp8_lossy_probe.py`

## 结论

**不支持 VP8 lossy，且必须是显式拒绝而不是"解出来再说"。**

理由不是"工作量"，而是实测的**静默全错**：把 `VP8 ` chunk 接到现有
`decode_vp8_frame` 后，30 个标准 libwebp 产物全部"解码成功"，但像素与
libwebp 解码结果 **99–100% 不一致，最大误差 255**。用户会拿到一张能打开、但内容
完全错误的图——比报错严重得多。

本轮已落地：`decode_webp_pure` 识别 `VP8 ` chunk 后 raise
`UnsupportedFormat("VP8 lossy：…docs/vp8-lossy-decision.md")`。错误码从
`decode_failed`（会被当坏图重试）改为 `unsupported_format`（能力边界）。

## 实测证据

探针：`scripts/proto/vp8_lossy_probe.py`，用 Pillow(libwebp) 生成
5 类内容 × 3 尺寸（64×48 / 256×192 / **15×13 奇数**）× 2 质量（80 / 40）= **30 个样本**，
再调 `imgtool convert --format png`，逐像素对照 Pillow 解码结果。

| 阶段 | 解码成功 | 像素完全一致 | 最大误差 | 差异字节占比 |
| --- | --- | --- | --- | --- |
| 入口只走 VP8L（修复前） | 0 / 30 | — | — | 报 `decode/decode_failed`「未找到 VP8L chunk」 |
| 入口接上 `decode_vp8_frame` | **30 / 30** | **0 / 30** | 105–255 | 98–100% |
| 本轮（显式拒绝） | 0 / 30 | — | — | 报 `decode/unsupported_format`，提示见本文 |

分内容看没有例外：纯色 `flat`、棋盘 `checker`、色条 `bars`、渐变 `grad`、噪声 `noise`
全部错，且奇数尺寸（15×13）与偶数尺寸同病——说明不是尺寸/对齐问题，是 bitstream 读取本身。

## 根因

现有 `decode_vp8_frame`（`image.codec/codec/webp_vp8_decode.mbt`，约 2,100 行，覆盖 400/620）
用的是**非标准 16 位 bool 窗口**。RFC 6386 的 bool decoder 是：`range` 7 位、
`value` 8 位、每次 renorm 左移并补 1 字节、概率 `p` 用 8 位且每次更新 `/256`。
非标准窗口第一个 partition 就错位，之后所有残差、预测模式、环路滤波全部连锁错。

这也解释了 GAP-25 的历史记述：「解码器用非标准 16 位 bool 窗口，标准 libvpx 编码器不匹配」
——不是缺样本，是读位方式与规范不一致。之前 400/620 的覆盖来自自造样本（自家
`encode_webp_lossy_full` 的产物），自造样本与自造解码器互相吻合，所以能"通过"。

## 三条路线

| 路线 | 工作量 | 收益 | 风险 |
| --- | --- | --- | --- |
| A. 重写 bool 解码器 + 概率更新（RFC 6386 §7） | 4–6 周（bool 解码 3 天，但概率表/上下文 8×8×4×3 的更新语义与 token 树要一起对，残差/预测/滤波属于回归面） | 浏览器/相机/微信导出的 lossy WebP 可读，这是 WebP 生态的主流产物 | 现有 2,100 行解码器大部分要重写；每错一处都会静默出图，必须逐像素对照才抓得到 |
| B. 维持现状（显式拒绝 + 引导转码） | 已完成 | 零风险，错误信息准确 | 用户需先转 PNG/JPEG 才能进管线 |
| C. FFI 到 libwebp | 2–3 天（`moon.pkg` 加 native-stub、绑定 6 个符号） | 立刻拿到完整 lossy 解码 | 四目标只剩 native 可用（wasm/js 无 FFI）；与"纯 MoonBit 四目标同构"的定位冲突；引入 C 依赖后 npm/wasm 产物不能再用同一份代码 |

## 推荐

**走 B，把 A 当作独立立项（不进常规 Sprint）。**

判断依据：

1. 本仓库的差异化价值是"纯 MoonBit、四目标同构、无 FFI"——C 路线直接破坏这一定位，
   而 A 是唯一能在四目标上都成立的路线。
2. A 的成本不在"写 bool 解码"（3 天），在"让 2,100 行残差/预测/滤波在新位流下全部重新对齐"，
   而现有测试样本是自造的、与新实现天然吻合，**验收必须换成 libwebp 真实产物**
   （本探针已经是这套验收的雏形）。
3. 没有明确下游需求时，投入 4–6 周换"能读 lossy WebP"是负收益：转码（PNG/JPEG）在
   调用方做一次的成本远低于这里重写。

若立项，里程碑按"可证伪"切：

- **M1**：`Vp8BoolReader` 按 RFC 6386 §7 重写 + 单元测试（用 RFC 附录的位流样例逐位断言）。
- **M2**：关键帧 first partition（分段/滤波/量化/概率更新）解出 DC，16×16 纯 DC 图与 libwebp 一致。
- **M3**：残差 token 树 + 4×4 预测 + IDCT，`flat`/`checker` 两类内容逐像素一致。
- **M4**：环路滤波 + 奇数尺寸，30 样本探针 `pixel_exact = 30`，再扩到 200 样本。

任何一档没做到 `pixel_exact` 全绿就不进下一档，也不改 README 能力宣称。

## 与现有能力的关系

- **VP8L（无损）不受影响**：`decode_webp_vp8l_rfc` 仍按 RFC 9649 走，30 样本里
  `Pillow(lossless)` 的产物由 `scripts/proto/webp_battery.py` 单独守着。
- **编码侧**：`encode_webp_lossy_pure` / `_full` 已 `#deprecated`（产物被 ffmpeg 判 `Invalid partitions`，
  GAP-27），推荐入口仍是 `encode_webp_lossless`。
- **CLI**：`imgtool info` 能识别 WebP 并报尺寸（读头部），真正的解码会拿到
  `unsupported_format`——这条差异要在 `docs/cli.md` 的 webp 行写清楚。
