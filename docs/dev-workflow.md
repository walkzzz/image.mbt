# 开发流程与质量门禁（image.mbt）

这份文档写「怎么在这个仓库里安全地改一行代码并发出去」，以及一路上踩过的坑。

每条门禁都是可以被机器复跑的脚本，不是口号。

## 1. 一轮迭代的固定顺序



```
改代码 → 单包快测 → 全门禁 → 补覆盖率 → bump → 生成物重算 → 发版 11 环 → 推 GitHub → 核对远端
```

顺序不能乱：



1. **代码**：先让 `moon check --target native --deny-warn` 归零。`--deny-warn` 是硬门槛，

   警告即失败；新增枚举构造器、未读字段、废弃 API 都会在这里被拦下。

2. **单包快测**：`moon test -p walkzzz/image.codec/codec --target native`，几十秒拿到反馈。

   `-p` 偶发报「build plan / 找不到路径」，改跑全工程 `moon check` 绕过。

   （注意：`moon test -p` 吃**包名**，`moon check -p` 吃**目录**，两者不通用。）

3. **四目标测试**：native /wasm/wasm-gc /js 各跑一遍，数字必须四份都对得上。

   内存紧的机器用 `node scripts/test-modules.mjs --target wasm`，别直接 `moon test`。

4. **覆盖率**：单独跑，见第 4 节 ——**绝不能在它跑的时候同时跑别的 moon 命令**。

5. **bump + 生成物**：版本号、能力表、场景清单、recipes、pages 一起重算。

6. **发版**：11 环，每环必须 `moon update` 再 `moon publish`。

7. **推送**：ssh，然后核对 `HEAD` 与远端 `refs/heads/main` 一致。

## 2. 门禁清单（都在 `scripts/`）



| 脚本                                                                                                           | 管什么                                                   | 失败时怎么办                                                                           |
| ------------------------------------------------------------------------------------------------------------ | ----------------------------------------------------- | -------------------------------------------------------------------------------- |
| `check_docs.mjs`（B1–B14）                                                                                     | 版本 / 测试数 / 覆盖率三处口径一致、能力表真值、场景入口真值、文档表完整、无 NUL 控制字符    | 跑 `gen_capabilities` / `gen_scenes` 重生成；手改数字要同步 AGENTS、known-gaps 头、README badge |
| `check_version.mjs`（22 项）                                                                                    | 33 个文件的版本号与依赖钉同号                                      | `bump_version.mjs --to X`                                                        |
| `check_pkg_imports.mjs`                                                                                      | `moon.pkg` 无冗余 import                                 | 删掉不用的 import                                                                     |
| `check_links.mjs`                                                                                            | 所有 md 相对链接可达、docs 都在 README 表里                        | 补表行或修链接                                                                          |
| `check_recipes.mjs`                                                                                          | recipes 文档与实现一致                                       | `gen_recipes.mjs`                                                                |
| `check_quality_golden.mjs` / `check_ocr_accuracy.mjs` / `check_ccitt_samples.mjs` / `check_morph_golden.mjs` | 质量与编解码 golden                                         | 只在**确实**改算法时更新 golden，并在 CHANGELOG 说明                                            |
| `check_timeout.mjs` / `check_serve.mjs` / `check_serve_contract.mjs`                                         | 超时让出点、HTTP 命令面契约                                      | 契约改动要同步 `docs/cli.md`                                                            |
| `check_wasm_abi.mjs`（38 项）                                                                                   | wasm 字节 ABI：同步 / 两段式逐字节一致、200 轮压力、句柄 300 轮压力          | ABI 改动必须加白盒断言 `abi_pin_count`                                                    |
| `check_benchmarks.mjs` / `check_bench.mjs`                                                                   | 基准不回退                                                 | 回退先查明原因，别直接改基线                                                                   |
| `check_release_ready.mjs`（27 项）                                                                              | 上面所有东西的总闸                                             | 逐项修，不要跳过；内存紧加 `--modular`（test/check 环改走分批）                                      |
| `test-modules.mjs`                                                                                           | 按模块分批跑测试 / 覆盖率（内存友好）                                  | `--modules=X` 只跑一个模块；`--coverage --check` 出覆盖率并判门槛                               |
| `check-modules.mjs`                                                                                          | 按模块分批跑 `moon check --deny-warn --target all`          | 组内 `moon check -p` 逐目录串行，日志在 `_build/checklogs`                                  |
| `sync_pages.mjs`（12 槽位）                                                                                      | `docs/index.html`、playground、recipes 里的版本 / 测试数 / 覆盖率 | bump 后必跑                                                                         |
| `check_coverage.mjs`                                                                                         | 覆盖率阈值                                                 | 见第 4 节                                                                           |

