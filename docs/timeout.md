# 取消与超时

`max_ms` 从「跑完再看耗时」改成「分块循环里当场返回」。命中即 `budget/limit_time`，
不再把整张图跑完才告诉调用方超了。

## 机制

`image.core/types/cancel.mbt`：

| 类型 / 函数 | 作用 |
|---|---|
| `CancelToken` | 共享取消位（`new` / `cancel` / `is_cancelled`） |
| `Deadline` | 时间上限 + 取消位；`new(max_ms)`、`from_limits(limits)` |
| `Deadline::tick()` | 让出点；**每 16 次**才读一次时钟（`watch_every`），把系统调用摊薄 |
| `Deadline::tripped_kind()` | `KIND_OK` / `KIND_TIMEOUT` / `KIND_CANCELLED` |
| `Deadline::elapsed_ms()` | 已用毫秒，截 3 位 |
| `deadline_guard(deadline?, phase)` | 让出点 + 当场抛 `LoadError::DecodeFailed`，消息带 `budget/limit_time` 或 `cancelled` |

设计取舍：`Deadline` 自身**不抛**错误。各包保留自己的 `raise` 集合（`LoadError` /
`ImageError` 互不影响），由调用点在各自的错误类型上抛出。这样 70 个既有解码器的签名只多一个
默认参数，调用点零迁移。

`image_error_from_load` 增加两个分支：消息含 `budget/limit_time` → `Budget(LimitTime, _)`，
含 `cancelled` → `Cancelled(_)`。CLI 的 `code` 字段因此是 `budget/limit_time`，
`hint` 走既有的 limit_time 文案。

## 让出点位置

| 位置 | 粒度 | 说明 |
|---|---|---|
| `zlib_inflate` 的 deflate block 循环 | 每 block | 每个 block 开始前检查 |
| `inflate_block_data` 的符号循环 | 每 4096 个符号 | 单个 block 可能覆盖整张大图，只在 block 边界查等于没查 |
| `decode_png_pure` 的 unfilter 行循环 | 每行 | 每 16 行读一次时钟 |
| `decode_pnm_pure` 的像素拷贝 | 每 64 KiB | 拷贝分段 |
| `decode_jpeg_pure` / `jpeg_decode_scan` | 每个 MCU 行 | baseline 与 progressive 同粒度 |
| `jpeg_progressive_scan` | 每个 MCU 行（逐扫描） | 三条扫描各自独立计时 |
| `decode_bmp_pure` | 每行 | 自下而上/自上而下都按文件行 |
| `decode_qoi_pure` | 每 4096 像素 | 单像素成本极低，按像素判会把时钟读放大 |
| `decode_psd_pure` | 每 65536 像素（每通道内） | 通道内是纯拷贝 |
| `decode_gif_animation_pure` | 每个 chunk | 帧边界 |
| `lzw_decode` | 每 1024 像素输出 | 单个 LZW 块可能覆盖整帧，必须进这一层 |
| `decode_webp_pure` → `vp8l_decode_stream` | 每行 | 含子分辨率图像（变换数据 / 熵图）的递归调用 |
| `decode_tiff_pure` | 每 strip + 每个组装行 | LZW/PackBits/Deflate/无压缩四条 strip 循环都插了 |
| `decode_apng_pure` | 每个 chunk + 每帧 PNG | 每帧交给 PNG 解码器时把同一个 `deadline` 传下去 |
| `resize_pure` | 每个输出行 | 最近邻与双线性两个分支 |
| `decode_with_limits` | 入口 | 从 `limits.max_ms` 建 `Deadline` |

`--max-ms` 落到 `DecodeLimits.max_ms`（默认 10000，`<=0` 表示不限时）。

## CLI

```
imgtool convert <in> <out> --max-ms N
```

命中时回执：

```json
{"ok":false,"code":"budget/limit_time",
 "message":"PNG inflate 超出时间预算（budget/limit_time）：已用 83.844 ms",
 "hint":"处理耗时超出预算：缩小任务（降采样、裁剪 ROI）或提高 max_ms；必要时异步化。"}
```

被中断时不落盘。

## 验收

样本 `benchmarks/golden/timing_big_flat_6000x6000.png`（6000×6000 灰度纯色，44 KB；
压缩后体积极小、解码耗时够长，适合做超时靶）。

`node scripts/check_timeout.mjs --verbose`，接进 `check_release_ready` 第 21 项：

| 场景 | 期望 | 实测 |
|---|---|---|
| `--max-ms 0`（不限时） | 成功、落盘、6000×6000 | wall 1242 ms |
| `--max-ms 200` | `budget/limit_time`，wall ≤ 400 ms，不落盘 | 已用 200.3 ms · wall 300 ms |
| `--max-ms 50` | `budget/limit_time`，wall ≤ 400 ms | wall 142 ms |
| 小图 `--max-ms 50` | 成功（预算够时不误杀） | wall 56 ms |
| 小图不给 `--max-ms` | 成功 | wall 38 ms |
| 逐格式 `--max-ms 1`（1200×1200 jpg/bmp/qoi/gif/webp/tiff） | 全部 `budget/limit_time`，不落盘 | phase 分别落在各自解码器内 |
| 逐格式不给 `--max-ms` | 全部成功、1200×1200 | — |

当前 `=== timeout gate: PASS · 18/18 ===`（0.1.99 起）。

逐格式段的做法：`_build/timeout_fmt/base.ppm`（1200×1200）转成各格式并缓存，GIF 编码约 4 秒，
只在首次生成；TIFF 由脚本手写无压缩小端文件（CLI 写侧不支持 tiff）。
PSD 没有写侧，只在白盒里验（`image.codec/lib/deadline_s42_test.mbt`）。

## 不承诺

- **精度**：`max_ms` 是软截止。让出点之间是原子块（4096 个 deflate 符号 / 一行 PNG），
  预算极小时实际返回时间 = 预算 + 一个块的耗时。6000² 纯色图实测 `--max-ms 50` 落在 142 ms。
- **CPU 时间 vs wall clock**：用 `@bench.monotonic_clock_*`，是墙钟不是 CPU 时间；进程被
  调度挂起也算在预算内。
- **js / wasm 目标**：`monotonic_clock` 由运行时提供，分辨率与 native 不同；数值断言只在
  native 目标上做（门禁脚本用 release native 二进制）。
- **未接线的部分**（0.1.99 起）：解码器侧已全家桶（PNG / PNM / JPEG / WebP / TIFF / GIF / BMP /
  QOI / PSD / APNG）加 `resize`。仍未接线的是 `filter`（`box_blur` / `median_blur` / `sharpen` /
  双边）与形态学（`erode` / `dilate` / `*_custom`）——这些函数签名不带 `raise`，加让出点要么改签名
  （约 100 处调用点）要么抽 `*_impl` 分层，单独记 GAP-64。`serve` 的逐请求 `max_ms` 也仍是事后判定。
