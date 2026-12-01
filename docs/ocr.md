# 英文 OCR：字库、极性与分割口径（S30）

`walkzzz/image.vision` 的 `ocr` 子包提供 `recognize_english`。它的能力边界在 0.1.64 之后是**可复算**的：

```
moon run --target native cmd/imgtool -- ocrbench --min 0.85
node scripts/check_ocr_accuracy.mjs --verbose
```

## 一、口径先说清楚

| 项目 | 取值 |
|------|------|
| 类别集 | `0-9` + `A-Z`，共 36 类（小写折叠到大写） |
| 样本来源 | `glyph_bank.render_glyph`（与模板**同字库、同几何、同极性**） |
| 倍率 | 3 / 4 / 5，三档 |
| 退化 | `clean` 与 `degraded`（面积平均缩到 0.75 倍再双线性放大、3×3 均值模糊、±8 灰度噪声，确定性伪随机） |
| 样本总数 | 36 × 3 × 2 = **216** |
| 判对条件 | 整张图**只切出一个字符**，且值等于标签；切多头/切秃都算错 |

`ocrbench` 在 0.1.64 上回 `216/216`（`accuracy = clean = degraded = 1.0`）。

**这个 100% 的含义要读准**：它守的是"字库 → 渲染 → 预处理 → 分割 → 特征 → 匹配"这条链的一致性，
而不是"随手拍的照片能认"。换字库、改极性、把连通域改坏，它立刻掉；真实场景的字体/透视/光照差异它不管。
门禁的下限因此设在 0.85（留出改字库时的余量），而不是贴着 1.0 卡。

## 二、0.1.64 修掉的两处真 bug

这两条不是"加特性"，是既有缺陷，`docs/known-gaps.md` 的 GAP-22 一直挂着的根因：

### 1. 极性反了：整链把背景当成字

`segment_by_connected_components` 与 `extract_char_features_english` 都以 `>128` 记墨，
也就是**前景约定是亮像素**。而多数真实图像是白底黑字（墨是暗的）。直接喂进去：
一整片白底被当成一个"字符"、字本身变成孔洞——实测一张 84×92 的清晰 `A` 被切成 8 段，识别结果是空串。

修法：新增 `ocr_prepare_ink`，输出 `墨=255 / 底=0`；判定用"少数派是墨"（墨永远比背景少）。
`recognize_english` 在分割前统一过这一层。

### 2. 连通域没有等价标签合并：斜笔画被切碎

旧实现每个前景像素只"取左邻或上邻的标签"，**不做 union**。当一个像素的左邻和上邻
标签不同时它只认左边，右边那片从此独立——同一个连通的字形被切成好几段。

实测：块状字母（`E`/`F`/`L`/`P`/`R`）没事，带斜笔画的 `2`/`Z`/`N`/`K` 被切成 6 段。
这就是"只有块状字母能过、289/348 卡住"的真正原因。

修法：`segment_by_connected_components` 第一遍加并查集（`parent` 数组 + 路径压缩 + `union`），
统计阶段按根标签聚合包围盒。回归防线在 `ocr_prepare_wbtest.mbt`：
`2`/`Z`/`N`/`A`/`K`/`X` 在 scale=4 下必须各是**恰好 1 段**。

### 3. 顺带修的两处

- **预处理链对干净图是过处理**：`ocr_preprocess`（`document_enhance` + `deskew` + `sauvola`）是给真实扫描件设计的，
  对已经接近二值的合成图会把字形削掉一半。`ocr_prepare_ink` 因此加了快路径：
  中间灰 `(64,192)` 占比 ≤ 5% 时只做极性归一，不跑完整预处理。灰阶图仍走老链路，行为不变。
- **空图不再抛错**：全白/无墨图走进 `complete_char_segmentation` 时，旧版会在 `merge_small_segments` 上
  `DecodeFailed`；现在返回空数组，`recognize_english` 回 `text=""`、`confidence=0.0`。

## 三、字形渲染为什么是圆点

`render_glyph` 把每个 5×7 置位单元画成半径 `0.9 * scale` 的**圆**，不是实心方块。
原因还是可分割性：`A`/`N`/`Z` 这类字符靠对角笔画相连，方块渲染后对角两格只有角接触，
四邻域连通域会把它切碎。圆点让对角中心距 `1.414s` 收进半径和 `1.8s`，字形自然连通。
几何仍与 `image.core/testgen` 的 `render_letters` 同尺寸（`(5+2m)s × (7+2m)s`），
但**极性相反**：testgen 出白底黑字，OCR 链要墨=亮，中间必须过 `ocr_prepare_ink`。

## 四、CLI 与门禁

```
imgtool ocrbench [--min F]          # 36 类 × 3 倍率 × 2 退化；不达标 exit_code=1
imgtool vision   <in> <out> --op gray|otsu|sauvola|shadow|normalize
```

`ocrbench` 的回执（单行 JSON）：

```json
{"cases":216,"hits":216,"accuracy":1,"clean_accuracy":1,"degraded_accuracy":1,
 "min_accuracy":0.85,"per_char":[{"label":"0","hits":6,"total":6}, …],
 "confusion":[],"ok":true}
```

失败时**不 raise**：`per_char` 与 `confusion` 照常回，`ok=false` + `code="ocr/accuracy_below_min"` + `exit_code=1`，
调用方才能知道是哪几个字符掉了、错到哪去了。

`scripts/check_ocr_accuracy.mjs` 是它进门禁的那层：默认下限 0.85，`--min` 可改，`--verbose` 打印未满分字符与混淆对，
末行 `=== ocr accuracy: PASS · 216/216 样本 · acc 1 · 下限 0.85 · clean 1 / degraded 1 ===`。
它是 `check_release_ready.mjs` 的第 18 项。

## 五、没承诺的部分

- 真实照片/截图里的字体（非这 36 类点阵）、透视、光照、粘连字：不在这个基准的射程内。
- 小写：模板默认 `case_sensitive=false`，`a-z` 折叠到 `A-Z`；开 `case_sensitive=true` 会按 62 类 × 3 倍率建 186 个模板，
  但样本集仍是 36 类大写字形，**没有小写字形库**。
- 中文：`chinese_ocr` 那套走的是另一条链路（字符分割 + 特征），本文件不覆盖。