`release-ready` 一次约 250–310 秒，它是唯一「一票通过」的入口，发版前必跑。

## 3. 版本与发布



* 版本真值只有一处：`imgcli/imgtool.mbt` 顶部的 `pub let version : String`，

  其余 33 处由 `bump_version.mjs` 派生。

* 发版脚本：`powershell -NoProfile -ExecutionPolicy Bypass -File scripts\publish.ps1`。

  幂等：已发布的环自动 skipped，中断后直接重跑。

* **11 环每一环都要先&#x20;**`moon update`**&#x20;再&#x20;**`moon publish`，漏了会拿到旧依赖。

* 推 GitHub 只走 ssh：`git push git@github.com:walkzzz/image.mbt.git HEAD:main`。

  https 通道会卡死；PowerShell 会把 stderr 渲染成 `NativeCommandError`，但 push 可能已经成功 ——

  所以必须用 `git ls-remote` 核对，不要看退出码。

* 发版后去 registry 页面确认 11 个包都是新版本，再关任务。

## 4. 覆盖率流程（约 13 分钟）

内存够（≥16GB）时一条命令：



```
node scripts/test-modules.mjs --coverage --check
```

它等价于下面手工三步，但**按 12 个模块分批串行**，峰值只是单个模块的编译链接量。

内存不够（8GB 机器实测会被打满、整机卡死）时必须用分批，等价手工版：



```
Remove-Item \_build\moonbit\_coverage\_\*.txt -ErrorAction SilentlyContinue

\# 逐个模块跑，一次只编译一组

node scripts/test-modules.mjs --coverage --modules=image.core

node scripts/test-modules.mjs --coverage --modules=image.codec

…

moon coverage report -f summary > \_build\coverage-summary.txt

node scripts/check\_coverage.mjs \_build\coverage-summary.txt
```

`--coverage` 分支不会每组重跑 report，只累积 `_build\moonbit_coverage_*.txt`，最后统一合并；

分组口径与全量口径实测一致（43056/47819 vs 43057/47819，可执行行总数完全相同，差 1 行是

合并顺序带来的噪声，门槛按 90% 判定不受影响）。

四条硬经验：



1. **跑覆盖率期间不要跑任何其它&#x20;**`moon`**&#x20;命令**。普通 `moon test` 会清掉 coverage 数据，

   并且会锁住 `_build\...\*.exe`，导致 `LNK1104: 无法打开文件`。

   并行跑的后果是覆盖率数字掉到 39%，看起来像「覆盖率崩了」，实际是数据被冲掉。

2. 覆盖率有结构性天花板：`wasm/abi.mbt`、`wasm/api.mbt`、`all/all.mbt`、各 `cmd/main.mbt`、

   `benchmarks/gen` 在 native 口径恒为 0。90% 是实际可达的上限，不是随便设的。

3. 补覆盖率要**补真测试**，不是改分母。口径调整必须先在 `docs/known-gaps.md` 写清理由。

4. **别整仓跑&#x20;**`moon test`**&#x20;/&#x20;**`moon check --target all`：它们会同时编译链接 93 个包，8GB 机器

   直接打满。日常用 `node scripts/test-modules.mjs`（组 = 一个模块，组内多包一次 `-p`）与

   `node scripts/check-modules.mjs`（`moon check -p` 只吃目录，组内逐包串行）。

