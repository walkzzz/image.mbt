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
| 滤镜 | 无、`/FlateDecode`（`Predictor 10–15` PNG 反滤波、`Predictor 2` TIFF 差分）、`/LZWDecode`（含 `/EarlyChange`）、`/DCTDecode`、`/ASCII85Decode`、`/ASCIIHexDecode`、`/RunLengthDecode`、`/CCITTFaxDecode`（G3 一维 / G4 二维），支持 `/Filter` 数组链式 | 复用 `zlib_inflate` 与 `decode_jpeg_pure` |
| 色彩空间 | `DeviceGray`(1) / `DeviceRGB`(3) / `DeviceCMYK`(4→3) | CMYK 用 `(255−c)(255−k)/255` 近似 |
| 位深 | 1/2/4/8/16 位分量；CCITT 固定 1 位 | 低于 8 位按 `255/(2^n-1)` 展开；16 位取大端高字节 |
| 蒙版 | `/SMask` 灰度软蒙版、`/Mask` 颜色键、`/Mask` 指向 1 位 stencil 图 | 单页单主图单 mask；颜色键只处理灰度与 RGB |
| 旋转 | `/Rotate` 0/90/180/270，沿父页树继承 | 最近祖先生效、子节点覆盖，不累加 |
| 调色板 | `/Indexed`：索引经查找表换 RGB | 底只支持 DeviceGray / DeviceRGB |
| 反相 | `/Decode [1 0]` 类反向映射 | 按通道取反，其他映射区间不重采样 |

## 明确不做

`/JPXDecode`、`/JBIG2Decode`、16 位以上的分量、
文本与矢量渲染。这些会以 `UnsupportedFormat` / `DecodeFailed` 抛出，不会静默给错图。

## 已知边界

- **图文混排**：M2 已走页树精确归属；仍不支持一页多图叠加（只取面积最大那张）。
- **加密 PDF**：支持 Standard security handler，覆盖 RC4 40/128（`/V 1`–`/V 2`）、AES-128（`/V 4` + `/CFM /AESV2`）
  与 AES-256（`/V 5` + `/R 5`–`/R 6` + `/CFM /AESV3`）。**用户口令与 owner 口令都收**：CLI 用 `--password PW`，
  库侧用 `pdf_page_images_all_pw` 等 `*_pw` 变体。AES-256 的文件密钥由 `Algorithm 2.B` 迭代哈希派生
  （R5 退化为单次 SHA-256），再 AES-256-CBC 解 `/UE` / `/OE`。仅非 Standard handler 与错口令会抛
  `UnsupportedFormat`。
- **超大文件**：全文扫描是 O(n)，100 MB 级别的文件建议先 `qpdf --qdf` 线性化。

## 验收

- 白盒 `image.codec/codec/pdf_wbtest.mbt` 8 项：PNG 反滤波 5 种、无滤镜 4×4 RGB、Flate + `Predictor 15`、
  `DCTDecode` 直通 JPEG、`/JPXDecode` 拒绝、图像计数与上限截断。
- e2e：自造 `_build/pdf_e2e.pdf`（无滤镜）与 `_build/pdf_e2e_flate.pdf`（Flate + predictor）
  经 `imgtool pdf` 各导出 `page-1.png`，再 `imgtool info` 复核 4×4。

## M10 已落地（0.1.81）

1. **加密 PDF（Standard security handler）**：按 Algorithm 2 从填充口令、`/O`、`/P`、`/ID[0]` 派生文件密钥，
   `R >= 3` 再补 50 轮 MD5；对象密钥按 Algorithm 1 用「文件密钥 + 对象号 + 代次」派生，AES 场合再把
   `sAlT` 拼接后交付一次 MD5，取前 16 字节。user 口令走 Algorithm 2 + 6（`/U` 校验），owner 口令走
   Algorithm 7 解 `/O` 拿到 user padding 再按 user 派生；40 / 128 位 RC4 与 AES-128 均通过真实样本端到端比对
   （含空口令、非空口令、owner 口令三组）；AES 密文按 16 字节块解开后剥掉 PKCS#5 填充。
2. **`/Decode` 通用区间映射**：不再只认 `[1 0]` 反相，按 `(v/255 - lo)/(hi - lo) * 255` 做线性映射并夹取，
   `[1 0]` 自动退化为反相、`[0 0.5]` 表示白点压缩、`lo == hi` 时退化为原值避免除零。
3. **`/ColorSpace` 间接引用**：支持 `7 0 R`、`[/ICCBased 6 0 R]`（读流字典 `/N`）、`/Indexed`、
   `/CalGray` / `/CalRGB` / `/Lab`。此前只要 ColorSpace 是间接引用就直接判「图像数据不足」。
4. **加密失败的显式化**：扫描对象后若判定为「加密但打不开」，直接抛 `UnsupportedFormat`，避免把噪声
   当像素画出来；`pdf_page_count` / `pdf_image_count` 这类不抛错入口统一降级为 0。

## M9 已落地（0.1.80）

1. `/RunLengthDecode`：长度字节 0–127 → 其后 `L+1` 字节原样输出；`128` → 结束；`129–255` → 紧随的
   1 个字节重复 `257-L` 次。三条边界都按规范收口：缺 `128` 时读到流尾即停、literal 段被截断时只输出
   实际存在的字节、重复码后面没有数据字节时跳过不崩。
