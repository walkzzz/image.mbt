# Sprint S43 冲刺卡（0.1.100）：TIFF `FillOrder=2` 覆盖非 CCITT

> 路线图：[docs/roadmap.md §12](roadmap.md) 的 C 类（有语义缺样本）。
> 目标：把 `FillOrder=2` 从「只有 CCITT 能用」扩到 8-bit 的无压缩 / PackBits / Deflate，
> 并用 libtiff（Pillow）独立确认的样本钉住像素。

## 为什么做

`FillOrder`（tag 266）在 0.1.96 就接进了 CCITT 路径（GAP-58），但非 CCITT 的 8-bit 文件
声明 `FillOrder=2` 时我们直接 `UnsupportedFormat` 拒绝（GAP-62）。这类文件不是不存在：
传真/扫描链路、部分老库写出的 TIFF 都会把 tag 266 写成 2。拒绝本身没错（不静默解错），
但「明确支持、明确报错」里显然前者更好，而且实现只差一条已经存在的 `tiff_reverse_bits`。

## 交付

- **T1 反转位置按外部实现定，而不是按直觉定。**
  直觉是「解压之后、解释像素之前反转」，但 Pillow 12.3（libtiff）实测结果是：
  tag 266=2 时 libtiff 把 strip **原始字节** 反转回来再解压——所以 Deflate 样本里
  zlib 流本身是位反转的，直接喂 inflate 会报 `incorrect header check`。
  实现据此新增 `tiff_strip_payload(data, fill_order)`，在「拿到 strip 原始字节」处反转；
  LZW / PackBits / Deflate 三个解压入口各接一次，无压缩分支在拼完 strip 之后接一次。
- **T2 删掉非 CCITT 的 `UnsupportedFormat` 拒绝**，只保留 `FillOrder` 值域校验（≠1/2 报错）。
- **T3 golden 样本 3 个**（各 3 strip，覆盖多 strip 组装）：
  `g43_tiff_fill2_raw_256x192` / `g44_tiff_fill2_packbits_256x192` /
  `g45_tiff_fill2_deflate_256x192`。生成方式：g16 原图按同样压缩写一次 → 逐 strip 原始字节
  位反转 → IFD 插 tag 266=2；参考件是 Pillow 解 g16 的 RGB raw（147,456 字节）。
  生成后立刻用 Pillow 回读校验，验不过不落盘。
- **T4 新门禁** `scripts/check_tiff_fillorder.mjs`：3 正向逐字节 + 2 负向
  （tag 266=3 必须拒绝；tag 2→1 后结果必须与原图不同）。
- **T5 顺手修两处真错**（造样本时暴露，见下「发现」）。
- **T6 白盒**：`tiff_fillorder_wbtest.mbt` 里「8-bit + FillOrder=2 必须拒绝」改成
  「解出且等于逐字节位反转，且预反转后与 FillOrder=1 逐字节相同」；新增 Deflate 一对
  （压缩流反转才解得开 / 没反转必须失败），钉住反转时机。

## 发现（都不是 FillOrder 引入的）

1. **`tiff_deflate_decode` 只认 stored 块**：真实 Adobe Deflate 一律报「仅支持未压缩块」，
   等于 Compression=8 在野外不可用。改为复用 `@util.zlib_inflate`（PNG/PDF 同一份），
   GAP-65 闭环。
2. **多 strip 行组装按 strip 内行号取源**：`row_start = r * width * bpp`，而 `decompressed`
   是所有 strip 首尾相接，第 2 块及以后全读错（3 strip 样本后 107 行错）。改成
   `(row + r) * width * bytes_per_pixel`，GAP-67 闭环；非 FillOrder 的普通 PackBits/Deflate
   多 strip 文件同样归零。
3. **TIFF LZW 解不开真实文件**：入口把 `data[0]` 当「初始码长」，还要求 CLEAR 码带
   `code_len + 1` 位、位流 LSB-first；标准 TIFF LZW 是 9 位起、MSB-first、没有这层头。
   Pillow 的 LZW 样本报「TIFF LZW 初始码长无效」。本轮不造 LZW 样本（造了也只能当负向），
   单独立项 **GAP-66**，重写方案写在 known-gaps 里。

## 验收

1. `node scripts/check_tiff_fillorder.mjs` **5/5 PASS**（3 正向 diff=0 + 2 负向）。
2. `moon test image.codec/codec` 全绿（942 条）。
3. `moon check --deny-warn --target all` EXIT=0；四目标测试 7,873 / 7,831 / 7,824 / 7,824 全绿；
   `check_release_ready` **28/28 PASS**（含新增的 `tiff_fillorder` 项）、`moon fmt --check` 通过、
   `check_docs` failed=0、`check_pages` 81 checks PASS、`check_version` 22 项 ok。
4. 覆盖率复测 **43,943 / 48,777 = 90.09%**（门槛 90；`docs/coverage.json` 已同步，`sync_pages` 12 槽位）。
5. 普通（非 FillOrder）多 strip PackBits / Deflate TIFF 也逐行归零（同一处修复的旁证）。

## 明确不做

- **不改 LZW**：它是独立解码器重写（MSB-first、9 位起、码宽切换点、CLEAR 重置字典），
  塞进本 Sprint 会让「一个 patch 一件事」失效，见 GAP-66。
- **不做 Predictor（tag 317）**：本实现的非 CCITT 路径根本没有 Predictor 分支，
  所以「反转与 Predictor 的先后」在本库里不成立；哪天真加 Predictor，反转仍应在解压前。

## 风险

1. 反转位置一旦搞错，8-bit 压缩文件会「解出图但全错」——所以样本必须由外部实现回读确认，
   且负向项要求「tag 2→1 结果不同」，防止分支退化成空操作。
2. 三条正向都是 256×192、3 strip，覆盖不到「单 strip + 超大行」；已知边界写在本文档，
   不宣称覆盖所有 strip 布局。
3. 生成样本的脚本是临时工具（`_gen_fill2.py`），按 R16 在提交前删除；样本与参考件进仓库，
   生成方法写在本卡与 CHANGELOG 里，后续可用同样步骤复现。