## 5. 文档一致性：生成物不能手改



| 文件                                 | 生成脚本                   | 手改后果                    |
| ---------------------------------- | ---------------------- | ----------------------- |
| README 能力表（AUTO 区块）                | `gen_capabilities.mjs` | `check_docs` B10「能力表漂移」 |
| `docs/scenes.json` + `*_scene.mbt` | `gen_scenes.mjs`       | B11「场景入口漂移」             |
| `docs/recipes.md`                  | `gen_recipes.mjs`      | bump 后 recipes 仍写旧版本    |
| `docs/index.html` 12 槽位            | `sync_pages.mjs`       | 页面数字与 badge 不一致         |
| `docs/api_index.md`                | `gen_api_index.mjs`    | pub API 清单过期            |

新增 pub API 会同时改 `pkg.generated.mbti`、能力表的 pub\_fn 计数、api\_index，

所以这三处要一起重生成，否则 B10/B11 会连环失败。

## 6. MoonBit 语法与推断的坑（都被真实踩过）



* **枚举构造器在包内全局唯一**。`Null` / `Str` / `Name` / `Stream` 这种名字会和其它模块的

  构造器撞车，编译器不会只在定义处报错，而是污染别处的类型推断（出现过 261 个无关错误）。

  统一加前缀（`PdfNull` / `PdfStr` …）。

* `||` / `&&` **不能放行首**，要么写在一行，要么在行尾断行。

* 浮点字面量默认是 `Double`；写 `Float` 会类型不匹配。

* `Bytes[a:b]` 返回 `BytesView`，喂给要 `Bytes` 的函数前要 `.to_owned()`。

* `Map::new()` 已废弃，用 `Map([])`。

* `Int` 没有 `to_int32()`，`Double` 也没有；但 `Int`**&#x20;→&#x20;**`Int32`**&#x20;的赋值是隐式可用的**

  （`Image::{ width: im.width }` 直接过），所以别自作聪明去调转换方法。

* `for i in 0..<n` 里不用 `i` 会报 unused，写 `for _ in 0..<n`。

* 结构体字段只在构造时用、从不读取，会报 `unused_field`（`--deny-warn` 下即失败），

  要么真读它，要么删掉这个字段。

## 7. Windows / PowerShell 的坑



* `python -c`**&#x20;内联写中文或带引号的代码必炸**。一律写成 `_build\xxx.py` 再执行。

* `Out-File -Encoding utf8`**&#x20;会带 BOM**，moon 会报 `Lexing error at 0..3`。

  写源码统一用 Python `io.open(..., newline="\n")`。

* `moon check` 的输出走 stderr，PowerShell 会当成错误抛；用 `2>&1 | Out-File` 收集后再筛选。

* C 盘容易满（出现过 0 空闲）。清 `%LOCALAPPDATA%\Temp`；`TEMP` 指到 `E:\Temp\System`。

## 8. 判断与验证的经验



* **不要信&#x20;**`_build`**&#x20;里的旧二进制**。`imgtool.exe` 可能是上一版编出来的，会给出已经过时的结论。

  统一用 `moon run cmd/imgtool -- <cmd>`。

* `info`**&#x20;不等于解码**。`info` 只读头部，`convert` 才真解码；验证「能不能解码」必须走 convert。

* **拒绝也要给出处**。做不到的能力（如 VP8 lossy）要写清楚为什么、样本实测数据、可选路线，

  再以 `UnsupportedFormat` + 文档指针的方式抛出，而不是静默给错图。

* `/Length`**&#x20;不可信时按结构兜底**。PDF 流缺失 `/Length` 时要靠 `endstream` 定位，

  切出来的数据可能多带一个换行，最后按 `w*h*ch` 截齐。

* **先立证据再下结论**。VP8 那次是先跑 30 样本探针（`scripts/proto/vp8_lossy_probe.py`），

  拿到「30/30 解码但 0/30 像素一致」才决定拒绝；没有实测数据就不改能力表。

