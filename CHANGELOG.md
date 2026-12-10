# CHANGELOG

> 本文件为变更**摘要**（面向评审与使用者的第一入口）。完整功能迭代历史（v0.1 → v237.0.0，3300+ 行）见 [docs/changelog.md](docs/changelog.md)。

**版本双轨说明**：功能迭代版本（v0.1 → v237.0.0）与 mooncakes 包版本（0.x.y）并行演进；包版本随发布递增，workspace 十一个模块（6 原子子模块 + S16 的 `image.doc/media/commerce/pro` 场景包）版本与依赖钉随主包同步，S17 的两条绑定通道（`npm/package.json`、`bindings/dart/pubspec.yaml`）同号，全部由 `check_version.mjs` 22 项守门。

## [0.1.101] - 2026-12-10

### PDF 四分量 DCT 的 `/Decode`（GAP-60 闭环）+ 新增 GAP-68（MuPDF 口径相反）

- **`/Decode` 落在 DCT 样本域、CMYK 合成之前**：`jpeg_planes_to_rgb` 增加可选
  `sample_map`（每通道一对 `[lo hi]`，即 PDF `/Decode` 语义），映射点在「读到样本之后、
  色彩转换之前」。这条不是粒度问题：反相 CMYK 再按 `r = C·K/255` 合成，与先合成再反相
  RGB 是两个不同的函数——半墨像素（C=0 M=128 Y=255 K=64）分别得到 `(0,32,64)` 与
  `(191,95,0)`，白盒用这两组值钉死，任何「事后补一下」的实现都会被它抓出来。
- **通道语义分开处理**：`nc==1` 直接映射样本；`nc==3` **先** `ycbcr_to_rgb` **再** 对 RGB
  映射（`/Decode` 定义在输出色空间，不是 JPEG 内部 YCbCr——第一版做反了，白盒的
  `125 != 129` 把它抓住）；`nc==4` 在合成前映射，YCCK（`transform==2`）先 `ycbcr_to_rgb`
  取补成倒置 CMY 再映射，最后以 `transform=-1` 调 `jpeg_cmyk_to_rgb` 防止二次转换。
- **PDF 入口 `decode_jpeg_mapped`**：`/Decode` 缺失、`/Indexed` 底、或数组全为 `[0 1]` 时
  直接退回 `decode_jpeg_pure`，保证「没有 `/Decode`」的文件字节不变；`sample_map` 沿
  baseline / progressive / 预览三条通路透传。新增 `pdf_decode_doubles` 从 `PdfArr` 取值。
- **先定语义再改代码**：用 PyMuPDF 对三份只有 `/Decode` 不同的最小 PDF 渲染，确认
  `/Decode` 确实作用在 CMYK 样本域（同一 PDF 加/不加 `/Decode` 渲染差 255）；
  同时确认 **MuPDF 对 DCT 四分量不解 Adobe 倒置**（Pillow 写的 CMYK JPEG 白像素样本 255，
  MuPDF 渲成黑，本库读成白）。本库跟 libjpeg/Pillow 走 APP14，与既有 g32/g33 的逐字节口径
  一致，故不改，记 **GAP-68**，并把「CMYK 不能拿 MuPDF 当参考件」写进 `docs/pdf.md`
  与门禁头注释。
- **golden 样本 3 个**：`g46_pdf_dct_cmyk_decode.pdf`（32×24、16 色块；样本按实色油墨写、
  `/Decode [1 0]*4` 翻回）、`g46_pdf_dct_cmyk_nodecode.pdf`（同图去掉 `/Decode`，负向）、
  `g47_pdf_dct_gray_decode.pdf`（32×8 灰阶 + `/Decode [1 0]`）。参考件：g46 用 Pillow 解
  同一枚 JPEG 再在 CMYK 域翻回，g47 用 PyMuPDF 1:1 渲染。
- 新门禁 `scripts/check_pdf_dct_decode.mjs`：2 正向逐字节（容差 0，maxdiff=0）+ 1 负向
  （去掉 `/Decode` 后 maxdiff=255，要求 ≥100）。**3/3 PASS**，接进 `check_release_ready`。
- 白盒：新增 `image.codec/codec/pdf_dct_decode_wbtest.mbt`（8 条）：映射取值（恒等/反相/
  白点/夹取/舍入 64→128）、倒置域往返（`255 - map(255 - v)`，含越界夹取）、恒等判定、
  四分量映射点、恒等与长度不足的退化、灰度与三分量、端到端与 `decode_jpeg_pure` 互补、
  `/Decode` 字典取值。
- `image.codec/codec` 包 950 条测试全绿（0.1.100 为 942，净 +8）。
- 四目标测试：native **7,881** / wasm **7,839** / wasm-gc **7,832** / js **7,832**（failed 0）。
- 覆盖率：**44,001 / 48,843 = 90.09%**（门槛 90；新增 66 行可执行代码，覆盖 58 行）。
- `check_release_ready` 从 28 项扩到 **29 项**（新增 `pdf_dct_decode`）。

## [0.1.100] - 2026-12-10

### TIFF FillOrder=2 覆盖非 CCITT（GAP-62 闭环）+ Deflate / 多 strip 两处真错

- **FillOrder=2 从 CCITT 扩到无压缩 / PackBits / Deflate**：新增 `tiff_strip_payload`，
  在「拿到 strip 原始字节」时逐字节位反转，再交给解压器；删掉原来对非 CCITT 的
  `UnsupportedFormat` 拒绝。反转位置按 libtiff 实测确定——Pillow 12.3 读到 tag 266=2 的
  LZW / Deflate 文件时，是把 strip **原始字节** 反转回来再解压，不是解压后再反转
  （`_gen` 生成的三组样本：只反转原始字节才 diff=0，任何其它位置都对不上）。
- 新增 golden 样本 3 个（由 `g16_tiff8_256x192.tiff` 重写：strip 原始字节位反转 + 插 tag 266=2，
  各 3 个 strip）：`g43_tiff_fill2_raw_256x192`、`g44_tiff_fill2_packbits_256x192`、
  `g45_tiff_fill2_deflate_256x192`；参考件为 Pillow 解 g16 的 RGB raw（147,456 字节）。
- 新门禁 `scripts/check_tiff_fillorder.mjs`：3 正向逐字节 diff=0 + 2 负向
  （tag 266=3 必须拒绝且信息含 FillOrder；tag 由 2 改成 1 后结果必须与原图不同，
  证明反转分支没被优化成空操作）。**5/5 PASS**。
- **顺手修掉两处真错**（都是造样本时暴露的，不是 FillOrder 引入的）：
  - `tiff_deflate_decode` 原来只认 stored（未压缩）块，真实 Adobe Deflate 样本一律报
    「仅支持未压缩块」——等于 Compression=8 在野外不可用；改为复用 `@util.zlib_inflate`
    （PNG / PDF 同一份 inflate），**GAP-65 闭环**。旧的三条「Huffman 块必须报错」单测随之
    改成往返/非法头断言。
  - 多 strip 行组装把源偏移写成 `r * width * bpp`（strip 内行号），而 `decompressed` 是
    所有 strip 首尾相接，导致第 2 块及以后全读错（3 strip 样本后 107 行错）；改为
    `(row + r) * width * bytes_per_pixel`，**GAP-67 闭环**。非 FillOrder 的普通
    PackBits / Deflate 多 strip 文件同样从「107 行错」变 0。
- **未做**：TIFF LZW 仍解不开真实文件（入口把 `data[0]` 当「初始码长」、按 LSB-first 取码，
  标准 TIFF LZW 是 9 位起 MSB-first、没有这层头），Pillow 的 LZW 样本报「初始码长无效」；
  因此本轮样本集不含 LZW，单独记 **GAP-66**（按 TIFF 6.0 重写 LZW 解码器再验收）。
- 白盒：`image.codec/codec/tiff_fillorder_wbtest.mbt` 里「8-bit 拒绝」改成「解出且等于位反转」，
  并新增 Deflate + FillOrder 的正负两条（压缩流反转才解得开 / 没反转必须失败）。
- `image.codec/codec` 包 942 条测试全绿。
- 四目标测试：native **7,873** / wasm **7,831** / wasm-gc **7,824** / js **7,824**（failed 0）。
- 覆盖率：**43,943 / 48,777 = 90.09%**（本轮新代码全部被新样本/白盒覆盖，未掉线）。
- `check_release_ready` 从 27 项扩到 **28 项**（新增 `tiff_fillorder`），实跑 28/28。

## [0.1.99] - 2026-12-09

### `--max-ms` 覆盖到每个解码器（GAP-59 闭环）

- 让出点从「PNG 行重建 / PNM 拷贝 / zlib inflate」扩到全部主流解码器，粒度按各解码器主循环取：
  - JPEG：baseline 与 progressive 都按 **MCU 行**（progressive 逐扫描）；
  - BMP：每行；QOI：每 4096 像素；PSD：每 65536 像素（通道内）；
  - GIF：每 chunk + `lzw_decode` 每 1024 像素输出（单个 LZW 块能覆盖整帧，必须进这一层）；
  - WebP：`vp8l_decode_stream` 每行，含变换数据/熵图这类子分辨率图像的递归调用；
  - TIFF：每 strip（LZW/PackBits/Deflate/无压缩四条循环）+ 每个组装行；
  - APNG：每 chunk + 每帧 PNG（同一个 `Deadline` 传下去）；
  - `resize_pure`：最近邻与双线性两个分支都按输出行。
- 全部走 `deadline~` 默认参数，调用点零迁移；`load_from_bytes_auto` 把 `deadline` 转给每个分支。
- 新增白盒 12 条：`image.codec/lib/deadline_s42_test.mbt`（9 条，各解码器命中「已取消」）+
  `image.codec/util/resize_deadline_test.mbt`（3 条）。PSD 无写侧，样本在测试里手写。
- `scripts/check_timeout.mjs` 加逐格式段：1200×1200 的 jpg / bmp / qoi / gif / webp / tiff，
  `--max-ms 1` 必须返回 `budget/limit_time` 且不落盘，免 `--max-ms` 必须成功；
  并断言命中消息里的 phase 是对应格式名（防止命中的其实是共用 PNG 分支）。样本缓存于
  `_build/timeout_fmt`（GIF 编码约 4s，只首次生成；TIFF 由脚本手写无压缩小端）。
  门禁 5/5 → **18/18 PASS**。
- **未做**：`filter`（box/gaussian/median/sharpen/双边）与形态学（erode/dilate/`*_custom`）
  仍未接——这些函数签名不带 `raise`，加让出点要先改签名或抽 `*_impl` 分层，记 **GAP-64**；
  `serve` 的逐请求 `max_ms` 仍是事后判定。
- 四目标全绿：native 7,872 / wasm 7,830 / wasm-gc 7,823 / js 7,823。

## [0.1.98] - 2026-12-08

### TIFF Group 3 二维行 + PDF `/CCITTFaxDecode K>0`（GAP-63 闭环）

- 新增 `ccitt_g3_2d_strip`：`T4Options`（tag 292）bit0=1 时行是**混合**的——每行 EOL 后 1 bit
  tag（`1` = 1D、`0` = 2D），首行必须 1D；2D 行直接复用 `pdf_ccitt_g4_row`（T.6 V/H/P 解码器）。
- 二维行解码算法 0.1.97 就已在库里（G4 用它跑通），本版补的只是外层状态机：
  `decode_tiff_pure` 的 CCITT 分支从「Compression 2/3 一维」扩到 `mixed_2d` 分支，
  删掉原来对 `T4Options & 1` 的 `UnsupportedFormat`。
- PDF 侧同构：`pdf_ccitt_decode` 的 `k > 0` 分支（跳 EOL → 读 tag 位 → 1D/2D），
  同时撤掉 `pdf_page_images` 里 `/K > 0` 的 `UnsupportedFormat` 拒绝。
- 坏流不猜：首行 tag 为 0（2D 无参考行）、位流截断、`width`/`height` ≤ 0 → `None`，
  由上层报 `DecodeFailed("TIFF Group 3 混合行解码失败…")`；PDF 侧按行退化为黑。
- **验证**：白盒 `tiff_g3_2d_wbtest.mbt` 9 条（全白首行、H 模式白 4 黑 4、P 模式跳过参考行黑块、
  首行 2D 拒绝、位流截断、width=0、`T4Options=1` 端到端、`T4Options=0` 旧 1D 路径不回归）；
  PDF 侧 2 条（`/K 1` 与 `/K 0` 同构输出逐字节相同、首行 2D 补黑）。
  旧用例「G3 2D 必须报错」改写为「G3 2D 必须解出」。
- **边界**：仍无 G3 2D 真样本（Pillow/libtiff 的 `group3` 默认只写 1D、T4Options=0），
  所以只证明结构不崩与退化等价，不宣称像素级外部对拍；拿到样本再补 `check_ccitt_samples` 正向项。
- `image.codec/codec` 包 941 条测试全绿（原 939 + 3 新 − 1 改写）。

## [0.1.97] - 2026-12-06

### TIFF Group 4（T.6 二维）解码

- 新增 `ccitt_g4_strip`：G4 是纯二维编码，每个 strip 第一行以全白虚拟参考行起步，
  行间共享参考行状态，所以按「整 strip 一次解」而不是逐行。
- 复用同一包内已有的 `pdf_ccitt_g4_row`（PDF `/CCITTFaxDecode K<0` 用的 T.6 V/H/P 解码器）——
  G4 缺的从来不是算法，是 TIFF 侧的接线。`decode_tiff_pure` 的 CCITT 分支从 Compression 2/3 扩到 2/3/4。
- `T6Options`（tag 293）bit1 = 未压缩模式的样本明确报 `UnsupportedFormat`，
  负向样本 `g38_tiff_ccitt_g4_uncompressed_128x64.tiff`。
- **验证**：`g30_tiff_ccitt_g4_128x64.tiff` 与参考件 8192 像素 **0 差异**；参考件由
  Pillow(libtiff) 与 MuPDF 两个独立解码器解出并互比 0 差异。门禁 `check_ccitt_samples`
  从 5 正向扩到 6 正向（G3 ×4 + FillOrder=2 + G4），7/7 PASS。
- 白盒 9 条（`tiff_g4_wbtest.mbt`）手写 T.4 码字：V0 链、H 模式、参考行推进、
  空位流、截断保留已解行、非 8 倍数宽、端到端、FillOrder=2 等价、T6Options 拒绝。
- 删掉已失效的「G4 必须报错」旧白盒，登记 GAP-63（G3 二维行 / PDF `K>0`）。

## [0.1.96] - 2026-12-06

### TIFF `FillOrder=2`（GAP-58 收口）

- 传真件常见的 `FillOrder=2`（每字节 LSB-first）过去被按 MSB-first 读，整页位流错位、出乱块而不报错。
  `decode_tiff_pure` 现在在入口统一读 tag 266：缺省 1，值 2 生效，其它值报
  `UnsupportedFormat("TIFF FillOrder 只支持 1 / 2")`。
- CCITT（Compression 2 / 3）分支消费它：`tiff_reverse_bits` 逐字节反转 strip 位流后进 `ccitt_bits`。
  条件反转放在 `@types.check_dims` 之后、strip 循环内。
- 非 CCITT 压缩声明 `FillOrder=2` 明确拒绝而非静默解错（GAP-62）——8-bit 位反转缺真实样本对拍。
- 新样本 `benchmarks/golden/g37_tiff_ccitt_fill2_128x64.tiff`：由 g27 整份重建（位流位反转 +
  IFD 升序重排 + 插 tag 266 + next-IFD 归零），Pillow/libtiff 独立验证 maxdiff=0。
  修复前 8192 像素错 5658，修复后与 g27 参考位图 **diff=0**。
- 白盒 9 条（`image.codec/codec/tiff_fillorder_wbtest.mbt`），含「声明 2 但位流没反转必须解出不同结果」
  这条防退化断言。
- 门禁 `scripts/check_ccitt_samples.mjs` 从 4 正向扩到 5 正向（g37 复用 g27 参考件，1 负向不变）。

## [0.1.95] - 2026-12-04

### PDF 只读容器 M21：内联图像 `BI … ID … EI`

- `pdf.mbt` 首次引入内容流解析：`pdf_page_content_bytes` 取 `/Contents`（单流或流数组，按序拼接），
  `pdf_content_stream_bytes` 只认内容流会用的滤镜（Flate / LZW / A85 / AHx / RL），
  不认识的滤镜返回空而不是让整份 PDF 读图失败。
- `pdf_inline_images_of` 按「完整词」扫 `BI` → `/Key value` 对 → `ID`（后接**恰好一个**空白）→ 载荷 → `EI`
  （前接空白、后接空白或分隔符）；`pdf_inline_key` 展开 `/CS /W /H /BPC /F /DP /D /IM /I`，
  `pdf_inline_cs` 归一 `/G` `/RGB` `/CMYK`，`/CS` 数组形式与 `/IM` stencil 明确报 `UnsupportedFormat`。
- `pdf_decode_image` 拆成「薄壳 + `pdf_decode_image_core(dict, payload)`」，XObject 与内联图共用同一套
  滤镜 / 位深 / `/Decode` / 专色 / CMYK 逻辑，没有第二条实现分叉。
- 接线：`pdf_page_images_all_of` 在 XObject 之后追加内联图（内容流顺序）；`pdf_page_image_of` 在没有图像
  XObject 时退回第一张内联图——否则「整页只有内联图」会被报成无图（LaTeX / ps2pdf 产物就是这种）。
- 修掉 CLI 老坑：裸 `--all` 被 `parse_flags` 记成 `"true"`，`flags.int("all", 0)` 解析失败回落 0，
  文档写了 `--all` 却只出第一张图。新增 `Flags::on`（认 `true`/`1`/`yes`/数字/`0`/`false`/`no`）。
- 端到端（对照 MuPDF 1:1 渲染）：`g34_pdf_inline_raw.pdf`（无滤镜 RGB）、`g35_pdf_inline_flate.pdf`
  （Flate Gray）、`g36_pdf_inline_two.pdf`（Gray + `/AHx` RGB，一页两张）导出后逐像素 **maxdiff=0**。
- 新门禁 `scripts/check_pdf_inline_samples.mjs`（3 样本、逐字节、一页多图按左右各半切开对照），
  接进 `check_release_ready`，26 → 27 项。
- 白盒 +18（`pdf_inline_wbtest.mbt`，含「文本串里写着 `BI ID EI` 仍拿到真实那张图」）+ CLI `Flags.on` 1 条；
  单张内联图解析失败只跳过它（`pdf_inline_one_at` + 调用方 catch），不放弃整页。
- 已登记 GAP-61：内联图的 `/CS` 数组（Indexed / ICCBased / Separation / DeviceN）与 `/IM` 不支持，
  `EI` 边界按空白判定（无滤镜载荷巧合会出现误切），内容流遇未知滤镜整页内联图放弃。
- 四目标测试：native **7,832** / wasm **7,790** / wasm-gc **7,783** / js **7,783**（failed 0）。
- 覆盖率：**43,851 / 48,713 = 90.02%**（内容流 + 词法 + 容错分支先掉到 89.98%，补 6 条边角测试回到 90.02%）。

## [0.1.94] - 2026-12-04

### PDF 只读容器 M20：JPEG 四分量 CMYK / YCCK

- `jpeg_parse_header` 解析 APP14（`"Adobe"` 段）取 `adobe_transform`：`-1` 无该段、`0` CMYK、`2` YCCK；
  transform 在段起点 +13（`Adobe`(5)+version(2)+flags0(2)+flags1(2)+transform(1)），段短于 14 字节忽略。
- 新增 `jpeg_cmyk_to_rgb`：Adobe 惯例的样本是**倒置油墨量**（0=满墨），按 `r = C·K/255` 合成并钳制；
  `transform == 2` 先把前三分量当 YCbCr 解，再 `255 - v` 取补回倒置空间（与 libjpeg `ycck_cmyk_convert` 同序）。
- `jpeg_planes_to_rgb` 增 `nc == 4` 分支：baseline 与 progressive 共用同一条平面管线，
  色度上采样 / restart / 多扫描全部复用，四分量自然跟着走；1/3 分量逻辑零改动。
- 修掉「4 分量被当 YCbCr 静默出乱色」的老行为——此前不报错、整幅偏色，是比报错更糟的失败方式。
- 端到端（对照 Pillow/libjpeg）：`g32_jpeg_cmyk_4x4.jpg`（4:4:4 Q100，16 色块覆盖青/品/黄/黑/白/半墨）
  与 `g33_jpeg_cmyk_sub_4x4.jpg`（4:2:0）导出后与 Pillow 的 RGB **逐字节相同**（maxdiff=0）；
  同一张图放进 PDF 的 DCTDecode，`imgtool pdf --all` 导出的 PNG 48 字节与参考件完全一致。
- 新门禁 `scripts/check_jpeg_cmyk_samples.mjs`（2 样本逐字节，容差 0/1），接进 `check_release_ready`，25 → 26 项。
- 白盒 +10：`jpeg/cmyk/math-inverted-ink`、`math-clamp`、`math-ycck`、`ycck-differs-from-cmyk`、
  `app14-transform`（缺段/0/2/非 Adobe 关键字）、`app14-inserted-decodes-same`、`four-component-header`。
- `check_release_ready` 失败输出由尾部 12 行放宽到 40 行（bench 的指纹表正好 12 行，会把超带项切掉）；
  `docs/dev-workflow.md` 新增 12.3–12.5：陈旧 imgtool、APP14 偏移、隐藏控制台 EcoQoS 降频导致 bench 假失败。
- 已知边界登记 GAP-60：DCT 分支直接返回 JPEG 自带颜色，PDF 层 `/Decode [1 0 1 0 1 0 1 0]` 不参与。
- 四目标测试：native **7,813** / wasm **7,771** / wasm-gc **7,764** / js **7,764**（failed 0）。
- 覆盖率：**43,696 / 48,544 = 90.01%**（新增分支密集代码先掉到 89.99%，补 3 条组装分支测试回到 90.01%）。

## [0.1.93] - 2026-12-04

### PDF 只读容器 M19：专色 `/Separation` / `/DeviceN` 与 `/Indexed` 的 ICCBased 底

- 新增 `PdfSpot` 与 `pdf_cs_spot`：把 `/Separation`（以及单分量 `/DeviceN`）解析成
  「1 个 tint → 替代空间 N 通道」的变换计划，支持 `/FunctionType 2`（`C0 + t^N·(C1-C0)`）、
  `DeviceGray` / `DeviceRGB` 替代空间，单值 `C0`/`C1` 按规范复制到各通道。
- 逐样本变换 `pdf_spot_to_color`：`t/255 → ^n → C0+k·(C1-C0)`，钳到 [0,1] 再回字节；
  自带 `pdf_ln`/`pdf_exp`（atanh 级数 + 归一化区间压缩），不引浮点库，误差 ≪ 1/255。
- **认得出但算不了的明确拒绝**：多分量 `/DeviceN`、非 Type2 函数、`/DeviceCMYK` 替代空间
  统一报 `unsupported_format` 并说明支持范围——此前按 3 通道硬读会静默出乱色。
- `/Indexed` 底色空间从「只认 DeviceGray/DeviceRGB」改为统一走 `pdf_cs_channels`，
  `ICCBased`（`/N 1|3`）、`/CalRGB`、`/Lab` 都能用；4 通道底色仍明确拒绝。
- 端到端：`spot_sep.pdf`（`[/Separation /Spot /DeviceRGB fn]`，4×1 的 tint 0/85/170/255）
  导出像素 **逐值** `(0,0,0) (85,0,0) (170,0,0) (255,0,0)`；`idx_icc.pdf`
  （`[/Indexed [/ICCBased N=3] 2 <调色板>]`）导出 `红/绿/蓝` 三像素精确；
  `spot_devn2.pdf`（双分量 DeviceN）返回 `decode/unsupported_format` 且消息含支持范围。
- 白盒 +4：`pdf/spot/classify`、`pdf/spot/tint-math`、`pdf/spot/log-exp`、`pdf/spot/channels`。
- 四目标测试各 **7,801**，覆盖率 **43,668 / 48,516 = 90.01%**。

## [0.1.92] - 2026-12-04

### PDF 只读容器 M18：加密字典畸形与「换工具 / 换口令 / 判坏文件」三分

- 新增 `pdf_crypt_classify`：把加密字典分成三态——`CryptUsable`（可试口令）、
  `CryptUnsupported`（算法层面不支持：非 Standard、`/V`/`/R` 越界）、
  `CryptBroken`（结构项缺失/被截断：`/O` < 32、V5 的 `/U` < 48 或缺 `/UE`/`/OE`、
  legacy 的 `/Length` 不在 40..128）。`pdf_crypt_supported` 退役，由 classify 取代。
- 状态码新增 **5**：字典坏了不再混进 `unsupported_format`（那会让调用方去换工具），
  也不再混进 `password_required`（那会让调用方反复换口令）。
- 新稳定码 `encrypt_dict_corrupt`（`Decode` 分类）+ 专属 hint「换口令没用，按损坏文件处理」；
  消息判定优先级排在「权限」之后、「口令」之前，避免被口令分支抢走。
- 修三处旧白盒：`V5 缺键`/`trailer 回退` 从期望 2 改为 5；`decrypt-streams` 补上与
  `/O` `/P` `/ID` 自洽的 `/U`（M18 起 `/U` 是「字典完整」的必要项），测试因此变成真的走认证。
- 端到端：`enc_corrupt_o.pdf`（`/O` 16 字节）、`enc_corrupt_len.pdf`（`/Length 512`）、
  `enc_corrupt_ue.pdf`（V5 缺 `/UE`）三份畸形样本统一返回 `decode/encrypt_dict_corrupt`；
  合法样本 `enc_gen3`/`enc_objstm`/`xr_free_ref`/`xr_len_indirect` 像素逐值不变。
- 白盒 +3（`error/encrypt-dict-corrupt-code`、`-priority`、`error/password-required-unaffected`），
  并改写 `pdf/crypt/shape-classify` 覆盖三态七场景。
