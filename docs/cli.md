# imgtool 命令行（S11）

`imgtool` 是 `image.mbt` 的官方 CLI：native 二进制，参数走 argv，结果走**单行 JSON**。
它把库里的解码/缩放/裁剪/滤波/脱敏/选格式串成可被 shell、MCP、agent 直接调用的工具。

## 构建

```bash
moon build --release cmd/imgtool
# 产物：_build/native/release/build/walkzzz/image.mbt/cmd/imgtool/imgtool.exe
```

## 14 个子命令（另有 `serve` 命令面）

| 子命令 | 作用 | 关键参数 |
|---|---|---|
| `info` | 读头部（不整图解码） | `<in>` |
| `convert` | 任意可写格式互转（`decode`/`encode` 为别名） | `--format` `--quality` `--best` `--max-bytes` `--jpeg-progressive` `--jpeg-progressive-420` `--jpeg-progressive-10scan` |
| `resize` | 等比覆盖 / 包含缩放 | `--width` `--height` `--mode cover\|contain` `--max-bytes` |
| `crop` | 裁剪，越界直接拒绝 | `--x` `--y` `--width` `--height` `--max-bytes` |
| `filter` | 六种滤波/锐化/去噪 + 四种形态学 | `--op` `--radius` `--sigma` `--amount` `--ksize` `--sigma-color` `--patch` `--search` `--h` `--max-bytes` |
| `analyze` | 尺寸/通道/均值/极值/标准差 | `<in>` |
| `sanitize` | 三档脱敏（剥元数据/区域打码/整图模糊） | `--policy` `--regions` `--block` `--blur` `--max-bytes` |
| `bench` | decode / encode / resize 的每轮均值（微秒） | `--iters` `--formats` `--width` `--height` |
| `previews` | progressive JPEG 逐扫描帧落成 `scan_01.png`…（末帧即完整解码），可早停、可合成循环 GIF、可半扫描暂停出图（单档 / 五档扫掠 / 按扫描号停 / 按体积预算反解） | `--every` `--first` `--anim` `--frame-ms` `--partial-percent` `--partial-sweep` `--partial-scan` `--partial-plan` `--max-bytes` `--budget` `--budget-strict` |
| `recipe` | 一次调用完成一件业务事（Recipe 层：`sanitize` / `thumb` / `avatar` / `code-intake` / `thumb-batch` / `doc-scan` / `ecom-white` / `redact-id`），回执含逐步 `steps[]` 与 `codes[]` | `<name>` `[in...]` `[out]` `--out-dir` `--suffix` `--dry-run` `--longest` `--max-bytes` `--quality` `--policy` `--block` `--region` `--preview` |
| `recipes` | 列出已注册 Recipe（给 agent 发现能力用，不需要输入文件） | 无 |
| `quality` | 两张已编码图的质量口径（PSNR / 窗口 SSIM / 体积比） | `<ref> <cand>` `--min-psnr` `--min-ssim` `--max-ratio` `--window` |
| `vision` | 灰度 / Otsu / Sauvola / 阴影移除 / 归一化 | `<in> <out>` `--op` `--block` `--kappa` |
| `ocrbench` | 英文识别基准：36 类 × 3 倍率 × 2 退化 | `--min`（默认 0.85，不达标 exit_code=1） |
| `serve` | HTTP 服务 `serve@1`（native）：`GET /healthz` `/version` `/recipes`、`POST /recipe/:name`，请求体进字节出；`--max-ms` 为事后判定 | `--plan` `--addr` `--port` `--max-conn` `--mem-budget` `--max-ms` `--quiet` |

通用：`--format`（省略时按输出扩展名推断，再无则 PNG）、`--quality 1-100`、`--mem-budget`、`--max-pixels`、`--max-ms`。

`recipe` 与 `sanitize` 的分工：`sanitize` 是这条业务的固定入口，**实现已委托给库层 `image.pro/recipe` 的 `sanitize` Recipe**——
CLI 只解析参数、做像素/体积守卫、落盘，打码/模糊/重编码不再在 CLI 里各写一份；
八条 Recipe 的索引（用途 / 计划步骤链 / 输出尺寸 / 出口覆盖）在 [`docs/recipes.md`](recipes.md)，由注册表生成，不要手写。
`recipe` 是同一实现的通用入口（`sanitize` / `thumb` / `avatar` / `code-intake` / `thumb-batch` 八条），native / wasm / MCP 拿到的 `steps[]` 与 CLI 完全同源。