## 9. 交付前自检



* 产物类（文档 / 表格 / 幻灯片 / 图片）先用 `artifact-preview` 或 `verifier-hub` 过一遍，

  再交付。

* 代码类：确认 `release-ready` 27 项全过、四目标测试数字互相对得上、CHANGELOG 有对应条目。

* 每轮结束固定记录四项口径：native /wasm/wasm-gc+js / 覆盖率，写进 AGENTS 与 known-gaps 头部。

## 10. 验证工具的自我验证



* **白盒通过 ≠ 真实样本通过**。0.1.74 的 TIFF `Predictor 2` 在白盒里用的是手搓 zlib stored 块，真机 e2e 必须用 `python zlib.compress` 产的 deflate 流再跑一遍 `imgtool pdf`。

* **核对面时要先核对核对工具**。本轮用自写 Python 解析导出 PNG 判像素，因漏了 Average/Paeth 两种 PNG 行滤波，把正确结果误判成 "第二行没反差分"。写像素级校验时 5 种行滤波（0 None / 1 Sub / 2 Up / 3 Average / 4 Paeth）必须全实现，否则错在测量而不是被测对象。

* 结论口径：像素级断言优先用「解码后逐字节比对 + 期望值写在注释里」，不要靠肉眼看图。

### 10.6 自造 PDF helper 也要与真样本对齐

M6 新增 `/Mask` 指向 1 位 stencil 图的测试时，用自造 helper 走 `/FlateDecode` 得到 alpha 全 0，而同结构的 python `zlib.compress` 真样本经 `imgtool pdf` 导出 alpha 正确。结论不能只记在脑子里：**同一分支必须「白盒 helper + 真样本」各跑一遍**，任一侧结果可疑先换真样本对照，再决定信谁。

另两条本轮实测：



1. `moon check --deny-warn` 对同名测试只报 `Warning (duplicate_test)` 附行号，不报具体名字，一次改一处、改完重跑，不要一次猜多处。

2. 覆盖率追加测试的收益要按「新增可执行行」估：M6 新增约 100 行把 90.01% 拉到 89.97%，补 9 条测试（rotate 270 /rotate 非法角度 / 16 位 RGB /stencil 位深超限 / 缺尺寸 / ASCIIHex / ASCII85 / 未知滤镜 /rotate 180 RGB）才回到 90.02%。

## 11. M14–M16 三轮新踩的坑（2026-12）



* **长任务不要挂在前台 shell 的子孙进程上**。`check_release_ready` / `publish.ps1` 跑到一半，

  前台 shell 被回收会把整棵子进程树带走，日志停在半截（本次停在 `moon test --target native` 那一行，

  18 分钟没有新写入，`Get-CimInstance` 也查不到进程）。做法改成用 `Start-Process` 起一个隐藏窗口的

  `cmd /c`，把输出直接重定向到 `_build\xxx.log`，再用「`Start-Sleep` + 读日志尾部」轮询。

  `TaskOutput` 对这类任务经常直接 timeout，别指望它。

* `Remove-Item -Recurse -Force`**&#x20;会触发风险确认弹窗**，一确认就是一小时等待，超时后命令根本没执行。

  想「干净重跑」就换一个新的输出目录名（`o_gen3` → `o_gen3a`），不要为了删旧产物卡住整条链路。

* **加密对象密钥必须带代**：`MD5(文件密钥 ‖ 对象号 3 字节 ‖ 代 2 字节)`。一律按 0 代算，

  gen>0 的流会解出**等长乱码**，报错位置却在滤镜或像素比对，极易误判成「图像数据坏了」。

* **自造样本不能自证**。给 M16 造 gen=3 的加密样本时，密文用 Python 手写 MD5+RC4 生成（独立实现），

  再用 pypdf 读一遍确认字节，最后才拿本库端到端跑。三方一致才算数。