- 四目标测试各 **7,797**，覆盖率 **43,564 / 48,389 = 90.03%**。

## [0.1.91] - 2026-12-04

### PDF 只读容器 M17：`/Perms` 位校验与「释放却仍被引用」的对象

- `/Perms` 自检补上 `[4..8] == FFFFFFFF`（规范固定值）。`[12]` 的 EncryptMetadata 标记**不校验**：
  实测 MuPDF/PyMuPDF 产出的 AES-256 文件该位不是 T/F，硬查会把合法文件判成「权限被篡改」。
- xref 标 `f` 但仍被活对象引用的对象：应用 xref 时先留底，对象流展开后 `pdf_xref_prune_freed`
  只在被引用时捡回，无人引用则真删——既不静默少页，也不破坏增量删除语义。
- `pdf_obj_refers_to` 递归上限 32 层，防坏文件深层嵌套打穿栈。
- 样本 `xr_free_ref.pdf`：修复前 1 页，修复后 2 页 2 图，像素逐值一致；行为与 pypdf 对齐。
- 白盒 +2：`pdf/xref/free-but-referenced`、`pdf/xref/refers-to-depth`。
- 四目标测试各 **7,794**，覆盖率 **43,532 / 48,357 = 90.02%**。

## [0.1.90] - 2026-12-04

### PDF 只读容器 M16：跨代对象与对象密钥派生

- 对象头 `N G obj` 的**代（generation）首次参与解密**：加密 PDF 的对象密钥是
  `MD5(文件密钥 ‖ 对象号 ‖ 代)`，此前一律按 0 代派生，gen>0 的流会解出等长乱码。
- 扫描侧记录 `gens`；xref 补读的对象从偏移处对象头取代；`/ObjStm` 展开的对象按规范置 0 代。
- 样本 `enc_gen3.pdf`（RC4 128、`7 3 obj`）端到端像素与明文一致，pypdf 独立实现交叉核对；
  密文由 Python 手写 MD5+RC4 生成，不用本库加解密自证。
- 白盒 +1：`pdf/xref/gen-from-header`（同密文、两种对象头，前者解对后者必错）。
- 四目标测试各 **7,792**，覆盖率 **43,503 / 48,328 = 90.02%**。

## [0.1.89] - 2026-12-03

### PDF 只读容器 M15：间接 `/Length` 与「加密 + 对象流」组合

- **间接 `/Length`**：`/Length 12 0 R` 不再回落 `endstream` 关键字切分。扫描时记录每条流的载荷起点
  （`pdf_wrap_stream_pos`），对象齐了之后 `pdf_resolve_lengths` 按真值重切；解密前跑一次（AES 按长度切块，
  密文长度不准就解不对），对象流展开后再跑一次（`/Length` 的数值对象本身可能压在对象流里）。
  载荷里恰好含 `endstream` 字节的流此前会被截断，现在按真值切到准确位置。
- **加密 × 对象流 × 交叉引用流**：AES-256 + `/ObjStm` + `/Type /XRef` 三件套端到端导出，像素与明文逐值一致。
  顺序固定为：xref 流定位 → 解密 → 展开对象流 → 页内最大图 → 滤镜解码。
- **白盒 +2**：`pdf/xref/indirect-length-reslice`、`pdf/xref/indirect-length-bad-target`。
- 四目标测试各 **7,791**，覆盖率 **43,492 / 48,317 = 90.01%**。

## [0.1.88]

- PDF：交叉引用层落地（M14）——读 `startxref`、沿 `/Prev` 走完整条链，经典表与交叉引用流（`/W`、`/Index`、
  `/Predictor 12`）都能解析，`/XRefStm` 混合文件把压缩条目并进来；**新段覆盖旧段**，释放条目（`f`）生效，
  不再从全文扫描里复活已删除的对象。
- PDF：对象流 `/Type /ObjStm` 展开（`/N` + `/First` 切表），且在**解密之后**才展开（对象流载荷本身是加密流）。
  现代写出端常把页树与资源字典全压进对象流，之前这类文件只能读到「页数 0」。
- PDF：展开对象流时按权威表核对，旧流里的对象不会顶掉新段用偏移直指的新版本。
- PDF：加密路径取 trailer 改为「链上最新那份」，多份 trailer 的增量/混合文件不再读到旧段。
- 白盒 +8（`pdf/xref/*`），codec 包 864 条；新增手搓样本 xr_base / xr_incr / xr_free / xr_objstm / xr_objstm_pred，
  pypdf 与 MuPDF 双向对照，像素逐值一致。

## [0.1.87]

- PDF：R5/R6 的 `/Perms` 自检落地——16 字节用文件密钥 AES-256-ECB 解，核 `[8..12] == Tadb` 且 `[0..4] == /P`
  的小端表示；不符即判「权限字段被改」。`pdf_apply_encryption` 新增状态 `4`，投影成稳定码 `permission_tampered`
  （`decode/permission_tampered`），hint 提示按不可信文件处理、不要据其自称权限放行。
- PDF：修 `pdf_crypt_aes_expand` / `pdf_crypt_aes_block` 只支持 AES-128 的既有缺陷——轮密钥写死 176 字节、10 轮，
  传 32 字节密钥会被静默截断成「AES-128 with 前 16 字节」。改成按 Nk 泛化（10/12/14 轮、含 AES-256 特有的
  `i ≡ 4 (mod 8)` 只做 SubWord 的分支），并用 FIPS-197 C.2 / C.3 向量钉死。
- 测试：新增 `pdf/crypt/perms-check`（自造通过 / P 不符 / 密文翻位 / 缺省放行四种情形）、
  `pdf/crypt/aes192-256-kat`、`error/permission-tampered-code`；codec 包 856 条。

## [0.1.86]

- PDF：修 `/P` 的无符号写法（`4294967292` 表示 `-4`）。原来 `Double → Int32` 会饱和成 `2147483647`，
  派生 seed 里的 4 字节成了 `ffffff7f`，整份文件就解不开；新增 `pdf_crypt_u32` 按 32 位有符号视图归一化。
- PDF：非 ASCII（中文）口令端到端打通——pypdf 写出的 RC4-128 样本，用户口令与 owner 口令两条路径都能解，
  导出像素与明文逐值一致；错口令 / 空口令仍返回 `decode/password_required`。
- 测试：新增 `pdf/crypt/p-unsigned-32` 白盒（钉死 `/P 4294967292` → `fcffffff` 与中文口令 filekey `58378d06…`）。

## [0.1.85]

- PDF：加密文件的状态码从二值拆成三值——`0` 未加密 / `1` 解开 / `2` 方式不支持 / `3` 方式支持但口令错或缺失；
  判定由 `pdf_crypt_supported` 给出（`/Filter` 必须 `Standard`、`/V 1..5`、`/R 2..6`、`/O ≥ 32` 字节、legacy 时 `/Length 40..128`）。
- 错误面：新增稳定码 `password_required`；`DecodeFailed` 消息含「口令」时投影成 `decode/password_required`，
  并给出「向调用方索取口令、不要盲目重试」的 hint。CLI 直接输出该 code，不再与 `unsupported_format` 混。
- 测试：新增 3 条白盒（`pdf/crypt/supported-scope` 五边界、`pdf/crypt/apply-status-split`、`error/password-required-code`）。

## [0.1.84]

- PDF：加密文档支持**口令传参**（`imgtool pdf <in> <out> --password PW`），user 口令与 owner 口令双路径；
  库侧新增 `pdf_password_bytes` 与五个 `*_pw` 变体，旧的无后缀函数保持空口令语义。
- PDF：补齐 `Algorithm 5 / 6` 的 `/U` 校验（`MD5(padding ‖ /ID[0])` → RC4 → 19 轮递增 key），
  错口令统一返回 `UnsupportedFormat`，不再静默解出噪声图。
- PDF：`Algorithm 2.B` 第一步补上 `udata`（`SHA-256(pw ‖ salt ‖ udata)`），R6 owner 路径打通；
  修掉填充串从 `PAD[take]` 起接的错误（必须从 `PAD[0]` 接续）与 `Algorithm 7` 19 轮方向写反。
- 测试：新增 5 条白盒（`/U` 复算、user / owner 路径、R6 owner、UTF-8 口令），包内 850 条。

## [0.1.83]

- 工具：新增 `scripts/test-modules.mjs`，按 12 个模块串行跑测试（组内多包一次 `moon test -p`），
  整仓 `moon test` 同时编译链接 93 个包会把 8GB 机器打满的问题解决；`--coverage` 逐组累积后统一合并，
  实测 43056/47819 = 90.04%，与全量口径一致。
- 工具：新增 `scripts/check-modules.mjs`，`moon check -p` 只吃目录，组内逐包串行，`--deny-warn --target all` 全绿 58.9s。
- 工具：`check_release_ready.mjs` 增加 `--modular`，test/check 两环改走上面两个分批脚本。
- 文档：`docs/dev-workflow.md` 第 4 节补分批覆盖率流程与「别整仓跑」硬规则。

## [0.1.82]

- PDF：AES-256（`/V 5`，`/R 5`–`/R 6`，`/CFM /AESV3`）落地，`Algorithm 2.B` 迭代哈希 + `/UE` 解出文件密钥。
- PDF：V5 走这条路径后，「加密但打不开」的拒绝范围收窄到非 Standard handler 与非空口令。
- 性能：算法 2.B 改用库内表驱动 AES-128（S 盒常量表 + 列主序轮函数），同一 AES-256 样本 20.61s → 1.06s。
- 测试：pdf 白盒 +2（FIPS-197 C.1 AES-128 密钥扩展与单块向量、V5/R6 文件密钥与验证盐篡改拒绝）。

## [0.1.81]

- PDF：Standard security handler 落地，支持空口令的 RC4 40/128 与 AES-128，对象级解密跑通真实样本。
- PDF：`/Decode` 改为通用区间映射，反相、白点压缩、零跨度三种形态统一走同一条公式。
- PDF：补上 `/ColorSpace` 间接引用（`/ICCBased` 流字典 `/N`、`/Indexed`、`/CalRGB` 等）。
- PDF：加密但算法不支持时抛 `UnsupportedFormat`，不再输出解码噪声。
- 测试：pdf 白盒 +7（MD5 / RC4 向量、AES-CBC NIST 向量、AES-128 文件密钥与对象密钥、白点映射、V5 拒绝、明文直通）。

## [0.1.80]

- PDF：`/RunLengthDecode` 落地（长度字节 literal / EOD / repeat 三段语义，三条截断边界按规范收口）。
- PDF：RLE 同时接入主图解码与 stencil 蒙版两条滤镜链，可与 Flate 组合成链。
- 测试：pdf 白盒 +8（literal+EOD、repeat、无 EOD、截断 literal、尾随重复码、1×1 图像、4×2 全白、Flate 链式）。

## [0.1.79]

- PDF：`/CCITTFaxDecode` 支持 G4（`/K -1`）与 G3 一维（`/K 0`），含 `/Columns` `/Rows` `/BlackIs1` 三个参数。
- PDF：内联 T.4 全量码表（195 项），二维 V/H/P 模式按参考行像素段求 `b1`/`b2`。
- PDF：`/K > 0`（G3 二维混合）拒绝为 `UnsupportedFormat`。
- 测试：pdf 白盒 +6（G4 全白、G4 H 模式、两行相同、G3 一维 EOL、BlackIs1 反相、输出宽度对齐）。

## [0.1.78]

- PDF：`/Rotate` 沿父页树继承，最近祖先生效、子节点覆盖。
- PDF：一页多图导出（`pdf_page_images_all`），`imgtool pdf --all 1` 输出 `page-1.png` / `page-1-2.png`。
- PDF：stencil `/Decode [1 0]` 反相。
- 测试：pdf 白盒 +5（父页树继承、页覆盖父、页 0 覆盖父、一页多图、Decode 反相）。

## [0.1.77]

- PDF：`/Mask` 支持指向 1 位 stencil 图（`/ImageMask`），按 0 透明 / 1 不透明合成 alpha。
- PDF：页级 `/Rotate` 90/180/270 生效，输出宽高互换。
- PDF：`/BitsPerComponent 16` 支持，大端取高字节降到 8 位。
- 测试：pdf 白盒 +4（16 位、stencil 蒙版、rotate 90、rotate 180）。

## [0.1.76]

- PDF：新增 `/LZWDecode`（9–12 位变长码，支持 `/EarlyChange`）。
- PDF：新增 `/Mask` 颜色键蒙版（灰度 / RGB），命中像素输出 alpha 0。
- PDF：无页树时的回落路径改用带蒙版解码，`/Mask`、`/SMask` 两条路径行为一致。
- 测试：pdf 白盒 +4（LZW 解码与端到端、RGB/灰度颜色键）。

## [0.1.75]

- PDF：`/Filter` 支持数组（链式滤镜），新增 `/ASCII85Decode`、`/ASCIIHexDecode`，`DCTDecode` 可在链尾。
- PDF：新增 `/Indexed` 调色板解码（查找表可内联或间接引用），`/Decode` 反向映射按通道取反。
- CLI：`imgtool pdf` 新增 `--page N` 单页导出。
- 内部：`pdf_decode_image` 增加对象表参数，供调色板间接引用解析。
- 测试：pdf 白盒 +4（ascii85/asciihex、Indexed 端到端、Decode 反相、ASCIIHex+Flate 链式）。

## [0.1.74]

- PDF：`Predictor 2`（TIFF 水平差分）接入 `/FlateDecode` 解码链，`pdf_tiff_unpredict` 按颜色分量还原。
- PDF：`/BitsPerComponent` 放开到 1/2/4/8，新增 `pdf_expand_bits` 把低位深样本乘 `255/(2^n-1)` 展开为 8 位。
- PDF：`/SMask` 灰度软蒙版合成 alpha（`pdf_decode_image_masked`），尺寸不一致时 `pdf_nearest_resize` 最近邻对齐。
- 测试：pdf 白盒 +4（TIFF 反差分、1/2/4 位展开、TIFF/1 位端到端、SMask 合成）。

## [0.1.73] — 2026-12-02

S38 M2：PDF 页树与页内图像精确归属。

### Added

- `pdf_page_ids`：`Catalog → /Pages → /Kids` 递归（深度上限 16、页数上限 64），拿不到页树退回按对象顺序扫 `/Type /Page`。
- `pdf_page_image_of` + `pub fn pdf_page_images_by_tree`：每页从 `/Resources /XObject` 取面积最大的图像，`page` 即真实页序，不再依赖对象出现顺序。
- `imgtool pdf` 改为优先走页树，结果为空再回落 M1 的对象顺序路径。
- 白盒新增 2 项：两页 `/Kids` 顺序 + 页内 2×2 与 1×1 取大；无 Catalog 时页树为空且旧路径仍能出图。

## [0.1.72] — 2026-12-02

S38 第一里程碑：PDF 只读容器落地（扫描件页图 → PNG），不做编辑、不做版面解析。

### Added

- `image.codec/codec/pdf.mbt`：PDF 对象全文扫描（不解析 xref）+ `/Type /Page` 计数 + `/Subtype /Image` 流提取；滤镜覆盖 无 / `/FlateDecode`（含 `Predictor 10–15` PNG 反滤波）/ `/DCTDecode`（复用 `decode_jpeg_pure`）；色彩空间 DeviceGray/DeviceRGB/DeviceCMYK（CMYK 按 `(255−c)(255−k)/255` 转 RGB）；非 8 位分量、`/JPXDecode` 等明确 `UnsupportedFormat`。
- `pdf_page_count` / `pdf_image_count` / `pdf_page_images` / `pdf_page_images_limited` 四个 pub API，`PdfPageImage{page,width,height,channels,data}`。
- `imgtool pdf <in.pdf> [out_dir] [--max-pages N]`：导出 `page-1.png…`，单行 JSON 回报 `pdf_pages/images/exported/files`。
- `docs/pdf.md`：能力边界、明确不做清单、已知边界（图文混排错位、加密 PDF、超大文件）与 M2 计划。
- `image.codec/codec/pdf_wbtest.mbt` 18 项：PNG 反滤波五种、无滤镜 4×4 RGB、Flate + Predictor 15、DCT 直通、解析器（负数/数组/字面串/十六进制串/未闭合）、异常路径（位深、尺寸、数据不足、JPX、endstream 回退）、计数与上限截断。

### Fixed

- `/Length` 缺失时按 `endstream` 切出的流可能带一个换行；解码后按 `w*h*ch` 截齐，避免导出 PNG 行尾多一字节。

## [0.1.71] — 2026-12-02

S37 决策落地 + 覆盖率余量回补。两件事都是"先修真实问题，再谈路线"。

### Added

- `docs/vp8-lossy-decision.md`：VP8 lossy 决策（30 样本实测 / 根因 / 三条路线 / 四档里程碑）。
- `scripts/proto/vp8_lossy_probe.py`：可复跑探针——Pillow(libwebp) 生成 5 类内容 × 3 尺寸
  （64×48 / 256×192 / 15×13 奇数）× 2 质量 = 30 样本，调 `imgtool convert` 后与 Pillow 解码逐像素比对。

### Changed

- `decode_webp_pure` 现在识别 `VP8 ` chunk 并 raise `UnsupportedFormat`（此前落到 VP8L 路径，
  报「未找到 VP8L chunk」，把能力边界说成了坏图）；错误信息指向决策文档。
- `examples/quickstart` 与 `examples/lossless_roundtrip` 的主体检出成可测函数
  （`demo_out()` / `roundtrip_out()`），`main` 只打印；`benchmarks/bench_real.mbt` 的 helper
  由普通 test 拉起。三处合计 11 项新测试，覆盖率分母不被"示例不测"稀释。

### Fixed

- lossy WebP 的误导性错误信息：实测把它接进现有 `decode_vp8_frame` 后 **30/30 不抛错、
  像素 99–100% 错**（最大误差 255，静默全错）。结论写进 GAP-25 与决策文档，不留"看起来能解"的错觉。

### 口径

native 7,656 / wasm 7,614 / wasm-gc·js 各 7,607；覆盖率 41,652 / 46,173 = **90.21%**
（wasm-only 代码计入分母）；`release-ready` 25 项。

## [0.1.70] — 2026-12-02

S36 落地：wasm 字节 ABI 补上指针保活，两段式调用（alloc → 跨 tick 写 → convert）不再靠运气。

### Added

- `wasm/abi.mbt` 环形 pin 表：`abi_alloc` / `abi_convert` 输出 / `abi_resize` 输出 / `abi_last_error`
  都进表，容量 `ABI_PIN_CAP = 8`，满后覆盖最老一块；新增导出 `abi_pin_count` / `abi_pin_cap` / `abi_pin_clear`。
  裸指针语义不变，旧调用方零迁移。
- 显式句柄表（F-07 的正解，不受 8 块窗口限制）：`abi_stage(n) -> 句柄`（`n<=0` 或 `>512 MiB` 回 `-1`）、
  `abi_stage_ptr(h)`、`abi_stage_release(h)`（幂等）、`abi_stage_live()`。
- `docs/wasm_abi.md`：三条保活通道的契约、导出清单、诚实边界（pin 表是防御性契约而非已证实的悬垂修复）。
- `scripts/check_wasm_abi.mjs`：38 项门禁，自建 wasm 并在真实例上跑同步/两段式/200 轮压力/错误体跨 tick/
  句柄 300 轮压力（stage 后地址不移动、产物与同步逐字节一致、release 后 live 归零）。
- `wasm/abi_wbtest.mbt`：7 项 wasm 目标白盒测试，锁 pin 表计数与饱和、句柄生命周期、状态字段、错误体、
  resize 守卫、格式码边界。`moon test --target wasm` 因此从 7,596 升到 7,603。

### Changed

- `scripts/build_npm_wasm.mjs`：wasm import 断言从「必须 0 import」改为白名单
  （`__moonbit_time_unstable.instant_now` / `instant_elapsed_as_secs_f64`，来源 `core/bench` 的 wasm 单调时钟），
  多出别的仍红；导出白名单同步扩到 9 个。
- `npm/index.mjs`：实例化时补齐上述时钟 import（`process.hrtime.bigint()`），npm 产物与源码重新对齐。
- `scripts/check_release_ready.mjs`：24 → 25 项，新增 `wasm_abi`；npm 项文案改为 16 项。

### Fixed

- `abi_alloc` 漏调 `pin_keep`（此前一次 mutation 实验把调用去掉后未恢复，e2e 因 GC 恰好未回收而保持绿灯）。
  白盒测试 `abi_pin_table_saturates` 现在会直接抓到这条。

### 口径

native 7,645 / wasm 7,603 / wasm-gc·js 7,596；覆盖率 90.15%（native 口径，wasm-only 代码不计入）；
`release-ready` 25 项。

## [0.1.69] — 2026-12-01

S35 落地：`imgtool serve` 真的能起服务了（4 条路由 + Recipe 执行链）。

### Added

- `imgcli/serve_run.mbt`（native only）：`async/http` 的
  `Server::run_forever(handler, max_connections=max_conn)`，每个连接一个任务、单线程并发；
  同步入口用 `@async.run_async_main` 驱动，`imgtool` 其余子命令仍是纯同步路径。
- 4 条路由落地：`GET /healthz`（版本 / uptime / max_conn）、`GET /version`、
  `GET /recipes`（与 CLI 注册表同源，8 条）、`POST /recipe/:name`（请求体进、字节出，经
  `@recipe.run_recipe(name, bytes, opts)`，服务端不落盘）。
- `POST /recipe/:name` 的 query 与 CLI flags 同名同义：`format` / `quality` / `max-bytes` / `longest` /
  `dry-run`；`?format=json` 或 `Accept: application/json` 回元信息（含逐步 `steps[]`）。
- `scripts/check_serve.mjs`：34 项端到端门禁（起真进程、发真请求）—— 4 路由各一次正向、并发 4 条同时
  在飞全 200、405 / 404 / 400（空体与坏图）/ 413（小预算服务）各一次反向，另验 `X-Img-Ms` 三位小数与
  `Content-Length` 一致性。接进 `check_release_ready`，成为第 24 项。
- `--quiet`：关掉逐请求日志。

### Changed

- `--plan` 的 `implemented` 由 `false` 改为 `true`；新增 `missing` 字段写明尚未接线的能力。
- `scripts/check_serve_contract.mjs` 不再断言「未实现」，改为断言 `implemented=true` 且 `missing` 非空；
  端到端交给 `check_serve.mjs`，两份门禁分工不重叠。
- **监听层为可测性做了两次拆分**：`serve_run` 拆出 `serve_bind` / `serve_loop` / `listen_json`，决策与 IO 分离；
  `serve_handle` 里的 `--max-ms` 降级抽成纯函数 `build_reply`。此前整块监听代码在覆盖率里是 0，会把总覆盖率
  从 90.02% 拖到 89.9%；拆完 `imgcli/serve_run_wbtest.mbt` 能直接断言 405 / 404 / 413 / 422 与坏地址分支，
  不必为了测一个状态码去起真 socket。
- `playground/playground_wbtest.mbt`：Pages 演示层（QR / 半扫描 / 停点代价表 / Recipe 预览）之前 124 行零覆盖，
  现补 4 组白盒测试。这些函数就是 `docs/index.html` 真正在调的同一批导出，不是替代实现。

### 口径

- **`--max-ms` 是事后判定，不是真中断**：Recipe 链路没有 `Deadline` 参数（CLI 侧只有 PNG / PNM 解码接了），
  所以服务端在结果出来时判「超了没有」，超了把这次成功降级成 `422 budget/limit_time`。这条降级同时写进
  `--plan` 的 `missing` 与 `docs/serve_contract.md` §8，不靠口头说明。
- 就绪判定用 `GET /healthz` 探活，不用 stdout 日志：native 进程的 stdout 是块缓冲，日志成批到达会把门禁
  变成偶发失败（第一版就是这么挂的）。
- 仍不承诺：TLS、鉴权、请求队列（满载即不 accept，交给内核 backlog）。

## [0.1.68] — 2026-12-01

S35 命令面：`imgtool serve` 冻结为 `serve@1`（监听未实现，契约先立）。

### Added

- `imgcli/serve_contract.mbt`：契约常量（`SERVE_SCHEMA` / 默认 `127.0.0.1:8730` / `max-conn 4`）
  与四张表（4 路由、6 query 参数、8 状态码、3 进程退出码、9 响应头），`serve_plan_json()` 输出机器读版。
- `imgcli/serve.mbt`：`cmd_serve` —— `--plan` 打印契约 JSON；监听参数先做范围校验（`--port 1-65535`、
  `--max-conn 1-64`），通过后显式回 `serve/not_implemented`（`exit_code 1`），不假装起服务。
- `docs/serve_contract.md`：契约的人读版（启动开关 / 路由 / 参数 / 状态码 / 响应头 / 并发模型 / 退出码 / 不承诺）。
- `scripts/check_serve_contract.mjs`：67 项门禁 —— 路由集合固定、状态码全覆盖、默认监听口径、
  `--plan` 与文档不漂移、未实现状态显式、越界参数先报 `invalid_argument`。
  `--plan` 的这一份 JSON 是 agent 侧可直接消费的真值，`--plan` 亦可当"契约没变"的回归基线。
- `imgcli/serve_wbtest.mbt`：8 条白盒测试（路由集合 / 命名同义 / 状态码家族 / plan 形状 / 单行 JSON /
  未实现显式 / 越界拒绝）。
- `check_serve_contract.mjs` 接进 `check_release_ready`，成为第 23 项。

### Changed

- `imgtool` 子命令数 14 个（`recipe` / `recipes` 计入），`help` 与未知子命令文案同步加 `serve`。
- README 中英文档表、`docs/cli.md` 子命令表补 `serve` 一行。

### Not

- 不监听端口、不接 Recipe 执行链：这些进 S35 落地段。理由写进 `docs/serve_contract.md` §8 ——
  空壳服务的每条行为都是"还没想清楚"的默认值，客户端一接进来就当契约用了。