2. 接入两处滤镜链：主图解码 `pdf_decode_image` 与 stencil 蒙版 `pdf_stencil_alpha`；与
   `/FlateDecode` 组合时可作为链的任意一环（测试覆盖 `[Flate, RunLength]`）。
3. 白盒 8 项：literal+EOD、repeat run、无 EOD、截断 literal、尾随重复码、1×1 图像、4×2 全白、
   与 Flate 链式。
4. 待做：加密 PDF、`/JPXDecode`、`/JBIG2Decode`、white-point（`/Decode` 非 0–1 区间）。

## M8 已落地（0.1.79）

1. `/CCITTFaxDecode`：`/K < 0` 走 G4（T.6）二维编码，`/K == 0` 走 G3 一维（每行前吃 EOL），
   `/K > 0` 走 G3 混合行（每行 EOL 后 1 bit tag：`1` = 1D、`0` = 2D，首行必须 1D；0.1.98 起）。
2. 码表：T.4 Table 1a/1b/2a/2b/3 全量内联（白/黑 terminating 0–63 + makeup 64–1728 + 扩展 1792–2560，共 195 项），
   按码长存 `Array[Map[Int32, Int32]]`，逐位累积 2–13 位查表。
3. 二维模式：V0/VR1–3/VL1–3 由参考行 `b1` 加减偏移；H 取两段 run（笔色决定白/黑表）；P 直接跳到 `b2`。
   `b1`/`b2` 按像素段跳过（同色段 + 反色段），对齐 `golang.org/x/image/ccitt` 的 findB 语义。
4. 参数：`/Columns` 缺省取 `/Width`、`/Rows` 缺省取 `/Height`；`/BlackIs1` 为真时整幅按位取反；
   输出宽度一律对齐到 `/Width`，多出的列补白，再交给 `pdf_expand_bits` 展开成 8 位灰度。
5. `/K > 0`（G3 混合行）与 TIFF `T4Options` bit0 共用一套语义；坏流（首行 2D / 位流截断）
   不抛异常，按行退化为黑，与 `/K < 0` 的失败策略一致。
6. 待做：加密 PDF、`/JPXDecode`、white-point（`/Decode` 非 0–1 区间）。

## M7 已落地（0.1.78）

1. `/Rotate` 沿父页树继承：最近祖先生效、子节点覆盖（含页写 `0` 覆盖父 `90`）。
2. 一页多图：`pdf_page_images_all` 每页导出全部图像，按面积降序；`imgtool pdf --all 1` 落盘 `page-1.png` / `page-1-2.png`。
3. stencil `/Decode [1 0]` 反相：黑白蒙版语义相反时 alpha 取反。
4. 待做：`/CCITTFaxDecode`、加密 PDF、`/JPXDecode`、white-point（`/Decode` 非 0–1 区间）。

## M6 已落地（0.1.77）

1. `/Mask` 指向 1 位 stencil 图（`/ImageMask`）时按 stencil 语义合成 alpha：0 透明、1 不透明。
2. 页级 `/Rotate` 90/180/270 输出旋转，宽高随之互换。
3. `/BitsPerComponent 16` 支持：大端取高字节降到 8 位。
4. 后续：加密 PDF、`/JPXDecode`。

## M5 已落地（0.1.76）

1. `/LZWDecode`：9–12 位变长码，支持 `/EarlyChange`（默认 1），字典满 4096 后停止扩张。
2. `/Mask` 颜色键：数值数组按 `2^bpc-1` 归一化到 8 位，命中像素 alpha 置 0；灰度与 RGB 各一条通路。
3. 回落路径（无页树时按对象顺序）也改走带蒙版解码，`/Mask` 与 `/SMask` 不再只在页树路径生效。
4. 待做：`/Mask` 指向 1 位 stencil 图的形式、页级 `/Rotate`、16 位分量、加密 PDF。

## M4 已落地（0.1.75）

1. `/Filter` 支持数组，按顺序应用滤镜：`ASCII85Decode` / `ASCIIHexDecode` / `FlateDecode` / `DCTDecode`。
2. `/Indexed` 调色板解码为 RGB；`/Decode` 数组反向映射按通道取反。
3. `imgtool pdf` 新增 `--page N`，只导出指定页。
4. `pdf_decode_image` 改为带对象表调用，`/Indexed` 的查找表可取间接引用。
5. 待做：`/Mask` 硬蒙版与颜色键、16 位分量、加密 PDF、`Predictor 3`（浮点）。

## M3 已落地（0.1.74）

1. `pdf_decode_image` 接 `Predictor 2`（TIFF 水平差分，8 位）；1/2/4 位分量经 `pdf_expand_bits` 展开。
2. `/SMask` 灰度蒙版合成为 alpha：RGB→RGBA、Gray→GrayA；mask 尺寸不一致时 `pdf_nearest_resize` 对齐。
3. 待做：`Predictor 3–9`（TIFF 行列差分 + PDP 组预测）、16 位分量、加密 PDF。

## M2 已落地（0.1.73）

1. 页树解析（`/Pages` → `/Kids` → `/Page`）+ `/Resources /XObject` 精确归属。
2. 多图页按面积取最大（0.1.74 起带 `/SMask` alpha）。
3. 待做（已在 M3 完成 `Predictor 2` 与 1/2/4 位）。

## M11 已落地（0.1.82）