* **在 wbtest 里手算&#x20;**`/O`**、**`/U`**&#x20;极容易写错**：`/U` 的第一步是 `MD5(pad ‖ ID[0])`，

  **不是**文件密钥种子的 `MD5(pad ‖ /O ‖ /P ‖ ID)`。写错会得到「口令验证失败」的假象。

  最后改成由 Python 生成整段文档的 hex 常量嵌进测试，测试只负责校验行为，不重算密码学。

* `/Length`**&#x20;必须和真实密文长度一致**。样本里把 16 字节密文写成 `/Length 32`，

  切出来的流多带 `\nendstream`，断言失败但原因不在被测逻辑。

* **覆盖率在 90.0x% 是常态**。新增一个几百行的文件会把整体拉下去约 0.1 个百分点，

  经验值是「每 100 新增行补 1–2 条真边界测试」能把比例拉回来；补测试优先挑

  「缺失 / 畸形 / 越界 / 不匹配」这类分支，而不是凑行数。

### 11.1 一轮的实测耗时（8 GB 机器，分模块）



| 环节                                    | 耗时                              |
| ------------------------------------- | ------------------------------- |
| native 四目标之一（分批）                      | 4–5 min                         |
| wasm /wasm-gc/js 各一轮                  | 5–12 min（wasm-gc 与 wasm 的根包组最慢） |
| 覆盖率（`--coverage`，分批）                  | 13–18 min                       |
| `check_release_ready --modular`（27 项） | 590–940 s                       |
| `publish.ps1`（11 环 + 根包）              | 8–12 min                        |

结论：一轮完整发版约 50–70 分钟，其中一半时间在等测试与门禁 —— 所以**先把代码和文档一次做对**，

不要靠反复重跑来收敛。

### 11.2 规范里的"固定值"要分两类

M17 给 `/Perms` 加硬校验时踩到：`[4..8] == FFFFFFFF` 和 `[8..12] == "Tadb"` 这类，生产者普遍遵守，
可以硬查；但 `[12]` 的 EncryptMetadata 标记规范写 `T`/`F`，实测 MuPDF/PyMuPDF 产出的 AES-256 文件
这一位就不是 T/F——加进去直接把合法文件判成 `decode/permission_tampered`，而且报错说的是"权限被改过"，
排查方向会完全跑偏。

处理原则：新增一条"拒绝类"校验前，先拿**主流生产者产出的真实文件**跑一遍，全过再加；
过不了就只记录不拒绝。判错的代价比放过一条小校验大得多。

## 12. M18 一轮：细分错误码的连带成本（2026-12）

这一轮只做一件事——把「加密字典坏了」从 `unsupported_format` 里分出来。代码量很小（一个三态枚举 +
一个分类函数 + 一处 `match` + 一个稳定码），但真正的成本全在**连带面**上：

- **新状态码要有人接**。`pdf_crypt_classify` 先落地、`pdf.mbt` 的 `st == 5` 分支后补，
  中间那段是「编译通过、行为没接」的假绿：`return 5` 出去了，但没人 `raise`，文件会被当成
  未加密继续读，页面全乱且不报错。教训：**新增状态码必须与消费端同一个改动落地**，
  要么一起提交，要么先写好消费端再改判定。
- **收紧判定会打翻旧白盒，而且旧白盒本身可能是"靠漏洞过的"**。三处失败：
  `v5-missing-keys`、`trailer-fallback` 断言的是旧码 2（语义已变，改成 5 即可）；
  `decrypt-streams` 更典型——它只给了 `/O`，靠 `check_u` 在 `/U` 缺失时「无从校验就放行」蒙过去，
  字典一收紧就暴露出它其实从没验证过口令。修法不是放宽判定，而是在测试里用库内函数
  算出真正自洽的 `/U`：`u = RC4(key_from_pad(pad,O,P,ID0,2,5), pad)`。测试因此变强。
  **看到旧白盒变红，先问「它原来测的是不是恰好是我想改掉的那条宽松路径」。**