## [0.1.67] — 2026-12-01

S34：外部可复算基准（`bench@1`）。

### Added

- `benchmarks/bench_baseline.json`：9 项基准（PNG/JPEG/WebP 解码、PNG/JPEG/WebP 编码、
  上采样/下采样）的 p10/p50/p90、「2× 带宽」与采集时的环境指纹。
- `scripts/bench_cases.mjs`：基准项定义与采集逻辑的唯一来源，`gen` 与 `check` 共用。
- `scripts/gen_bench_baseline.mjs`（9 轮 × 3 iters 采集）与 `scripts/check_bench.mjs`
  （5 轮取 p50，比值判 `measured/baseline ∈ [0.5, 2.0]`）。
- 超带时自动打印环境指纹逐字段 diff（os / arch / cpu / cores / mem / node / moon / target /
  binary_bytes），一眼分出「回归」还是「换机器」。
- `docs/bench_recompute.md`：为什么比值判、基准项清单、当前实测表、不承诺。
- `check_bench.mjs` 接进 `check_release_ready`，成为第 22 项。

### Verified

- 本机复跑 9/9 项在 2× 带宽内（最大偏差 `decode_jpeg_photo_1280x720` 1.179×），
  `=== bench check: PASS · 9/9 项在 2× 带宽内（100%） ===`。

## [0.1.66] — 2026-12-01

S33：取消与超时的真中断（GAP-31 收口）。`max_ms` 不再「跑完再看耗时」。

### Added

- `image.core/types/cancel.mbt`：`CancelToken`（共享取消位）、`Deadline`（时间上限 + 取消位，
  每 16 次 tick 才读一次时钟）、`Deadline::tripped_kind` / `elapsed_ms` / `from_limits`、
  `tick_optional`、`deadline_guard(deadline?, phase)`。`Deadline` 自身不抛错，
  各包保留自己的 `raise` 集合，既有调用点零迁移。
- 让出点：`zlib_inflate` 的 deflate block 循环、`inflate_block_data` 每 4096 个符号、
  `decode_png_pure` 每行、`decode_pnm_pure` 每 64 KiB。
- `image_error_from_load` 新增分类：消息含 `budget/limit_time` → `Budget(LimitTime, _)`，
  含 `cancelled` → `Cancelled(_)`。
- `imgtool` 全局 `--max-ms N`（`<=0` 不限时，默认 10000），help 的预算段同步。
- `scripts/check_timeout.mjs`：5 条断言（不限时成功 / 200ms 命中且 ≤400ms / 50ms 命中 /
  小图不误杀 / 默认预算成功），接进 `check_release_ready` 第 21 项。
- `benchmarks/golden/timing_big_flat_6000x6000.png`：6000×6000 灰度纯色（44 KB），超时靶。
- `docs/timeout.md`：机制、让出点位置表、验收表、不承诺。
- 新增 14 条测试（core 10 条 + codec lib 4 条）。

### Fixed

- `doc comment` 里的可选参数写成 `deadline? : Deadline = None` 会与 `None` 构造冲突；
  MoonBit 的默认参数要写 `deadline~ : Deadline? = None`，调用方传 `deadline=Some(d)`。

### Verified

- 6000² 纯色 PNG：不限时 1242 ms；`--max-ms 200` → 已用 200.3 ms、wall 300 ms、
  `budget/limit_time`、未落盘；`--max-ms 50` → wall 142 ms。
- 小图 `--max-ms 50` 与不给 `--max-ms` 均成功（预算够时不误杀）。
- `=== timeout gate: PASS · 5/5 ===`。

## [0.1.65] — 2026-12-01

S31：TIFF CCITT 一维传真压缩 + 形态学任意核验收（GAP-4 收口）。

### Added

- `image.codec/codec/tiff_ccitt_tables.mbt`：RFC 804（CCITT T.4）Table 1a/1b/2a/2b/3 的完整码表，
  195 条 `[run, code, bit_length]`，由 `scripts/proto/gen_ccitt_table.py` 生成（不手抄）。
- `image.codec/codec/tiff_ccitt.mbt`：1D Huffman 解码（`ccitt_decode_strip` / `ccitt_decode_row` /
  `ccitt_skip_eol`）、编码（`tiff_ccitt1d_encode`）、对外入口 `tiff_ccitt1d_decode` / `tiff_ccitt1d_bits`。
- `decode_tiff_pure` 支持 `Compression=2`（CCITT 1D）与 `Compression=3`（Group 3，1D 行）：
  1-bit、单通道、逐 strip 解码，`Photometric` 决定灰度方向。
- `imgtool filter` 新增 `--op erode|dilate|open|close`，核边长取 `--ksize`（≥3 的奇数，矩形核）。
- `scripts/check_ccitt_samples.mjs`（4 个正向样本逐字节 + G4 负向）与
  `scripts/check_morph_golden.mjs`（6 组核逐字节），接进 `check_release_ready` 第 19、20 项。
- `benchmarks/golden/g27..g31` 五个 TIFF 传真样本与 `benchmarks/golden/ccitt/*.raw` 参考位图；
  `benchmarks/golden/morph/*.pgm` 六份形态学参考件。
- `docs/tiff_ccitt_summary.md`、`docs/morphology.md`。

### Fixed

- **CCITT 极性**：传真编码器按样本位值出码（白游程 = 位 0、黑游程 = 位 1），必须再由
  `Photometric` 决定亮度方向。第一版固定成「黑 = 0」，Pillow 样本解出来与参考严格互补（8192 像素错 3269）。
- **G3 行对齐**：实测 libtiff 的 G3 行数据**不**字节对齐（EOL 紧贴末位，下一行接着 EOL 的 `1` 写），
  按「每行从字节边界开始」强制对齐会逐行累积错位；Compression=2 反之必须按行对齐。两条路径分开处理。
- `moon check` 层面：`while true` 里全 return 会被要求 `nobreak`，改用带上界的 `for` 循环；
  空的 `None => { }` 分支会被推断成 `Map`，写成 `None => ()`。
- `docs/known-gaps.md`：GAP-4 的「形态学固定 3×3 核」复查为文档过时（`erode_custom` 本就支持任意核）；
  新增 GAP-58（`FillOrder=2` 未处理）。

### Verified

- CCITT：`g27/g28/g29/g31` 四个正向样本与 Pillow 解码逐字节 0 差异（8192 / 19200 / 27648 / 3072 字节），
  `g30`（G4）明确报错且信息点明 CCITT。
- 形态学：`erode5/erode7/dilate5/dilate7/open5/close5` 六组与 Pillow `MinFilter/MaxFilter` 逐字节 0 差异。
- 新增 12 条白盒测试（往返、makeup、扩展 makeup、1×1、非法尺寸、行宽不匹配、Compression=2 成品解码、
  8-bit 拒绝、G3 2D 拒绝、G4 拒绝、photometric 双向映射、多 strip 拼接）。

## [0.1.64] — 2026-12-01

S30：英文 OCR 链路专项（GAP-22）。根因不是距离度量，是两条硬 bug 加一套画错的字库。

### Added

- `image.vision/ocr/glyph_bank.mbt`：0-9 + A-Z 共 36 类各自独立的 5×7 点阵（小写折叠大写），
  `glyph_rows` / `glyph_known` / `render_glyph` / `glyph_count`。数字 `0` 用带内斜版本，
  与 `O` 的点阵不再重合。
- `image.vision/ocr/ocr_prepare.mbt`：`ocr_prepare_ink` 把任意极性输入归一到「墨=亮」，
  并带二值快路径（中间灰占比 ≤5% 时跳过 `ocr_preprocess`）。
- `image.vision/ocr/ocr_bench.mbt`：`ocr_letter_bench` / `OcrBenchReport` / `OcrBenchChar` /
  `OcrConfusion`，216 样本（36 类 × 3 倍率 × 2 退化）、确定性退化链（重采样 0.75 + 3×3 模糊 + ±8 LCG 噪声）。
- `imgcli`：`imgtool ocrbench [--min F]`；失败不 raise，照常回 `per_char` / `confusion` + `exit_code=1`。
- `scripts/check_ocr_accuracy.mjs`（`--min` / `--verbose`），接进 `check_release_ready.mjs` 第 18 项。
- `docs/ocr.md`：口径表、两处 bug 的复盘、圆点渲染的理由、CLI 回执、明确的「不承诺」清单。

### Fixed

- **极性反了**：`segment_by_connected_components` 与 `extract_char_features_english` 都以 `>128` 记墨，
  而真实图多为白底黑字 → 整片背景被当成一个字、字变成孔洞（实测清晰 `A` 切成 8 段、输出空串）。
  `recognize_english` 现在先过 `ocr_prepare_ink`。
- **连通域没有等价标签合并**：`segment_by_connected_components` 只取左/上邻标签而不 union，
  同一连通字形被切成多段（`2`/`Z`/`N`/`K` 各 6 段，块状字母却没事）——这才是 289/348 的真正根因。
  第一遍改为并查集 + 路径压缩，统计按根标签聚合。
- `render_glyph` 改**圆点**渲染（半径 0.9 单元）：5×7 点阵的对角笔画在方块渲染后只有角接触，
  四邻域会把字形切碎；圆点让对角中心距 `1.414s` 收进半径和 `1.8s`。
- `complete_char_segmentation` 空图（无墨）返回 `[]`，不再在 `merge_small_segments` 上 `DecodeFailed`。
- `help` 的子命令清单补上 `quality` / `vision` / `ocrbench`。

### Verified

- native 7,600 · wasm-gc / js / wasm 7,566；`ocrbench` 216/216（clean 1.0 / degraded 1.0）；
  `check_ocr_accuracy --min 0.85` PASS。
- 新增白盒：基准结构/确定性（4 条）、极性归一与并查集回归（4 条）、`ocrbench` CLI 回执（2 条）。

## [0.1.63] — 2026-12-01

### Added
- **质量口径三件（S29）**：`image.photography/quality` 新增 `quality_report.mbt`——
  `QualityThreshold`（`min_psnr` / `min_ssim` / `max_volume_ratio`，默认 30 dB / 0.95 / 1.0）、
  `QualityReport`（PSNR / 全局 SSIM / 窗口 SSIM / MSE / MAE / 参考与候选字节 / 体积比 / `pass` / `failed`）、
  `compute_volume_ratio` / `compute_ssim_windowed` / `evaluate_quality` / `quality_verdict` /
  `quality_report_to_string`（一行定宽，SSIM 与体积比 4 位小数）。
- **窗口 SSIM 的记账语义**：按 `window×window` 不重叠块逐块算、再取块均值。实测 64×64 里坏掉 16×16 一块时，
  全局版 SSIM 塌到 `1e-3` 量级（坏块把整图均值/方差一起拖走），窗口版只让 4/64 块降分 → 判定用窗口版，全局版留作对照。
- **CLI `imgtool quality <ref> <cand>`**：一次给三件指标 + 判定 + 违例项 + `line`；阈值可由
  `--min-psnr` / `--min-ssim` / `--max-ratio` 覆盖，`--window` 默认 8。数字截到 1e-3，不把浮点尾巴写进日志。
- **CLI `imgtool vision <in> <out> --op gray|otsu|sauvola|shadow|normalize`**：三通道先转灰度再分发，
  五个 op 全部复用 `image.vision/ocr` 与 `image.process/color`（CLI 不重写算法）。加这条是为了让 vision 管道
  也能被 `imgtool quality` 同一口径点评。
- **6 条质量 golden（photo 3 + vision 3）**：`scripts/quality/golden.json` 存基线，
  `scripts/check_quality_golden.mjs` 判"退化"而不是"与原图比 PSNR"（灰度化/二值化本来就会大幅改像素）——
  `psnr` 掉 ≤0.5 dB、窗口 SSIM 掉 ≤0.01、体积比 ≤1.05 倍，超出即红；`--update` 重采基线（必须人工 review）。
  已接入 `check_release_ready.mjs`（第 17 项）。
- `docs/quality.md`：口径定义、默认阈值、CLI 复现命令、6 条 golden 表、vision 侧入口。README zh/en 文档表已链入。

### Fixed
- `sync_pages` 的覆盖率口径行与 README 对齐：页面从 `40,800/45,266` 改为 `40,804/45,270`（上版只改了 README 与 coverage.json）。
- `scripts/cli_smoke.mjs` 的 `convert --best --max-bytes 超限` 断言同步到退出码 2：`budget/*` 不可满足按既有约定走 2，与普通失败（1）区分（此断言此前一直是红的）。

### Verified
- native **7,575**（+15：quality 包 9 条白盒 + imgcli 5 条 + 既有 1）；wasm-gc / js / wasm 各 **7,557**（差 18 条 native-only IO 用例）。
- 覆盖率重算并保持 ≥90%；`moon check --target all --deny-warn` 零警告；`check_quality_golden` `PASS 6/6`。

## [0.1.62] — 2026-12-01

### Added
- **执行层步骤耗时 `StepRec.ms`（S27 的数据源）**：`image.pro/recipe` 的每步回执多一个 `ms`（Double，墙钟毫秒），
  由 `@bench.monotonic_clock` 打点（native / wasm-gc / js / wasm 四后端都有值）。30 处 `steps.push` 共用包里一个
  计时游标 `seg_ms()`，`run_recipe` 入口 `rc_seg_start()` 重置——每处只多写一行 `ms:`，不再手工传时基。
  计划层 `plan_recipe` 没有真跑，`PlanStep` 不带 `ms`。
- CLI `imgtool recipe` 回执的 `steps[]` 直接透出 `ms`（按 1 微秒截断，不让 `monotonic_clock` 的 16 位尾巴进日志），
  `thumb-batch` 的 `items[].steps[]` 同。
- **Pages 五张 Recipe 卡（S27 出口）**：`playground` 新增导出 `img_recipe_run(name, longest, quality, block)`，
  内部造 480×300 样图（左上纯色块 + 双向渐变）跑真 Recipe，回 `steps[]` / `total_ms` / 输出 PNG hex。
  `docs/index.html` 五张卡（`thumb` / `avatar` / `doc-scan` / `ecom-white` / `sanitize`）各带一个滑杆与一条
  按 `ms` 比例分宽的步骤条——页面自己不计时，读数全来自回执。
- **Recipe 索引页 `docs/recipes.md`（S28）**：`scripts/gen_recipes.mjs` 从 `imgtool recipes` + 每条 `--dry-run` 计划回执生成表格，
  8 行（用途 / 计划步骤链 / 输出尺寸 / 解码像素 / Pages 卡 / MCP 工具），全文无手写；
  `scripts/check_recipes.mjs` 7 项双向比对（生成物漂移给首个差异行号、名字集合相等、每条都有 MCP 工具、
  Pages 覆盖 5 卡、cli.md 与 README 都链入），已接入 `check_release_ready.mjs`。
- `scripts/pages/recipe_parity.mbtx`：`moonx` 在 wasm 后端跑同样五条 Recipe，断言每步都有 `ms` 且合计为正，
  末行 `PASS 5/5`。这是"页面与 CLI 同源"的可复跑证据，不依赖浏览器。

### Fixed
- `sanitize` 在页面里显式走 `strict` 档：默认 `standard` 在没有 `regions` 时只做重编码，卡片看不出任何效果。

### Verified
- `check_pages` 70 → 81 项：导出面加 `img_recipe_run`，新增五卡钩子、五条 Recipe 的尺寸语义（thumb 128×80、
  avatar 160×160、doc-scan 1 通道、ecom-white 方图、sanitize strict 记 `blur=true`）、`total_ms` 与 `Σ steps.ms` 自洽、
  两次运行的步骤链同名同序。
- 白盒：recipe 包 2 条（执行层每步 ms、每次运行重置打点），CLI 1 条（回执每步 ms 为数字），playground 4 条。
## [0.1.61] — 2026-12-01

### Added
- **MCP 工具 6 → 13（S26 出口）**：`mcp/server.mjs` 新增 7 条 Recipe 工具——`thumb` / `avatar` / `code_intake` /
  `doc_scan` / `ecom_white` / `redact_id` / `thumb_batch`，由 `recipeTool()` 统一生成 schema（参数即 Recipe 标志位），
  与库层 `image.pro/recipe` 注册表同源。
- 每条 Recipe 工具都接受 `dry_run:true`，直接复用 0.1.60 的 `plan_recipe`：只读容器头、不解一个像素、不落盘，
  回 `steps[]` / `out_width,out_height` / `decode_pixels` / `peak_frame_bytes`。`thumb_batch` 逐张给计划并回 `peak_frame_pixels`。
- `SERVER_INFO.version` 改为运行时读 `moon.mod`，不再手写常量（此前长期停在 `0.1.5`）。

### Fixed
- **CLI Recipe 回执不透出 `redacted` / `blurred`。** `RecipeResult` 本来有这两个字段，但 `imgtool recipe` 的 JSON 里没有，
  调用方只能从 `steps` 的 note 里抠 `blocks=1`。补进回执后 `redact-id` / `sanitize` 的脱敏块数与是否整图模糊可直接读。

### Verified
- `scripts/mcp/smoke.mjs` 从 27 条扩到 43 条：工具枚举（13 个名字齐全）、7 条 Recipe 的正路与 `dry_run` 计划档、
  `thumb_batch` 缺 `inputs` 被拦、`doc_scan` 输出 1 通道并记 `text-lines`、`redact_id` 手工框块数。43/43 全绿，冷启动 63 ms。
- 新增 CLI 白盒断言 `redacted` / `blurred` 回执（sanitize strict = 1/true，redact-id 手工框 = 1）。
- native 7,553、wasm-gc / js / wasm 各 7,541；覆盖率 40,710 / 45,176 = 90.12%。
## [0.1.60] — 2026-12-01

### Added
- **Recipe 计划层（S25 CLI 出口）**：`image.pro/recipe/plan.mbt` 新增 `pub fn plan_recipe(name, data, opts)`，
  只走 `@lib.get_image_info` 解析容器头、**不解一个像素**，回 `RecipePlan`（`steps` 的步骤名与真实执行的
  `StepRec.name` 同源、`out_width/out_height` 为推算值、`decode_pixels` / `peak_frame_bytes` 给内存代价、`budget_axis` 标预算轴）。
  八条 Recipe 全覆盖（`thumb-batch` 按单张 `thumb` 推）。
- CLI：`--dry-run` 语义改为**只出计划**（`mode:"plan"`，毫秒级，回执 `steps[]` / `out_*` / `decode_pixels` / `peak_frame_bytes` / `budget`），
  旧"真跑不写"拆成新开关 `--preview`（`mode:"preview"`，回执带真实 `bytes`）。`thumb-batch --dry-run` 逐张出计划并给
  `peak_frame_pixels` / `total_decode_pixels` / `ext_guess`。

### Fixed
- **`--preview` 会真的写文件。** 写盘判定原本只看 `dry`，`preview` 走执行分支且 `dry=false`，于是 `--preview` 等于正常执行。
  改为统一走 `no_write = dry || preview`，落盘、`mode`、`wrote`、`dry_run` 四处共用同一判定。

### Verified
- 计划阶段**不估输出字节、不判 `--max-bytes` 可满足性**：字节轴只能执行期反解，回执如实标 `budget.axis:"bytes"` + `solve:"runtime"`，
  因此 `--dry-run` 的退出码恒为 0 或 1，与 `budget/*`（2）合同互不重叠。
- dogfood：`recipe thumb _build/tbin/a.png --longest 16 --dry-run` → `out 16×8 step_count 3 decode_pixels 2048`，`_build/tbin/planout` 未创建；
  `recipe doc-scan _build/tbin/doc.png --dry-run` → 6 步（decode/grayscale/flatten/binarize/text-lines/encode）。
- 白盒 18 条（八条 Recipe 的步骤链与尺寸推算、竖图分支、`longest` 在脱敏/二值化之后缩、非法 policy 与未知 recipe 必 raise）；
  CLI 10 条端到端（plan / 带 `--max-bytes` 只标轴 / preview 不写盘 / batch plan 的 `ext_guess` / batch apply 真落盘 / `codes` JSON / `--regions` 与 `--tol`）。
- native 7,552、wasm-gc / js / wasm 各 7,541 全绿；覆盖率 40,705 / 45,174 = 90.11%。
## [0.1.59] — 2026-12-01

### Added
- **`redact-id` Recipe（S24 第五条 P0，S24 收口）**：证件 / 票据脱敏。`image.pro/recipe/redact_id.mbt`
  复用 `scan_codes` 自动命中条码/二维码区，叠加 `opts.regions` 手工框，**整块填纯黑**（不可逆），编码天然不带 EXIF。
  注册表扩为八条，S24 五条 P0 全部落地。
- 新增 `pub fn solid_fill(img, region, r, g, b)`（越界夹边界、4 通道保 alpha）、
  `pub fn diff_pixels(a, b)`（同步尺寸下差异像素数，尺寸/通道不符返回 -1）、
  `pub fn solid_pixels(img, r, g, b)`（统计指定纯色像素数）。

### Fixed
- **条码框只有一条扫描线高（`height == 1`），实心覆盖只涂 17px，脱敏等于没脱。**
  实测 `_build/dogfood_ean13_2px.png`（226×60、条高 40）只被涂掉中间一条，条码几乎原样保留。
  补 `ri_row_is_striped`（带内相邻像素亮度跳变 >40 至少 6 次）与 `ri_code_band`：从命中行向上/下连续
  扩到整条码带再涂，实测覆盖 190×40 全高，产物 220 B，条码不可再解。

### Verified
- 自动命中：真 EAN-13 图 `scan hits=1` → `redact-auto blocks=1` → `solid_pixels ≥ 190×40`、`diff_pixels > 0`。
- 手工框 10×10 于渐变图：`diff_pixels == 100`，其余像素不动。
- 无目标：`redacted == 0`、`diff_pixels == 0`、`steps` 记 `nothing-to-redact`，不误伤。
- 边界 6 条：越界框只填图内 25 像素、空框/全越界/负尺寸框零改动、4 通道只改 RGB 保 alpha、
  `diff_pixels` 尺寸或通道不符返 -1、3 通道条纹图同样能整带扩展、带 `longest=60` 时先脱敏再缩（60×15）。
- `image.pro/recipe` 39 条全绿；四目标 7,524 / 7,521 × 3；覆盖率 40,477 / 44,964 = 90.02%。
## [0.1.58] — 2026-12-01

### Added
- **`ecom-white` Recipe（S24 第四条 P0）**：电商白底主图。`image.pro/recipe/ecom_white.mbt` 链路为
  边框 5% 环均值估背景色 → 与背景色的曼哈顿距离和 > `tol*3` 判前景 → `connected_components(8)` 取最大块 →
  `morph_close` 补洞 + `erode` 收缩 1px → 硬判白底合成 → 居中 pad 成正方形 → 编码。注册表扩为七条。
- 新增两个验收口径：`pub fn border_white_mean(img) -> Double`（外框均值，白底应 ≥250）、
  `pub fn halo_pixels(img, tol) -> Int32`（非纯白但近白的像素数，干净白底为 0）。
- CLI `--tol`（仅 `ecom-white`，默认 36）：越大越把接近背景的浅色商品当前景；其余 Recipe 仍用 `--block`。

### Design
- **没有语义分割模型就不假装有**：走几何/统计路线，并在 doc 里写清边界——
  纯色影棚背景有效，复杂场景背景（木纹、渐变窗帘）会失效，这是能力边界而非 bug。
- 「边缘光晕 ≤2px」的落地方式是**掩膜收缩 + 硬判合成**：`erode` 一次吃掉边界那圈混着背景色的像素，
  合成时 >0 才拷原像素，不做 alpha 混合，所以输出里不可能出现半透明灰边。
- 掩膜为空（整图就是背景色）时走 `no-foreground` 回退：原图直接方补，不硬抠成白板。

### Verified
- 240×180 蓝底商品图（中央红块 + 高光 + 满图 1px 尘点）→ 240×240 纯白底：`area=10618`、
  `border_white_mean ≥250`、`halo_pixels(img, 36) == 0`，尘点被最大连通域全部清掉，产物 1,672 B。
- 纯背景图走 `no-foreground` 分支，尺寸保持 64×64 不变。
- `image.pro/recipe` 30 条全绿（新增 4 条）；四目标 7,515 / 7,512 × 3。
## [0.1.57] — 2026-11-30

### Added
- **`doc-scan` Recipe（S24 第三条 P0）**：拍照文档增强。`image.pro/recipe/doc_scan.mbt` 链路为
  灰度 → CLAHE（tile 8 / clip 2.0）去局部光照 → 自适应高斯二值化（block 15 / C 10）→ 编码，
  输出固定 1 通道纯黑白文本图（可直接喂 OCR）。注册表扩为六条并挂进 `run_recipe`，CLI 沿用 `recipe doc-scan <in> [out]`。
- 新增 `pub fn count_text_lines(img) -> Int32`：行投影数文本行（某行暗像素 ≥ 宽度 1/4 记墨行，连续墨行段高 ≥3 算一行，
  采样步长 2）。`steps` 里留 `text-lines` 一条，`note` 记 `before=N after=M`，验收可核查而不靠肉眼。

### Design
- **不新造算子**：去光照用 `image.process/color` 的 `clahe`，二值化用同包的 `adaptive_threshold_gaussian`，
  只补一条链路与一套可核查口径。`moon.pkg` 加 `walkzzz/image.process/color`。
- `--longest` 在二值化**之后**才缩：先增强再缩，避免细笔画先被插值糊掉。

### Verified
- 病图（白底黑字 10 行 + 左→右 30% 光照衰减，右侧纸被压到 ~76）：`before=1 → after=10`，
  远超 roadmap 的"+30%"验收线；产图目视为 10 条清晰纯黑行、无灰底残留。
- 纯白图（64×64）`count_text_lines == 0`，不把纸纹当字。
- `image.pro/recipe` 26 条全绿（新增 4 条 doc-scan）；四目标 7,511 / 7,508 × 3 全绿。
- CLI 端到端：`recipe doc-scan _build/tbin/doc.png out.png` → `channels:1`、`bytes:553`、`steps` 含
  `grayscale` / `flatten` / `binarize` / `text-lines(before=1 after=10)`。