每条 `steps[]` 都带 `ms`：这一段的墙钟毫秒，由库层 `StepRec.ms` 直接给出（`monotonic_clock`，wasm 后端同样可用），
不是调用方事后补测的。`--dry-run` 的计划档没有真跑，所以 `plan.steps[]` 不带 `ms`；
页面（`docs/index.html` 的 Recipe 五张卡）读的就是同一字段，跑一次 `moonx scripts/pages/recipe_parity.mbtx`
可以在 wasm 后端复核"每步都有 ms、合计为正"。
`code-intake` 是唯一**不改像素**的 Recipe：`out` 可省（`imgtool recipe code-intake in.png` 只出回执），
产物在 `codes[]`（`kind` / `data` / `confidence` / `x,y,w,h`），`bytes` 原样回传输入字节、`quality` 恒为 0。
`thumb` 给了 `--max-bytes` 而质量降到 1 仍超时，会自动按 4/5 缩长边重试（最多 5 轮），
每跳都记一条 `resize note:fit-budget`，所以"缩到装得下"是 Recipe 的语义，不是调用方自己循环。
`thumb-batch` 是唯一**吃多个输入**的 Recipe：`imgtool recipe thumb-batch a.png b.png c.png --out-dir out --longest 512`
把每张按同一条 `thumb` 逻辑缩一遍，逐张落到 `out/<原名主干><suffix>.<格式扩展名>`（`--suffix` 默认 `_t`），
回执给 `items[]`（每张 `src_width/src_height` → `width/height`、`bytes`、`steps[]`）与批量合计
`total_in_bytes` / `total_out_bytes` / `peak_frame_pixels`——峰值是**单张最大帧**而非 N 帧之和（实现刻意不留 `Image` 句柄），
所以"峰值内存 ≤ 预算"可以直接拿这个数判。不给 `--out-dir` 就只回执不落盘（避免顺手写一堆文件），
`--dry-run` 逐张出计划（`items[]` 各带 `out_width/out_height` 与 `decode_pixels`，扩展名在没给 `--format` 时标 `ext_guess:true`），
`--preview` 真跑一遍但不写；任一张解码失败整批失败，不做部分成功。
`doc-scan` 是唯一**输出固定 1 通道**的 Recipe：`imgtool recipe doc-scan shot.jpg out.png`
走 灰度 → CLAHE（tile 8 / clip 2.0）去局部光照 → 自适应高斯二值化（block 15 / C 10），
产出纯黑白文本图（可直接喂 OCR）。验收不看"清楚不清楚"，`steps` 里留一条 `text-lines`
记 `before=N after=M`（`count_text_lines` 对行投影数连续墨行段，采样步长 2），调用方自己比阈值。
`--longest` 在二值化**之后**才缩——先增强再缩，免得细笔画先被插值糊掉。
`ecom-white` 做电商主图：`imgtool recipe ecom-white sku.jpg out.png --tol 36`。
没有语义分割模型，走**边框估计 + 距离掩膜 + 最大连通域 + 掩膜收缩**：四条边 5% 环均值当背景色，
逐像素与背景色的曼哈顿距离和超过 `--tol * 3` 判前景，`connected_components(8)` 只留面积最大的块（滤掉反光尘点），
掩膜闭运算补洞后 `erode` 一次把 1px 边吃掉，再**硬判**合成（>0 才拷原像素）——所以边界不存在半透明混色，
这就是"边缘光晕 ≤2px"的落地方式。最后居中 pad 成正方形。
`--tol` 是这条专用的宽容度（默认 36，越大越把接近背景的浅色商品当前景）；掩膜为空时原图直接方补，`steps` 记 `no-foreground`。
验收口径两个数：`border_white_mean(img)`（外框均值 ≥250）、`halo_pixels(img, tol)`（非纯白但近白的像素数，白底干净时为 0）。
`redact-id` 是唯一**不可逆覆盖**的 Recipe：`imgtool recipe redact-id id.jpg out.png`。
自动命中复用 `scan_codes` 的条码/二维码结果，每个命中框外扩 `--block`（默认 4）像素；
`--regions x,y,w,h` 的手工框同样处理（人脸、签名这类没有码的地方）。覆盖是**整块填纯黑**，
不是块均值也不是模糊——均值可能被反解，实心填才叫脱敏；编码本就不写 EXIF，元数据随之剥掉。
关键细节：解码器只在一条扫描线上定位，回执 `height` 常为 1，所以本 Recipe 会从命中行向上/下
连续找「条纹行」（带内相邻像素跳变 >40 至少 6 次）把框扩成整条码带再涂——不扩高就只涂一条线，等于没脱。
验收口径：`diff_pixels(orig, out)` 在脱敏区内全部不同、`solid_pixels(out,0,0,0)` ≥ 码区面积。

