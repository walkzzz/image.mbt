# Sprint S42 — `--max-ms` 覆盖到每个解码器（0.1.99）

> 版本：0.1.99 · 预算：4 人日 · 目标：把 GAP-59 收掉，让「超时」对所有主流格式都是真中断，
> 而不是入口判一次然后照样跑完。
>
> 前置：S41（G3 二维行）已收口，`Deadline` 机制、`deadline_guard`、`check_timeout.mjs` 都在。

## 1. 为什么是这个 Sprint

GAP-59 说得很具体：只有 PNG 行重建、PNM 拷贝、zlib inflate 三处有让出点。6000² 的 PNG
`--max-ms 200` 能在 300ms 内返回 `budget/limit_time`，但同样大的 JPEG 会老老实实跑 2.6 秒
再告诉你"超了"——**事中不中断，事后判输赢**，这对做批处理的调用方等于没有。

补这个不需要新算法：每个解码器的主循环加一次 `deadline_guard`，成本是一次函数调用 +
每行一次时钟读（`watch_every=16`，实际每 16 次让出才读一次时钟）。

## 2. 交付

| # | 内容 | 位置 |
| --- | --- | --- |
| T1 | `decode_jpeg_pure` / `jpeg_decode_scan`（每个 MCU 行）/ `jpeg_decode_progressive`（每个 MCU 行，逐扫描） | `jpeg_decode.mbt` / `jpeg_progressive.mbt` |
| T2 | `decode_bmp_pure`（每行）、`decode_qoi_pure`（每 4096 像素）、`decode_psd_pure`（每 65536 像素） | 各自解码文件 |
| T3 | `decode_gif_pure` → `decode_gif_animation_pure`（每个块）+ `lzw_decode`（每 1024 像素输出） | `gif_decode.mbt` / `gif_animation_decode.mbt` |
| T4 | `decode_webp_pure` → `decode_webp_vp8l_rfc` → `vp8l_decode_stream`（每行，含子分辨率图像递归） | `webp_vp8l_transforms.mbt` |
| T5 | `decode_tiff_pure`（每 strip + 每个组装行）、`decode_apng_pure`（每 chunk + 每帧 PNG） | `tiff_codec.mbt` / `apng_codec.mbt` |
| T6 | `resize_pure`（最近邻 + 双线性，都按输出行） | `image.codec/util/resize.mbt` |
| T7 | 白盒：`deadline_s42_test.mbt`（lib 包 9 条）+ `resize_deadline_test.mbt`（util 包 3 条） | 见文件 |
| T8 | `check_timeout.mjs` 加逐格式段（1200×1200 样本，`--max-ms 1` 必须命中，免 `--max-ms` 必须成功） | `scripts/check_timeout.mjs` |

## 3. 验收

1. `moon check --deny-warn --target all` 干净。
2. 四目标 `moon test` 全绿；新增 12 条测试。
3. `node scripts/check_timeout.mjs` → PASS，18/18（原 5 条 + 逐格式 12 条 + 样本就位 1 条）。
4. 逐格式 `--max-ms 1` 的返回消息里 phase 必须是对应格式名（证明命中点在该解码器里，
   而不是共用的 PNG/PNM 分支）。

## 4. 不做（写死）

- **filter / 形态学算子**：`box_blur` / `median_blur` / `erode` / `dilate` 等签名不带 `raise`，
  加让出点要么改签名（约 100 处调用点），要么把实现抽成 `*_impl` 再包一层。这属于另一种
  改动面，单独记 **GAP-64**，不在本 Sprint 里顺手做——顺手做必然出一堆半吊子包装。
- **serve / Recipe 链路**：`serve_run.mbt` 的 `max_ms` 仍是事后判定，README 与 `SERVE_SCHEMA`
  都已写明「Recipe 链路没有 Deadline 参数」。要接得先给 Recipe 加参数，另开一 Sprint。

## 5. 风险

| 风险 | 处理 |
| --- | --- |
| 让出点太密 → 小图性能退化 | 全部按行/按 strip/按 1024 像素以上，最小粒度是行；bench 复跑确认退化 ≤8% |
| 让出点太疏 → 超时判定不灵 | `--max-ms 1` + 1200² 样本必须命中，太疏就过不了门禁 |
| GIF 的 LZW 是单块大循环 | 单独在 `lzw_decode` 里按输出长度判，不依赖外层块循环 |
| 样本缓存导致 CI 首次慢 | GIF 编码约 4s，缓存到 `_build/timeout_fmt`，第二次起为 0 |