## [0.1.56] — 2026-11-30

### Added
- **`thumb-batch` Recipe（S24 第二条 P0）**：多图批量缩略。库层 `image.pro/recipe/thumb_batch.mbt` 新增
  `BatchItem` / `BatchOut` / `recipe_thumb_batch` / `pub fn run_thumb_batch(inputs : Array[(String, Bytes)], opts)`，
  注册表扩为五条并挂进 `run_recipe`。单张形态内部调 `recipe_thumb` 后重建 `RecipeResult`（`recipe: "thumb-batch"`），
  保证 CLI / 库 / 其他出口口径一致。
- CLI `imgtool recipe thumb-batch <in...> --out-dir DIR --suffix _t --dry-run`：逐张落到
  `<out-dir>/<原名主干><suffix>.<格式扩展名>`，目录不存在自动建；不给 `--out-dir` 只出回执不落盘。

### Design
- `BatchItem` **刻意不含 `Image` 字段**：N 张解码帧若同时存活，峰值内存会随张数线性涨；只回 `bytes/format/
  width/height/src_width/src_height/quality/steps`，`src_*` 取 `steps[0]`（decode 步）记的原图尺寸。
- `peak_frame_pixels` 是**单张最大帧像素**而非累计，直接对应"峰值内存 ≤ 预算"这类验收口径。
- 任一张失败即整批失败，不做部分成功——批量接口要么给完整清单，要么给明确错误。

### Verified
- 白盒 3 条：两图批量（64×32 → 16×8、48×48 → 16×16、峰值 256 而非两帧之和）、`max_bytes` 逐张独立生效、
  单张形态与 `thumb` 字节数一致。`image.pro/recipe` 22 条全绿。
- CLI 端到端（native）：`recipe thumb-batch a.png b.png --out-dir _build/tbout --longest 16` → `count:2`、
  `total_in_bytes:3989`、`total_out_bytes:1386`、`peak_frame_pixels:256`，`a_t.jpeg` / `b_t.jpeg` 落盘；
  `--dry-run` 时 `wrote:false`、`written:0`。imgcli 52 条全绿。
## [0.1.55] — 2026-11-30

### Fixed
- **GAP-57 闭环：EAN-13 起始符检测不再假设 1px 模块。** 旧实现直接找相邻像素 `1,0,1`——模块宽 ≥2px 时
  该序列在像素层不存在（每模块是 `11` / `00`，跨模块边界最多 `110` / `011`），而 `estimate_module_width`
  在检测之后才估宽，于是任何放大图（真实拍照的常态）恒返回 `None`。`barcode` 原有的
  `assert_true(results.length() >= 0)` 恒真断言把这个洞盖到了 0.1.54。
- 新增 `start_guard_candidates`：把「黑 - 白 - 黑」三段游程确认成等宽（容差 ±50% + 1px，兼容缩放边缘抖动），
  再取 `mw = round((b1+b2+b3)/3)`；起始符左侧静区改用 `quiet_left_of` 向左数白游程（`x=0` 起码视为图外为白）。
  `decode_ean13_from_binary` 改成「候选逐个试」：checksum 通过的直接返回，否则留作兜底；
  原 `estimate_module_width` 随之删除。

### Verified
- 回归：`wb_render_ean13` 造的 2 / 3 / 4 倍模块图全部解出 `5901234123457`（confidence 0.95）；
  `code-intake` 的 226×60 图（mw=2、静区 11 模块）在 CLI 端到端命中 `x=22 width=190`。
- 把乱条纹图的恒真断言改成负向断言（非标准图案 → 0 命中，不 panic、不误报）。
- dogfood：`imgtool recipe code-intake _build/dogfood_ean13_2px.png` → `code_count:1`、`hits=1`；1px 图同样命中。

## [0.1.54] — 2026-11-30

### Added
- **`code-intake` Recipe（S24 第一条 P0）**：图 → 条码/二维码结构化记录。库层新增
  `image.pro/recipe/code_intake.mbt`：`pub fn scan_codes(@types.Image) -> Array[CodeHit]` 与
  `pub(all) struct CodeHit { kind, data, confidence, x, y, width, height }`，
  `RecipeResult` 新增 `codes : Array[CodeHit]`（其余三条 Recipe 恒为空数组）。
  它是唯一**不改像素**的 Recipe：`bytes` 原样回传输入、`format` 走 `detect_format`、`quality` 恒 0。
- CLI `recipe` 的 `out` 参数改为可选：`imgtool recipe code-intake in.png` 只出回执不落盘；
  回执新增 `code_count` 与 `codes[]`（`kind` / `data` / `confidence` / `x,y,w,h`），四条 Recipe 字段结构统一。
- `recipe_names()` 由三条扩为四条，`recipe_about("code-intake")` 同步；`imgtool recipes` 的 `count` 断言 3 → 4。

### Verified
- 验收用测试内最小 EAN-13 渲染器造**真**码图（11 模块静区 + 95 模块码 + 7 模块静区），
  解出 `5901234123457`、校验位通过、confidence 0.95；无码渐变图 0 命中且 `scan` 步记 `hits=0`；
  空图抛 `ImageError` 不静默返回空数组；`barcode_kind_name` 五种短名全覆盖。
- dogfood（native CLI，2026-11-30）：`moon run --target native cmd/imgtool -- recipe code-intake _build/dogfood_ean13.png` 回执 `code_count:1`、`codes[0] = {kind:"ean13", data:"5901234123457", confidence:0.95, x:11, y:10, width:95, height:1}`、`wrote:false`（不给 out 就不落盘）；`recipes` 回 `count:4`。
- 用例数：native 7,502 / wasm-gc 7,500 / js 7,500 / wasm 7,500，全 0 失败。

### Known limits
- `decode_ean13_from_binary` 的起始符检测按 1px 模块硬编码，模块宽 ≥2px 的放大图解不出，
  已登记 `docs/known-gaps.md` GAP-57。

## [0.1.53] — 2026-11-30

### Changed

- **S24 收口：`sanitize` 只剩一处实现。** CLI 的 `sanitize` 子命令不再在 CLI 层解码 / 打码 / 选格式，
  整体委托给库层 `image.pro/recipe` 的 `sanitize` Recipe；CLI 只保留参数解析、`--max-pixels` 守卫解码与落盘。
  删除 `imgcli` 里的重复实现 `clamp_region` / `redact_region` / `redact_all` / `blur_whole` /
  `SanitizeResult` / `sanitize_image`（约 150 行），块均值打码仍由 `image.process/filter` 的
  `redact_blocks` / `redact_blocks_all` 承担。
- `RecipeOpts` 新增 `blur_radius`（`0` = 沿用 `max(2, block)` 推导），让 CLI 的 `--blur` 在委托后行为不变；
  `RecipeResult` 新增 `redacted` / `blurred`（仅 sanitize 有语义，其余 Recipe 恒为 `0` / `false`），
  CLI 不再需要从 `steps[]` 的 note 字符串反解这两个值。

### Removed

- `imgcli` 的 6 个旧实现与 1 条旧白盒测试（`redact_region 把区域压成块均值`）随之下线；
  另补 5 条 `image.pro/recipe` 覆盖测试（avatar 默认 256 不裁、pick_format 的 alpha 分支、
  无质量轴 + 体积上限的 `LimitBytes`、quality 0/200 归一、strict 给区域 + `blur_radius`）。
  测试总数 7,493 → 7,497（native）；三目标（wasm-gc / js / wasm）7,496，差的 1 条是 `#cfg(target="native")` 的文件端到端用例。

### Verified

- `moon test`：native 7,497 / wasm-gc 7,496 / js 7,496 / wasm 7,496，全 0 失败。
- `moon check --deny-warn` × 4 目标零警告；`moon fmt --check` 零 diff。
- `sanitize` 三档在新路径上等价：metadata 不打码不模糊、standard 给区域打码、strict 无区域全图打码 + 模糊、
  strict 给两区域 `redacted=2`、非法 policy 抛 `invalid_argument`（均在 `imgcli/recipe_wbcov_wbtest.mbt`）。

## [0.1.52] — 2026-11-30

### Added

- **Recipe 层首个可用包 `image.pro/recipe`**（子包，包数 82 → 83）：一次调用完成一件业务事——输入编码字节，
  输出编码字节 + 逐步回执。与 Primitive 的区别是「输入输出都是业务语义」；与 CLI 的区别是「不碰文件系统」，
  所以 native / wasm-gc / js / wasm 四个目标与 MCP 共用同一份实现。
  - `sanitize`：policy `metadata | standard | strict`，已知区域块均值打码，strict 追加全图模糊；
  - `thumb`：按最长边等比缩小；给了 `max_bytes` 且质量到底仍超时，自动按 4/5 缩长边重试（≤5 轮）直到装下；
  - `avatar`：中心方形裁切后缩到指定边长（默认 256）。
- `RecipeOpts`（`format` / `longest` / `max_bytes` / `quality` / `block` / `policy` / `regions`）、
  `StepRec`（每步名字 / 尺寸 / 字节）、`RecipeResult`；入口 `recipe_names` / `recipe_about` / `run_recipe`。
  未知名字报 `invalid_argument` 并列出可用名，不返回空结果。
- `image.process/filter` 新增 `redact_blocks` / `redact_blocks_all`：块均值打码从 CLI 下沉为算子层，
  区域先按图边界夹取、完全落在图外才报错（差几个像素不该整单失败）。

### Changed

- CLI 新增 `imgtool recipe <name> <in> <out>` 与 `imgtool recipes`，输出仍是单行 JSON，含 `steps[]`。
  输出格式按目标扩展名推断（`recipe avatar in.jpg out.webp` 真的写 webp）。

### Verified

- 实测 g25（640×400 渐进 JPEG）：
  `thumb --longest 320` → 320×200 / 6,425 B；
  `avatar --longest 128` → 中心方裁 400 → 128×128 / 2,408 B；
  `sanitize --policy standard --region 0,0,200,150 --block 16` → 16,143 B；
  `avatar --longest 96 --format webp`（按 `.webp` 扩展名）→ 96×96 / 8,280 B。
- 预算分支：`thumb --max-bytes 4000` → 640×400 → 512×320 → 409×255 / Q22 / 3,946 B（两跳 resize 都记进 steps）；
  `--max-bytes 100 --longest 200` → `process/limit_bytes`：「缩到 64×40 且质量 1 仍有 670 字节」。
- 新增测试：`image.pro/recipe` 白盒 10 条（注册表 / 三条实现 / policy 校验 / 未知名 / 预算二分 / 地板失败）、
  `imgcli` 3 条（`recipes` 计数、`recipe thumb` 端到端与 steps 长度、参数不足报错）。

## [0.1.51] — 2026-11-30

### Added

- wasm 导出 `img_partial_plan_at(max_bytes)`：一趟遍历同时给出 `plan`（每档 `bytes_used` / `png_bytes` / `fit`）、
  `budget`（`scan_no` / `png_bytes` / `bytes_used` / `headroom_bytes` / `fit` / `plan_derived:true` / `budget_axis:"bytes"`）与该档帧的 `hex`。
  字段名与 CLI `previews --partial-plan --max-bytes` 对齐，页面不必为同一个预算跑第二趟解码。

### Changed

- Pages 的预算滑杆改成两层：拖动时用已缓存的全档代价表做纯前端挑档（零解码、即时标 `✓` / `✓选` / `✗`），
  停手 240ms 后再调 `img_partial_plan_at` 复核真实帧；原来每拖一格都会整链解码一遍。
- `#scan-plan` 的代价表文案带上当前预算的装得下/装不下的勾选，并把最深可用档标成 `✓选`。

### Verified

- `check_pages` 63 → 70 项：新增 `img_partial_plan_at` 导出存在、一趟出表与挑档（`plan_derived`）、字节轴、每档 `fit` 布尔、
  挑档与代价表一致、预算不够时 `fit:false` 且 `scan_no:0`、不可满足仍给参考帧 hex 共 7 项，全部 PASS。
- 演示图（480×300，8 条扫描）：预算 400,000 B → 挑档 K8；预算 4,000 B → `fit:false` / `scan_no:0` / `png_bytes:29808`，参考帧 hex 59,616 字符。
- 测试 7,480（playground 新增 1 条 `img_partial_plan_at` 用例）。

## [0.1.50] — 2026-11-30

### Added

- `previews --max-bytes N`：把预览帧的体积预算从 KB 换成字节，与 `convert` / `resize` / `crop` / `filter` / `sanitize` 用同一个单位、同一套失败合同。
- `previews --partial-plan --max-bytes N` 合并成一趟：`plan` 每档多一个 `fit` 布尔，顶层 `budget` 变 `plan_derived:true` + `budget_axis:"bytes"`，
  `scan_no` 直接是装得下的最深档。挑档不再需要为同一张图把整条解码链跑第二遍。
- 最浅档都装不下时返回 `budget/unsatisfiable` + `min_bytes`（最浅帧体积）/ `max_bytes` / `exit_code:2`，不需要 `--budget-strict` 就按硬轴处理。

### Changed

- `--budget`（KB）与 `--max-bytes`（字节）同时给会被拒（`process/invalid_argument`，退出 1）：两者描同一条预算轴，不静默取舍。
- `budget_probe` 拆成按字节的 `budget_probe_bytes` + KB 包装，`budget_kb` 在字节轴上置 0，避免整除残值被误读成用户真给了 KB。

### Verified

- 实测 g25 640×400：`--partial-plan --max-bytes 100000` 一趟得 K=9 / 97,227 B / 余量 2,773 B（K=10 的 145,683 B 标 `fit:false`）。
- `--partial-plan --max-bytes 20000` → 全档 `fit:false`、`min_bytes:33443`、退出码 2，不写盘。
- 不带 `--partial-plan` 时 `--max-bytes 100000` 仍单独反解并落 `partial_budget_9.png`。
- `--budget 120`（KB 旧路径）行为不变：K=9 / 97,227 B。
- 测试 7,479（imgcli 251 条）。

## [0.1.49] — 2026-11-30

### Added

- `convert --max-bytes N --max-bytes-solve`：在 quality 上二分反解「装得下这个上限的最大 quality」，
  直接按解出的 quality 落盘；结果带 `quality` / `quality_source:"solved"` / `attempts` / `headroom_bytes` / `solve`。
- 地板探测：先编一次 `quality=1`，都装不下就返回 `budget/unsatisfiable` + `min_bytes` / `quality_floor` / `attempts:1`，
  明确告诉调用方「这条编码路径没有可行 quality」，而不是让它继续调 quality 盲试。
- 抽出 `enc_out()` 统一编码入口，二分试算与最终落盘走同一函数，避免「解出来装得下、落盘却超限」。

### Changed

- `--max-bytes-solve` 与 `--best` 互斥（`process/invalid_argument`）：`--best` 已按体积选格式，再解 quality 会让两个旋钮互相抵消。
- 成功结果新增 `quality` / `quality_source`；`--max-bytes-solve` 需要配 `--max-bytes`，否则报参数错误。

### Verified

- 实测 g25 640×400 JPEG：上限 15,000 → Q79 / 14,888 B（余量 112）；上限 10,000 → Q52 / 9,923 B（余量 77）；两者 `attempts:8`。
- 上限 6,000 / 3,000 / 2,500 → `budget/unsatisfiable`，`min_bytes:7703`（quality=1 的地板），退出码 2。
- 测试 7,476（imgcli 252 条）。

## [0.1.48] — 2026-11-30

### Changed

- `convert --max-bytes N` 不再要求 `--best`：不配 `--best` 时按 `--format` / 扩展名编码后判体积，
  超限不写文件、返回 `budget/limit_bytes` + `min_bytes` / `max_bytes` / `over_bytes` / `format_source:"explicit"`、退出码 2。
  配 `--best` 时行为不变（五格式取最小，`message` 仍是「最小体积 …」）。
- 至此 `convert` / `resize` / `crop` / `filter` / `sanitize` / `previews` 六条写盘或出帧路径全部带预算轴。

### Verified

- 实测 g25 640×400：`convert --quality 90 --max-bytes 1000` → 20,481 B 超限、`format_source:"explicit"`、进程退出码 2、无文件写出；
  `--max-bytes 30000` → `ok:true`、退出码 0；`--best --max-bytes 20000` 仍报「最小体积 20481 仍超过上限」。
- 测试 7,474（imgcli 250 条）。

## [0.1.47] — 2026-11-30

### Added

- `resize` / `crop` / `filter` / `sanitize` 接 `--max-bytes N`：输出体积超限时**不写任何文件**，
  返回 `budget/limit_bytes` + `min_bytes` / `max_bytes` / `over_bytes`，退出码 2。
  与 `convert --best --max-bytes`、`previews --budget-strict` 共用一套预算失败合同。
- 新增 `budget_gate()`：写盘前的单点体积闸门，四条命令共用，诊断字段一致。

### Changed

- `run()` 改为透传 `run_main` 的返回码。此前任何非零都被压成 `@env.exit(1)`，
  0.1.45 / 0.1.46 的「预算类退出码 2」只在库层与测试里成立、真实进程仍退 1；现在 shell 拿到的是 2。
- `help` 中四条命令的用法行补 `[--max-bytes N]`；`docs/cli.md` 增加「体积上限的三种用法」对照表。

### Verified

- 实测 g25 640×400：`resize 320×200 --max-bytes 1000` → 67,820 B 超限、`exit_code:2`、进程退出码 **2**、目录里无新文件；
  `crop`（37,640 B）/ `sanitize --policy strict`（34,271 B）同为 2；不设上限时退出码 0。
- 测试 7,473（imgcli 249 条，新增 4 条闸门用例，覆盖 Shape 与放行两侧）。


## [0.1.46] - 2026-11-30

### Changed

- **`convert --best --max-bytes N` 超限时的行为**：原先走 `encode_best_limited` 直接 `raise Budget(LimitBytes)`，错误里只有一句 message，调用方**拿不到最小可达体积**。现在先 `encode_best` 拿到真实最小结果再自己判定：超限时不写任何文件，返回 `ok:false` + `code:"budget/limit_bytes"` + 可读诊断 `min_bytes` / `max_bytes` / `over_bytes` / `format` / `exit_code:2`。
- **退出码语义统一到 `budget/*` 家族**：`run_main` 先看显式 `exit_code`、再按 `code` 前缀兜底——凡 `code` 以 `budget/` 开头一律返回 **2**（`1` 仍是其它失败，`0` 成功）。`--budget-strict` 的 `budget/unsatisfiable` 与这次的 `budget/limit_bytes` 走同一套规则，调用方不必逐个记。

### Verified

- 实测：`convert <png> out --best --max-bytes 10` → 最小体积远超 10 B，返回 `ok:false`、`code:"budget/limit_bytes"`，`run_main` 返回 2，且磁盘上不产生任何输出文件；`--max-bytes 1000000` 正常返回 0 并在结果里带 `max_bytes`。
- 新增测试 `clicov: convert --best --max-bytes 超限走退出码 2`（失败态字段 / `run_main` 返回码 / 宽松上限对照三路）；imgcli 包 **245** 条测试全绿。

## [0.1.45] - 2026-11-30

### Added

- **`imgtool previews --budget-strict`**：把「预算给不出帧」变成一个**可编程的退出信号**。不加这个开关时 `--budget` 在 `fit=false` 时退回 K=1 参考帧（部分成功）；加了之后结果标成 `ok:false` + `code:"budget/unsatisfiable"` + `exit_code:2`，进程以 **退出码 2** 结束——区别于普通失败的 1，脚本/agent 不必解析嵌套的 `budget.fit` 就能分流。
- 结果顶层新增 `budget_strict`（Bool），`run_main` 优先读 `exit_code` 决定返回码，其余子命令行为零变化。

### Verified

- 实测 640×400 渐进样本：`--budget 1 --budget-strict` → 最小帧 33,443 B 超 1 KB 预算，返回 `{"ok":false,"code":"budget/unsatisfiable","exit_code":2}`，`run_main` 返回 2；`--budget 5000 --budget-strict` 正常返回 0。
- 新增测试 `clicov: previews --budget-strict 预算不足走退出码 2`（dispatch 失败态 + run_main 返回码 + 宽松预算对照三路）。

## [0.1.44] - 2026-11-29

### Added

- **`imgtool previews --budget KB`**：把 `--partial-plan` 的代价表**反过来用**——给「成型帧 PNG 的体积上限」，遍历 K=1..N 每档体积，挑出不超过预算的最深扫描号，落 `partial_budget_<K>.png`；JSON 顶层 `budget` 对象给 `budget_kb` / `budget_bytes` / `scan_no` / `total_scans` / `bytes_used` / `png_bytes` / `headroom_bytes` / `fit` / `path` / `wrote`。`fit=false` 表示连 K=1 的帧都超预算，此时退回 K=1 那帧作参考。调用方因此可以直接说「给用户 120KB 的预算，看到最好的一帧」。
- Pages 第三张卡「给帧体积预算，反解停到第几条扫描」：`#budget-kb` 滑杆（8–300KB，步长 4）+ `#budget-img` 实时帧 + `#budget-hint` 读数行（预算/反解 K/帧体积/已收字节/余量）。wasm 新导出 **`img_budget(kb)`** 回 `{kb, scans, scan, bytes, png, fit, hex}`。
- `scripts/check_pages.mjs` 59 → **63 项**：新增 `img_budget` 导出、120KB 反解得档与代价表逐字段吻合（`scan` / `png` / `fit` / PNG 签名）、8KB 退化为 K=1 且 `fit=false`、300KB 一路解到底。

### Verified

- 同一样本（16,037 B / 8 条扫描）：`--budget 120` → K=2（收 7,816 B JPEG、帧 110,722 B、余量 12,158 B）；`--budget 8` → `fit=false` 退回 K=1（帧 29,808 B）；`--budget 300` → K=8（收 16,035 B、帧 228,159 B）。
- Pages 门禁实跑 **63 项全 PASS**；新增测试 `clicov: previews 预算反解（--budget）`（大预算/极低预算/落盘三路）与 `pg: img_budget 反解档位`。
- 全量复测：测试 **7,467**、覆盖率 **39,716 / 44,096 = 90.07%**（分母因新增 100 行上升，仍守在 90% 门槛）。

## [0.1.43] - 2026-11-29

### Added

- **`jpeg_progressive_partial_bytes_used(p)`**：第三条读数——**已消费字节**（`r_pos - r_bit_cnt / 8`，不会为负）。前两条停轴只回答「停在哪」，这条回答「为此付了多少字节」，和 `png_bytes` 一起构成停点代价的横纵两轴。
- **`imgtool previews --partial-plan`**：一次 `open` + `K=1..扫描总数` 逐个 `advance_to_scan`，算出每档的 `{scan, bytes_used, png_bytes, jpeg_total, scan_complete}`，**不落盘**只回 JSON 顶层 `plan` 数组。补上「先知道停在 K 要多少字节、能看到多大一帧，再决定喂多少」这个决策入口。
- Pages 第二根滑杆下方新增**停点代价行**（`#scan-plan`）：页面空闲时跑一次 `img_partial_plan()`，把每档渲染成 `K1: 2.4KB→29.1KB · K2: … ` 的刻度提示，滑杆从"盲试"变成"读数可预期"。wasm 新导出 `img_partial_plan()` 回 `{jpeg, scans, plan:[{scan,bytes,png}…]}`。
- `scripts/check_pages.mjs` 由 56 项涨到 **59 项**：`img_partial_plan` 导出存在、代价表行数 == 扫描总数且首行 `scan=1`、`bytes` 与 `png_bytes` 双单调不减且末档等于全解帧体积。

### Verified

- 实测（480×300 渐变演示图，渐进 JPEG 全长 **16,037 B / 8 条扫描**）：K=1 收 **2,423 B** 得 29,808 B 帧 → K=8 收 **16,035 B** 得 228,159 B 帧，8 档 `bytes` 与 `png` 均单调不减。
- CLI 测试串 `--partial-plan`：JSON 顶层 `plan` 存在；imgcli 包 **242 条**测试全绿。
- `run()` 拆成 `run_main(args) -> Int` + 薄壳：`help` / `version` / 正常 / 失败四条入口第一次能被测试直接跑到（原先 22 行只能靠真进程 argv）。
- Pages 门禁实跑 **59 项全 PASS**。
- 全量复测：测试 **7,465**、覆盖率 **39,597 / 43,996 = 90.00%**（分母因新增 55 行库代码上升，仍守在 90% 门槛）。

## [0.1.42] - 2026-11-29

### Added

- **`jpeg_progressive_partial_advance_to_scan(p, K)`**：库层的第二条停轴——按**扫描边界**停。字节给足时返回 `scan_complete=true` 且 `scan_index` 正好等于目标 K，产出的帧是确定的（不落在某条扫描中间）；`K` 会被夹到 `[1, 扫描总数]`，`stuck` / `finished` 提前返回。
- **`jpeg_progressive_partial_scan_count(p)`**：文件里的扫描条数，给 UI/CLI 定上限用。
- **`imgtool previews --partial-scan K`**：字节给足、只解完前 K 条扫描，落 `partial_scan_<K>.png`；JSON 新增顶层 `partial_scan` 对象（`scan_no` / `total_scans` / `scan_index` / `unit_done` / `unit_total` / `scan_complete` / `stuck` / `finished` / `path` / `bytes` / `wrote`）。与 `--partial-percent` 是两条独立停轴，可同时给。
- Pages 第二根滑杆「只解完前几条扫描」（`#scan-k`，上限由文件扫描总数自动设定），wasm 新导出 `img_partial_scan(k)` 回 `{png, scan, scans, done, total, complete, finished}`；`img_partial_demo` 里重复的造图逻辑抽成 `pg_demo_image()` 共用。
- `scripts/check_pages.mjs` 由 53 项涨到 **56 项**：`img_partial_scan` 导出存在、`k=1` 是有效 PNG 且 `scans > 1 && complete === true`、解完全部扫描的帧不同于第 1 条且更大。