`--dry-run` 与 `--preview` 是两种"不落盘"，代价不同：
`--dry-run` **只出计划**——只解析容器头（`get_image_info`），不解一个像素，毫秒级返回 `mode:"plan"`、
`steps[]`（推算尺寸）、`out_width/out_height`、`decode_pixels`、`peak_frame_bytes`、`budget`；
`--preview` 真解码真编码、回执带真实 `bytes` 与事后 `steps[]`，只是不写文件。
计划阶段**不估输出字节**（同一 quality 下纯色图和照片差一个量级，拍脑袋的数字比不给更坏），
也**不判 `--max-bytes` 是否可满足**：字节轴只能执行期反解，计划只如实标 `budget.axis:"bytes"` + `solve:"runtime"`。
八条 Recipe 全支持 `--dry-run`，退出码沿用老合同（0 成功 / 1 其它失败 / 2 预算不可满足）——
计划阶段给不出 `budget/*`，所以 `--dry-run` 只会以 0 或 1 结束。
`imgtool recipe thumb a.png --longest 16 --dry-run` 回 `out_width:16 out_height:8 step_count:3 decode_pixels:2048 peak_frame_bytes:6144`，全程不解码。
`--jpeg-progressive`（仅 `convert`，且输出格式必须是 JPEG）：产出 progressive（SOF2）文件。
形态是 **8 条扫描**（完整 successive approximation）：DC 首扫（`Ss=0 Se=0`、`Al=1`，交错 3 分量）
→ 每分量一条 AC 首扫（`Ss=1 Se=63`、`Ah=0 Al=1`）→ DC 细化（`Ss=0 Se=0`、`Ah=1 Al=0`）
→ 每分量一条 AC 细化（`Ss=1 Se=63`、`Ah=1 Al=0`）。
AC 首扫带 **EOBRUN 合并**（连续整块全零压成一个 `(0,nbits)` 符号，上限 1023 块）；
AC 首扫与 AC 细化各自按实际符号频次自建霍夫曼表（libjpeg `optimize_coding` 同法，DHT 共 6 张）。
体积**小于** baseline：实测 1280×720 Q55 为 79,638 B → 75,268 B（−5.5%），
128×128 渐变 Q80 为 3,120 B → 2,440 B（−21.8%）；两级补齐后量化系数与 baseline 完全相同，
解码逐像素一致（max |Δ|=0，同量化表、4:4:4）。
仍不做 spectral selection 分段。
像素数上限 2,000,000（量化系数缓存约 24 MB）；与 `--best` 互斥（`--best` 自己选格式）。

`--jpeg-progressive-420`（配合 `--jpeg-progressive` 使用）：把色度降到 4:2:0（Y `2×2`、Cb/Cr `1×1`，
MCU 16×16、每 MCU 6 块），色度先做 2×2 盒式平均再 DCT。扫描脚本与 4:4:4 版完全相同（仍是 8 条）。
体积明显更小：实测 1280×720 Q55 79,638 B → **51,837 B（−34.9%）**（4:4:4 progressive 为 75,268 B），
128×128 渐变 Q80 3,120 → **1,540 B（−50.6%）**（4:4:4 为 2,440 B）；代价是色度细节轻微损失
（PSNR 29.5 dB @ Q55，与 libjpeg 4:2:0 解码逐像素 mean 差 0.48、max 1）。上采样与 libjpeg 同口径（2×2 走三角滤波
`h2v2_fancy_upsample`，2×1 走 `h2v1_fancy_upsample`）。
单独给 `--jpeg-progressive-420` 会报错——它只选采样方式，不开关 progressive。