1. **AES-256（`/V 5`，`/R 5`–`/R 6`）**：`Algorithm 2.B` 迭代哈希按 PDF 2.0 实现——退出判据是
   `i - 32`（不是 `i - 64`）、口令路径的 user key data 传空、`K1` 的拼接长度必须跟随每轮
   `K` 的实际长度（32 / 48 / 64 字节）。派生出的 32 字节密钥 AES-256-CBC 解 `/UE` 得文件密钥，
   再用 validation salt 复核 `/U[0..32]`。V5 的对象密钥即文件密钥本身，不再按对象号派生。
2. **本地表驱动 AES-128**：`Algorithm 2.B` 单文件要跑约 130 轮 256 块 CBC，`moonbitlang/x` 的
   恒时（GF 逐位乘）AES 实测 20.6s。改为库内自带 S 盒常量表 + 列主序轮函数（`SubBytes`/`ShiftRows`
   合并、`MixColumns` 用 `xtime`），同一个样本从 20.61s 降到 1.06s，且以 FIPS-197 附录 C.1
   密钥扩展（`w4 = d6aa74fd`）与单块向量 `69c4e0d8...` 固定住正确性。

## M12 已落地（0.1.84）

- **口令传参**：`pdf_scan_objects(data, pw)`、`pdf_apply_encryption(objs, data, pw)` 一路带口令；
  `imgtool pdf <in> <out> --password PW`。库侧新增 `pdf_password_bytes(pw)`（UTF-8），并保留无后缀的
  `pdf_page_images_all` 等五个函数（内部传空口令，行为向后兼容）。
- **user / owner 双路径**：legacy（`/R 2`–`/R 4`）先按 user 口令派生并核对 `/U`（Algorithm 5 的顺序是
  `MD5(padding ‖ /ID[0])` → `RC4(文件密钥)` → 19 轮递增 key），不通过再用 Algorithm 7 解 `/O` 拿到 user
  padding 重派。R6 的 owner 路径走 `/O[32..40]` 校验、`/O[40..48]` 解 `/OE`，`udata` 是 `/U` 的整 48 字节。
- **错口令的语义**：状态 3 → `decode/password_required`（0.1.85 起与「方式不支持」分开），不再静默解出噪声图。

## M13 已落地（0.1.85）

- **状态码三分**：`pdf_apply_encryption` 返回 `0`（未加密）/ `1`（解开）/ `2`（方式不支持）/ `3`（方式支持但口令错/缺失）。
  判定由 `pdf_crypt_supported(edict)` 给出：`/Filter` 必须是 `Standard`、`/V 1..5`、`/R 2..6`、`/O` 至少 32 字节、
  legacy（`/V`、`/R` 均 ≤4）时 `/Length` 必须在 40..128。
- **错误面稳定码**：新增 `ErrorCode::PasswordRequired`（`password_required`），投影规则是
  `DecodeFailed` 消息含「口令」→ `Decode(PasswordRequired, msg)`；`image_error_hint` 给出「向调用方索取口令，
  不要盲目重试同一口令」。CLI 直接输出 `{"ok":false,"code":"decode/password_required",...}`。
- **白盒**：`pdf/crypt/supported-scope`（Standard/非 Standard、`R=7`、`Length=20`、缺 `/O` 五种边界）、
  `pdf/crypt/apply-status-split`（空口令 → 1、错口令 → 3）、`error/password-required-code`（投影与 hint）。

## M13 续（0.1.86）

- **`/P` 的无符号写法**：不少写出端（pypdf 就是）把 `/P` 写成 `4294967292`（语义上等于 `-4`）。`Double → Int32`
  会饱和成 `2147483647`，派生 seed 里的 4 字节变成 `ffffff7f`，filekey 全错；`pdf_crypt_u32` 按 32 位有符号视图
  归一化后得到 `fcffffff`。
- **中文口令端到端**：pypdf 生成的 RC4-128 样本，`--password 中文口令` 与 owner 口令都能导出，像素与明文逐值一致；
  白盒用真实常量钉死 filekey `58378d0678cc136bad39db87079f8407`，避免以后再犯「只在 ASCII 口令上验证」的错。

## M13 续（0.1.87）

- **`/Perms` 自检（R5/R6）**：第 16 字节字段用文件密钥做 AES-256-ECB（单块，等价于 IV 全 0 的 CBC）解开，
  期望 `[8..12]` 是魔数 `Tadb`、`[0..4]` 是 `/P` 的小端 4 字节、`[4..8]` 是 `FFFFFFFF`。前两条任一不满足即判
  「权限字段被改」；缺 `/Perms` 时按「无从校验」放行（旧样本可能没有）。
- **状态码扩到四位**：`pdf_apply_encryption` 现在返回 `0` 未加密 / `1` 解开 / `2` 方式不支持 / `3` 口令错 /
  `4` 权限字段被改。`4` 映射到稳定码 `permission_tampered`（`decode/permission_tampered`），与「口令错」
  严格分开——口令对但权限被改，说明文件被人动过，不能按成功放行。
- **AES 密钥扩展泛化**：`pdf_crypt_aes_expand` / `pdf_crypt_aes_block` 原先写死 176 字节轮密钥 + 10 轮，
  32 字节密钥会被**静默截断成 AES-128（取前 16 字节）**。因为 `Algorithm 2.B` 只用 128 位，这个错一直没暴露，
  是 `/Perms` 的 AES-256-ECB 把它逼出来的。现在按 `Nk = keyLength/4` 推轮数（10/12/14），并补 AES-256 特有的
  `i ≡ 4 (mod 8)` 只做 SubWord 分支；FIPS-197 C.2 / C.3 向量钉死。