### Verified

- codec 包 **731 条**测试全绿（新增 4 条：停在扫描边界、逐扫描推进到底 = 整解、扫描号越界夹取、字节不足提前 stuck）。
- CLI 测试补 `--partial-scan 2` / `--partial-scan 10`（样本 432 B、8 条扫描，K=10 被夹到 8）：两份 PNG 落盘且全解完的帧更大。
- Pages 门禁实跑 **56 项全 PASS**（实测 `scans=8`；`k=1` 帧 59,616 hex，全解帧 456,318 hex）。
- 全量复测：测试 **7,463**、覆盖率 **39,546 / 43,941 = 90.00%**（分母因新增 124 行库代码上升，仍守在 90% 门槛）。

## [0.1.41] - 2026-11-29

### Added

- **`img_partial_demo(pct)` 改为回结构化帧**：返回值从「纯 PNG hex」变成 JSON——`{"png":"<hex>","scan":n,"done":n,"total":n,"fed":n,"jpeg":n,"stuck":b,"finished":b}`。滑杆除了看图，还能读到**停在第几条扫描、第几个 MCU、喂进去多少字节**，把库里的 `JpegProgAdvance` 读数一路透到页面上。
- Pages 滑杆卡片读数改成完整一行（`pct · 喂 N/M B · 停在 scan K · i/T（字节用尽）· 成型帧 PNG X B`）；`docs/index.html` 文案同步点明"回传停点"。
- `scripts/check_pages.mjs` 由 52 项涨到 **53 项**：拆成「返回结构化帧」「停点读数自洽（`scan ≥ 0`、`total > 0`、`done ≤ total`、`0 < fed < jpeg`、`stuck` 是布尔）」「进度影响成型帧」三条。

### Verified

- 门禁实跑 **53 项全 PASS**；10% 档读数 `scan=1 348/570 · fed=1603/16037 · stuck=true`。
- 十档读数（同一张 480×300 图、渐进 JPEG 全长 **16,037 B**、共 8 条扫描）：

  | pct | 停点 | fed / jpeg | 成型帧 PNG |
  | --- | --- | --- | --- |
  | 10% | scan 1 · 348/570 | 1,603 / 16,037 | 19,562 B |
  | 20% | scan 2 · 656/2280 | 3,207 | 47,268 B |
  | 30% | scan 2 · 1124/2280 | 4,811 | 68,256 B |
  | 40% | scan 2 · 2147/2280 | 6,414 | 101,368 B |
  | 50% | scan 3 · 185/570 | 8,018 | 125,429 B |
  | 60% | scan 5 · 17/570 | 9,622 | 194,998 B |
  | 70% | scan 6 · 1038/2280 | 11,225 | 202,992 B |
  | 80% | scan 6 · 1763/2280 | 12,829 | 206,134 B |
  | 90% | scan 7 · 243/570 | 14,433 | 211,531 B |
  | 99% | scan 8 · 545/570 | 15,876 | 228,058 B |

  十档全部 `stuck=true`、`finished=false`（99% 也还差最后一个 MCU 没喂完），成型帧体积单调递增。
- 库代码仍零改动：测试 **7,459**、覆盖率 **39,493/43,817 = 90.13%** 不变。

## [0.1.40] - 2026-11-29

### Added

- **Pages 交互滑杆：`img_partial_demo(pct)`**（wasm 导出）。内部现造一张 480×300 的图（左上纯色块用来看出 8×8 块边界，其余双向渐变），编成渐进 JPEG（4:2:0、Q72）后只声明前 `pct`% 字节已收到，`advance` 推到卡住为止，把当下成型帧编成 PNG 以 hex 返回。同一张图、同一处停点，拖动滑杆即可看到"字节进度 → 画质"的连续变化。
- Pages `#demo` 新增 `card wide` 滑杆卡（`docs/index.html` 的 `#partial-pct`，5–99%，默认 40%）+ `docs/style.css` 的 `.pct-control` / `.preview-live`；`docs/app.js` 用 `requestAnimationFrame` 合帧、首帧延到 `requestIdleCallback`，避免拖动时堆积。
- `scripts/check_pages.mjs` 加 3 项：`img_partial_demo` 导出存在、10% 输出是有效 PNG、进度影响成型帧（`part90.length > part10.length`）。门禁从 49 项涨到 **52 项**。

### Verified

- 门禁实跑：`check_pages.mjs` **52 项全 PASS**；其中 10% → 成型帧 PNG 39,124 hex（19,562 B），90% → 423,062 hex（211,531 B）。
- 六档实测（同一张 480×300 图、js 后端直调）：10% / 25% / 40% / 60% / 90% / 99% → PNG 19,562 / 61,621 / 101,368 / 194,998 / 211,531 / 228,058 B，单调递增；10% 帧只解完上 2/3 幅、下方仍是未解灰底，40% 已有明显 8×8 块效应，99% 基本还原。
- 全量测试仍 **7,459**（本次只动 playground/docs/scripts，库代码零改动）；覆盖率仍 **39,493/43,817 = 90.13%**（playground 不在统计范围内）。

## [0.1.39] - 2026-11-29

### Added

- **`imgtool previews --partial-sweep`**：一次按 10 / 30 / 50 / 70 / 90% 五档各跑一遍半扫描，落 `partial_10pct.png`…`partial_90pct.png`，JSON 顶层新增 `sweep` 数组逐档汇报（每项 = 单档 `partial` 对象的全部字段）。用来直接看出「字节进度 → 图像质量」的曲线，不必手敲五次。
- 单档逻辑抽成 `partial_probe(input, pct, dir, dry)`，`--partial-percent` 与 `--partial-sweep` 共用；只给这两者之一（不给 `--first`）时不跑完整逐扫描循环。
- `help` 文本、`docs/cli.md` 同步；Pages `#demo` 新增「只到一半字节时的半扫描暂停」卡片（`docs/partial_sweep.jpg`，5 联图，1660×272）。

### Verified

- 实测 640×400 libjpeg 10 段样本（8,335 B）五档：10% → scan 1 的 289/1000 MCU（PNG 14,121 B）、30% → scan 3 的 470/1000（40,177 B）、50% → scan 7 的 478/1000（64,423 B）、70% → scan 10 的 412/4,000（101,285 B）、90% → scan 10 的 2804/4,000（130,849 B）；完整解码 145,683 B。五档全部 `stuck=true`。
- imgcli 测试补两条：`--partial-sweep --dry-run` 断言 `sweep` 字段；实跑后校验最低/最高档 PNG 落盘且体积单调不减（14,121 < 130,849）。全量 **7,459** 测试全绿。

## [0.1.38] - 2026-11-29

### Added

- **`imgtool previews --partial-percent N`**（1–99）：把 0.1.37 的半扫描推进器接到 CLI。只声明前 N% 字节已收到，`advance` 推到字节用尽为止——**整条扫描没走完也能出图**，落成 `partial_<N>pct.png`。JSON 顶层新增 `partial` 对象（`percent` / `fed_bytes` / `scan_index` / `unit_done` / `unit_total` / `stuck` / `finished` / `path` / `bytes` / `wrote`）。
- 只给 `--partial-percent`（不给 `--first`）时跳过完整逐扫描循环，直接走半扫描路径；与 `--first` 同时给才两者都做。
- `help` 文本与 `docs/cli.md`（表格行、`previews` 详解段）同步。

### Verified

- 实测 640×400 libjpeg 10 段样本（8,335 B）：20% → scan 1 的 700/1000 MCU（PNG 25,605 B）、30% → scan 3 的 470/1000（40,177 B）、40% → scan 6 的 2,117/4,000（57,687 B）、60% → scan 8 的 597/1,000（82,497 B）、80% → scan 10 的 1,614/4,000（115,123 B），五次全部 `stuck=true`（字节确实不够走完当前扫描）。
- 单次进程含启动：`--partial-percent 30` **107 ms**，跑完 10 条 **607 ms**（省 82%）。
- imgcli 测试补两条：`--partial-percent 40 --dry-run` 断言 `partial` 字段存在；实跑落 `_build/partial_40pct.png` 并校验 PNG 签名与体积。全量 **7,459** 测试全绿。

## [0.1.37] - 2026-11-28

### Added

- **半扫描推进 `JpegProgPartial`**：新增 `image.codec/codec/jpeg_progressive_partial.mbt`。步长从 0.1.36 的「整条扫描」压到「**MCU**」：`jpeg_progressive_partial_open(data)` 解析头部与全部 SOS 边界（`data` 给完整文件），`jpeg_progressive_partial_feed(p, up_to)` 声明「前 up_to 字节已收到」，`jpeg_progressive_partial_advance(p, max_units)` 推进至多 `max_units` 个单位（interleaved 扫描为 MCU、单分量扫描为块），`jpeg_progressive_partial_image(p)` 取当前成型帧，`jpeg_progressive_partial_position(p)` 给 `(扫描序号, 单位序号)`。
- **回滚语义**：每个单位开始前快照 reader 位置 / 位缓冲 / 各分量 DC 预测 / EOBRUN / 该单位覆盖的 64×块旧值；单位中途读到可见窗口末尾（`JpegBitReader.suspended`）就整体回滚到该单位起点并返回 `stuck=true`。保证「已确认完成的单位」只增不减——进程被挂起、字节继续到达后从同一位置续跑，不会出现半步脏系数。
- `JpegProgAdvance` 汇报 `scan_index` / `unit_done` / `unit_total` / `scan_complete` / `stuck` / `finished`；`JpegBitReader` 增加 `suspended` 标志（默认 `false`，baseline 与整条扫描路径行为完全不变）。
- `image.media` 转出 `JpegProgPartial` / `JpegProgAdvance` 与 5 个 `jpeg_progressive_partial_*` 函数。

### Verified

- `jpeg_progressive_partial_test.mbt` 4 条：全量字节按 7 单位预算推进与 `decode_jpeg_pure` **逐字节一致**、字节分三段喂入时首次 `advance` 必然 `stuck` 且 `unit_done` 单调不减、续喂到齐后终态仍等于整解、只喂 1/4 字节即可出帧且尺寸正确、baseline 拒绝打开。
- 全量 **7,459** 测试（4 目标同源）全绿；覆盖率全量复测 **39,443/43,759 = 90.14%**（门槛 90%）。

## [0.1.36] - 2026-11-28

### Added

- **渐进解码扫描游标 `JpegProgStream`**：新增 `image.codec/codec/jpeg_progressive_stream.mbt`。`jpeg_progressive_stream_open(data)` 解析一次头部（SOI/SOF/DHT/DQT + 全部 SOS 边界），`jpeg_progressive_stream_step(s)` 每次只解一条扫描并成型一帧，`remaining` / `done` 给进度，`finish(s)` 补齐剩余扫描并返回终态（与 `decode_jpeg_pure` 逐字节一致）。系数缓冲在游标生命周期内共享，**不重复分配、不重解已解扫描**——这是「解到一半就停」的前提。
- **`imgtool previews --first N`**：解到第 N 条扫描即停，JSON 新增 `total_scans` / `remaining_scans` / `stopped_early`。只要缩略轮廓（scan 1 的 DC 首扫已够看）时不必跑完整个渐进流。
- 实测（640×400 libjpeg 10 段样本，单次含进程启动）：`--first 2` **171 ms**，全 10 条 **903 ms**，省 81%。
- 为让游标能公开出现在 API 上，`JpegHeader` / `JpegScanSpec` / `JpegHuffmanTable` / `JpegProgCtx` 由 `priv struct` 升为 `pub struct`（字段仍私有，只暴露类型名）。

### Verified

- `jpeg_progressive_stream_test.mbt` 5 条：逐步 8 条扫描序号/剩余量同步、每步帧与 `decode_jpeg_progressive_previews(data,1)` 逐字节一致、只看前 2 帧后 `finish` 等于 `decode_jpeg_pure`、解完后 `step` 返回 `None` 且 `finish` 不重解、baseline 拒绝打开。codec 723 测试全绿。
- CLI 测试补 `--first 2 --dry-run`（断言 `stopped_early` / `remaining_scans` 字段存在），imgcli 33 测试全绿。

## [0.1.35] - 2026-11-28

### Added

- **`imgtool previews --anim <out.gif> [--frame-ms N]`**：在同一次渐进解码里把逐扫描帧直接编码成循环 GIF（Netscape 扩展、无限循环、末帧停留 4 倍时长），不必再拿 PNG 去外部拼图。走 `encode_gif_animation_pure` + 3-3-2 调色板 256 色；灰度 progressive JPEG 的单通道帧由 `gif_ready` 就地展开成 RGB，避免 GIF 编码器拒收。JSON 顶层新增 `anim` 对象（`path` / `bytes` / `frames` / `frame_ms` / `wrote`）；不给 `--anim` 时该对象 `bytes:0`、`frames:0`，零额外开销。
- 实测：320×240 自编图（progressive 4:2:0 Q72、8 段）→ 8 帧 GIF **72,367 B**，末帧 1,040 ms（260 ms × 4）；640×400 libjpeg 10 段样本 → 10 帧 **2,296,411 B**。容器由 PIL 交叉验证：`frames=8`、`loop=0`、最后一帧 `duration=1040`。
- Pages 演示区新增「渐进 JPEG 的 8 条扫描」卡片（`docs/progressive_previews.jpg`，320×240 源图逐帧 4×2 拼图，113 KB），scan 1 是纯 DC 的 8×8 马赛克、scan 2 起文字与形状补齐。

### Verified

- `previews` 的 CLI 测试扩成 round-trip：CLI 造 progressive → `--anim` 出 GIF → `decode_gif_animation_pure` 读回，断言 8 帧、`delays[0]=120`、`delays[7]=480`、首末帧尺寸一致；imgcli 33 测试全绿，`moon check --deny-warn --target all` 零告警。

## [0.1.34] - 2026-11-28

### Added

- **`imgtool previews` 子命令（第 9 个子命令）**：`imgtool previews <in.jpg> <out-dir> [--every N] [--dry-run]` 把 progressive JPEG 的逐扫描帧落成 `scan_01.png`…，JSON 结果的 `frames` 数组给出每帧序号、路径、尺寸与体积。baseline JPEG 直接拒绝；`--dry-run` 完整成帧但不写盘。imgcli 因此新增对 `walkzzz/image.codec/codec` 的依赖（此前只经 `image.codec/lib` 转发）。
- 实测：256×256 噪声图（自编 Q82 4:2:0、8 段）scan 1 为 16×16 马赛克、scan 2 起高频出现，PNG 体积逐级递增；640×400 libjpeg 10 段样本 10 帧、33,443 B → 145,683 B。

### Verified

- 新增 1 条 CLI 测试（progressive 造样本 → `--dry-run` 出帧 → `--every 4` → baseline 拒绝），imgcli 240 测试全绿。

## [0.1.33] - 2026-11-28

### Added

- **progressive JPEG 逐扫描预览**：新增 `image.codec/codec/jpeg_progressive_preview.mbt`。`decode_jpeg_progressive_previews(data, every_scans)` 每解完 `every_scans` 条扫描就成型一帧，返回 `Array[JpegProgPreview]`（`scan_index` 为 1 起的扫描序号 + 当期 `Image`），末帧恒等于终态解码结果。第 1 条扫描（DC 首扫）即可给出整幅低频轮廓，后续扫描逐位补细节——这是渐进编码唯一真正的用户价值（渐进加载 / 大图先看轮廓）。
- **`jpeg_progressive_scan_count(data)`**：不解码、只取扫描条数（8 段脚本为 8，libjpeg 10 段脚本为 10），便于调用方预分配帧预算。
- **`image.media` 场景包同步重导出**：`type JpegProgPreview`、`decode_jpeg_progressive_previews`、`jpeg_progressive_scan_count`。

### Changed

- `jpeg_decode_progressive` 改用共享的 `jpeg_progressive_ctx`（头部校验 + 网格分配）与 `jpeg_progressive_render`（成型），行为不变——全量 native 7,449 测试与 0.1.32 逐字节一致（末帧断言 `frames[last] == decode_jpeg_pure(bytes)` 逐字节比对）。

### Verified

- 新增 6 条测试：帧数与 `scan_index` 递增、末帧与全量解码逐字节相等、`every_scans=4` 只出 4/8 两帧、纯 DC 首帧细节量显著小于末帧（行内相邻差和 `< 1/4`）、`every_scans<1` 归一、baseline JPEG 拒绝、扫描数查询（8 段 / 10 段）；native 全量 7,449 / 7,449。

## [0.1.32] - 2026-11-28

### Added

- **色度上采样对齐 libjpeg 三角滤波（F-01 最后一项）**：新增 `image.codec/codec/jpeg_upsample.mbt`，按 `jdsample.c` 逐位复刻 `h2v2_fancy_upsample`（权重 9/16、3/16、3/16、1/16）与 `h2v1_fancy_upsample`（3/4、1/4）；边界行列复制钳制。此前 4:2:0 用最近邻（一个色度值铺满 2×2），放大处有方块边缘。
- **baseline / progressive 共用收尾**：新增 `jpeg_planes_to_rgb(header, planes, plane_w, max_h, max_v)`。baseline 走了和 progressive 一样的路——每个分量先铺一张整幅平面（行跨距按 8 对齐），解码结束后统一上采样 + YCbCr→RGB；逐 MCU 的 `jpeg_write_mcu_pixels` 删除（它的近邻取样跨不出块边界，做不了三角滤波）。

### Fixed

- 非上采样分量（如 4:4:4 的 Y）返回时必须携带**真实行跨距**而不是有效宽：137×93 这类宽度非 8 倍数的图，块对齐让 stride=144、有效宽=137，取错会把整幅错位（实测 mean 差 29.89、max 254）。修后回到 5.19。

### Verified

- **解码器与 libjpeg 逐像素对齐**：`g07_jpeg_photo_1280x720`（4:2:0 彩色）对比 Pillow 解码 **mean 0.48 / max 1**（改前 mean 7.66 / max 103）；`g08` 灰度 **0.00 / 0**；`g25` progressive 640×400 **0.49 / max 3**；`g26` progressive+restart 480×320 **0.52 / max 2**。残差只来自 IDCT 取整。
- 自编码自解码三向一致（Q85 4:2:0）：64×48 我们解 3.62 / Pillow 解 3.51；96×96 5.30 / 5.21；137×93 5.19 / 5.09（mean 差，对源图）。
- 新增 6 条白盒测试（`h2v1`/`h2v2` 逐点数值与公式核对、4×4 全表、平面恒定、斜坡行内单调、比例分派与 stride 回传），全量 native **7,443/7,443**。
- 顺带修：progressive 输出改走共享收尾后，`jpeg_progressive_output` 里重复的最近邻取样代码删除（约 60 行）。

## [0.1.31] - 2026-11-28

### Added

- **progressive 扫描脚本可配置 + spectral selection 分段（F-01 收尾）**：新增 `image.codec/codec/jpeg_progressive_script.mbt`。`JpegProgScan { comps, ss, se, ah, al }` 描述一条扫描；`encode_jpeg_progressive_420_scripted(img, quality, script)` 按脚本逐条发射，每条 AC 扫描走"两遍"（先计频自建优化表、再写位流），并以紧邻 SOS 的独立 DHT 段携带自己的表。
- 两个内置脚本：`jpeg_progressive_script_libjpeg()` = **10 段**，对齐 libjpeg `jpeg_simple_progression()`——DC 首扫 `Al=1` → Y 的 `Ss=1..5 Al=2` → Cr 全带 `Al=1` → Cb 全带 `Al=1` → Y 的 `Ss=6..63 Al=2` → DC 细化 → Y `Ah=2 Al=1` → Cr/Cb/Y 逐级细化（亮度最低位最后发）；`jpeg_progressive_script_eight()` = 等价 0.1.30 的 8 段，供对照与回归。
- 语义按 libjpeg `encode_mcu_AC_first` / `encode_mcu_AC_refine` 实现：首扫按 `|c|>>Al` 判零计 run；细化扫 `absv==1` 为新非零（发修正位）、`absv>1` 为旧非零（补发 `absv & 1` 位），EOB 取最后一个 `absv==1` 位置，ZRL 折叠条件 `r>15 && k<=eob`，块尾 `r>0 || BR>0` 计入 EOBRUN。
- CLI：`imgtool convert --jpeg-progressive-10scan`（必须配合 `--jpeg-progressive`，隐含 4:2:0）；`help_text` 与 `docs/cli.md` 同步。

### Fixed

- 新引擎最初只写 AC 表、漏写 DC 标准 DHT，导致自解码在 DC 首扫即报 `JPEG Huffman 解码失败`；改为 SOF2 之后一次性写入 DC 表 0/1 两张后，10 段、纯 DC 脚本、非 16 倍数尺寸全部回环通过。

### Verified

- 10 段与 8 段**解码像素逐字节一致**（64×48，两者量化系数相同，仅扫描组织不同）。
- 10 段实测**不更省**（多扫描各自的 DHT 段与 EOBRUN 重置）：1280×720 Q55 **52,860 B**（8 段 51,837，+2.0%）、Q80 113,762（113,637，+0.1%）；128×128 Q80 1,670（1,540，+8.4%）、Q90 2,063（1,952，+5.7%）。**结论：默认仍走 8 段**，10 段作为可配置脚本（对齐 libjpeg 的渐进层次与互操作）保留。
- 新增 5 条测试（10 段 SOS 参数 `(Ns,Ss,Se,Ah,Al)` 逐条核对、10 段 vs 8 段像素一致、10 段段头开销相对上界、137×93 非 16 倍数往返、纯 DC 脚本）+ 1 条 CLI 测试；全量 native **7,437/7,437**。
- 边界：解码侧 4:2:0 上采样仍是最近邻；`--jpeg-progressive-10scan` 目前只作用于 4:2:0（脚本引擎按 16×16 MCU 组织）。

## [0.1.30] - 2026-11-27

### Added

- **progressive 的 4:2:0 色度下采样（F-01 第四步）**：新增 `encode_jpeg_progressive_420(img, quality)`（`image.codec/codec/jpeg_progressive_encode_420.mbt`，门面 `walkzzz/image.codec/lib` 同步导出）。SOF2 分量表 Y `h=2 v=2`、Cb/Cr `h=1 v=1`，MCU 16×16、每 MCU 6 块；色度先做 2×2 盒式平均降到半分辨再 8×8 DCT 量化。扫描脚本与 4:4:4 版完全相同（8 条：DC 首扫 Al=1 → 3×AC 首扫 Al=1 → DC 细化 → 3×AC 细化），单分量 AC 扫描按各分量有效块网格推进、padding 块只出现在交错 DC 扫描，与解码器 `bw/bh` 口径逐条对齐。
- CLI：`imgtool convert --jpeg-progressive-420`（必须配合 `--jpeg-progressive`，单独给会报错）；`help_text` 与 `docs/cli.md` 同步。

### Verified

- 1280×720 照片 Q55：baseline 79,638 B → 4:4:4 **75,268 B（−5.5%）**、4:2:0 **51,837 B（−34.9%）**（比 4:4:4 再降 31.1%）。
- 128×128 渐变 Q80：baseline 3,120 B → 4:4:4 2,440 B、4:2:0 **1,540 B（−50.6%）**；Q90 为 1,952 / 2,952 B。
- 质量：4:2:0 Q55 PSNR **29.54 dB**（源图）；与 Pillow(libjpeg) 自己写的 4:2:0 progressive 解码逐像素 **mean 差 0.68、max 32**（差异来自上采样滤波：我们最近邻、libjpeg 三角）。
- 自解码回环：320×180 / 1280×720 / 512×512 纯色、137×93 与 17×9 非 16 倍数尺寸全部 `"ok":true`。
- 新增 6 条测试（SOF2 采样因子逐字节、8 条扫描参数、4:2:0 体积 < 4:4:4 且往返、137×93、奇偶小尺寸、CLI 正路与互斥），全量 native **7,432/7,432**；`moon check --deny-warn --target all` 0 警告。
- 边界：解码侧 4:2:0 上采样仍是最近邻（未做 libjpeg 三角滤波）；spectral selection 分段与扫描脚本可配置仍未做，见 `docs/roadmap.md` F-01。
## [0.1.29] - 2026-11-27

### Added

- **progressive successive approximation（F-01 第三步，`Ah>0`）**：`encode_jpeg_progressive` 从 4 条扫描扩到 **8 条**——DC 首扫（`Al=1`，交错 3 分量）→ 3 条 AC 首扫（`Ah=0 Al=1`，单分量）→ DC 细化（`Ah=1 Al=0`，交错）→ 3 条 AC 细化（`Ah=1 Al=0`）。新增 `codec/jpeg_progressive_refine.mbt`：`jpeg_prog_shift`（AC 按绝对值右移、向零取整，同 libjpeg）、`jpeg_progressive_ac_refine_scan`（对齐 libjpeg `encode_mcu_AC_refine` 的修正位发射），以及 `jpeg_prog_emit_sym`/`emit_bit`/`emit_value`（靠 `freq.length() > 0` 切换"计频"/"写位"，保证统计与位流严格同构）。
- **细化用的两张优化 AC 表**：`0x12`（亮度）/`0x13`（色度），按 AC 细化符号频次自建，DHT 由 4 张增到 6 张。

### Fixed

- **修正位缓冲必须两个**：libjpeg 用 `BE`（跨块累积，随 EOBRUN 一起发出）与 `BR`（本块新增，跟随 ZRL 或 `(r<<4)|1` 符号之后发出）两个缓冲；上一版合并成一个数组，ZRL 分支把修正位提前/错位写出，320×180 与 128×128 Q90 自解码报 `JPEG 数据意外结束`。拆成双缓冲后全部样本通过。

### Verified