`--jpeg-progressive-10scan`（配合 `--jpeg-progressive` 使用，隐含 4:2:0）：改用对齐 libjpeg
`jpeg_simple_progression()` 的 **10 段脚本**（`encode_jpeg_progressive_420_scripted` + `jpeg_progressive_script_libjpeg()`）：
DC 首扫 `Al=1` → Y 的 spectral selection `Ss=1..5` `Al=2` → Cr、Cb 全带 `Al=1` → Y 的 `Ss=6..63` `Al=2` →
DC 细化 → Y `Ah=2 Al=1` → 三通道逐级细化。它换来更细腻的渐进层次与更好的 libjpeg 互操作，但**体积不更省**：
1280×720 Q55 52,860 B（默认 8 段为 51,837，+2.0%）、Q80 113,762 B（+0.1%）、128×128 Q80 1,670 B（+8.4%）——
每条 AC 扫描要各带一张 DHT、EOBRUN 也各扫描重置一次。默认保持 8 段，此开关按需显式开启。
单独给 `--jpeg-progressive-10scan` 会报错——它只选扫描脚本，不开关 progressive。

`previews <in.jpg> <out-dir> [--every N] [--first N] [--anim out.gif] [--frame-ms N] [--partial-percent N] [--partial-sweep] [--partial-scan K] [--partial-plan] [--max-bytes N] [--budget KB] [--budget-strict] [--dry-run]`（仅 progressive JPEG，SOF2）：
用扫描游标 `jpeg_progressive_stream_open/step` 逐条推进，把每帧写成 `scan_01.png`、`scan_02.png`…，输出 JSON 的 `frames` 数组给出每帧的序号、路径、尺寸与 PNG 体积。
`--every 4` 表示每 4 条扫描出一帧（8 段脚本 → 只有 `scan_04`、`scan_08`）；末帧恒等于完整解码结果。
实测 256×256 噪声图（我们自编 Q82 4:2:0，8 段）：scan 1 是 16×16 马赛克（纯 DC），scan 2 起高频全部出现，
PNG 体积 12,655 B → 末帧的最细版；640×400 libjpeg 10 段样本则是 33,443 B → 145,683 B 逐级递增。
`--anim out.gif` 在同一次解码里把同一批帧合成**循环 GIF 动画**（`--frame-ms` 每帧毫秒，默认 250，末帧自动 ×4 停留），
JSON 顶层因此多一个 `anim` 对象（`path`/`bytes`/`frames`/`frame_ms`/`wrote`）；不给 `--anim` 时 `bytes:0`、`frames:0`，不额外解码。
实测 320×240 自编图 8 帧为 72,367 B（末帧 1,040 ms），640×400 libjpeg 10 段样本 10 帧 2,296,411 B。
灰度（1 通道）progressive 帧在内部展开成 RGB 再进 GIF 编码器，不会因通道数被拒。
`--first N` 解到第 N 条扫描即停（内部走 `jpeg_progressive_stream_open/step`，系数缓冲跨步共享），JSON 给出 `total_scans` / `remaining_scans` / `stopped_early`；实测 640×400 libjpeg 10 段样本 `--first 2` 171 ms、跑完 10 条 903 ms。baseline JPEG 会直接报错（该子命令只对渐进流有意义）；`--dry-run` 完整成帧与编码但不落盘。

`--partial-percent N`（1–99）换用**半扫描推进器** `jpeg_progressive_partial_open/feed/advance`：只声明前 N% 字节已收到，推进到字节用尽为止（整条扫描都没走完也能出图），把当下能成型的帧写成 `partial_<N>pct.png`。JSON 顶层因此多一个 `partial` 对象：`percent` / `fed_bytes` / `scan_index` / `unit_done` / `unit_total` / `stuck` / `finished` / `path` / `bytes` / `wrote`。
只给 `--partial-percent`（不给 `--first`）时不跑完整逐扫描循环，因而省掉后续扫描的解码时间；与 `--first` 同时给才会两者都做。
实测 640×400 libjpeg 10 段样本（8,335 B）：20% 停在 scan 1 的第 700/1000 个 MCU（PNG 25,605 B）、30% 停在 scan 3 的 470/1000（40,177 B）、40% scan 6 的 2,117/4,000（57,687 B）、60% scan 8 的 597/1,000（82,497 B）、80% scan 10 的 1,614/4,000（115,123 B）；单次进程含启动 `--partial-percent 30` **107 ms**，跑完 10 条 **607 ms**。