- **白盒**：`pdf/crypt/perms-check`（自造通过 / P 不符 / 密文翻位 / 缺省放行）、`pdf/crypt/aes192-256-kat`、
  `error/permission-tampered-code`（与 `password_required` 互不误判）。

## M14（0.1.88）交叉引用链与对象流

- **从「全文扫描」升级为「xref 权威 + 扫描兜底」**：读 `startxref` 定位最后一个交叉引用区，沿 `/Prev` 走完整条链，
  **新的覆盖旧的**（`insert if absent` 顺序倒着走）。扫描仍然保留——xref 坏掉的破文件照旧能读，但 xref 说得上的事以它为准。
- **经典表与交叉引用流都能解析**：经典表按 `start num` 分段逐行读 7 字段（容忍 `\r\n`/紧凑 19 字节），
  交叉引用流按 `/W`（宽 0 视为缺省列）+ `/Index` 切行，`/Predictor 12`（PNG Up）反预测。混合文件（`/XRefStm`）
  把流里的压缩条目并进来。
- **释放条目生效**：增量更新里被标成 `f` 的对象号，不再从扫描结果里复活——这是「文档被编辑过」时最容易被读错的地方。
- **对象流（`/Type /ObjStm`）**：`/N` + `/First` 切出 `对象号 → 偏移` 表，逐条 `parse` 后写回。现代写出端（Acrobat、
  打印驱动、浏览器另存）常把页树、资源字典全压进对象流，不展开就等于「页数 0」。
  **必须等解密之后展开**：对象流的载荷本身是被加密的整块流。
- **不会复活旧版本**：展开对象流时按权威表核对——只有「表说它在这个流里」的对象才落地，已被新段用偏移直指的对象不被旧流覆盖。
- **加密路径的 trailer 也换成链上最新那份**：多份 `trailer` 的文件里，只有 `startxref → /Prev` 链首有效，之前的「向后找最后一个 `trailer` 关键字」在混合/增量文件上会读错段。

**验证**（样本全部有参考实现对照）：
- 手搓经典表 + 增量更新：`xr_base` 原像素 / `xr_incr` 取反像素 / `xr_free` 释放后新图，pypdf 与像素逐值一致。
- 手搓对象流 + 交叉引用流：`xr_objstm`、`xr_objstm_pred`（带 `/Predictor 12`），pypdf 与 MuPDF 都能打开，导出像素与明文一致。
- PyMuPDF 写出的 1.7 文件、11 组加密矩阵、M3–M9 全部样本零回归。
- 白盒 8 条：`pdf/xref/{startxref-missing, classic-table, incremental-newest-wins, free-entry-hides-object,
  objstm-expand, objstm-does-not-resurrect, stream-predictor-12, broken-startxref-falls-back}`。

## M15（0.1.89）间接 `/Length` 与「加密 + 对象流」组合

- **间接 `/Length` 两段收口**：`/Length 12 0 R` 在真实文件里极常见，但流数据必须先切出来才能放进对象表，形成先有鸡还是先有蛋。
  做法是扫描时记录每条流的**载荷起点**（`pdf_wrap_stream_pos`），先按 `endstream` 关键字切一版；全部对象到位后
  `pdf_resolve_lengths` 按真值重切。解密前跑一次（AES 按长度切块，密文长度必须准），对象流展开后再跑一次
  （`/Length` 的数值对象本身可能压在对象流里）。
- **为什么非修不可**：载荷里恰好含 `endstream` 这 9 个字节的流（二进制图像数据里并不罕见），按关键字切会直接截断，
  表现为「图像数据不足」或半张图错色。样本 `xr_len_indirect.pdf` 的像素值就拼成了 `endstream`，修复前必然截断。
- **加密 + 对象流 + 交叉引用流三件套**：`enc_objstm.pdf`（AES-256、`/ObjStm`、`/Type /XRef`、图像 `ICCBased`）
  端到端导出，像素与明文逐值一致。这条组合把三条链路串起来验证：xref 流定位 → 解密（对象流的载荷是被加密的整块流）
  → 展开对象流拿到页树 → 页内最大图 → 滤镜解码。顺序错了任何一步都读不出来：先展开后解密会解出乱码，先解密后校验
  也会因为表没建好而拿错对象。

**白盒 +2**：`pdf/xref/indirect-length-reslice`（载荷含 `endstream` 时按真值重切到 17 字节）、
`pdf/xref/indirect-length-bad-target`（目标缺失/非数字/越界都保持原样，不能拿垃圾长度去切）。

## M16（0.1.90）跨代对象与对象密钥派生

- **代（generation）第一次真正参与解密**：对象头 `N G obj` 里的 `G` 以前只用来判「是不是合法对象头」，
  解密时一律按 0 代派生对象密钥。加密 PDF 的对象密钥是 `MD5(文件密钥 ‖ 对象号 3 字节 ‖ 代 2 字节)`，
  代错了密钥就错，整条流解出乱码且长度不变——这类错误最容易被当成「图像数据坏了」误判。
