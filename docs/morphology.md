# 形态学：任意核与逐字节验收

> 落地版本 0.1.65（S31）。`docs/known-gaps.md` 的 GAP-4 长期写着「形态学固定 3×3 核」——
> 复查后发现这半句是**文档过时**：`image.process/segment/morphology.mbt` 早就支持任意尺寸的
> 自定义结构元素，缺的只是"5×5 / 7×7 与参考实现一致"的验收和 CLI 入口。

## API 现状

| 函数 | 说明 |
|---|---|
| `se_rect(w, h)` | 矩形核（全 1） |
| `se_cross(size)` | 十字核 |
| `se_ellipse(size)` | 椭圆近似核 |
| `erode_custom(img, se)` | 按 `se` 取邻域最小值 |
| `dilate_custom(img, se)` | 按 `se` 取邻域最大值 |
| `morph_open_custom(img, se)` | 先腐蚀后膨胀 |
| `morph_close_custom(img, se)` | 先膨胀后腐蚀 |

`erode_custom` / `dilate_custom` 用 `cx = se.width / 2`、`cy = se.height / 2` 定位锚点，双循环遍历
`se.data[sy * se.width + sx]`，边界坐标经 `clamp_int` 夹紧——也就是 **clamp-to-edge（边缘复制）**。
这条边界口径很重要：它和 Pillow 的 `MinFilter` / `MaxFilter` 一致，才可能做到逐字节相同。

3×3 的 `erode` / `dilate` 是同一实现的便捷包装，不是另一条代码路径。

## 验收口径

参考件由 `scripts/proto/gen_morph_ref.py` 用 Pillow 生成，源固定为
`benchmarks/golden/g21_pgm_gray_192x144.pgm`（1 通道灰度）。

**为什么必须用灰度源**：拿 RGB 的 `g05_png_noise_256x256.png` 做过一轮，Pillow 在 RGB 上逐通道滤波、
`imgtool` 输出 PNM 时又保留 3 通道，两边"先降通道"与"先滤波"的顺序不同，结果 65536 个像素全差、
最大差 93——不是算法错，是比法错。换成灰度源后同参数 0 差异。

`scripts/check_morph_golden.mjs` 跑六组、零容差：

| 组 | 算子 | 核 |
|---|---|---|
| erode5 / erode7 | 腐蚀 | 5×5 / 7×7 矩形 |
| dilate5 / dilate7 | 膨胀 | 5×5 / 7×7 矩形 |
| open5 | 开运算 | 5×5 |
| close5 | 闭运算 | 5×5 |

当前 `6/6 核逐字节一致`。

## CLI

`filter` 子命令扩了四个算子，核边长复用 `--ksize`（必须是 ≥3 的奇数）：

```text
imgtool filter in.png out.png --op erode  --ksize 5
imgtool filter in.png out.png --op dilate --ksize 7
imgtool filter in.png out.png --op open   --ksize 5
imgtool filter in.png out.png --op close  --ksize 5
```

返回 JSON 里带 `"op"` 与 `"ksize"`，方便脚本校验实际生效的核。

## 不承诺

- 只暴露矩形核到 CLI。十字 / 椭圆核仍是库内 API（`se_cross` / `se_ellipse`）。
- 核边长上限没设死，但 `--ksize` 为偶数或 <3 会直接报参数错误。
- 大核是 O(w·h·k²) 的朴素实现，7×7 在 192×144 上是毫秒级；更大核没有做分离优化。