`--partial-sweep` 是同一探针的五档批量版：固定按 10 / 30 / 50 / 70 / 90% 各跑一遍，落 `partial_10pct.png`…`partial_90pct.png`，JSON 顶层多一个 `sweep` 数组（每项字段与 `partial` 对象相同）。同一样本实测：10% → scan 1 的 289/1000（14,121 B）、30% → scan 3 的 470/1000（40,177 B）、50% → scan 7 的 478/1000（64,423 B）、70% → scan 10 的 412/4,000（101,285 B）、90% → scan 10 的 2804/4,000（130,849 B），完整解码 145,683 B；五档全部 `stuck=true`。Pages 的 `#demo` 用它生成了 5 联对照图 `docs/partial_sweep.jpg`。

`--partial-scan K` 是**第二条停轴**：字节给足，但只解完前 K 条扫描就停（`advance_to_scan` 停在扫描边界，`scan_complete=true`），落 `partial_scan_<K>.png`；JSON 顶层多一个 `partial_scan` 对象：`scan_no` / `total_scans` / `scan_index` / `unit_done` / `unit_total` / `scan_complete` / `stuck` / `finished` / `path` / `bytes` / `wrote`。

`--partial-plan` 是**停点代价表**：一次 `open` + `K=1..扫描总数` 逐个 `advance_to_scan`，算出每档「已消费字节 → 成型帧 PNG 体积」，JSON 顶层多一个 `plan` 数组（`{"scan":K,"bytes_used":n,"png_bytes":n,"jpeg_total":n,"scan_complete":bool,"fit":bool}…`），**不落盘**。用途是先查代价再决定喂多少：同一样本实测 K=1 收 2,423 B 得 29,808 B 帧、K=8 收 16,035 B 得 228,159 B 帧，`bytes` 与 `png` 均单调不减；页面的滑杆刻度提示即由它生成。
与 `--partial-percent`（按字节停，可能落在扫描中间）互补：按 K 停的结果是确定的，同一 K 每次产出同一张帧。`K` 超出扫描总数时被夹到最后一条（全解完）。Pages `#demo` 的「只解完前几条扫描」滑杆走的就是这条路径（wasm 导出 `img_partial_scan`）。

`--budget KB` 是 `--partial-plan` 的**反向**用法：给「成型帧 PNG 的体积上限」，反解出不超过该上限的最深扫描号 K，落 `partial_budget_<K>.png`；JSON 顶层多一个 `budget` 对象：`budget_kb` / `budget_bytes` / `scan_no` / `total_scans` / `bytes_used` / `png_bytes` / `headroom_bytes` / `fit` / `path` / `wrote`。`fit=false` 表示连 K=1 的帧都超预算（此时仍退回 K=1 的那一帧作参考）。同一样本 `--budget 120` 反解得 K=2（收 7,816 B JPEG、帧 110,722 B、余量 12,158 B），`--budget 300` 一路解到底。`--budget` 配 `--budget-strict` 时改变**失败语义**：预算装不下最小一档帧（`fit=false`）不再静默退回 K=1 参考帧，而是把结果标成 `ok:false` + `code:"budget/unsatisfiable"` 并带 `exit_code:2`，进程以退出码 **2** 结束。这样脚本不必解析嵌套的 `budget.fit` 就能分流「预算根本给不出帧」和普通失败（1）。实测 640×400 样本 `--budget 1 --budget-strict` → 最小帧 33,443 B 超 1 KB，返回 `exit_code:2`。


