# -*- coding: utf-8 -*-
"""生成形态学参考结果（Pillow 侧），供 `scripts/check_morph_golden.mjs` 做逐字节验收。

源固定为 `benchmarks/golden/g21_pgm_gray_192x144.pgm`（1 通道灰度），这样双方都在 L 上算，
不会因为"先降通道再滤波"和"先滤波再降通道"产生假差异（RGB 源上踩过这个坑）。

Pillow 的 MinFilter/MaxFilter 是矩形核、边界按边缘复制（clamp-to-edge），
与 `image.process/segment/morphology.mbt` 里 `erode_custom` / `dilate_custom` 的口径一致。
"""
import os
from PIL import Image, ImageFilter

SRC = "benchmarks/golden/g21_pgm_gray_192x144.pgm"
OUT = "benchmarks/golden/morph"
CASES = {
    "erode5": lambda im: im.filter(ImageFilter.MinFilter(5)),
    "erode7": lambda im: im.filter(ImageFilter.MinFilter(7)),
    "dilate5": lambda im: im.filter(ImageFilter.MaxFilter(5)),
    "dilate7": lambda im: im.filter(ImageFilter.MaxFilter(7)),
    "open5": lambda im: im.filter(ImageFilter.MinFilter(5)).filter(ImageFilter.MaxFilter(5)),
    "close5": lambda im: im.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.MinFilter(5)),
}


def main():
    os.makedirs(OUT, exist_ok=True)
    src = Image.open(SRC).convert("L")
    for name, fn in CASES.items():
        out = fn(src)
        path = os.path.join(OUT, name + ".pgm")
        out.save(path)
        print("%-10s -> %s" % (name, path))
    print("src %s %s" % (SRC, src.size))


if __name__ == "__main__":
    main()