- 1280×720 照片 Q55：baseline 79,638 B → progressive **75,268 B（−5.49%）**；128×128 渐变 Q80：3,120 → 2,440 B（−21.79%）；512×512 纯色 < 8 KB。
- 与 baseline 解码**逐像素相同**（两级补齐后量化系数与单遍完全一致，max |Δ|=0）；Pillow 识别 `progressive=1`。
- 自解码回环：320×180 / 1280×720 / 512×512 纯色、渐变 Q90/70/40 全部 `"ok":true`。
- 测试：codec 696 条（新增 2 条：8 条扫描的 `(Ss,Se,Ah,Al)` 逐条核对、与 baseline 逐像素一致；硬边内容细化往返），全量 native **7,427/7,427**；`moon check --deny-warn --target all` 0 警告。
- **体积权衡**：比 0.1.28 的 4 扫描版大（−5.49% 对 −8.08%），代价是多 4 条扫描头 + 每条非零系数多 1 位修正位，换来真正的两级渐进显示（先粗后细）；仍小于 baseline。
## [0.1.28] - 2026-11-27

### Added

- **progressive 编码的体积收口（F-01 第二步）**：`encode_jpeg_progressive` 的 AC 首扫加 **EOBRUN 合并**——连续整块全零的块累计成一个 `(rrrr=nbits, ssss=0)` 符号 + nbits 位计数，上限 1023 块（`PROGRESSIVE_MAX_EOBRUN`），块尾残余零仍按单块 EOB 立即收尾（避免解码端把合并量错记到下一块）。
- **按频次自建 AC 霍夫曼表**：新增 `jpeg_progressive_ac_freq`（与写码分支逐一对齐地统计 257 项符号频次）与 `jpeg_gen_optimal_table`（移植 libjpeg `jpeg_gen_optimal_table`：哨兵、双最小合并、K.2 超 16 位折半重分配）。标准 K.3/K.5 AC 表既没有 0x10–0x90 的 EOBn 符号，Kraft 余量也只剩约一个 16 位槽位，只能自建；DHT 段随之改为「DC 标准表 + 两张优化 AC 表」。

### Fixed

- **EOBRUN 查表下标写错**：`jpeg_emit_eobrun` 曾用 `enc.codes[nbits]`（符号值 nbits，落在普通 AC 符号区）取码字，`lengths=0` 导致一个位都没写、位流缺数据；改为 `nbits << 4`。这是本轮"自身解码报 `JPEG 数据意外结束` 而 Pillow 能解"的根因。
- **块尾 EOB 不应进入合并累计**：把块尾残余零也计入 EOBRUN 时，emit 落在下一个非全零块里，解码端会按「块首 eobrun>0 即整块跳过」把这一个块吃掉，整条扫描从此错位。现在只有整块全零参与合并，块尾独立写 EOB。

### Verified

- 1280×720 照片 Q55：baseline 79,638 B → progressive **73,206 B（−8.08%）**；与 baseline 解码**逐像素相同**（max |Δ|=0、mean 0.000）。
- 128×128 渐变 Q80：3,120 → 2,368 B（−24%）；512×512 纯色 < 4 KB，四张 DHT 表 Kraft ≤ 1。
- 自身解码回环通过（512×512/1280×720/320×180 缩放照片/256·512 纯色），Pillow 识别 `progressive=1`、4 条 SOS。
- 新增 3 条测试（EOBRUN 大值纯色往返、体积 < baseline、DHT 表自洽黑盒校验），全量 native **7,425/7,425** 全绿。
- 边界见 `docs/known-gaps.md` GAP-56（已闭环，剩余 `Ah>0` 细化 / spectral 分段 / 4:2:0 转入 roadmap F-01 后续），`docs/roadmap.md` F-01 标 `✅`。

## [0.1.27] - 2026-11-27

### Added

- **progressive JPEG 编码（F-01 第一步）**：新增 `image.codec/codec/jpeg_progressive_encode.mbt` 的 `encode_jpeg_progressive(img, quality)`，门面 `walkzzz/image.codec/lib` 同步导出。输出最简合法 progressive 位流：DQT(2) + SOF2 + DHT(4) + 4 条 SOS——扫描 1 为 DC 首扫（交错 Y/Cb/Cr，Ss=0 Se=0），扫描 2–4 为各分量单分量 AC 首扫（Ss=1 Se=63）。4:4:4 采样，无 successive 细化、无 EOBRUN 合并（逐块写 EOB/ZRL）。先整幅量化系数缓存（之字形序，便于 AC 扫描顺 k 直读），像素上限 200 万，超限抛 `EncodeFailed`。
- CLI：`imgtool convert --jpeg-progressive`（与 `--best` 互斥；仅 JPEG 输出可用）。`help_text` 与 `docs/cli.md` 同步。

### Verified

- 1280×720 照片 Q55：progressive 58,115 B vs baseline 58,084 B（+31 B，4 条扫描头与逐块 EOB 的开销）。
- Pillow 识别 `progressive=1`、3 层扫描；自身解码与 Pillow 逐像素 max |Δ|=1 / mean 0.48。
- 新增 `jpeg_progressive_encode_test.mbt` 8 条（SOF2 且无 SOF0、SOS 计数、64×64 / 17×13 非 8 倍数 / 灰度 / 1×1 往返、超限抛错、体积 ≤ baseline×1.5）；全量 native **7,423/7,423** 全绿；覆盖率复测 38,562/42,814 = 90.07%。
- 边界见 `docs/known-gaps.md` GAP-56（不做 EOBRUN / Ah>0 / 4:2:0），`docs/roadmap.md` F-01 标 `⚠️` 第一步已落地。

## [0.1.26] - 2026-11-27

### Added

- **JPEG progressive（SOF2）解码（GAP-1，闭环）**：新增 `image.codec/codec/jpeg_progressive.mbt`，把原来只走 baseline 单扫描的解码路径扩成「多扫描系数累积」。解析层 `JpegHeader` 增 `progressive : Bool` 与 `scans : Array[JpegScanSpec]`；`JpegScanSpec` 承载 ns / 分量索引 / 该扫描时刻的 DC、AC 表快照 / `ss`、`se`、`ah`、`al` / 熵区间，并新增 `jpeg_skip_entropy_to_marker`（跳过 0xFF00 与 RSTn，取下一个真 marker）；`0xC2` 与 `0xE0` 同布局解析，SOS 在 progressive 时压入扫描并顺序继续，不再 `break`。扫描类型覆盖 DC 首扫、DC 细化、AC 首扫、AC 细化四类，含跨块 EOB run。
- 公开面不变：`decode_jpeg` / `decode_jpeg_pure` 按 `header.progressive` 自动分流，调用方无需改代码。

### Fixed

- **跨扫描 Huffman 表被「最后一次定义」覆盖**：编码器在每条扫描前重定义同号表（该样本 13 个 DHT 段、同一 ac0 反复改写），只保留最终版本会让早期扫描用错表——位消耗形状正确但解出的 RD 值全错。改为 SOS 解析时按分量快照 `huff_dc[td]` / `huff_ac[ta]` 存入 `JpegScanSpec.dc_tabs` / `ac_tabs`，解码统一走扫描内表。
- **分量块网格不能由 MCU 网格乘采样因子**：原 `bw = mcus_x * h_i` 让 32×24 的 Y 得 4×4=16 块（实际 3 块行）。改为 `ceil(w·h_i/(8·max_h))`、`ceil(h·v_i/(8·max_v))`；系数缓冲仍按 MCU 网格容量 `stride_x = mcus_x·h_i` 分配，因为交错扫描把越界的 padding 整块也编入码流，交错分支不裁剪、非交错分支才按分量块光栅序推进。
- **AC 细化把「先读码」写成「先修正」**：libjpeg 的 `decode_mcu_AC_refine` 每块先解一个 Huffman 码，已非零系数的修正位只在「跳过零位」途中读取；旧实现一进块就对 `k=ss` 处的非零系数读修正位，整条扫描位流从第一块起偏移一位，表现为「部分块系数错位 7~13、EOB run 计数 +1」。改为严格按 libjpeg 结构：码 → run 推进 → 途中修正 → 写新系数。
- **细化扫描 ZRL 少跳一个零位**：libjpeg 的 ZRL 由内层跳 15 个零加外层 `for` 自增合计 16，旧实现内层跳完 15 个零后不前进，累计只跳 15 位，后续新系数普遍前移 1 位（实测 4 块出现 49↔56、7↔14 的成对错位）。改为内层结束后统一 `k += 1`。
- **EOB run 块首与细化位累加**：块首 `eobrun > 0` 时整块只做修正、不读任何 run/size；修正位累加要求 `(v & p1) == 0`（同 libjpeg 口径，避免同一位面重复加）。

### Verified

- **逐块系数与同图案 baseline 解码对照**（Pillow quality=75 同图案双份样本，量化表完全相同，故两条路径的系数应逐字节一致）：
  - 48×32 灰度（548 B / 520 B，6 条扫描）：24/24 块 64 系数全等
  - 96×72 灰度（907 B / 828 B）：全等
  - 32×24 彩色（887 B / 809 B，10 条扫描）：Y 12 块 + Cb 4 块 + Cr 4 块共 20/20 全等（baseline 侧另有 4 个 padding 块不进输出）
  - 160×120 彩色（2030 B / 1800 B）：全等
- **像素级对照**：灰度 max |Δ| = 1（48×32 mean 0.008、96×72 mean 0.019），与 baseline 自身对 Pillow 的精度同级；彩色 progressive 输出与 baseline 解码**逐字节相同**（max 0），两者与 Pillow 的差异来自 4:2:0 色度最近邻上采样，属 baseline 既有行为、非 progressive 缺陷。
- 新增 `jpeg_progressive_test.mbt` 3 条：6 扫描 48×32 灰度样本的尺寸/通道、8 个采样点像素（±1 LSB）、截断熵数据抛 `DecodeFailed` 而非 panic。
- `moon test --target native image.codec/codec` 684/684 全绿；全量 native **7,415/7,415** 全绿（含本次新增 3 条）；覆盖率复测 38,352/42,611 = 90.00%（门槛 90%，`check_coverage.mjs` ok）。

## [0.1.25] - 2026-11-27

### Added

- **QR 生成器扩到多版本（GAP-48，闭环）**：`render_qr` 此前固定 21×21 矩阵、单块 RS，超过 17 字节（UTF-8）只能报错。生成侧重写为参数化：版本表按 ISO/IEC 18004 表 9 的 L 级单块行取 v1–v5（数据/纠错码字 19/7、34/10、55/15、80/20、108/26，字节上限 17/32/53/78/106），`qr_fits` 按载荷长度选最小版本；矩阵构造参数化到 size/finder/timing/dark/alignment（v2 起右下 `(size-7, size-7)` 5×5 环），格式信息两副本按 `size` 定位。公开面新增 `qr_modules` / `qr_matrix_size` / `qr_version_for` / `qr_max_bytes` / `qr_fits`，`qr_v1_max_bytes` 与 `qr_fits_v1` 保留历史语义。playground 的 `img_qr_png_hex` / `img_qr_filter_png_hex` / `img_qr_max_bytes` 切到新守卫，页面提示改为「自动选最小版本（1–5-L）：上限 106 字节」。

### Fixed

- **QR 解码器把整行/整列 8 当格式信息（GAP-54）**：`is_function_module` 原写 `row == 8 || col == 8` 一律返回 true，而格式信息实际只占行 8 的左段 8 位、列 8 的上段 7 位与第二副本（行 8 右段 / 列 8 下段）；中间的 9..size-9 属数据区。v1 文本短（≤15 字符）时错位落在填充段未暴露，v2 的 30 字节用例直接解出乱码。改为「行 8 仅 col ≤ 8 或 col ≥ size-8、列 8 仅 row ≤ 8 或 row ≥ size-7」，并补 `qr_alignment_centers` 的 5×5 判定（v2–v10 中心表），否则对齐图案会被当数据位。
- **QR 区域定位改用「左上角 finder + 版本边长 × 模块尺寸」（GAP-55）**：旧逻辑取三 finder 的外接框当 ROI；v2 起数据区图案会被检测器误报为第三个 finder（实测应位于 x=88 的右上图案被检出在 x=62、s=30），外接框宽度少 6 模块，采样列中心整体压缩，格式位读成 mask 3。改为取 `x+y` 最小者为原点、`origin.size / 7` 取整为模块尺寸、ROI 边长 = `qr_size × module_size`；v2 采样矩阵与生成矩阵逐模块比对 0 差异。

### Verified

- `image.core/testgen` 新增 4 条（版本边界 17/18/32/33/53/54/78/79/106、v2 alignment 5×5、dark module 随版本右移、timing 隔一取黑）；`image.codec/barcode` 新增 v1–v5 往返（10/30/50/70/100 字节），同步改写 `qr_wbtest` 的 `is_function_module` 断言（行/列 8 中间段改为 false，补 v2 alignment 用例）
- native 7,412 / 7,412 全绿
- **第三方解码器交叉验证**：v1–v5 矩阵按 8 px/模块 + 4 模块静区渲染为 PNG，交 jsQR 1.4.0 解码，5/5 文本与 `version` 全部一致（10/30/50/70/100 字节）；自解码与第三方实现在版本判定上互证

## [0.1.24] - 2026-11-27

### Fixed

- **TGA 描述符位错（GAP-42）**：规范是 bit5(0x20)=top-down、bit4(0x10)=right-to-left；旧编码器写 `0x30`（两位置位、自相矛盾），旧解码器把 `& 0x10` 当 top-down。后果是双向错：本库产出的 TGA 在标准阅读器里水平镜像，标准 top-down 文件被当成 bottom-up 上下翻转。编码器改按通道数定位深（1/2/3 → 24-bit、4 → 32-bit BGRA，描述符 `0x20` / `0x28`）并写出 alpha（此前 4 通道只写 3 字节/像素）；解码器改按 bit5 判 top-down、bit4 置位时逐行镜像；`tga_decode_test.mbt` 里 3 处把 `0x10` 注释成「top-down」的构造同步纠正。
- **TIFF 编码越界崩溃（GAP-43）**：`encode_tiff_pure` 只校验 channels，之后按 `width*height*channels` 直接索引像素；数据短于声明尺寸时越界 trap（native `0xC0000409`，用户数据即可触发）。改为先校验宽高 > 0 与 `data.length() == width*height*channels`，不符抛 `EncodeFailed`。
- **超像素分割除零 / 死循环（GAP-44）**：`num_superpixels = 0` 除零；`num > total` 时 `step` 取整为 0 → `w / step` panic 且 `cx += 0` 死循环；另一条死代码同样除零。改为 `num <= 0` 抛 `DecodeFailed`、超量夹到像素总数、`step` 下限 1、删死代码；并按网格兜底 `labels` 的 -1 空洞。
- **Code128 Stop 符不符规范（GAP-45）**：码表 108 行里 105–107 位置混装（`[105]` 实为 Start A、`[106]` 为 Start B、`[107]` 才是 Start C），真实 Stop（码字 106）是 7 段 13 模块 `[2,3,3,1,1,1,2]`，6 段表装不下，旧实现用伪模式 `[2,1,1,2,2,3]` 冒充再补 2 个模块——生成物在标准扫码器不可读，自解码因同源反而「通过」。表截为 0–105（106 行），新增 `code128_stop_pattern`；解码器先匹配 7 段 Stop 再匹配码字；生成器直接渲染真 Stop。
- **GLCM 熵是占位公式（GAP-46）**：原 `entropy -= p * p * 0.1` 结果恒 ≤ 0，与「熵」语义相反。改为真香农熵 `-Σ p·log2(p)`（`@math.log2`，`style_transfer` 包 `moon.pkg` 增 `moonbitlang/core/math`）。
- **S16/S17 遗留：6 个包脱离版本列车（GAP-49）**：`image.doc/media/commerce/pro` 停在 `0.1.20`、依赖钉同停；`npm/package.json` 与 `bindings/dart/pubspec.yaml` 停在 `0.1.23`。`check_version.mjs` / `bump_version.mjs` 的模块名单都只有 7 项，注释却写「共 11 个」，四个 patch 的漂移无人拦。两脚本扩到 11 个 `moon.mod` + 37 处钉 + npm + Dart，门禁由 16 项升至 22 项；六个文件一次性对齐 `0.1.24`。
- **两条绑定通道的元信息面不对称（GAP-52）**：JS `info().channels` 恒为 `0`（`abi_info` 只读头部，wasm 侧写死 0），会被当成单通道灰度图——改为 `null` 并加断言；Dart 的 `resize`/`convert` 吞掉 CLI 回执的宽高与格式，新增 `ImageMeta` + `convertMeta` / `resizeMeta`（复用同一次进程的 JSON）；CLI `resize` 回执补 `channels`；`docs/bindings.md` 的 JS 示例从位置参数改回 options 写法。自测 JS 15 → 16、Dart 8 → 10。
- **Dart 绑定两条错误路径被自己吃掉（GAP-50）**：`_call` 的 `stderr.trim().split('\n').first` 在 stderr 为空时抛 `StateError`，把真实错误码换成无意义异常；`_ext` 表多列 7 个只读格式，导致 `convert(format: 'tiff')` 先 spawn 一次进程再失败。改为 `_ext` 只留 CLI `is_writable` 的 8 个、空 stderr 走「退出码 N」文案；自测 6 → 8 项。

- **VP8 解码拒绝奇数宽高（GAP-17，闭环）**：色度平面按 `w / 2 × (h / 2)` 向下取整分配，奇数宽高必然越界，旧实现因此加偶数守卫直接抛 `DecodeFailed`——比编码器（UV 已 ceil）窄一档，自编码 1x1 / 3x3 能出不能进。解码器关键帧（`decode_vp8_frame`）与 inter（`decode_vp8_inter_frame`）两条路径的 UV 平面全部改 `ceil(w/2) × ceil(h/2)`：平面分配、YUV→RGB 采样、帧内 UV 预测写回、inter UV 预测、参考帧 `uv_size` 与 `refs.update` 拷贝、环路滤波 UV 边界共 13 处尺寸/索引，两处偶数守卫删除；`vp8_frame_wbtest` 的奇数用例由「15×16 期望 `DecodeFailed`」改为 15×13 断言解出（宽 15 / 高 13 / 3 通道 / `15*13*3` 字节）。

### Added

- **S20 基准集扩容（golden 20 → 24、malformed 6 → 8）**：补的是 8-bit 之外没有实物的解码路径——`g21` PNM 灰度 P5（与 `g06` 的 P6 分属两种解析）、`g22` TGA 32-bit BGRA + 描述符 `0x28`（GAP-42 修后的分支）、`g23` WebP lossy **奇数 33×33**（VP8 解码 UV ceil 的端到端样本，反向验证 GAP-17）、`g24` QOI 四通道（此前只覆盖 RGB）；畸形侧此前只有 PNG/BMP/JPEG，`m7` WebP RIFF 声明 `0x7FFFFFF0` 与 `m8` TIFF IFD 偏移越界补上两个容器的越界回归。总量 1,209,836 B → **1,453,371 B**（上限 1,638,400 B，余量 11.3%）；`check_benchmarks.mjs` 条数契约 20/6 → 24/8，`manifest.json` 重封签；实测 `--update` 与默认校验均 `ok:true, failed:0`；`samples_wbtest` 追加 g23 固化为 756 B 且头为 `RIFF`/`VP8 ` 的断言，native 由 7,406 → **7,407 全绿**。重生成同时暴露 `g11` 滞后：TGA 描述符仍是 GAP-42 修复前的 `0x30`（应为 `0x20`，全文件 1 字节差）——封签只校验「磁盘 ↔ manifest」，不校验「磁盘 ↔ 当前生成器」（记 GAP-53），已重生成并重封签。
- **9 条回归测试**：`image.codec/codec/s22_probe_test.mbt` 转为正式回归（TGA 4 通道逐字节往返、24-bit 描述符 `0x20`、0x20 不翻转、0x00 翻转、0x30 水平镜像、TIFF 短数据抛错）；超像素 8×8 + `num = 0 / 100` 双路径；Code128 码表形状（每条 6 段 11 模块、Stop 7 段 13 模块）与渲染总模块数 `11×n+13`。native 由 7,395 → **7,404 全绿**。

### Changed

- 覆盖率真值随代码行数更新：**38,178/42,396 = 90.07%**（门槛仍 90，分母不排除任何文件）；`docs/coverage.json`、`AGENTS.md`、`docs/known-gaps.md`、`docs/release.md` 与首页经 `sync_pages` 同步。
- 台账新增 GAP-42…46（五类缺陷闭环）与 GAP-47（CUR 3×2 往返复测通过，不再挂缺陷）；GAP-23 补注「当时的 Stop 是伪模式，见 GAP-45」。

### Notes

- 本版全部为缺陷修复 + 回归，无新增公开 API、无签名变更；`moon publish` 仍未执行。
- 明确不做（沿用既有口径）：VP8 lossy 编码结构性问题（改走 VP8L，见 `docs/webp-encoder.md`）、`moon prove` 形式化扩展、`imgtool sanitize` 复用 `quality_of` 等 S23 候选。

## [0.1.23] - 2026-11-27

- **二维码格式信息位序（S23）**：`qr_format_bits` 的 BCH(15,5) 长除法漏检 bit10，L/mask0 得 `0x7412`（应 `0x77C4`）；副本 1 按 LSB-first 铺位置、副本 2 两段各自反向。三处叠加使 jsQR / zxing 一致拒扫（ChecksumException）。编码器改 MSB-first + 标准副本 2 布局 + 正确长除法；解码器 `read_qr_format_info` 同步改为 `1 << (14 - i)`，自解码往返恢复。
- **二维码容量与静区（S23）**：v1-L 上限 17 字节，旧实现超长静默截断、空串仍出图。`qr_fits_v1` 守卫 + `img_qr_max_bytes` 导出，页面按「请输入文本」/「超出 N 字节」分别报错并清空旧图；静区由 2 夹到 4（ISO 18004）。

### Added

- **`docs/migration.md`（S21）**：迁到 0.1.23 只需 3 处改动——①模块名与安装命令（6 → 11 个模块）②import 的包路径与别名 ③7 条弃用 API 换成 `_enhanced` / lossless。附 15 行迁移前后对照与「不用改的部分」（公开签名 / 错误模型 / CLI JSON / npm 导出面）。
- **`docs/deprecation.md`（S21）**：标注规则（必须有替换目标 + doc 说明 + 跨包 `skip_current_package`）、保留窗口（标注后至少 2 个 patch，`0.1.x` 内不移除）、当前 7 条清单（符号 / 包 / 替换目标 / 理由 / 起始版本）。
- **`scripts/check_deprecations.mjs` + B12 门禁**：代码里的 `#deprecated` ⇄ 弃用表双向比对（符号、所属包、从文案抽出的替换目标），漏登记、已移除未删行、替换目标不一致都会红灯。`check_docs` 由 11 项增到 **12 项**。
- **`docs/release.md` §九**：S21 收口核对清单——11 环发布顺序、13 条门禁逐条命令、发布后 30 分钟上手验收。
- **`docs/ci-cd.md`（S21 收口）**：CI/CD 与 Pages 的唯一说明书——8 个作业、B1–B13 门禁逐条对照、覆盖率单一真值、Pages 发布机制与本地等价命令、4 条已知限制。
- **`.github/workflows/pages.yml`**：Pages 构建 + 部署（artifact 方式，产物=`docs/`）。首次运行借 `configure-pages@v5` 的 `enablement: true` 自动开启 Pages。
- **`scripts/sync_pages.mjs` + `docs/coverage.json`**：首页数字不再手写。覆盖率先固化为 `coverage@1`（38,102 / 42,301 = 90.07%，threshold 90）；`sync_pages` 从 `moon.mod` + README 徽章 + 该 JSON 拉数，按 12 个具名槽位改写 `docs/index.html`，`--check` 进 CI；`bump_version` 末尾自动调用。
- **`scripts/check_links.mjs` + B13 门禁**：55 个 md / 126 条相对链接可达、`docs/*.md` 都在 README 表里、10 个子模块都有 README。`check_docs` 增到 **13 项**。
- **`scripts/check_release_ready.mjs`（S21 收口一条命令）**：串跑 15 项门禁（版本 / B1–B13 / 三个 `--check` 生成器 / 导入 / 弃用 / 链接 / 首页数字 / npm 15 / Dart 6 / fmt / check / test 7395 / pages 49），`--skip-slow` 只跑快的 12 项，`--json` 机读；任一条失败即退出码 1 并打印尾部输出。
- **B14 门禁 + 一处真实污染修复**：`image.vision/fieldimg/field_bind_test.mbt` 里有 5 个字面 `\x00`（控制字符直接写进源码），git 因此把该文件判成二进制——`git diff` / `blame` / 行级审查全部失灵，也是远程 `Format check` 反复红的一个盲区。已改成转义写法（`b'\x00'`），fieldimg 包 105 测试复跑全绿；并新增 `check_docs` **B14**：扫描 1,231 个 `.mbt/.md/.mjs/.yml/.json` 等文本文件，出现 NUL/控制字符即红。`check_docs` 由 13 项增到 **14 项**。
- **CI 真实转绿（2026-11-27）**：连续 4 次远程跑定位并修掉 3 个只在 Linux runner 暴露的问题——① 各作业缺 `moon update`（registry index 缺失，10 个作业同时红）② `imgtool` 产物在 Linux 也叫 `imgtool.exe`，脚本按 `process.platform` 猜名导致基准门禁与 Dart 自测红（抽出 `scripts/imgtool_path.mjs`）③ `npm/image.wasm` 是构建产物不入库，bindings 作业补 `build_npm_wasm.mjs --no-test`。最终 run `45869479035` 10/10 success。
- **GitHub Pages 上线**：`gh api -X POST .../pages -f build_type=workflow` 首次建站（`configure-pages` 的 `enablement` 用 GITHUB_TOKEN 建不了），`https://walkzzz.github.io/image.mbt/` 实测 200、playground.js 267,318 B；README 双语各加 CI / Pages 徽章。

- **2 条 QR 回归**：两份格式信息副本逐位等于 `111011111000100`；17 字节可编码 / 18 字节拒绝。native 7,404 → **7,406 全绿**。

### Changed

