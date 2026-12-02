# PDF 只读容器（S38 / M1）

把扫描件 PDF 里的图像页取出来变成 `Image` / PNG。不解析文本、不做版面重排、不写回 PDF ——
编辑路径留给 `image.doc`，这里只解决「手上只有 PDF，想出图」。

## 用法

```
imgtool pdf scan.pdf out_dir [--max-pages 10]
```

- `out_dir` 省略时只回报统计，不落盘。
- `--max-pages` 默认 10，超过的部分不读。
- 输出单行 JSON：`{"src","pdf_pages","images","exported","files","ok"}`。

库侧：

```moonbit
let imgs = @codec.pdf_page_images(bytes)            // 默认最多 10 张
let imgs = @codec.pdf_page_images_limited(bytes, 3) // 自定上限
let n = @codec.pdf_page_count(bytes)                // /Type /Page 计数
```

`PdfPageImage { page, width, height, channels, data }`，`data` 是紧排的 8 位像素。

## 覆盖范围（M1）

| 层 | 做法 | 代价 |
|---|---|---|
| 对象层 | 全文扫描 `N G obj … endobj`，**不解析 xref** | 坏 xref / xref stream / 增量更新都能打开；超大文件偏慢，靠页数上限兜底 |
| 页树 | `Catalog → /Pages → /Kids` 递归（深度 16、页数 64 上限） | 页号即真实页序；拿不到页树退回扫 `/Type /Page` |
| 图像 | 每页从 `/Resources /XObject` 取面积最大的 `/Subtype /Image` | 页内嵌小图标时不会抢正文；无页树时退回对象顺序 |
| 滤镜 | 无、`/FlateDecode`（含 `Predictor 10–15` 的 PNG 反滤波）、`/DCTDecode` | 复用 `zlib_inflate` 与 `decode_jpeg_pure` |
| 色彩空间 | `DeviceGray`(1) / `DeviceRGB`(3) / `DeviceCMYK`(4→3) | CMYK 用 `(255−c)(255−k)/255` 近似 |
| 位深 | 只接 8 位分量 | 1/2/4 位与 16 位明确拒绝 |

## 明确不做

`/JPXDecode`、`/LZWDecode`、`/CCITTFaxDecode`、`/SMask` 透明蒙版、页内多图合成、页面旋转、
文本与矢量渲染。这些会以 `UnsupportedFormat` / `DecodeFailed` 抛出，不会静默给错图。

## 已知边界

- **图文混排**：M2 已走页树精确归属；仍不支持一页多图叠加（只取面积最大那张）。
- **加密 PDF**：`/Encrypt` 未处理，流数据会以乱码长度失败，报 `DecodeFailed`。
- **超大文件**：全文扫描是 O(n)，100 MB 级别的文件建议先 `qpdf --qdf` 线性化。

## 验收

- 白盒 `image.codec/codec/pdf_wbtest.mbt` 8 项：PNG 反滤波 5 种、无滤镜 4×4 RGB、Flate + `Predictor 15`、
  `DCTDecode` 直通 JPEG、`/JPXDecode` 拒绝、图像计数与上限截断。
- e2e：自造 `_build/pdf_e2e.pdf`（无滤镜）与 `_build/pdf_e2e_flate.pdf`（Flate + predictor）
  经 `imgtool pdf` 各导出 `page-1.png`，再 `imgtool info` 复核 4×4。

## M2 已落地（0.1.73）

1. 页树解析（`/Pages` → `/Kids` → `/Page`）+ `/Resources /XObject` 精确归属。
2. 多图页按面积取最大（`/SMask` 合成 alpha 仍未做）。
3. 待做：`Predictor 2–9`（TIFF 预测器）、1/2/4 位分量展开、加密 PDF。