- **priv enum 不能直接 `==`**。给 `priv enum PdfCryptShape` 加 `#derive(Eq)` 会在
  `moon check`（不编译 wbtest）下报 `Unused trait implementation`；把 impl 删掉，测试里又比较不了。
  最后在 wbtest 里写一个 `pdf_crypt_shape_code(s) -> Int` 把三态映射成 0/2/5，
  既避开 Eq，又让断言的数字与状态码语义对齐。
- **删函数会连带删测试**。`pdf_crypt_supported` 变成 classify 的薄封装后立刻被 `--deny-warn`
  判 `unused`；真正删掉它又要同步改掉引用它的白盒。结论是这类「薄封装」不要留过渡态，
  一次改到底，白盒同时改成断言三态。
- **畸形样本要覆盖三条不同的失败路径**，否则只是测了一个分支三次：
  `/O` 太短（legacy 结构项）、`/Length 512`（数值越界）、V5 缺 `/UE`（新版必填项）。
  三份都在 `_build/mkcorrupt.py` 里手写生成，不依赖任何库——库自己造的坏文件不叫坏文件。
- **合法样本必须逐字节回归**。改了判定分支之后，`enc_gen3`（RC4 128 + 3 代）、
  `enc_objstm`（AES-256 + `/ObjStm`）、`xr_free_ref`、`xr_len_indirect` 四个跑一遍，
  PNG 按字节对比（`md5` 相等）而不是「看着一样」。细分错误码最大的风险是顺手拒绝掉本来能解的文件。

### 12.1 四目标数字并不相等——`--target` 的写法坑（0.1.92 实测）

`scripts/test-modules.mjs` 的选项解析只认 `--target=wasm` 这种**带等号**的形式
（`args.find(a => a.startsWith(\`--\${k}=\`))`）。写 `--target wasm` 时 `--target=` 匹配不到，
脚本静默回落到默认值 `native`——**四次跑的都是 native**。之前若干轮记录的「四目标各 7,794」
就是这么来的：四份日志其实是同一目标的四份拷贝，数字当然一模一样。

0.1.92 用正确写法实测（全部 `failed: 0`）：

| 目标 | tests |
| --- | --- |
| native | 7,797 |
| wasm | 7,755 |
| wasm-gc | 7,748 |
| js | 7,748 |

（0.1.94 起：native 7,813 / wasm 7,771 / wasm-gc 7,764 / js 7,764。）

差额来自 native-only 白盒（根包 `.` 少 36 条、`image.vision` 少 6 条；wasm-gc/js 再多几条，
多为依赖文件系统或大内存的用例）。这类差异是设计使然，但**口径必须说清楚**：
对外报数用 native，同时在 AGENTS.md 里列出四个目标的真实数字，不要再用「各 X」这种说法。

教训有两层：一是**选项拼错不会报错，只会静默用默认值**——凡是「跑完四个目标数字完全相同」，
先怀疑参数没生效，而不是庆祝一致；二是把这条写进 AGENTS.md 的固定句式时，
门禁（`check_docs`）抓的是 `(\d+) \(native\) × 4 目标` 这段子串，补真实分目标数字放在括号里即可，
既不动门禁，也不再说假话。

### 12.2 分支密集的新代码会把覆盖率拉穿（0.1.93）

专色那一轮新增 ~180 行，其中大半是分支（六种色彩空间结构 × 函数类型 × C0/C1 缺省 × 钳位）。
只写「happy path」两条测试跑完，覆盖率从 90.03% 直接掉到 **89.98%**，低于 90 的阈值。
补了两组边角测试（间接引用递归、深度上限、C0 长度不符、ICCBased 流作替代空间、
钳位/空输入/exp 的 >1 区间）后回到 **90.01%**。

经验：
- 写分支密集代码时，**测试要按分支表写**，不是按用例写——先把 `match` 的每个分支列出来，
  每格至少一条断言；否则覆盖率会在提交前最后一刻打脸。
- 覆盖率跌破阈值时，加测试优先补**真实的边角**（长度不符、深度上限、空输入），
  别写「为了覆盖率」的空跑测试；这几条边角后来确实抓出了 `C0` 长度校验的漏判。
