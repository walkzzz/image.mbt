# Sprint S44 冲刺卡（0.1.101）：PDF 四分量 DCT 的 `/Decode`

> 路线图：[docs/roadmap.md §12](roadmap.md) 的 C 类（有语义缺样本）。
> 目标：让 PDF 里「CMYK 样本反相 + `/Decode [1 0 1 0 1 0 1 0]`」的 DCT 图像导出为正片，
> 并用外部解码器独立确认的样本钉住像素。

## 为什么做

M20 把四分量 JPEG 解成 RGB 之后，`/Decode` 就再也参与不进来——`decode_jpeg_pure` 直接返回
「色彩已定」的 RGB，PDF 层拿不到 CMYK 样本，也就无处施加映射。老式产出方把 CMYK 样本按
「实色油墨」写（不走 Adobe 的倒置惯例），再靠 `/Decode` 翻转；我们忽略 `/Decode`，导出的
就是负片（GAP-60）。

## 交付

- **T1 先定语义，再改代码。**
  用 Pillow 造一枚「样本即实色油墨」的 CMYK JPEG，放进三份只有 `/Decode` 不同的最小 PDF，
  用 PyMuPDF 渲染对比：

  | PDF | MuPDF 渲染 |
  | --- | --- |
  | 正片样本 + 无 `/Decode` | 正片 |
  | 反相样本 + `/Decode [1 0 …]` | 负片 |
  | 反相样本 + 无 `/Decode` | 正片（与第一行同图，只是写法不同） |

  两条结论：`/Decode` 作用在 **DCT 样本域**（四分量必须在合成之前）；**MuPDF 对 DCT 四分量
  不解 Adobe 倒置**，与本库（跟 libjpeg/Pillow）口径相反——因此 CMYK 不能拿 MuPDF 当
  逐字节参考，这一点记成 GAP-68 并写进门禁头注释。
- **T2 映射落在样本域、早于合成。** `jpeg_planes_to_rgb` 加 `sample_map`（每通道 `[lo hi]`）：
  `nc==1` 直接映射；`nc==3` **先** `ycbcr_to_rgb` **再** 对 RGB 映射（`/Decode` 定义在输出
  色空间，不是 JPEG 内部 YCbCr）；`nc==4` 在合成前映射，YCCK 先取补成倒置 CMY 再映射，
  最后以 `transform=-1` 调 `jpeg_cmyk_to_rgb` 防止二次转换。
- **T3 PDF 入口**：`decode_jpeg_mapped(data, sample_map)`；`/Decode` 缺失、`/Indexed` 底、
  或数组全为 `[0 1]` 时退回 `decode_jpeg_pure`，保证无 `/Decode` 的文件字节不变。
  新增 `pdf_decode_doubles` 从 `PdfArr` 取值（缺失/非数组返回空）。
- **T4 golden 样本 3 个**：`g46_pdf_dct_cmyk_decode.pdf`（32×24、16 色块、反相样本 +
  `/Decode [1 0]*4`）、`g46_pdf_dct_cmyk_nodecode.pdf`（同图去掉 `/Decode`，负向）、
  `g47_pdf_dct_gray_decode.pdf`（32×8 灰阶 + `/Decode [1 0]`）。参考件：g46 用 Pillow 解
  同一枚 JPEG 再在 CMYK 域翻回；g47 用 PyMuPDF 1:1 渲染。
- **T5 新门禁** `scripts/check_pdf_dct_decode.mjs`：2 正向逐字节（容差 0）+ 1 负向
  （去掉 `/Decode` 后 maxdiff ≥ 100），接进 `check_release_ready`。
- **T6 白盒 +8**（`pdf_dct_decode_wbtest.mbt`）：映射取值、倒置域往返、恒等判定、
  四分量映射点、恒等/长度不足退化、灰度与三分量、端到端互补、`/Decode` 字典取值。

## 发现

1. **四分量的映射点错一次就整体偏色。** 第一版先映射 YCbCr 三个分量再转 RGB，
   g47 之前先被三分量白盒抓到（`125 != 129`）：PDF 的 `/Decode` 定义在输出色空间，
   映射必须发生在 `ycbcr_to_rgb` 之后。
2. **MuPDF 与 libjpeg 对 Adobe 倒置的口径相反。** 同一枚 Pillow CMYK JPEG（白像素原始
   样本 255）MuPDF 渲成黑，本库读成白。既有 g32/g33 已按 libjpeg 逐字节对过，故保持现状，
   记 GAP-68，并把「CMYK 不用 MuPDF 当参考」写进文档与门禁注释。
3. **半墨像素是区分「合成前映射」与「合成后反相」的唯一有效指纹。** K 取端点时两种做法
   恰好同值（`255·0/255` 与 `255-255·255/255` 都等于 0），必须用 K=64 这类中间值；
   白盒用 (0,32,64) / (191,95,0) 两组值钉住。

## 验收

1. `node scripts/check_pdf_dct_decode.mjs` **3/3 PASS**（g46 对 Pillow、g47 对 MuPDF 均
   maxdiff=0；负向 maxdiff=255）。
2. `moon test image.codec/codec` 全绿（950 条，0.1.100 为 942，净 +8）。
3. `moon check --deny-warn --target all` EXIT=0；四目标测试 7,881 / 7,839 / 7,832 / 7,832 全绿；
   `check_release_ready` **29/29 PASS**（含新增 `pdf_dct_decode` 项）、`moon fmt --check` 通过。
4. 覆盖率复测见 CHANGELOG（门槛 90，`docs/coverage.json` 已同步，`sync_pages` 12 槽位）。

## 明确不做

- **不改 MuPDF 口径**：本库对 DCT 四分量按 Adobe APP14 解倒置，与 libjpeg/Pillow 一致；
  要「像 MuPDF」得另开一个开关，没有真实需求（GAP-68）。
- **不碰内联图的 `/Decode`**：M21 的内联路径复用同一套 `pdf_decode_image_core`，本次改动
  对它同样生效；但内联图的 `/CS` 数组形态仍按 GAP-61 留给 S45。
- **不做 `/Decode` 与 `/DecodeParms` 的交互**：`/DecodeParms` 走的是滤镜参数（Predictor 等），
  与样本映射无关，混在一起会重复映射。

## 风险

1. `sample_map` 是可选参数，调用点分散在 baseline / progressive / preview 三处；透传漏一处，
   对应通路会静默退回「无映射」。白盒的「端到端与 `decode_jpeg_pure` 互补」覆盖 baseline，
   progressive 通路只保证编译与恒等退化（无 `/Decode` 的样本），真实反相 progressive 样本没造。
2. 样本都是小图（32×24 / 32×8）、4:4:4；4:2:0 与 4:2:2 下的映射顺序没有单独样本，
   依赖上采样作用于倒置域这一实现事实（三通路共用 `jpeg_planes_to_rgb`）。
3. 生成脚本 `_gen_s44.py` 按 R16 在提交前删除；样本与参考件进仓库，生成方法写在本卡与
   CHANGELOG 里，可照同样步骤复现。