- **链路打通**：扫描时把每条的代记进 `gens`；xref 补读的对象从偏移处的对象头取；压缩对象（`/ObjStm`）
  按规范恒为 0 代，展开时显式置 0，避免继承到被覆盖的旧代的代。
- **验证**：`enc_gen3.pdf`（4×4 DeviceGray，图像对象写成 `7 3 obj`，RC4 128 位、空用户口令/`owner` 所有者口令）
  端到端导出的像素与明文逐值一致，pypdf 独立实现读出的解码字节也一致。密文由 Python 手写 MD5+RC4 生成，
  不是用本库自己加密再自己解，避免自证。

**白盒 +1**：`pdf/xref/gen-from-header`——同一段密文配两段文档，一段对象头写 `7 3 obj`、一段写 `7 0 obj`，
前者必须解出明文，后者必须解错。老实现两段都会走 0 代路径，测试直接钉住这条回归。

## M17（0.1.91）`/Perms` 位校验与「释放却仍被引用」的对象

- **`/Perms` 补了 `[4..8] == FFFFFFFF`**：这 4 个字节是规范固定值，改了就是被动过，属于可以硬校验的一类。
- **`[12]` 的 EncryptMetadata 标记（`‘T’/‘F’`）刻意不校验**：写进规范的东西不一定每个生产者都照做。
  实测 MuPDF/PyMuPDF 产出的 AES-256 文件这一位就不是 T/F，硬查会直接把合法文件判成「权限被篡改」——
  这正是最糟的一类误判：文件没问题，工具先拒绝。教训是「规范里的固定值」要分两类对待：
  生产者普遍遵守的（`Tadb`、`/P` 小端、四个 FF）可以硬查，其余的先实测再决定。
- **被 xref 标成 free、却仍被活对象引用的对象**：坏文件里不少见（增量更新删了对象忘了改页树）。
  完全按「已删除」处理会静默少页；全按「还在」处理又会让真正的增量删除失效。现在的做法是：
  xref 应用时先摘下来留底（`freed`），对象流展开后再跑一遍 `pdf_xref_prune_freed`，
  **只有被活对象引用**才把留底的那份捡回来，没人引用就真删。
- 引用遍历 `pdf_obj_refers_to` 递归上限 32 层，防止坏文件靠深层嵌套把栈打穿。
- **端到端**：`xr_free_ref.pdf`（`Kids [3 0 R 5 0 R]`，5 号页与 6 号图在 xref 里都标 `f`）
  修复前只导 1 页，修复后 2 页 2 图，两页像素分别为 A / B 且逐值一致；pypdf 对同一文件的处理是
  打一行 `Object 5 0 found` 警告后照样读出 2 页，行为对齐。

**白盒 +2**：`pdf/xref/free-but-referenced`（被引用捡回、没人引用仍删）、`pdf/xref/refers-to-depth`（嵌套数组/字典挖引用、深度上限）。

## M18（0.1.92）加密字典畸形：状态 5 与 `encrypt_dict_corrupt`

M17 之前，一切「打不开的加密 PDF」只有两个出口：2（方式不支持，去换工具）、3（口令不对，去要口令）。
但真实坏文件里还有第三类：字典本身缺项或被截断——`/O` 只有 16 字节、V5 缺 `/UE`/`/OE`、
legacy 的 `/Length` 写成 512。这类文件换工具打不开、换口令也打不开，报 2 会让调用方无限换工具，
报 3 会让用户无限试口令。

- `pdf_crypt_classify` 返回三态：`CryptUnsupported`（算法层：非 `Standard`、`/V`/`/R` 越界）、
  `CryptBroken`（结构层：`/O` < 32；V5 `/U` < 48 或缺 `/UE`/`/OE`；legacy `/Length` ∉ 40..128 或 `/U` < 32）、
  `CryptUsable`。判定顺序是**先算法、后结构**：算法都不认识就没必要谈结构完不完整。
- `pdf_apply_encryption` 用 `match classify` 直接返回 5/2，`pdf.mbt` 里 `st == 5` 抛
  「加密字典不完整——…换口令也打不开，文件本身已损坏」。
- 新稳定码 `encrypt_dict_corrupt`：`image_error_from_load` 里排在「权限」之后、「口令」之前。
  顺序在这是有语义的：一条消息若同时含「加密字典」和「口令」（我们的文案正是如此），
  必须先归字典损坏，否则「换口令」的提示会把人带偏。
- **代价是要修旧白盒**：`V5` 缺键原本断言 2，现在必须断言 5；`decrypt-streams` 原本只给 `/O`
  （`check_u` 在 `/U` 缺失时「无从校验」放行），现在会被判字典损坏——补算出与 `/O` `/P` `/ID`
  自洽的 `/U = RC4(MD5(pad+O+P+ID0)[:5], pad)` 才算合法。这反而让那个测试变成真的走认证路径。
- **端到端**：三份畸形样本（`/O` 16 字节、`/Length 512`、V5 缺 `/UE`）统一 `decode/encrypt_dict_corrupt`；
  `enc_gen3`（RC4 128 + 3 代）、`enc_objstm`（AES-256 + `/ObjStm`）、`xr_free_ref`、`xr_len_indirect`
  四份合法样本像素逐值不变——细分错误码不能顺手动到能解的文件。

**白盒 +3**：`error/encrypt-dict-corrupt-code`、`error/encrypt-dict-corrupt-priority`、
`error/password-required-unaffected`；`pdf/crypt/shape-classify` 改写为三态七场景。