- README / README.en 文档表新增 `migration` 与 `deprecation` 两行；roadmap S21 标 ✅ 并写入验收证据。
- 绑定版本跟随库版本：`npm/package.json` 与 `bindings/dart/pubspec.yaml` 同步到 0.1.23（仍未对外发布）。
- **CI 门禁补全 + Pages 门禁**：`quality` 作业新增 `check_version` / `check_pkg_imports` / `sync_pages --check` / `check_pages`；`coverage` 门槛随实测从 80.5 提到 **90**；顶层最小权限 `contents: read` + 分支并发取消。
- **版本治理扩面**：`check_version` 由 14 处增到 **16 处**（新增 `playground/playground.mbt` 的 `img_version` 与 `docs/index.html` 品牌版本）；`bump_version` 同步改写这两处并尾调 `sync_pages`。

- 覆盖率随 `qr_format_bits` 重写更新为 **38,127/42,342 = 90.08%**；展示页经 `sync_pages` 同步为 0.1.24 / 7,406 / 90.08% / 82 包，并补齐汉堡导航 + `aria-live` + `og:image`/canonical + 触摸目标 ≥24px。
### Notes

- 本版是 0.1.x 收口版：只做文档与门禁收口，不改任何运行时行为，`moon test --target native` 仍 7,395 全绿。
- `moon publish` 未执行；11 环发布与 npm 发布需明确授权后另起一轮。

## [0.1.22] - 2026-11-27

### Added

- **语言绑定（S17）**：两条通道、同一份实现。
  - JS：`npm/` 走 `--target wasm`（线性内存 + `abi_*` 导出），`node npm/test.mjs` 15/15；包版本随库对齐到 0.1.22。
  - Dart：新增 `bindings/dart/`（`image_mbt.dart` + `tool/selftest.dart`），以 `imgtool` 进程为 ABI，自测 6/6，覆盖 `decode → resize → encode`。
- `scripts/check_dart_binding.mjs`：自动构建 release imgtool 后跑 Dart 自测（`--no-build` 可复用产物，`dart` 缺失时以退出码 2 跳过）。
- `docs/bindings.md`：通道选型表（FFI / `package:wasm` / 进程三条候选的实测结论）、Dart API、自测与发布口径；README 双语同步新增小节与文档行。

### Notes

- Dart 不载 wasm 的原因：MoonBit native 不产出静态/动态库；`package:wasm`（0.1.0+1）已废弃且需 Rust + MSVC `link.exe` 现编 Wasmer；Dart VM 无内置 WebAssembly 运行时。
- 绑定不重写任何编解码：Dart 侧只搬字节并解析 CLI 的单行 JSON。

## [0.1.21] - 2026-11-26

### Changed

- **场景包收敛为 4 个入口（S16）**：新增 4 个场景模块 `image.doc` / `image.media` /
  `image.commerce` / `image.pro`，每个模块一个入口包，用 `pub using` 同签名再导出原子包 API。
  `photo` 场景由既有 `image.photography` 承担（不新增 `image.photo`），其余原子包并入 `image.pro`。
  **模块数 7 → 11（不是 15）**，发布链随之 11 环。
- `docs/scenes.json` 是归属真值（场景 → 包列表 + 模块依赖）；`scripts/gen_scenes.mjs` 从
  `pkg.generated.mbti` 生成入口包（`moon.pkg` 的 import 列表 + `<scene>_scene.mbt` 的
  `pub using @pkg {…}`），支持 `--check` 防漂移。生成器**跳过 `#deprecated` 符号**
  （否则 `--deny-warn` 直接失败），跨包同名符号按 JSON 顺序先到先得并写入冲突清单，不静默丢失。
- 再导出规模：doc 504 符号 / media 313 / commerce 257 / pro 1,462；库体公开面
  **78 包 3,890 fn → 82 包 5,847 fn**（`docs/api_index.md` 含 playground 为 83 包 5,851 fn）。
- `scripts/check_version.mjs` 的模块清单 7 → 11（含 4 个场景模块），版本统一 `0.1.21`。
- `docs/scenes.md`：四个场景入口的适用面、包归属、冲突与弃用符号口径、发布链 11 环顺序。

### Notes

- 场景模块只是**入口**，不复制实现、不改测试归属；下游既可以 `moon add walkzzz/image.doc`
  一次拿全场景 API，也可以继续只依赖某个原子模块（细粒度不变）。
## [0.1.20] - 2026-11-26

### Added

- **公开基准集（S20）**：`benchmarks/gen/`（MoonBit 包）用自有代码合成 **20 张 golden**
  （13 种可编码格式）+ **6 个畸形样本**（数据流损坏 / chunk 长度越界 / 声明尺寸炸弹 /
  APNG 帧数声明 / BMP 非法枚举 / JPEG 元数据段截断）；零第三方素材，总体积 1.2 MB。
- `scripts/check_benchmarks.mjs`：六条契约校验（条数 / 命名与真实尺寸 / 体积上限 / sha256 封签 /
  magic 嗅探与 `imgtool` 报告一致 / 行为：golden 必须 `ok:true`，malformed 必须 `exit≠0 + ok:false`、
  5 秒内、无 `PanicError`）；`--update` 用于重新封签 `benchmarks/manifest.json`。
- `benchmarks/COPYRIGHT.md`：版权自查清单（逐项排除照片 / 字体 / 图标 / EXIF 个人信息）+ 新增样本四条准入规则。
- `docs/benchmarks.md`：样本清单、命令与判定链。
- CI 新增基准集门禁步骤（`moon build --release cmd/imgtool` + `node scripts/check_benchmarks.mjs`）。

### Fixed

- **PNG 家族 chunk 长度整数回绕 → panic**（基准集 m2 实测 `0xC0000409`）：`png_decode` /
  `png_decode_16` / `apng_codec` / `apng_extended` / `region_decode` 改为溢出安全比较
  `chunk_len > len - pos`，畸形输入现在返回 `decode/decode_failed` JSON 错误。
- **`imgtool` 把 HDR/PSD 报成 `unknown`**：`format_name` 补 `Hdr` / `Psd` 分支，默认臂改为
  `@types.ImageFormat::..`，漏分支会在 `--deny-warn` 下直接编译失败。
- **TGA 无法自动分派**：`@lib.detect_format` 末位接入 `@codec.is_tga_format`（扩展覆盖
  1/2/3/9/10/11 图像类型与 8/15/16/24/32 bpp、宽高非零、调色板头一致性），`imgtool convert` 可直通 TGA。
- **基准集生成器可测化**：`benchmarks/gen` 拆为纯构建器 `samples.mbt`（返回 `(文件名, 字节)` 列表）
  与写盘 `main.mbt`，新增白盒 `samples_wbtest.mbt`（条数/命名/逐字节确定性/`add` 错误臂/畸形样本魔数）。
  生成器不再是 0 覆盖死重，全库覆盖率复测 **38,102/42,301 = 90.07%**（7,391 测试，四目标全绿）。
- **覆盖率口径修正**：README / `docs/known-gaps.md` / `docs/architecture.md` / `AGENTS.md` 的
  测试数与覆盖率统一为 **7,391 / 90.07%**，`docs/mutation.md` 记录 89.26% → 90.07% 的处置过程。
- **同型整数回绕收口（GAP-35）**：`avif_decode` / `avif_extended` / `heif_decode` / `heif_extended` /
  `icns_codec` / `icns_extended` / `jpegxl_extended` / `psd_decode` / `psd_extended` / `bmp_decode`
  共 10 处 `offset + size > len` 改为减法形式；新增白盒回归 `codec/bounds_overflow_wbtest.mbt`
  （声明长度 `0x7FFFFFF0` 的 ICNS / PSD / AVIF / HEIF / JPEG-XL 必须返回 `LoadError` 而非 panic）。

## [0.1.19] - 2026-11-26

### Added

- **能力表真值化（S19）**：`scripts/gen_capabilities.mjs` 从 `enum ImageFormat` 的 `.mbti` 变体清单 +
  `Codec for ImageFormat` 四个 impl 的实际分支（`format_name` / `can_decode` / `can_encode` / `is_lossless`）
  + 各包公开 API 计数，生成 `docs/capabilities.md`，并回填两份 README 的 `<!-- AUTO:formats:start -->` 区块。
- `docs/format_notes.json`：逐格式 zh/en 备注的唯一来源；枚举新增格式而未补备注时生成直接失败。
- `check_docs` 新增 **B10** 门禁：调用 `gen_capabilities --check`，README 与 `docs/capabilities.md`
  任一漂移即红灯（已做负向实测）。

### Changed

- README/README.en 的 18 行格式表从手写改为自动生成区块（解码/编码列来自 `Codec` trait，不再手抄）。
- 统计口径统一：库体 **78 包 / 3,890 pub fn / 718 公开类型**；`api_index.md` 保持 79 包 / 3,894（含 playground）。

## [0.1.18] - 2026-11-26

### Added

- **S18 覆盖率 90%（native 全量实测 37,740/41,894 = 90.08%）**：按 cobertura 行级缺口排行逐个收口，新增
  40+ 个针对性测试文件（OCR 字符集与符号模板、TIFF 压缩名/光度全表、区域解码 PNG、zlib 动态 Huffman、
  16-bit PNG 直读、积分图、光流、多边形填充、registration/retrieval 报告枚举、16f 色彩空间等）。
- `scripts/mutation_test.mjs` 12 点变异，11 killed / 1 survived（91.7%，M12 为纯文案变异预期存活），见 `docs/mutation.md`。

### Fixed

- `is_cur_format` / `is_ico_format` 只看前 4 字节，24/32-bit TGA 被误判为 CUR；现补「条目数 ≥1 且目录表装得下」。
- `codec_detect_format` 缺 TGA 分支；`ftyp` 的 `mif1` 品牌被写成 `mifs`（字节 0x73 应为 0x31），`mif1` 容器识别失败。
- 光标 / 标点归一化把 `String[i]` 的 `UInt16` 码元直接 `.to_string()`，产出 `"65"` 这类数字串；统一改走
  `UInt16 → Int → Char → String`（`smart_spacing_process` / `normalize_punctuation` / `ngram_create` / `ngram_score`）。
- `mp4/box.mbt` size==0 / size==1 分支早退不可达。

### Changed

- 覆盖率分母不做任何排除：90% 是在含 `wasm/abi.mbt`(89) + `wasm/api.mbt`(85) + `playground`(35) +
  `examples/quickstart`(37) 这些 native 不可覆盖文件的最严口径下取得。

## [0.1.17] - 2026-11-25

### Added

- **动画统一入口（S15）**：`image.codec/lib/animation.mbt`
  - `decode_animation(data) -> (Array[Image], Array[Int32])`：按魔数分派 GIF / APNG，返回帧与延迟（毫秒）。
  - `encode_apng(frames, delays)`：校验空帧 / 长度不一致后转调 `encode_apng_pure`。

### Verified

- 双帧 APNG（100ms / 200ms）编码 → 解码：帧数 2、延迟一致、尺寸与通道一致。
- GIF 单帧经 `decode_animation` 可读；静态 PNG 报 `DecodeFailed`；空帧与延迟长度不一致报 `EncodeFailed`。
- 测试数 6,847 → **6,851**；全库行覆盖 **34,477/41,868（82.3%）**；四目标全绿，`--deny-warn` 零警告。

## [0.1.16] - 2026-11-25

### Added

- **区域解码（S14）**：`decode_png_region / decode_bmp_region / decode_qoi_region`
  （`image.codec/codec/region_decode.mbt`），入口 `decode_region(data, x, y, w, h)`
  （`image.codec/lib/region.mbt`），按魔数自动分派 PNG / BMP / QOI。
  PNG 反滤波只保留上一行 + 当前行、输出按 tile 分配；BMP 无压缩按行直接寻址；
  QOI 顺序解码但区域外像素只推进状态不落内存。

### Verified

- 与"整图解码后裁切"逐字节一致：PNG RGB/RGBA/全图/1×1、BMP 24/32 上下行、QOI 3/4 通道。
- 错误路径：区域越界、零尺寸、负坐标、非支持格式（JPEG 魔数）各 1 项断言。
- 测试数 6,836 → **6,847**；全库行覆盖 **34,463/41,854（82.3%）**。
- 四目标 `moon test` 全绿；`moon check --deny-warn --target all` 零警告。

## [0.1.15] - 2026-11-25

### Added

- **16bit / float 覆盖收敛（S13）**：不新增算子，只补 16f 家族未覆盖分支。
  新增 18 组守卫/边界测试（`image.process/**/*_16f_guard_test.mbt` 17 个 +
  `seam_carving_16f_coverage_test.mbt`），测试数 6,726 → **6,836**。
- **`scripts/proto/gen_guard_tests.mjs`**：从源文件 `DecodeFailed` 消息反推守卫参数，
  自动为每个 pub fn 生成维度 / 通道 / 数据长度 / 标量下界四类探测调用，供后续 Sprint 复用。

### Verified

- 16f 家族行覆盖：4,727/5,505（85.87%）→ **5,018/5,505（91.15%）**。
- 全库行覆盖：**34,309/41,634（82.40%）**（`check_coverage.mjs` 门槛 80.5 通过）。
- 单文件：`seam_carving_16f` 65.4% → **96.2%**（补齐 `remove_vertical/horizontal_seam_16/_f` 四个未测 pub fn、
  放大 `insert_*` 路径、目标 ≤0 与 >2 倍错误分支）；`advanced_16f` 71.7% → 98.1%；`tonemap_16f` 72.1% → 88.2%。
- 四目标 `moon test` **6,836/6,836**；`moon check --deny-warn --target all` 零警告。

## [0.1.14] - 2026-11-25

### Added

- **npm 包 `@walkzzz/image-mbt`（S12）**：`npm/` 下 ESM 封装 + 随包 `image.wasm`，
  Node ≥18 直接 `import`，零原生依赖、零 install 脚本。
  API：`info / convert / convertMeta / resize / resizeMeta / formats`；输入 `Buffer/Uint8Array/ArrayBuffer`，
  输出 `Buffer`；错误抛 `Error` 并带 `code / hint`。
- **wasm MVP 字节 ABI**（`wasm/abi.mbt`）：`abi_alloc` 分配输入缓冲并导出 `memory`，
  `abi_info / abi_convert / abi_resize` 返回输出指针，`abi_last_len/ok/format/width/height/channels/error`
  读元信息与错误。`Bytes` 在 wasm32 上就是 i32 指针，Node 侧直接读写，**0 个 WebAssembly import**。
- **`scripts/build_npm_wasm.mjs`**：构建 → 拷 `npm/image.wasm` → gzip 体积校验（≤1.2 MiB）→
  校验导出/零 import → 同步 `package.json` 版本 → 跑 npm 自测，一条命令完成。
- **`npm/test.mjs`**：15 项自测（PPM→PNG/JPEG/WebP/QOI/BMP、`best` 选最小、元信息、
  cover/contain 缩放、错误码、空输入、1000×1000 触发内存增长）。

### Verified

- `image.wasm`：**248.3 KiB raw / 110.6 KiB gzip**，`WebAssembly.Module.imports` = 0；导出含 `memory` 与 12 个 ABI 函数。
- `node scripts/build_npm_wasm.mjs` → **15/15 passed**。
- Pillow 回读：PPM 4×3 → PNG 83 B、像素 `(0,7,14)` 一致；8×6 cover 缩放像素渐变正确。
- 反例：非图片输入抛 `decode/unsupported_format`，带中文 hint。

### Notes

- wasm-gc 导出路径不可用于 Node：字符串常量被编成 `"_"` 模块 460 条 `(ref extern)` 全局导入，
  JS 无法创建非空 externref 全局（`LinkError`）。npm 因此走 wasm MVP，详见 GAP-33。
- `npm` 暂不发布，`npm/image.wasm` 不提交，由 `prepack` 构建。

## [0.1.13] - 2026-11-25

### Added

- **CLI 扩到 8 个子命令**：`info / convert / resize / crop / filter / analyze / sanitize / bench`。
  `decode` / `encode` 保留为 `convert` 的同义别名，旧脚本不用改。
- **`convert --best`**：接 S10 的 `encode_best`（逐候选实编取最小）；`--max-bytes N` 接 `encode_best_limited`，
  超限报 `budget/limit_bytes`。`--best` 与显式 `--format` 互斥（避免"说要 PNG 又偷偷换格式"）。
- **`filter`**：box / gaussian / sharpen / median / bilateral / nlm 六种算子，
  参数 `--radius / --sigma / --amount / --ksize / --sigma-color / --patch / --search / --h`。
- **`bench`**：解码、逐格式编码、可选缩放的每轮均值（微秒），`--iters` 限 1-1000。
- **`--dry-run`**：convert / resize / crop / filter / sanitize 统一支持——完整解码、处理、编码，
  返回体积与格式但**不落盘**，便于脚本先算预算。
- **stdin / stdout 管道**：路径写 `-` 即 stdin 或 stdout（与 ImageMagick/ffmpeg 同约定），
  此时 JSON 结果自动改走 stderr。底层由 `imgcli/stdio_stub.c` + `pipe.mbt` 提供（native；
  Windows 下把 stdio 切到二进制模式，否则 0x1A 会被当成文本 EOF）。

### Verified

- 320×240 PNG（Pillow 生成、三色块）：`convert --best` 得 WebP **404 B**，同图 PNG 为 2,386 B；
  `--best --max-bytes 100` 正确报 `budget/limit_bytes`。
- 管道：`imgtool convert - - --format png < sample.png > pipe.png`，Pillow 回读 320×240 RGB 与原图一致，JSON 落在 stderr。
- `--dry-run`：`sanitize ... --dry-run` 返回 `regions_redacted=1, wrote=false`，目标文件未被创建。
- `filter` 六个算子各跑一遍均成功；`bench` 在 320×240 上给出 decode ≈2.3 ms、qoi 编码 ≈0.23 ms（本机参考值，不作跨机基准）。
- 四目标 `moon test --target all`：**6726/6726 通过**（wasm / wasm-gc / js / native 各 6726，failed 0）。

## [0.1.12] - 2026-11-25

### Added

- **`best_format(img)`**：不编码的启发式选格（有透明 → `Webp`，否则 `Jpeg`）；`has_alpha(img)` 只认 4 通道且存在 alpha<255。
- **`candidates(img)`**：带透明 `[Webp, Png, Qoi]`，不透明 `[Jpeg, Webp, Qoi, Png]`。
- **`encode_best(img, quality)`**：逐候选实编取最小（失败跳过，全失败报 `ProcessFailed`）。
- **`encode_best_limited(img, quality, max_bytes)`**：最小仍超限报 `ImageError::Budget(LimitBytes)`，`max_bytes<=0` 视为不限。
- `EncodedImage{format, bytes}` 类型；门面包 `all` 再导出上述 5 个入口。
- `webp_vp8l_far_distance_test.mbt`：3 个回归用例——三色横条 128×192（palette + 距离 6160）、
  300 色行重复 128×192（原样 LZ77 + 距离 12288）、纵向渐变 256×192（predictor）。

### Fixed

- **WebP 无损编码的远距离反向引用写坏像素（真 bug）**：距离前缀此前复用长度前缀表（上限 4096），
  距离 > 4096 时 `vp8l_encode_length` 退化成 `ebits = -1`（实测 `dextra=6279 debits=-1`），
  写出的 extra 位非法——码流仍可被解析，但解码结果是别的颜色块。现改用 RFC 9649 §3.6.2.2.1 的
  40 项距离前缀（`vp8l_encode_distance`），并把 tokenizer 的匹配距离上限收到 1,048,000
  （保证 `d + 120 ≤ 1,048,576`）。128×192 三色横条此前 Pillow 解码错 12,288 像素，修复后 0 差异。

### Verified

- 12 类样本（256×192，quality 85）：PNG 默认合计 39,875 B → 最小格式合计 7,596 B，省 **80.95%**；
  其中 10 个 WebP 样本本库与 Pillow 双向解码逐像素一致（JPEG 样本为有损，不参与无损校验）。
- Pillow 12.3 交叉验证（0 差异）：三色横条（palette）、300 色行重复（原样 LZ77）、纵向渐变（predictor）、
  64² 4 通道渐变（subtract-green）、256 色 RGBA 图标与 alpha 渐变（palette + alpha）。
- 四目标全量 `moon test --target all`：**6721/6721 通过**。

## [0.1.11] - 2026-11-25

### Added

- **`resize_subsample(img, out_w, out_h)`**：面积平均重采样，直接从底图读数，
  中间只有一个长度 = 通道数的累加器，**唯一分配是输出图**（上采样退化为最近邻）。
- **`thumbnail(img, max_side)` / `thumbnail_dims(w, h, max_side)`**：等比缩略图；两边都不超 `max_side` 时零分配原样返回。
- **`thumbnail_budgeted(img, max_side, budget)`**：先算输出字节再按 `AllocBudget` 准入，超预算直接拒（不分配）；
  拒绝走 `ImageError::Budget(LimitBytes)`，与解码期的 `DecodeLimits` 分工明确（解码管底图，算子在输出侧把关）。
- 门面包 `all` 再导出 `resize_subsample` / `thumbnail` / `thumbnail_budgeted` / `thumbnail_dims` / `AllocBudget` + `alloc_budget_default()`。
- `tile_test.mbt`：9 个用例（面积平均、同尺寸等价、上采样、等比尺寸、极小图、4000×3000→512、预算拒绝/放行、非法参数）。

### Verified

- 4000×3000×3（36,000,000 B）→ `thumbnail(img, 512)` 输出 512×384 = 589,824 B：
  只分配输出图，不建同量级中间缓冲；逐像素同值时输出与输入一致。

## [0.1.10] - 2026-11-25

### Added

- **ROI 区域视图 `Region` / `ImageRegion`（零复制）**：视图只存底图引用 + 坐标，不复制像素。
  `Region::new/clamp/area/is_empty`、`Image::region`、`Image::region_with`、
  `ImageRegion::width/height/channels/get/pixel/to_image`（越界读取返回 0，不 panic）。
- **`transform::crop_region(img, region)`**：按 `Region` 裁剪，越界自动裁掉、不报错（与 `crop` 的严格报错语义区分）。
- 门面包 `all` 再导出 Region 类型 + 8 个薄封装（`region` / `region_with` / `region_width` / `region_height` / `region_channels` / `region_get` / `region_pixel` / `region_to_image`）与 `crop_region`。
- `image.core/types/region_test.mbt`：9 个用例（裁剪、越界、逐通道一致、空区域、零复制）。

### Changed

- `pub using` 只能再导出**类型**，方法（`Image::region` 等）不会跟着走；门面包因此包一层同名薄函数，
  否则下游拿到类型却调不到方法（0.1.8 遗留的可用性缺口）。

### Verified

- 下游验收（workspace 双成员：只 import `walkzzz/image.mbt/all`）：
  底图 4000×3000×3 = 36,000,000 B → `region(img, 1200, 900, 1200, 900)` 视图 1200×900，
  `region_to_image` 得 3,240,000 B 且首像素与底图 `(1200,900)` 一致；
  `crop_region(img, Region::new(-50,-50,200,200))` 裁成 150×150（67,500 B），无异常。

## [0.1.9] - 2026-11-25

### Fixed

- **`moon publish` verify 的 `[0029] unused_package` 刷屏**：根因是 `.moonignore` 排掉了 `*_test.mbt` / `*_wbtest.mbt`，
  而各包 `moon.pkg` 的 `for "test"` 导入块仍在，测试依赖被当成未使用。改为**测试文件随包发布**（下游也能 `moon test`），警告归零。
- **根包 `moon.pkg` 导入全部清空**：根包只剩 `image.mbt`（门面文档 + 版本号），原有 import 全为 `bench_real.mbt` 服务。

### Changed

- 基准从根包拆出为 `benchmarks/` 包（`moon bench` 用法不变）；`benchmarks/` 不进发布包。
- **删掉 9 个包的重复导入**（plain 块与 `for "test"` 块各导一次 `walkzzz/image.core/types`）：plain 导入对测试同样可见，
  `for "test"` 里那条是冗余，归档一旦裁掉测试就变 `[0029]`。新增常驻门禁 `scripts/check_pkg_imports.mjs`（`--fix` 自动清）。
- 新增 `scripts/verify_publish_warnings.mjs`：七个模块逐个 `moon package` → 解压 → `moon check --deny-warn` → 统计警告；
  0.1.9 实测 **7/7 归档 0 warning 0 error**。
- 撤销「按目录名排除六个子模块源码」：子模块在 workspace 里 `moon package` 同样读根级 `.moonignore`，
  一条 `image.core/` 会把该模块自己的归档排成 22 字节空包，发布必然失败。根包 zip 因此仍带子模块源码副本（1013 个条目）。

## [0.1.8] - 2026-11-25

### Added

- **门面包 `walkzzz/image.mbt/all`**：`pub using` 再导出 9 个类型 + 17 个编解码函数 + 9 个变换函数。下游只 `moon add walkzzz/image.mbt` 一条，
  然后 `import "walkzzz/image.mbt/all"` 即可用，不再需要为高频 API 额外 add 子模块。
- **`.moonignore` 裁剪发布归档**：排掉 `scripts/ docs/ examples/ spec/ bench_real.mbt *_test.mbt *_wbtest.mbt` 与覆盖率/变异/工作区文件；
  `moon package --list` 1142 → 627 文件，zip 605 个；`playground/`（网页 demo 导出层）按要求保留。

### Changed

- README 安装段改为「一条 add + `@all`」；深层包（`image.codec/lib`、`image.process/filter` 等）仍需按需 add 子模块，并在文中写明**原因**（MoonBit 只有直接依赖的包可 import）。

## [0.1.7] - 2026-11-25

### Added

