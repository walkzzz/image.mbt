# wasm 字节 ABI 的指针保活契约

状态：**已实现（`wasm` 目标）** · S36 · 0.1.70

`wasm/abi.mbt` 暴露一组裸指针 ABI（`abi_alloc` 拿地址 → JS 写字节 → `abi_convert` 读回）。
这类 ABI 有一个绕不开的问题：返回给 JS 的地址是 MoonBit 堆上的线性内存偏移，如果
MoonBit 侧不再持有那块 `Bytes`，GC 一跑，JS 后续写进去的就是野地址。同一 tick 内
（alloc 与 convert 连续调用）通常安全，一旦中间跨了一轮事件循环就不成立了。

## 三条保活通道

| 通道 | 上限 | 生命周期 | 适用 |
| --- | --- | --- | --- |
| `abi_alloc` 环形 pin 表 | 最近 8 块 | 自动环形覆盖 | 同步链、一次性调用 |
| 显式句柄 `abi_stage` | 无上限（仅受内存约束） | 必须 `abi_stage_release` | 跨业务等待、长链路 |
| `abi_last_error` | 单块 | 下一次错误覆盖 | 错误体跨 tick 读取 |

### 环形 pin 表

`abi_alloc(n)` 返回的缓冲会进表，`abi_convert` / `abi_resize` 的输出、`abi_last_error`
的内容同样进表。表满 `ABI_PIN_CAP = 8` 之后覆盖最老的一块，所以「保证有效」的窗口
是**最近 8 次分配**，可用 `abi_pin_count()` 观测，`abi_pin_clear()` 整体清空
（清空后先前地址立即失效）。

这在旧 ABI 上完全向后兼容：导出的裸指针语义不变，只是多了持有。

### 显式句柄

窗口只有 8 块，挡不住「拿缓冲 → 去渲染 / 发网络 → 回来再写」这类跨业务的等待：
中间插进来的分配会把旧块挤出去。句柄表换一种交换方式：

```text
h = abi_stage(n)            # 返回句柄，不返回地址；n<=0 或 >512 MiB 返回 -1
ptr = abi_stage_ptr(h)      # 需要时再取地址（可能因 GC 移动）
... 写入 / 等待 / 别的分配 ...
ptr = abi_stage_ptr(h)      # 回来重新取，拿到的地址一定有效
abi_convert(ptr, code, q)
abi_stage_release(h)        # 释放；重复调用是幂等的
```

`abi_stage_live()` 返回当前存活句柄数。句柄表持有目标块，因此 300 轮其它
stage/release 压过来也不会把它挤掉——这是 S36 里唯一可被证伪的路径。

## 诚实的边界

环形 pin 表在现有负载下**无法用 mutation 证伪**（去掉 `pin_keep` 后，Node 侧那次
两段式调用 GC 恰好没回收那块无引用 `Bytes`，产物仍然逐字节一致）。因此：

- 它是**防御性契约**，不是「已证实修复了某个悬垂 bug」；
- 可交付的证据是句柄路径的 300 轮压力用例（地址不移动、产物与同步一致）；
- 门禁对保活表本身的有效性由白盒测试锁住（`abi_pin_table_saturates` 断言
  `abi_pin_count` 的计数与饱和行为），去掉 `pin_keep` 会让它直接红灯。

## 导出清单

```text
memory                         线性内存（link 时 heap-start-address = 4096）
abi_alloc(n)                   -> Bytes
abi_info(input)                -> 空 / 空（结果读 abi_last_*）
abi_convert(input, code, q)    -> Bytes
abi_resize(input, w, h, mode, code, q) -> Bytes
abi_last_len / ok / format / width / height / channels / error
abi_pin_count / cap / clear
abi_stage / abi_stage_ptr / abi_stage_release / abi_stage_live
```

格式码：1 png、2 jpeg、3 webp、4 gif、5 bmp、6 qoi、7 pnm、8 tga、9 best。
`format_code(best)` 返回 0（best 不是实体格式码，只作为转换入参）。

## 与 npm 绑定的关系

`moonbitlang/core/bench` 的 wasm 单调时钟会给产物引入两个 host import
（`__moonbit_time_unstable.instant_now` / `instant_elapsed_as_secs_f64`）。
`npm/index.mjs` 在实例化时用 `process.hrtime.bigint()` 补齐这两个函数，
`scripts/build_npm_wasm.mjs` 只允许这两个 import，多出别的仍会失败。

## 门禁

| 脚本 | 覆盖 |
| --- | --- |
| `moon test --target wasm -p walkzzz/image.mbt/wasm` | 7 项白盒：pin 表计数与饱和、句柄生命周期、状态字段、错误体、resize 守卫、格式码边界 |
| `scripts/check_wasm_abi.mjs` | 38 项：导出齐全、同步/两段式逐字节一致、200 轮压力、错误体跨 tick、句柄 300 轮压力 |
| `scripts/check_release_ready.mjs` | 把上面两个接进 `wasm_abi` 项（第 25） |

复跑：

```powershell
moon test --target wasm -p walkzzz/image.mbt/wasm
node scripts/check_wasm_abi.mjs
```