## M19（0.1.93）专色与 `/Indexed` 的 ICCBased 底

专色（spot color）在印刷件里很常见：图稿只存 1 个 tint 采样，颜色靠 `/Separation` 声明的
「替代空间 + 色调变换函数」现算。之前这类图按 3 通道硬读，得到的是**静默的乱色**——
比报错更糟，因为调用方看不出哪里错了。

- `pdf_cs_spot` 解析出 `PdfSpot{ alt_ch, c0, c1, n }`：支持 `/Separation` 与单分量 `/DeviceN`、
  `/FunctionType 2` 色调变换、`DeviceGray`/`DeviceRGB` 替代空间。单值 `C0`/`C1` 配 RGB 时
  按规范复制到三通道，避免「只变红通道」这类半对半错的结果。
- `pdf_spot_to_color` 逐样本算：`k = (t/255)^n`，`v = C0 + k·(C1-C0)`，钳到 `[0,1]` 回字节。
  `n=1` 时直接线性，省掉一次 `pow`。
- `pdf_ln` / `pdf_exp` 自己实现：先归一到 `[1/√2, √2)` 再用 atanh 级数（`ln y = 2(z+z³/3+…)`），
  区间压缩后 11 项误差已远小于 1/255。白盒 `pdf/spot/log-exp` 用 `ln2`、`ln10`、`e`、`1/e`
  四个已知值钉住，误差阈值 0.001。
- **拒绝也要有信息量**：多分量 `/DeviceN`、非 Type2 函数、`/DeviceCMYK` 替代空间 → `unsupported_format`，
  消息里写清「只支持单分量 + Type2 + Gray|RGB」。这类文件不能靠猜像素值敷衍过去。
- `/Indexed` 的底色空间改为统一走 `pdf_cs_channels`，于是 `[/Indexed [/ICCBased 7 0 R] hival lookup]`
  这种「调色板 + ICC 底」的常见组合从「报不支持」变成能读；4 通道底（CMYK/DeviceN）仍明确拒绝。

**端到端**：`spot_sep.pdf` 的 4×1 图（tint 0/85/170/255，`C1=[1 0 0]`）导出像素逐值等于
`(0,0,0) (85,0,0) (170,0,0) (255,0,0)`——不是「近似红色」，是每个字节都对；
`idx_icc.pdf` 三个索引导出 `(255,0,0) (0,255,0) (0,0,255)`；`spot_devn2.pdf` 明确报不支持。
既有四份加密/xref 样本像素逐字节不变。

**白盒 +4**：`pdf/spot/classify`（六种结构分支）、`pdf/spot/tint-math`（线性/平方/非零 C0 端点）、
`pdf/spot/log-exp`（自造数学函数对标已知值）、`pdf/spot/channels`（通道数与深度上限）。



## M20（0.1.94）JPEG 四分量 CMYK / YCCK

印刷件与「Word 导出 PDF」里经常出现四分量 JPEG：图是 CMYK 编的，直接进 PDF 的 DCTDecode
或单独一张 .jpg。之前 `decode_jpeg_pure` 遇到 4 分量是把前 3 个分量当 YCbCr 直接解——
不报错，出的是**整幅偏色的乱图**。M20 把它变成能解、且和 libjpeg 逐字节对齐。

- **APP14 才是颜色判据**：`jpeg_parse_header` 记 `adobe_transform`（`-1` 无该段 / `0` CMYK / `2` YCCK）。
  段内布局是 `"Adobe"(5) + version(2) + flags0(2) + flags1(2) + transform(1)`，所以 transform 落在
  段起点 **+13**，短于 14 字节直接忽略。第一版按 `+11` 读，落在 flags0 上——虽然样本恰好也是 0，
  靠白盒把偏移钉死才没把错值带进发版。
- **倒置油墨量**：Adobe 的四分量样本是倒置的（0 = 满墨、255 = 无墨），合成是 `r = C·K/255`
  而不是 `(1-C)(1-K)`。`jpeg_cmyk_to_rgb` 里 `transform == 2` 先按 YCbCr 解前三个分量，
  再 `255 - v` 取补回倒置空间（与 libjpeg `ycck_cmyk_convert` 同序），最后统一合成并钳制。
- **平面管线不用改**：`jpeg_decode_scan` / `jpeg_decode_progressive` 本来就按 `num_components`
  分平面，`jpeg_planes_to_rgb` 加一个 `nc == 4` 分支即可；色度上采样、restart、progressive
  全部复用，四分量自然跟着走。
- **`/Decode` 与 `/ColorSpace` 不再参与**：PDF 的 DCT 分支直接返回 JPEG 自带颜色，
  `/Decode [1 0 1 0 1 0 1 0]` 这类「把 CMYK 反相」的老写法因此不生效——JPEG 的 APP14 已经
  决定了色彩，重复取补会得到负片。这一条写进 `docs/known-gaps.md`，不假装支持。

**端到端（对照 Pillow/libjpeg）**：`g32_jpeg_cmyk_4x4.jpg`（4:4:4 Q100，16 个色块覆盖
纯青/品/黄/黑/白/半墨）与 `g33_jpeg_cmyk_sub_4x4.jpg`（4:2:0）导出 PNM 后与 Pillow 的
RGB 结果**逐字节相同**（maxdiff=0，含子采样那个）；同一张图塞进 PDF 的 DCTDecode 走
`imgtool pdf --all` 导出 PNG，48 字节 RGB 与参考件完全相同。

