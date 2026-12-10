# TIFF CCITT 传真压缩（Compression=2 / 3 / 4）

> 落地版本 0.1.65（S31）起逐步补齐：1D（0.1.65）→ FillOrder=2（0.1.96）→ G4（0.1.97）
> → G3 二维行（0.1.98，GAP-63）。此前 TIFF 解码只认 无压缩(1) / LZW(5) / PackBits(32773) / Deflate(8)，
> 传真件（黑白扫描、传真存档）一律打回。

## 支持的组合

| Compression | 名称 | 行结构 | 状态 |
|---|---|---|---|
| 2 | CCITT 1D（modified Huffman RLE） | 每行字节对齐，无 EOL | 支持 |
| 3 | CCITT Group 3 | 每行带 EOL `000000000001`；`T4Options` bit0=1 时混合 2D 行 | 支持（1D 与 2D 行） |
| 4 | CCITT Group 4（T.6） | 二维双向编码 | 支持（`ccitt_g4_strip`） |

硬约束：`BitsPerSample = 1`、`SamplesPerPixel = 1`。8-bit 的 TIFF 打开 CCITT 压缩会直接报
「TIFF CCITT 需要 1-bit 样本」，不会当灰度硬解。`T4Options` bit0 置位走混合行分支（0.1.98 起），
坏流（首行 2D、位流截断）返回 `None` 再由上层报 `DecodeFailed`——这里面没有"猜着解"的分支。

## 码表来源

`image.codec/codec/tiff_ccitt_tables.mbt` 由 `scripts/proto/gen_ccitt_table.py` 从
RFC 804（= CCITT T.4 草案）Table 1a / 1b / 2a / 2b / 3 直接生成，格式 `[run, code, bit_length]`。
脚本随仓库提交，改码表就改脚本再重生成，别手抄。

两个容易踩的点：

1. **白的 makeup 与黑的 makeup 是两张表**。白 64 = `11011`(5 位)，黑 64 = `0000001111`(10 位)。
   合并成一张表的话，白的 `11011` 会被黑的终止码 `11`(run 2) 截胡，整条流从这个码开始错位。
2. **扩展 makeup（1792–2560）黑白共用**，只在超宽扫描线（>1728 pels）出现。

## 两个实测踩到的坑

**极性不能拍脑袋定成「黑 = 0」。** 传真编码器按*样本位值*出码：白游程 = 位 0、黑游程 = 位 1；
而 TIFF 的 `Photometric` 决定位值到亮度的方向。`Photometric=1`（BlackIsZero）下位 0 是黑，
于是"传真白"在成图上反而是黑。第一版固定成"黑 = 0"时，Pillow 生成的样本解出来与参考严格互补
（8192 个像素错 3269 个），换 `white_is_zero` 参与映射后 0 差异。

**G3 的行不字节对齐。** 实测 libtiff 生成的 G3：EOL 紧贴最后一位之后，下一行数据接在 EOL 的 `1` 后面
（128×64 样本里第二行从第 108 位开始，不是 112 位）。第一版按"每行从字节边界开始"强制对齐，
逐行累积错位，第 1 行起全错。现在 G3 路径只做"行前跳 EOL"，EOL 前的那串 0 天然把某些编码器补的
对齐位一起吃掉了；Compression=2 反过来——没有 EOL 可跳，必须显式按字节对齐。

## 验收口径

`scripts/check_ccitt_samples.mjs`（接在 `check_release_ready` 里）：

| 样本 | 尺寸 | 说明 |
|---|---|---|
| `g27_tiff_ccitt_g3_128x64.tiff` | 128×64 | 基础 |
| `g28_tiff_ccitt_g3_200x96.tiff` | 200×96 | 非 8 倍数宽，行跨字节 |
| `g29_tiff_ccitt_g3_1728x16.tiff` | 1728×16 | 标准最长 makeup |
| `g31_tiff_ccitt_g3_64x48.tiff` | 64×48 | 窄图 |
| `g30_tiff_ccitt_g4_128x64.tiff` | 128×64 | G4（0.1.97 起转正向） |
| `g37_tiff_ccitt_fill2_128x64.tiff` | 128×64 | FillOrder=2（位序反转） |
| `g38_tiff_ccitt_g4_uncompressed_128x64.tiff` | 128×64 | 负向：T6Options bit1 必须报错 |

参考位图由 Pillow（libtiff）解出后存 `benchmarks/golden/ccitt/*.raw`（每像素 1 字节 0/255），
比法是逐字节、零容差。四个正向样本当前全 0 差异。

## CLI

不需要新子命令，`convert` 直接吃：

```text
imgtool convert scan.tiff out.png
imgtool info scan.tiff          # 会显示 tiff / compression=3
```

`imgtool filter` 新增四个形态学算子（见 `docs/morphology.md`），与传真件常一起用：
先 `--op close --ksize 3` 补断笔，再走 OCR。

## 不承诺

- ~~G4（Compression=4）不解~~ **0.1.97 起支持**：`ccitt_g4_strip` 复用同一包内的
  `pdf_ccitt_g4_row`（T.6 二维行解码，PDF `/CCITTFaxDecode K<0` 已用它跑通），
  strip 内第一行以全白虚拟参考行起步、行间共享参考行状态。
  样本 `g30_tiff_ccitt_g4_128x64.tiff`（128×64，Pillow 用 libtiff 编码）与参考件逐像素
  0 差异，参考件本身由 Pillow(libtiff) 与 MuPDF 两个独立解码器互比 0 差异。
  白盒 `tiff_g4_wbtest.mbt` 手写 T.4 码字覆盖 V0 / H / 参考行推进 / 截断容错 / 非 8 倍数宽。
  G4 的 T6Options bit1（未压缩模式）明确报 `UnsupportedFormat`，负向样本
  `g38_tiff_ccitt_g4_uncompressed_128x64.tiff`。
- ~~G3 的 2D 行（T4Options bit0）不解~~ **0.1.98 起支持（GAP-63 闭环）**：
  `ccitt_g3_2d_strip` 在每行前跳 EOL、读 1 bit tag（`1` = 1D、`0` = 2D），2D 行复用
  `pdf_ccitt_g4_row`，首行强制 1D（首行 tag 为 0 视为坏流，直接 `None`）。
  PDF 侧 `/CCITTFaxDecode K>0` 同一套状态机，`K>0` 不再报 `UnsupportedFormat`。
  **但手头没有 G3 2D 真样本**（Pillow/libtiff 的 `group3` 默认只写 1D 行，T4Options=0），
  现有证据只有白盒逐位构造（`tiff_g3_2d_wbtest.mbt` 10 条 + PDF 侧 2 条）与
  「同一份 1D 位流 + T4Options=1」的退化等价，因此不宣称像素级外部对拍。
- ~~`FillOrder=2`（位序反转）不处理~~ **0.1.96 起支持**：读 tag 266，值为 2 时先把每个 strip
  的字节按位反转再进 `ccitt_bits`；缺省按 1，其它值报 `UnsupportedFormat`。
  正向样本 `g37_tiff_ccitt_fill2_128x64.tiff`（由 g27 重建：位流逐字节位反转 + IFD 升序 + 插 tag 266）
  与 g27 的参考位图逐字节 0 差异，接在 `scripts/check_ccitt_samples.mjs` 里。
  非 CCITT 压缩下的 FillOrder=2 仍不做（无样本可对拍），明确报错而非解错，见 GAP-62。
- 编码只做 1D、无 EOL 的 `tiff_ccitt1d_encode`（对应 Compression=2 的 strip 内容），
  不生成 G3 容器。