`--max-bytes N` 把这里的预算轴从 KB 换成字节，并**并入同一趟遍历**：`--partial-plan --max-bytes N` 不再先出表再单独反解，
只在 `plan` 的每个档位上多一个 `fit` 布尔（这一档帧是否装得下 N），顶层 `budget` 对象变成 `"plan_derived":true` + `"budget_axis":"bytes"`，
`scan_no` 直接就是装得下的最深档、`png_bytes` 是那一档的真实体积、`headroom_bytes` 是余量——省掉一次完整解码。
实测 640×400 样本：`--partial-plan --max-bytes 100000` 一趟得到 K=9 / 97,227 B / 余量 2,773 B（K=10 的 145,683 B 标 `fit:false`）。
不配 `--partial-plan` 时 `--max-bytes N` 仍会为挑档单独跑一次反解并落 `partial_budget_<K>.png`。
连最浅一档都装不下时（K=1 就有 33,443 B），返回 `ok:false` + `code:"budget/unsatisfiable"` + `min_bytes`（最浅帧体积）/ `max_bytes` / `exit_code:2`，
**不需要** `--budget-strict`——`--max-bytes` 本身就是硬字节轴，不给「退回去给你看个参考帧」的假答案。
`--budget`（KB）与 `--max-bytes`（字节）描同一条轴，同时给会报 `process/invalid_argument` 并退出 1，不做静默取舍。
Pages 的「给帧体积预算」滑杆走这条路径，但用的是与上面**同一趟遍历**的 wasm 导出 `img_partial_plan_at(max_bytes)`：
它一次返回 `plan`（每档带 `fit`）+ `budget`（`plan_derived:true`、`budget_axis:"bytes"`）+ 该档帧的 `hex`，字段名与 CLI 对齐。
拖动滑杆时前端只用已缓存的全档表做纯算术挑档（零解码、即时打勾），停手 240ms 后再调一次 wasm 复核真实帧，
避免原来「每拖一格就整链解码一遍」的开销。旧导出 `img_budget`（KB 为单位、只返回一档）仍保留，供既有调用方使用。

## 输出约定

- 成功：`{"ok":true, ...}`；失败：`{"ok":false,"code":"...","message":"...","hint":"..."}`。
### 体积上限（`--max-bytes`）的四种用法

`--max-bytes-solve` 与 `--best` 互斥（会报 `process/invalid_argument`）：`--best` 已经按体积选格式，再解 quality 会让两个旋钮互相抵消。
解出的 quality 与 `attempts`（编码次数，地板 1 次 + 二分最多 7 次）、`headroom_bytes`（余量）一起返回，`quality_source` 标为 `solved`。

| 命令 | 语义 |
| --- | --- |
| `convert --max-bytes N` | 不配 `--best`：按 `--format`/扩展名编码，超限即失败；配 `--best`：在 png/jpeg/webp/qoi/bmp 里挑**最小**，连最小的都超 N 才失败 |
| `convert --max-bytes N --max-bytes-solve` | 反解「装得下这个上限的最大 quality」，直接落盘；quality 已到 1 仍超则 `budget/unsatisfiable` |
| `resize` / `crop` / `filter` / `sanitize ... --max-bytes N` | 只约束**自己这一遍的输出体积**（格式由 `--format`/扩展名决定，不参与格式选优） |
| `previews --budget KB --budget-strict` | 反解 progressive JPEG 能解到的最深扫描号 |
| `previews --partial-plan --max-bytes N` | 代价表与挑档一起出：每档带 `fit`，顶层 `budget.scan_no` 即最深可用档；装不下最浅档即 `budget/unsatisfiable` |

四条路径共用同一套失败合同：不写任何文件、`code:"budget/limit_bytes"`（`previews` 为 `budget/unsatisfiable`）、带 `min_bytes` / `max_bytes` / `over_bytes`、退出码 **2**。
`--max-bytes` 与解码侧预算 `--mem-budget` / `--max-pixels` / `--max-ms` 互不干扰：前者管输出字节，后者管读入时吃多少内存与时间。

`--max-ms N` 是解码侧的软截止（毫秒，`<=0` 不限时，默认 10000）：命中发生在分块循环里，
回执 `code:"budget/limit_time"`，不落盘。已接线 PNG（inflate 每 4096 个 deflate 符号 + 逐行重建）
与 PNM（每 64 KiB 拷贝）；其余格式目前只在入口生效。6000² 纯色 PNG `--max-ms 200` 实测
300 ms 返回。机制与不承诺见 [timeout.md](timeout.md)。

- 退出码：`0` 成功、`1` 其它失败、**`2` 预算类不可满足**（`code` 以 `budget/` 开头，如 `budget/limit_bytes`、`budget/unsatisfiable`）。脚本按退出码即可分流「参数/输入坏了」和「预算给不出来」。
- 写盘类子命令统一带 `"dry_run"` / `"wrote"` / `"to_stdout"` 三个字段，脚本不必猜。
- `help` / `version` 走人类可读文本（不走 JSON）。

## 管道（`-`）

路径写 `-` 即 stdin / stdout，与 ImageMagick / ffmpeg 同约定：