**白盒 +10**：`jpeg/cmyk/math-inverted-ink`（端点与半墨）、`math-clamp`（越界样本）、
`math-ycck`（YCCK 取补，灰色 + 已知青色→红）、`ycck-differs-from-cmyk`（防分支死代码）、
`app14-transform`（缺段/0/2/非 Adobe 关键字）、`app14-inserted-decodes-same`（插段不影响 3 分量像素）、
`four-component-header`（分量数不被通道上限截断）、`planes-to-rgb` / `planes-to-rgb-ycck` /
`planes-to-rgb-subsampled`（自造头部直接驱动 4 分量组装分支，含子采样上采样）。

**门禁**：新增 `scripts/check_jpeg_cmyk_samples.mjs`（2 个样本、逐字节、容差 0/1），
接进 `check_release_ready`，总数 25 → 26 项。

## M21（0.1.95）内联图像 `BI … ID … EI`

一直到 M20，`pdf.mbt` 里**没有任何内容流解析**：图只从 `/Resources /XObject` 里找，所以由
LaTeX / ps2pdf / 部分扫描仪产出的「图像直接写在内容流里」的 PDF，整份文件导出 **0 张图**。
不是解错，是根本没看见。M21 补上这条通路。

- **内容流**：`pdf_page_content_bytes` 取 `/Contents`（单个流或流数组，数组按顺序拼接、段间补换行），
  `pdf_content_stream_bytes` 只认内容流会用的滤镜（`Flate` / `LZW` / `A85` / `AHx` / `RL`）。
  遇到不认识的滤镜返回空——**内容流解不开不该让整份 PDF 读图失败**，这条容错贯穿到最外层。
- **词法扫描**：`pdf_inline_images_of` 按「完整词」找 `BI`，随后是 `/Key value` 对，直到 `ID`；
  `ID` 之后**恰好一个**空白字节是数据起点；结尾 `EI` 要求前接空白、后接空白或分隔符。
  二进制载荷里碰巧出现 `EI` 会切错，但这类文件本来就不能用无滤镜内联（producer 会用
  `ASCIIHex` / `Flate`），写进 known-gaps 而不是假装没有。单张图解析失败（伪 `BI`、坏参数）
  只跳过它——`pdf_inline_one_at` 独立成函数就是为了这个。
- **键缩写**：`pdf_inline_key` 映射 `/CS→/ColorSpace`、`/W→/Width`、`/H→/Height`、
  `/BPC→/BitsPerComponent`、`/F→/Filter`、`/DP→/DecodeParms`、`/D→/Decode`、`/IM→/ImageMask`、
  `/I→/Interpolate`。值侧的 `/G` `/RGB` `/CMYK` 由 `pdf_inline_cs` 归一成全称；`/CS` 的**数组形式**
  （`[/I /RGB …]`）明确报 `UnsupportedFormat`——缩写 `/I` 与 `/Interpolate` 同名，瞎猜只会解出错色。
- **解码复用**：`pdf_decode_image` 拆成「薄壳 + `pdf_decode_image_core(dict, payload)`」两层，
  XObject 与内联图共用同一套滤镜 / 位深 / `/Decode` / 专色 / CMYK 逻辑，没有第二条实现分叉。
- **接线**：`pdf_page_images_all_of` 在 XObject 之后追加内联图（内容流顺序）；
  `pdf_page_image_of` 在没有图像 XObject 时退回第一张内联图，否则「整页只有内联图」会被报成无图。

**顺手修掉的 CLI 坑**：`imgtool pdf … --all` 文档写的是裸 flag，但 `parse_flags` 把裸 `--all`
记成字符串 `"true"`，`flags.int("all", 0)` 解析失败回落 0——文档与行为不一致，一页多图永远只出第一张。
新增 `Flags::on`（认 `true`/`1`/`yes`/数字/`0`/`false`/`no`），`cmd_pdf` 改用它。

**端到端（对照 MuPDF 渲染）**：手造三份 PDF（页面尺寸 = 图像尺寸，`cm` 1:1 摆放），
PyMuPDF 按 1:1 渲染整页当参考件，`imgtool pdf … --all` 导出后逐像素比：

| 样本 | 内容 | 结果 |
| --- | --- | --- |
| `g34_pdf_inline_raw.pdf` | 4×4 RGB，无滤镜 | 4×4 maxdiff=0 |
| `g35_pdf_inline_flate.pdf` | 4×4 Gray，`/F /Fl` | 4×4 maxdiff=0 |
| `g36_pdf_inline_two.pdf` | 4×4 Gray + 4×4 RGB（`/F /AHx`），一页两张 | 2 张，各自 maxdiff=0 |

**白盒 +18**（`pdf_inline_wbtest.mbt`）：无滤镜 RGB、缩写键 + Flate、ASCIIHex、`/D [1 0]` 反相、
一页两张的顺序、无 XObject 时页树接口兜底、`/Contents` 为数组、`/CS` 数组拒绝、`/IM` 拒绝、
缺 `/H` 报 `DecodeFailed`、键缩写映射（含 `/H` `/F` `/D` `/L`）、`pdf_inline_cs` 归一、
内容流未知滤镜只丢内联图不报错、页没有 `/Contents`、缺 `EI` 时按到 EOF 取载荷、
全称键 + `/F` 数组 + TIFF `Predictor 2`、1 位内联、以及「文本串里写着 `BI ID EI`」
仍能拿到真实那张图（这张逼出了下面那条容错）。
另有 CLI `Flags.on` 一条（10 个断言组合）。