- **`imgtool help` / `version`（S07 dogfood 第一号摩擦）**：`help`、`-h`、`--help` 打印人类可读用法（命令、每个子命令的必选/可选参数、格式推断规则、`--mem-budget`），退出码 0；`version`、`-v`、`--version` 打印 `imgtool 0.1.7 (walkzzz/image.mbt)`。两者都不再是"未知子命令"的 JSON 错误，但**不带任何参数**调用仍回 `{ok:false, code:"process/invalid_argument", ...}`，供脚本/agent 判定。
- **`scripts/dogfood.mjs`**：8 个真实输入（ffmpeg 造的截图 / 有损照片 / 无损 WebP / 未压缩 BMP / 灰度 / 带 alpha / 4096² / 渐变）× 6 步流水线（info → decode → resize → sanitize → analyze → info）= 48 个操作，外加 8 条摩擦探针，输出 `dogfood@1` JSON。终态 `ops 48 / failed 0 / 探针 8/8 ok`，报告见 `docs/dogfood.md`。
- **`docs/dogfood.md`**：流水线表、8 条探针的修前/修后对照、格式决策规则，以及"仍未解决"三条（VP8 有损、`max_ms` 无强制中断、发布链待授权）。
- **`examples/quickstart`（5 分钟链路，四目标可编译）**：造图 → WebP 无损编码 → `load_from_bytes_auto` 解码 → `resize_to_cover` → PNG 出图 → 回读校验，全用子模块、不碰文件系统；README 的快速上手代码片段与它逐行一致，示例改坏 README 就直接编译失败。实测 `webp 156 B / png 158 B / verify ok=true`。
- **`image.codec/lib` 补 `encode_webp_lossless` / `decode_webp` 两个委托**：此前下游只 import `@lib` 时找不到 WebP 编码入口（实现在 `image.codec/codec`），得再记一个 import；现在 `@lib.save_image_auto(Webp)` 与 `@lib.encode_webp_lossless` 都在一处。
- **版本钉随版本走（发布链结构性修复）**：`scripts/bump_version.mjs` 现在会同时改写 7 个 `moon.mod` 里 `walkzzz/image.*@x.y.z` 的依赖钉；`scripts/check_version.mjs` 从 13 项扩到 **14 项**，钉子与版本不一致直接红并打印定位串。起因是 `moon publish --dry-run` 的 verify 用 registry 里的 `@0.1.1` 编 0.1.7 代码，一次 56 个 API 缺失。新增 `docs/release.md` 记录发布顺序、verify 语义与残余阻塞。
- **0.1.7 已发布到 mooncakes（七个模块齐发）**：`image.core / image.codec / image.process / image.photography / image.vision / image.domain / image.mbt` 全部 0.1.7，根包 verify `Check passed` + `Server status: 200 OK`。下游空项目 `moon add` 验收通过：`webp 124 B diff=0` / `png 125 B` / `downstream-ok=true`。安装摩擦（根模块 ≠ 子模块 import 权限；`moon.mod` 不收 `edition` 键、PowerShell 写文件带 BOM 会 lex 失败）已写进 README 与 `docs/release.md`。
- **`scripts/bump_version.mjs`**：一 Sprint 一 patch 的版本升级脚本，一次改 7 个 `moon.mod` + 门面 + CLI + 双语徽章 + `known-gaps` 口径行；`--to` 指定目标、`-n` 预演。
- `imgcli/imgtool_format_wbtest.mbt`：`format_from_ext`（含大写、`.tar.gz`、无扩展名）、`out_format` 优先级（`--format` > 扩展名 > fallback，`auto` 视为未给）、`help_text/version_text` 三条白盒测试。

### Changed

- **输出格式决策统一（S07 P2/P3/P4）**：新增 `out_format(flags, dst, fallback)`，优先级 `--format`（`auto` 视为未给）> 输出扩展名 > 子命令默认。`decode`/`encode` 默认 PNG，`resize`/`crop` 回退源格式，`sanitize` 回退"`strict` 强制 PNG、其余沿用 JPEG/WebP 源"。修前 `decode in.png out.jpg` 会写出 PNG 字节、`crop` 恒写 PNG、`sanitize in.jpg out.png` 会写出 JPEG 字节。
- **MCP 出口同步**：`crop` 工具补 `format`/`quality` 参数，`decode`/`resize`/`sanitize` 的 `format` 描述改为"省略时按输出扩展名推断"；冒烟仍 **33/33**。
- `scripts/check_docs.mjs` 的 B 系列与 `scripts/check_version.mjs`（12 → **13** 项，新增 CLI `--version` 与 `moon.mod` 对齐）。测试 6,698 → **6,701**；版本 0.1.6 → **0.1.7**。

## [0.1.6] - 2026-11-25

### Added

- **sanitize Recipe（S06）**：`imgcli/recipe.mbt` 提供 `sanitize_image(img, policy, regions, block, blur, format, quality)` 与 `Region / parse_region / parse_regions / clamp_region / redact_region / redact_all / blur_whole / metadata_hits / SanitizeResult`。三档 policy：`metadata`（只剥壳不动像素）、`standard`（剥壳 + 已知区域块均值打码）、`strict`（再加整图 box blur 并强制 png）。
- **CLI `sanitize` 重写**：`--policy metadata|standard|strict`、`--regions "x,y,w,h;x,y,w,h"`（越界裁剪、完全在图外报错）、`--block`、`--blur`；输出新增 `regions_redacted / blurred / metadata_free / metadata_hits`。
- **`docs/sanitize.md`**：三档 policy 语义、区域语法、打码方式、失败模式表、已知限制（不承诺人脸检测）。
- **`scripts/mcp/sanitize_batch.mjs`**：200 张注入 EXIF/GPS/XMP/ICC/缩略图签名的 JPEG，三档 policy 全跑 → `residue 0 / failed 0`，并复核输出可解码、尺寸不变。
- **MCP `sanitize` 工具扩展**：schema 增 `policy=standard`、`regions`、`block`、`blur`；冒烟新增 6 条用例（standard 打码块数、strict 整图模糊 + png、默认不动像素、PNG 真压缩、非法 region、非法 policy），共 **33/33**。
- `image.codec/codec/png_deflate_wbtest.mbt`：CRC 回归、重复数据压缩后可 inflate 还原、伪随机数据可还原 三条白盒测试。
- **`image.codec/codec/webp_vp8l_rfc_test.mbt`**：VP8L「码长码单叶子零比特」回归样本（4×4，92 B 手工拼装，已用 Pillow 校验内容），锁死本轮最后一处比特错位。
- **`scripts/proto/webp_battery.py`**：WebP 无损解码回归——PIL(libwebp) method 0/4/6 × 9 类内容（渐变 / 三种调色板 / alpha / 灰度 / 噪声 / 噪声+alpha / 截图风）× 12 种尺寸，加 ffmpeg `-lossless 1` 的 testsrc2 / smptebars / mandelbrot；**321 例逐像素全等**。基准取 Pillow 解码同一份 webp（源图与 webp 内容并不等价），避免把编码器行为误判成解码 bug。
- **`bench_real.mbt` 新增 `webp_decode_1024`**：自家编码器产物往返解码 **15.68 ms / 66.8 MP/s**，是 PNG（7.9）/ JPEG（9.0）的 7 倍以上，因为 VP8L 走整数 predict + LZ77 拷贝。

### Fixed

- **VP8L 无损解码 7 处缺陷全部修掉（标准编码器产物现可逐像素还原）**：① 单符号前缀码必须零比特；② simple 双符号按符号值排序（小符号分码 0）；③ 调色板逆变换按 bundle 还原原宽度（此前 4 色/16 色图尺寸错位）；④ `max_symbol` 数的是「码的个数」而不是「已填下标」，且 code 16 重复上一个**非零**码长（长零串会提前结束循环，导致后续树整体错位）；⑤ 色彩缓存 hash 用 32 位无符号右移；⑥ predictor 模式 11（Select）按 RFC 9649 `p = L + T - TL` 重写；⑦ **码长码单叶子（19 符号字母表只剩 16 号）同样零比特**——这是最后 4 例噪声图全错的根因。另加 Kraft 完整性校验，把「静默输出全黑」变成可定位的 `decode/decode_failed`。
- **PNG chunk CRC 全错**（致命）：`image.codec/util/zlib.mbt` 的 `crc32_table` 生成与 `crc32` 用 `>>` 算术右移，高位污染导致所有 chunk CRC 非法，产物 PIL / ffmpeg 拒开。改为逻辑右移掩码后 CRC 全绿、外部工具可读。
- **PNG 输出几乎不压缩**：编码器原是 stored deflate + filter 0，640×360 输出 **691,678 B**（比源文件大 26 倍）。新增 `png_deflate.mbt`（fixed Huffman + 32KB hash-chain LZ77 + `zlib_compress`）与逐行 5 种 filter 择优（含 Paeth），同一图降到 **30,243 B（22.9×）**，PIL 逐像素 maxdiff 0；RGB / RGBA / 灰度三种通道组合均逐像素一致，1024² 输出 129,762 B（ffmpeg 同源 111,803 B，1.16×）。

### Changed

- **性能口径更新**：`docs/performance.md` 的 PNG 数字换成新压缩器实测（`png_encode_1024` 95.25 ms / 11.0 MP/s、`png_decode_1024` 132.34 ms / 7.9 MP/s），并注明旧数字对应 stored 流、已失效。
- 测试总数 6,691 → **6,697**；包数不变 75；版本 0.1.5 → **0.1.6**。

## 展示页（2026-11-23）

### Added

- **GitHub Pages 库首页**（`docs/index.html`）：Hero、12 项能力、3 张浏览器内演示（QR 生成 / 亮度与模糊滤镜 / PNG 摘要）、快速开始、API 表、质量指标与文档入口；深浅主题与模块 README 跳转。
- **`playground/` 导出层**：4 个函数（版本、QR PNG、滤镜 PNG、PNG 摘要），PNG 以十六进制字符串跨 JS 边界，无需后端。
- **`scripts/check_pages.mjs`**：49 项门禁（构建产物、导出、QR/滤镜/摘要语义、页面结构、模块链接、口径数字）。

## [0.1.5] - 2026-11-25

### Added

- **CLI `imgtool`**：`imgcli` 库包（可 whitebox 测试）+ `cmd/imgtool` 入口，7 个子命令 `info / decode / encode / resize / crop / analyze / sanitize`；结果恒为 stdout 单行 JSON，失败退出码 1。
- **MCP server**（`mcp/server.mjs`）：stdio JSON-RPC 2.0（`initialize / tools/list / tools/call / ping`），6 个工具（`decode / encode / resize / crop / analyze / sanitize`）+ JSON Schema；省略 `output` 时直接以内联 base64 图片返回。零第三方依赖，冷启动 73 ms。
- **`--mem-budget` 全链路生效**：MCP `mem_budget` / `IMGTOOL_MEM_BUDGET` / CLI `--mem-budget` → `DecodeLimits`（`max_bytes = N`，`max_pixels = N/8`），仍在解码分配前拒绝。
- **`scripts/mcp/smoke.mjs`**：27 条端到端用例（正常 7 工具 + 9 类失败 + 协议面），当前 27/27。
- **`docs/mcp.md`**：启动、6 工具表、错误契约、限额三入口、CLI 直用、验证与已知限制。

### Changed

- 新增根模块依赖 `moonbitlang/x@0.5.9`，**仅供 CLI 文件读写**（`imgcli/io.mbt` 用 `#cfg(target="native")` 分叉，wasm/js 下保留同签名的拒绝实现，四目标编译门禁不受影响）。

## [0.1.4] - 2026-11-25

### Added

- **`ImageError` + stable codes**: `Decode / Encode / Process / Budget / Cancelled`, `code()` returns `decode/truncated`, `budget/limit_pixels` and similar; `ErrorCode::is_budget()`, `ImageError::message()`, `image_error_hint(code)`, and `image_error_from_load` to project legacy `LoadError` without touching its signature.
- **`DecodeLimits`** (`max_pixels / max_bytes / max_ms`, plus `default_limits` / `strict_limits` / `with_max_pixels`) and **`AllocBudget`** admission checks for pixel operators.
- **`@lib.decode_with_limits(bytes, limits)`** / **`check_decode_budget`**: byte budget → header-declared pixel budget → decode, so a decode bomb is rejected *before* allocation. Plus `docs/error-model.md` (code table, budgets, usage, verified attack surface).

### Note

- `max_ms` is admission + post-hoc only: a synchronous pure-MoonBit loop cannot be killed mid-flight, so OOM protection rests on the byte/pixel caps.

## [0.1.3] - 2026-11-25

### Added

- **`encode_jpeg_with_quality(img, quality)`**: libjpeg-style quant-table scaling (1–100, 50 = standard tables). `@lib.save_image_with_quality` now honors `quality` for JPEG instead of discarding it.
- **JPEG regression tests** (`jpeg_fdct_int_test.mbt`): integer-FDCT roundtrip, quality tiers on 1024², and a solid-color roundtrip that guards the quant-table aliasing bug.

### Changed

- **JPEG encoder ~6.4× faster**: separable float DCT → **integer AAN FDCT** (libjpeg `jfdctint` equivalent, ×8 output absorbed by `1/(q*8)` inverse quant), fixed-point RGB→YCbCr, precomputed inverse quant, image-level scratch reuse. `jpeg_encode_1024`: 534.56 ms → **82.90 ms (12.6 MP/s)**.
- **JPEG decoder ~4.2× faster**: separable IDCT with a single cosine table, reusable block/spatial/float scratch (no per-block allocation), integer YCbCr→RGB. `jpeg_decode_1024`: 495.22 ms → **116.36 ms (9.0 MP/s)**.

### Fixed

- **JPEG decoder color distortion**: `jpeg_parse_header` built `Array::make(4, Array::make(64, 0))`, so all four quantization-table slots shared one array — the second (chrominance) table overwrote the first (luminance). Roundtrip mean error dropped from 5.7 to 0.50 (max 3) against ffmpeg/PIL.

## [0.1.2] - 2026-11-25

### Added

- **WebP VP8L lossless encoder**: `encode_webp_lossless(img)` — palette / predictor / subtract-green / LZ77 candidates, each encoded once and the smallest payload wins. Output byte-verified against libwebp via ffmpeg (solid / checker / gradient / noise).
- **VP8L RFC decoder path**: `decode_webp_vp8l_rfc(bytes)` — four inverse transforms (predictor 14 modes, cross-color, subtract-green, color indexing), meta prefix groups, color cache.

### Changed

- `save_image` / `save_image_with_quality` now route WebP to the lossless encoder; `quality` is ignored for WebP.
- `encode_webp_lossy_pure` / `encode_webp_lossy_full` marked `#deprecated` (invalid VP8 partitions, see GAP-27).
- Bench: `webp_encode_1024` now measures the lossless encoder (244.83 ms / 4.28 MP/s, x86 release).
- Docs: `docs/performance.md` rewritten WebP row and stale "331 MP/s" conclusion; `docs/webp-encoder.md` M3 log + volume table; `docs/roadmap.md` S02 closed.

### Fixed

- **simple code length code (2 symbols)**: first symbol must honour `is_first_8bits`; writing 8 bits unconditionally shifted the whole tree.
- **simple code only spans symbols [0..255]**: green tree mixes literals and length prefix codes — length symbols were silently truncated (279 → 23). Guard: all symbols < 256.
- **single leaf with symbol > 255 must use the normal code length code** (all other lengths zero, leaf length 1), per RFC 9649 §3.7.2.1.
- `vp8l_residual_cost`: hoisted the per-call array literal out of the 14-mode × pixel loop → predictor candidate 3.3x faster.

## [0.1.1] - 2026-11-20

### Added

- **可运行示例集**：`examples/` 7 个零外部依赖示例（raw_to_png / resize_demo / threshold_otsu / format_detect / lossless_roundtrip / canny_edges / gaussian_blur），均 `moon run` 实测通过，见 docs/examples.md。
- **测试输入生成器 `image.core/testgen`**：QR（版本 1-L / 字节模式 / 掩码 0，GF(256)+RS）、Code39 / Code128 / EAN-13 / UPC-A 条码、5×7 数字与 A–Z 字母点阵、VP8 key/inter 帧（RFC 6386 帧头 + 零填充分区）、多标签 EXIF 样本（小端 TIFF + JPEG APP1：ISO/曝光/光圈/焦距/模式/白平衡/闪光/GPS），均为纯 MoonBit。
- **变异测试闭环**：`scripts/mutation_test.mjs`（7 包 / 12 变异点，100% KILLED）+ CI `mutation` job + `mutation-report.json` artifact。
- **质量门禁脚本**：`scripts/check_docs.mjs`（9 断言 + 5 负向自测）、`scripts/check_coverage.mjs`（≥80.5%）、`scripts/check_version.mjs`（七模块版本一致）、`scripts/publish.sh`（依赖序发布，由维护者执行）。
- **治理文件**：TEST_REPORT.md、docs/known-gaps.md、CONTRIBUTING.md、SECURITY.md、CODE_OF_CONDUCT.md、PR 模板、CODEOWNERS。

### Changed

- **CI 重构**：单 job → 6 jobs（quality / test 四目标矩阵 / bench / coverage / mutation / prove，ubuntu-24.04）；`mbti` 漂移与 `moon fmt --check` 改为阻断；`scripts/` 取消 gitignore，门禁脚本随仓库发布。
- **测试**：6,580 → **6,664**（+84：门禁/边界补测、7 个零覆盖大文件补测、分割/视频/拼接/TIFF/Codec trait/EXIF/OCR 补测、8 个白盒测试文件、testgen 生成器驱动 QR/Code39/Code128/EAN-13/UPC-A/OCR/VP8/EXIF、A–Z 字母点阵驱动英文 OCR、OCR 评估/训练纯函数、英文 OCR 私有特征/模板匹配白盒直调、VP8 字节级 intra 帧与 4 种字节模式（324→402/620）+ IDCT/WHT/预测/滤波算法白盒、TIFF LZW/PackBits 解码、WebP 编解码互操作与奇数尺寸回归）。
- **弃用 API 迁移**：19 处 `Int64::from_int` / `Double::from_int` → `to_int64()` / `to_double()`，四目标 `check --deny-warn` 零警告。

### Fixed

- **WebP VP8 编码奇数尺寸崩溃**：`rgb_to_yuv420` 的 UV 平面按 `w/2*(h/2)` 分配、索引却按 `ceil(w/2)` 步长访问，1x1/3x3 触发 `PanicError`；改为 `ceil(w/2)×ceil(h/2)` 分配并统一步长，新增 1x1 / 3x3 / 1 通道拒绝回归测试。
- **WebP VP8 解码无法解自身编码**：`parse_vp8_frame_header` 把 3 字节帧 tag 当 MSB-first 3 位读取并判 `tag == 0`，合法关键帧被误判为非关键帧；按 RFC 6386 改为小端 tag（bit0=关键帧、bit5-23=first_part_size）+ 小端分辨率解析，自编码 16x16 / 8x8 / 32x32 / RGBA 往返全部通过。
- **WebP VP8 解码奇数尺寸崩溃**：色度平面按 `w/2*(h/2)` 分配导致 1x1/3x3 越界 panic；解码器现返回明确 `DecodeFailed`（正确 ceil 平面支持列入后续，见 GAP-17）。
- **QR 解码器无法定位/解析标准码**：修复 4 处缺陷——垂直验证从中心行而非图案顶部扫描（检测恒为 0）、finder 重复计数且 x/y 语义不一致、版本公式偏移（V 恒偏大 1）、格式信息位序反（MSB/LSB）。修复后 testgen 生成的版本 1-L/mask 0 码可完整往返（`hello`）。
- **VP8 inter 帧恒被拒绝**：inter 帧头不携带分辨率，原实现从 header 取 0 后判无效；改为回退参考帧宽高（保留偶数对齐守卫），16×16 inter 帧可解码。
- 文档口径：版本 0.5.0/0.1.0 冲突、测试数 6,574/6,486、包数 71、proof 5 goals、覆盖率 90.4% 全部按实测纠正（覆盖率 **83.4% = 32862/39395**）；删除死链 banner 与旧仓库链接；`docs/examples.md` 虚报 32 示例改为真实清单。
- 测试盲区：resize 零/负尺寸断言被 try/catch 吞掉、最近邻下采样与 Otsu 渐变图只断言尺寸。

### Verified

- `moon check --deny-warn --target all` 零警告；`moon test` **6,664/6,664**（native，2026-11-20）；CI 6 jobs（quality / test×4 / bench / coverage / mutation / prove）。
- 覆盖率 32,862/39,395 = **83.4%**（门槛 80.5%）；变异 **12/12 KILLED（7 包）**；`moon prove` **8 goals proved**（WSL Why3 1.6.0 + Z3 4.8.12）。

## [0.1.0] - 2026-11-17

### Breaking（包重命名重构 — 破坏性变更）

模块名统一重构：根模块 `walkzzz/image` → **`walkzzz/image.mbt`**，六子模块加 `image.*` 前缀，子模块目录同步改名（core/ → image.core/ 等）。**API 零变化，纯前缀迁移**；下游需更新安装命令与 import 路径：

| 旧模块名 | 新模块名 |
|---|---|
| walkzzz/image | walkzzz/image.mbt |
| walkzzz/core | walkzzz/image.core |
| walkzzz/codec | walkzzz/image.codec |
| walkzzz/process | walkzzz/image.process |
| walkzzz/photography | walkzzz/image.photography |
| walkzzz/vision | walkzzz/image.vision |
| walkzzz/domain | walkzzz/image.domain |

- import 迁移规则：`walkzzz/image` → `walkzzz/image.mbt`；`walkzzz/<子模块>` → `walkzzz/image.<子模块>`
- 完整迁移示例见 README.md「从 walkzzz/image（0.6.x）迁移」章节
- 旧名包（walkzzz/image@0.6.0 及六子模块@0.1.0）在 mooncakes 上保留可装，不再更新；已于 2026-11-17 对旧模块全部 13 个版本（walkzzz/image 7 版 0.4.8~0.6.1 + 六子模块各 1 版）标记 deprecated，`--reason` 指引对应新模块名（`moon deprecate --undo <模块名>` 可恢复）
- 版本号重新计数：新名包首发 0.1.0

### Fixed
- mp4 包修复（上次提交遗留的不可编译半成品）：补齐缺失的大端字节读取原语 `read_u32`/`read_u64`；`parse_chunk_offsets` 的 stco 按规范读 32 位字段（原误用 64 位读取污染偏移值）；`compute_sample_offset` 修正 chunk 首样本 1-based 偏移并补数组下界保护；白盒测试合成数据修正（stbl 子 box 缺 header 包装、stsc 条目缺 sdi 字段且 first_chunk/samples_per_chunk 字段顺序颠倒）
- 元数据修正：7 个 moon.mod 的 `repository` 字段与六子模块 README、`docs/proposal.md` 中的 GitHub 仓库链接，由 `toadium/image` 统一更新为 `https://github.com/walkzzz/image.mbt`（`docs/examples.md` 指向 stb-image 上游参考仓库的链接不受影响）

### Verified
- `moon check --deny-warn --target all` 零警告；`moon test` 四目标 6580/6580 全绿
- `moon info` 重新生成 `.mbti`：仅 `package` 路径行变化，公共 API 符号零变化
- 目录树/徽章/文档/脚本同步更新（136 文件批量替换 + 人工治理）

## [0.6.1] - 2026-11-13

### Added
- `docs/pitfall-catalog.md` — 15 measured pitfalls（M 系列 MoonBit 语法演进 9 条 + I 系列项目特有 6 条：workspace 发布陷阱 / mooncakes 409 占用 / coverage 口径换算）
- `docs/proposal.md` — quarterly award proposal（章程 8 项内容 + 六竞品差异化 + stb 移植合规 + AI 把控声明 + OCR 量化验收引用）
- `scripts/check_docs.mjs` — doc-number consistency self-check（5 正向断言 + 7 负向自测全绿：双语 badge 漂移 / proof goals 漂移 / moon.mod 与 badge 版本分离，全部检出）

### Fixed
- `.github/workflows/ci.yml`：四行 `--targetnative` 等参数空格修正（原生笔误，CI 四个月未通过的主因）
- 六个子模块 moon.mod `repository` 统一 → toadium/image

### Changed
- `docs/notes.md` 重写（0.6.0 / 6574 / workspace 口径）；AGENTS.md 元数据对齐（8 goals 函数名实测）；README 自演化叙事（中英）+ 子模块安装说明 + comparison 刷新（2026-11-13 四家升级）+ mooncakes 徽章

## [0.6.0] - 2026-11-13

### Changed
- 版本号顺移：mooncakes 0.5.0 已发布且对应旧单模块结构，workspace 六模块重构后的首个发布版本 bump 至 0.6.0（避免 409 冲突）
- README badge 数据修正：测试数 6,526 → **6,574**（`moon test --target native` 实测全绿）、形式化 5 → **8 goals proved**（`moon prove` 实测，与 docs/changelog.md 内部记录对齐）
- CI 零警告门禁：4 处 `moon check` 增加 `--deny-warn`（固化 568 tasks 零警告状态，防回退）
- 新增 mooncakes 徽章与生态采用展示（moonrockz/diagrams-raster 为首个依赖方）

## [0.5.0] - 2026-10（mooncakes 已发布）

### Added（摘要，完整记录见 docs/changelog.md 的 "v0.5.1 Sprint A-H" 与 "Phase 18"）
- MoonBit 属性系统优化 Sprint A-H：`#derive` 补全（~100+ 类型）、`#inline` ×14、`#deprecated` ×5、`#non_exhaustive` ×149、255 个 @see 引用、~1460 行双语文档注释
- 形式化验证 5→8 goals proved（int_max / int_min / dims_valid_check 新增；clamp_int/clamp_coord 等谓词预留，SMT 超时与前端限制见 safe_math.mbtp 注释）
- R13 Warning 治理：27 处 `#warnings("-deprecated")`
- **Workspace 六模块重构**：src/ 单体 → core/codec/process/photography/vision/domain

### 统计（v0.5.1 实测）
- moon check: 0 error, 0 warning · moon test: 6574/6574 pass (native) · moon prove: 8 goals proved

## 更早版本

完整历史（v0.1 → v237.0.0 全部 Sprint/Phase 记录）见 [docs/changelog.md](docs/changelog.md)。