- 期望值要算准再写死：`(128/255)^1.5×255 = 91`，我第一版写成 113（按 1.5 次方当 1.33 算），
  测试直接红；数值断言宁可用区间 `[90,92]`，也别用错的中位数去卡死。


### 12.3 门禁读的是「上一次构建的二进制」（0.1.94）

M20 加 `scripts/check_jpeg_cmyk_samples.mjs` 后第一次跑是 FAIL、`maxdiff=255`：
手工 `moon run` 解同一张图明明逐字节相同。原因是脚本走 `scripts/imgtool_path.mjs`
去拿 `_build/native/release/.../imgtool.exe`，而那个二进制是 12-01 的旧构建（没有 CMYK 支持），
于是 4 分量被当 YCbCr 解出一幅乱色。`moon build --release cmd/imgtool` 之后立刻 PASS。

经验：
- 任何走 `resolveImgtool()` 的门禁（ccitt / jpeg_cmyk / quality / bench / pages）都读**磁盘上的成品**，
  改了 `image.codec` 就先 `moon build --release cmd/imgtool`，否则失败信号与代码无关。
- 判断方法很省事：`(Get-Item <exe>).LastWriteTime` 早于本次改动时间 → 先重建再看结论。
- 这类「假失败」和 12.1 的「假成功」（`--target wasm` 静默回退）是一对：门禁的数字与结论
  只有在**输入可信**时才有意义，先确认工具链状态，再解释数字。

### 12.4 APP14 的字节偏移：样本对了不代表代码对了（0.1.94）

四分量 JPEG 的颜色由 APP14 的 `transform` 决定。段内布局是
`"Adobe"(5) + version(2) + flags0(2) + flags1(2) + transform(1)`，transform 在段起点 **+13**；
第一版写成 `+11`，读到了 `flags0` 高字节。Pillow 产出的样本 flags0 恰好是 `00 00`，
所以「maxdiff=0」照样通过——错误被样本的巧合掩盖。

经验：
- 解析二进制结构时，**偏移要按字段表逐项核对**，别用「差值像是 11」估；
  写完立刻用白盒把每个字段值钉死（`app14-transform` 那条测试会读缺段/0/2/非 Adobe 关键字四种）。
- 端到端逐字节一致只能证明「这条样本路径对」，不能证明字段解析对；
  自造结构的解析一定要有独立的结构级断言。

### 12.5 隐藏控制台会把 bench 门禁跑成假失败（0.1.94）

本机为了不让前台 shell 回收带走子进程，一直用
`Start-Process -FilePath cmd.exe -ArgumentList '/c','node ... > log 2>&1' -WindowStyle Hidden` 起长任务。
M20 发版时 `check_release_ready --modular` 连续两次在 `bench` 项失败：

```
FAIL encode_jpeg_grad_640x400   96602.33 us / 基线 22677.50 us = 4.260×
```

而同一二进制、同一参数、同一 TEMP 目录，在正常上下文里连跑 5 次都是 **20,000 us**（0.93×）。
直接 `node scripts/check_release_ready.mjs --modular`（让工具自己转后台）→ **PASS · 27 项 · 423s**。

原因是 Windows 会给「隐藏窗口 / 非前台」的进程套 EcoQoS 降频，单线程计算实测慢 4–5 倍，
bench 的 2× 带宽一撞就红。判断方法：同一命令在两种上下文各跑 5 次比 p50，差一个数量级
就是上下文问题，不是回归。

经验：
- **计时类门禁（bench / timeout / 任何 p50 断言）不要在 `-WindowStyle Hidden` 里跑**；
  用工具自带的转后台，或把窗口设成 Normal。
- 门禁失败先问「是不是我看错了」，再问「是不是代码退了」；`--verbose` 单跑同一项是最快的分诊。
- 顺带把 `check_release_ready` 失败输出从尾部 12 行放宽到 40 行——bench 的指纹表正好 12 行，
  原来会把「哪一项超带」那一行切掉，只剩一句 8/9。