**一张坏图只跳过自己**：`pdf_inline_one_at` 把「单张内联图」的解析独立出来，调用方
`try … catch` 跳过它继续往后扫。第一版把解析和扫描写在一起，一个伪 `BI`（比如文本串里恰好
出现这两个字母）就让整页的内联图全丢——测试里那句 `(BI ID EI) Tj` 就是干这个的。

**门禁**：新增 `scripts/check_pdf_inline_samples.mjs`（3 个样本、逐字节、对照 MuPDF 渲染，
一页两张时按左右各半切开对照），接进 `check_release_ready`，总数 26 → 27 项。


## M22（0.1.101）DCT 图像的 `/Decode`：映射点必须在样本域

M20 把四分量 JPEG 解成 RGB 之后，`/Decode` 就再没参与过——`decode_jpeg_pure` 直接返回
「色彩已定」的 RGB，PDF 层拿不到 CMYK 样本，也就无处施加映射。GAP-60 记的就是这件事：
老式产出方把 CMYK 样本按「实色油墨」写（没走 Adobe 的倒置惯例），再靠
`/Decode [1 0 1 0 1 0 1 0]` 翻回正片；我们忽略 `/Decode`，导出的就是负片。

**先定语义，再改代码**。用 Pillow 12.3 造一枚「样本即实色油墨」的 CMYK JPEG，
分别放进三份只有 `/Decode` 不同的 PDF，拿 MuPDF 渲染：

| PDF | MuPDF 渲染 | 说明 |
| --- | --- | --- |
| 正片样本 + 无 `/Decode` | 正片 | MuPDF 对 DCT 四分量按「样本即实色」处理，不解 Adobe 倒置 |
| 反相样本 + `/Decode [1 0 …]` | 负片 | 说明 MuPDF **确实**在 CMYK 样本域应用了 `/Decode` |
| 反相样本 + 无 `/Decode` | 正片 | 与第一行同一张图，只是写法不同 |

结论有两条，都说清楚再动手：

1. `/Decode` 作用在 **DCT 解码出的样本域**，且四分量必须在 CMYK 合成之前。反相 CMYK
   再合成（`r = C·K/255`）与合成后反相 RGB 是两个不同的函数，K 不为端点时必然分叉。
2. **MuPDF 与本库对「Adobe 倒置」的口径相反**：MuPDF 把 DCT 四分量样本直接当实色油墨，
   本库跟 libjpeg/Pillow 一样先解倒置。这是既有事实（M20 的 g32/g33 就是按 libjpeg 逐字节
   对过的），本次不改，记进 known-gaps（GAP-68），并因此**不拿 MuPDF 当 CMYK 的参考件**。

**实现**：`jpeg_planes_to_rgb` 加可选 `sample_map`（每通道一对 `[lo hi]`，即 `/Decode` 语义），
映射点在读样本之后、合成之前；`jpeg_decode_sample` 是线性映射 + 夹取 + 四舍五入，
`jpeg_map_inverted` 负责「倒置域 ↔ 实色域」的一次往返（`255 - map(255 - v)`）。
`decode_jpeg_mapped` 是 PDF 专用入口：长度不足 `2·nc` 或全为 `[0 1]` 时直接退回
`decode_jpeg_pure`，保证「没有 /Decode」的文件字节不变。三分量走的是**合成后**映射——
`/Decode` 定义在输出色空间（RGB）的样本上，不是 JPEG 内部的 YCbCr；顺序搞反会得到
「反相后的青色发绿」这类错色（白盒测试里钉住了）。

**样本（`benchmarks/golden/`）**：

| 样本 | 内容 | 参考件 | 结果 |
| --- | --- | --- | --- |
| `g46_pdf_dct_cmyk_decode.pdf` | 32×24 CMYK，反相样本 + `/Decode [1 0]*4` | Pillow 解同一枚 JPEG 后在 CMYK 域翻回来 | maxdiff=0 |
| `g47_pdf_dct_gray_decode.pdf` | 32×8 灰阶 + `/Decode [1 0]` | MuPDF 1:1 渲染 | maxdiff=0 |
| `g46_pdf_dct_cmyk_nodecode.pdf` | 同一枚 JPEG，去掉 `/Decode` | 对照 g46 正向 | maxdiff=255（负向） |

CMYK 那条为什么能要求逐字节：参考件是 Pillow 解**同一枚** JPEG，量化噪声两边一致；
灰度没有色彩转换，MuPDF 与本库必然同值。

**白盒 +8**（`pdf_dct_decode_wbtest.mbt`）：映射取值（恒等/反相/白点/夹取/舍入）、
倒置域往返（含 ±越界夹取）、恒等判定、四分量映射点（用半墨像素把「合成前映射」
与「合成后反相」区分开）、恒等与长度不足的退化、灰度与三分量、端到端与 `decode_jpeg_pure`
逐字节互补、`/Decode` 字典取值。

**门禁**：新增 `scripts/check_pdf_dct_decode.mjs`（2 正向逐字节 + 1 负向），
接进 `check_release_ready`，总数 28 → 29 项。
