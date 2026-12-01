# 可复算基准（bench@1）

任何人跑 `node scripts/check_bench.mjs` 都得到同一套判定：9 个基准项的 p50 落在
`benchmarks/bench_baseline.json` 的 2× 带宽内。

## 为什么要比值判而不是绝对毫秒

绝对毫秒在 CI 与开发机上差一个量级（不同 CPU、不同 OS）。比值判（`measured_p50 / baseline_p50`）
只问「还是不是同一量级」，能抓住真回归（例如误引入 O(n²)、分配次数翻倍），
不会因为换台机器就红。

带宽 `band_ratio` 写在基线 JSON 里（当前 2.0），要收紧改那一个数字。

## 基准项

9 项覆盖解码 / 编码 / 缩放三条路径，样本全部来自 `benchmarks/golden/`：

| id | 样本 | 指标 |
|---|---|---|
| `decode_png_grad_640x400` | g02 PNG 640×400 | `decode_us` |
| `decode_png_noise_256x256` | g05 PNG 256×256 | `decode_us` |
| `decode_jpeg_photo_1280x720` | g07 JPEG 1280×720 | `decode_us` |
| `decode_webp_lossless_1024x576` | g15 WebP 1024×576 | `decode_us` |
| `encode_png_grad_640x400` | g02 → PNG | `encode.png.us` |
| `encode_jpeg_grad_640x400` | g02 → JPEG | `encode.jpeg.us` |
| `encode_webp_grad_640x400` | g02 → WebP | `encode.webp.us` |
| `resize_640x400_to_1280x800` | g02 上采样 | `resize.us` |
| `resize_512x512_to_128x128` | g03 下采样 | `resize.us` |

计时全部取自 `imgtool bench` 的**进程内**计时（`@bench.monotonic_clock_*`），
不含进程启动与文件 IO —— 所以重复调用 CLI 不会被进程开销污染。

## 采集与校验

```bash
node scripts/gen_bench_baseline.mjs   # 9 轮 × 3 iters → p10/p50/p90 写基线
node scripts/check_bench.mjs --verbose # 5 轮 → p50 比值判定
```

`scripts/bench_cases.mjs` 是两者的公共定义：**采集的项与校验的项同一份代码**，
不会出现「基线里有、校验时不跑」的错位。

当前实测（本机）：

| 项 | 基线 p50 | 复跑 p50 | 比值 |
|---|---|---|---|
| decode_png_grad_640x400 | 9,089 us | 9,223 us | 1.015× |
| decode_png_noise_256x256 | 17,759 us | 18,275 us | 1.029× |
| decode_jpeg_photo_1280x720 | 99,694 us | 117,556 us | 1.179× |
| decode_webp_lossless_1024x576 | 11,408 us | 12,094 us | 1.060× |
| encode_png_grad_640x400 | 28,046 us | 31,327 us | 1.117× |
| encode_jpeg_grad_640x400 | 22,678 us | 22,455 us | 0.990× |
| encode_webp_grad_640x400 | 109,376 us | 112,433 us | 1.028× |
| resize_640x400_to_1280x800 | 20,315 us | 20,905 us | 1.029× |
| resize_512x512_to_128x128 | 449 us | 423 us | 0.941× |

`=== bench check: PASS · 9/9 项在 2× 带宽内（100%） ===`，接进 `check_release_ready` 第 22 项。

## 超带时自动附环境指纹

基线里存了采集时的环境：`os` / `arch` / `cpu` / `cores` / `total_mem_gb` / `node` / `moon` /
`target` / `binary_bytes`。任一项超带时，脚本自动打印逐字段 diff：

```
环境指纹对照（基线 vs 当前）：
  ≠ cpu             AMD ... → Intel ...
  = os              win32
```

一眼分出「是回归还是换了机器」。

## 不承诺

- **跨机器可比性**：2× 带宽是给"同族机器"的（同一 CI runner 池）。ARM 与 x86 的绝对值差
  一个量级以上，换架构要重新采集基线。
- **绝对值准确性**：`decode_us` 是 `iters` 轮均值，未排除首次冷缓存；p10/p90 反映的是
  **机内抖动**，不是全局最优。
- **CI 自动复跑**：基线由人手动采集（`gen_bench_baseline.mjs`），不在 CI 里自动更新 ——
  升级依赖或改算法导致系统性变化时，要人工审一遍新数字再提交基线。