```bash
imgtool convert - - --format png < in.png > out.png          # JSON 走 stderr
imgtool resize - out.webp --width 320 --height 180 < in.jpg
imgtool info - < in.png
```

- 二进制写 stdout 时，JSON 结果自动改走 stderr，管道里不会混入 JSON。
- 读取 stdin 是一次性全量进内存；超大流式输入不在 S11 范围。
- 该能力依赖 native（`imgcli/stdio_stub.c` + `imgcli/pipe.mbt`）；wasm/js 返回 `decode/unsupported_format`。

## `--dry-run`

`convert / resize / crop / filter / sanitize` 都支持：完整解码、处理、编码，**但不落盘**。
返回真实体积与格式，适合先算预算再决定要不要写：

```bash
imgtool convert photo.jpg out.webp --best --dry-run
# {...,"format":"webp","bytes":404,"dry_run":true,"wrote":false,"ok":true}
```

## `convert --best`

`--best` 调 S10 的 `encode_best`：对 PNG/JPEG/WebP/QOI 逐候选**实际编码**，取体积最小者。
`--max-bytes N` 先跑 `encode_best` 拿到真实最小体积，再自己判定：超限时**不写任何文件**，返回 `ok:false` + `code:"budget/limit_bytes"` + 完整诊断（`min_bytes` 最小可达体积 / `max_bytes` 上限 / `over_bytes` 差多少 / 选中的 `format`），退出码 **2**。诊断带上最小体积是有意为之——调用方据此决定是降 `--quality`、缩尺寸还是放弃，而不是拿一个 raise 掉信息的错误反复盲试。

- `--best` 与显式 `--format` **互斥**（避免"声称 PNG 又偷偷换格式"）。
- `--max-bytes` 可以单独给（不再是「只能配 `--best`」）：不配 `--best` 时约束当前 `--format`/扩展名的输出体积，配 `--best` 时约束格式选优后的最小体积。

实测（320×240 三色块 PNG，2,386 B）：`--best` 得 WebP **404 B**。

## `filter` 参数

| `--op` | 调用的算子 | 生效参数 |
|---|---|---|
| `box` / `blur` | `box_blur` | `--radius`（默认 3） |
| `gaussian` / `gauss` | `gaussian_blur` | `--radius`、`--sigma`（≤0 时取 radius/2） |
| `sharpen` / `sharp` | `sharpen` | `--amount`（默认 1.0） |
| `median` | `median_blur` | `--ksize`（默认 3，必须 ≥3 且为奇数） |
| `bilateral` | `bilateral_filter` | `--radius`、`--sigma`、`--sigma-color`（默认 30） |
| `nlm` / `denoise` | `nlm_denoise` | `--patch`（3）、`--search`（7）、`--h`（10） |
| `erode` / `min` | `erode_custom`（矩形核） | `--ksize`（默认 3，≥3 且为奇数） |
| `dilate` / `max` | `dilate_custom`（矩形核） | `--ksize`（同上） |
| `open` | `morph_open_custom` | `--ksize`（同上） |
| `close` | `morph_close_custom` | `--ksize`（同上） |

## `bench`

```json
{"path":"photo.png","format":"png","width":320,"height":240,"channels":3,"iters":5,
 "decode_us":2304.0,
 "encode":{"png":{"us":8579.1,"bytes":2386},"jpeg":{"us":7369.1,"bytes":7739},
           "webp":{"us":17908.3,"bytes":404},"qoi":{"us":233.4,"bytes":1888}},
 "resize":{"width":160,"height":120,"us":375.8},"ok":true}
```

- 单位微秒；每轮先热身一次再计时。
- `--iters` 限 1-1000；`--formats` 逗号列表，未知格式记 `{"error":...}`。
- 这是**同机耗时参考**，不是跨机基准；发布基准集在 S20。

## 验收（0.1.13）

- 四目标 `moon test --target all`：**6851/6851 通过**（wasm / wasm-gc / js / native）。
- `node scripts/cli_smoke.mjs`：**15/15**（8 子命令 + `--dry-run` + stdin/stdout 管道 + 区域打码像素校验；样本现造 PPM，不依赖 Pillow）。
- `moon check --deny-warn --target all`：零警告。
- 实测：`--best` 404 B（PNG 2,386 B）；`-` 管道回读 320×240 RGB 一致；`--dry-run` 目标文件未创建。
