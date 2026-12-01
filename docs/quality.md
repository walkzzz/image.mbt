# 质量口径（S29）

一句话：**任何"处理"都要能回答"劣化了多少"，且这个回答能被复算。**

三条指标一起给，缺一条就不算承诺：

| 指标 | 字段 | 方向 | 口径 |
|---|---|---|---|
| PSNR | `psnr` | 越大越好 | 逐通道 MSE 推出的峰值信噪比，`10·log10(255²/MSE)`；MSE ≈ 0 时封顶 100 dB |
| 窗口 SSIM | `ssim_windowed` | 越大越好 | 按 `window×window` 不重叠块逐块算 SSIM 再取块均值，默认 `window=8` |
| 体积比 | `volume_ratio` | 越小越好 | `candidate_bytes / reference_bytes`，1.0 表示"没有变小" |

全局版 SSIM（`ssim`）仍然保留在回执里，但它对局部失真的记账是失真的：64×64 里坏掉 16×16 一块，全局版会塌到 `1e-3` 量级（一个坏块把整图均值/方差一起拖走），窗口版只会让 4 个块降分。**判定用窗口版，`ssim` 只作对照。**

## 库层 API

包 `image.photography/quality`：

```moonbit
pub fn default_quality_threshold() -> QualityThreshold          // 30 dB / 0.95 / 1.0
pub fn compute_volume_ratio(reference_bytes, candidate_bytes) -> Double
pub fn compute_ssim_windowed(img1, img2, window) -> Double
pub fn evaluate_quality(ref, cand, ref_bytes, cand_bytes, threshold, window) -> QualityReport
pub fn quality_verdict(report) -> String                        // "pass" | "fail:psnr,ssim,volume"
pub fn quality_report_to_string(report) -> String               // 一行定宽，golden 直接 diff
```

`QualityReport.failed` 是违例项数组（`psnr` / `ssim` / `volume`），`pass` 是全过。
默认阈值卡的是"不许变大"（`max_volume_ratio = 1.0`）：想以体积换画质必须显式放宽，
不允许偷偷把图做大还声称质量更好。

## CLI

```powershell
imgtool quality <ref> <cand> [--min-psnr 30] [--min-ssim 0.95] [--max-ratio 1.0] [--window 8]
```

回执（单行 JSON）：

```json
{"reference":"docs/og-cover.png","candidate":"_build/q80.jpg","width":1200,"height":630,"channels":3,
 "psnr":36.893,"ssim":0.999,"ssim_windowed":0.996,"mse":13.299,"mae":1.415,
 "reference_bytes":107258,"candidate_bytes":90612,"volume_ratio":0.845,"window":8,
 "min_psnr":30,"min_ssim":0.95,"max_ratio":1,
 "pass":true,"failed":[],"verdict":"pass",
 "line":"psnr=36.89 ssim=0.9990 ssimw=0.9959 mse=13.30 mae=1.41 vol=0.8454 verdict=pass","ok":true}
```

复现这条：

```powershell
moon build --release cmd/imgtool
$b = "_build/native/release/build/walkzzz/image.mbt/cmd/imgtool/imgtool.exe"
& $b convert docs\og-cover.png _build\q80.jpg --format jpeg --quality 80
& $b quality docs\og-cover.png _build\q80.jpg
```

## golden（6 条，photo 3 + vision 3）

基线在 `scripts/quality/golden.json`，判法是**回归**而不是"与原图比 PSNR"：
灰度化、二值化这类管道本来就会大幅改像素，拿原图当 reference 只能得到无意义的分。
所以门禁是"跟上次比有没有退化"——`psnr` 掉不超过 `psnr_drop`、窗口 SSIM 掉不超过
`ssim_drop`、体积比不超过 `ratio_grow` 倍。

| 用例 | 侧 | 管道 | 基线 PSNR / SSIMw / 体积比 |
|---|---|---|---|
| `photo-jpeg-q90` | photo | `convert --format jpeg --quality 90` | 40.76 / 0.9972 / 1.151 |
| `photo-jpeg-q60` | photo | `convert --format jpeg --quality 60` | 33.83 / 0.9935 / 0.628 |
| `photo-gaussian-r1` | photo | `filter --op gaussian --radius 1` | 33.46 / 0.9857 / 1.768 |
| `vision-gray` | vision | `vision --op gray` | 28.43 / 0.9387 / 0.483 |
| `vision-otsu` | vision | `vision --op otsu` | 21.02 / 0.2345 / 0.135 |
| `vision-sauvola` | vision | `vision --op sauvola --block 15 --kappa 0.5` | 1.74 / 0.2608 / 0.181 |

跑法：

```powershell
node scripts\check_quality_golden.mjs            # 校验（CI / release-ready 同一条）
node scripts\check_quality_golden.mjs --verbose  # 顺带打印每条的 line
node scripts\check_quality_golden.mjs --update   # 重新采基线（改完必须人工 review 再提交）
```

末行固定为 `=== quality golden: PASS · 6/6 用例 · photo 3 / vision 3 ===`。

## vision 侧入口

`imgtool vision <in> <out> --op gray|otsu|sauvola|shadow|normalize [--block N] [--kappa F]`

三通道先转灰度再分发，五个 op 全部复用 `image.vision/ocr` 与 `image.process/color` 的既有实现
（CLI 不重写算法）。加这条就是为了让 vision 管道也能被 `imgtool quality` 同一口径点评。
