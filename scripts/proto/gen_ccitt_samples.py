# -*- coding: utf-8 -*-
"""生成 CCITT 测试样本（Pillow/libitiff 侧），供 image.mbt 解码器做外部校验。

产物：
  benchmarks/golden/g27_tiff_ccitt_g3_128x64.tiff   Compression=3（Group 3，1D）
  benchmarks/golden/g28_tiff_ccitt_g3_200x96.tiff   Compression=3，宽行（含 makeup 码）
  benchmarks/golden/g29_tiff_ccitt_g3_1728x16.tiff  Compression=3，1728 宽（最长标准 makeup）
  benchmarks/golden/g31_tiff_ccitt_g3_64x48.tiff    Compression=3，窄图
  benchmarks/golden/g30_tiff_ccitt_g4_128x64.tiff   Compression=4（负向样本，只验证明确报错）
  benchmarks/golden/ccitt/<name>.raw                参考解码结果，每像素 1 字节 0/255（Pillow 解）
"""
import os
import sys
from PIL import Image, TiffTags

OUT = "benchmarks/golden"
REF = "benchmarks/golden/ccitt"
os.makedirs(REF, exist_ok=True)


def make_image(w, h, seed):
    """造一幅二值图：斜纹 + 每 8 行一条基线 + 稀疏噪点，保证有长游程也有短游程。"""
    img = Image.new("1", (w, h), 1)  # 1 = 白（Pillow 的 "1" 模式里 1 表示白）
    px = img.load()
    # 斜纹（每 4 行一段黑条，沿 x 移动）
    for y in range(h):
        for x in range(w):
            if (x + y * 2) % 17 < 5:
                px[x, y] = 0
    # 一条长黑横线，制造 makeup 码（run > 64）
    if w > 80:
        for x in range(8, min(w - 8, 8 + 100)):
            px[x, 8] = 0
    # 稀疏噪点
    s = seed
    for _ in range(w * h // 64):
        s = (s * 1103515245 + 12345) & 0x7FFFFFFF
        x = s % w
        s = (s * 1103515245 + 12345) & 0x7FFFFFFF
        y = s % h
        px[x, y] = 0 if px[x, y] == 1 else 1
    return img


def dump(name, img, compression, tag_extra=None):
    path = os.path.join(OUT, name)
    img.save(path, compression=compression, tiffinfo=tag_extra or {})
    # 读回 tag 259 / 292 / 262
    back = Image.open(path)
    tags = {259: None, 292: None, 262: None, 266: None}
    for k in tags:
        tags[k] = back.tag_v2.get(k)
    print(
        "%-38s size=%-9d Compression=%-3s T4Options=%-4s Photometric=%-3s FillOrder=%s"
        % (name, os.path.getsize(path), tags[259], tags[292], tags[262], tags[266])
    )
    # 参考解码：Pillow 会按 photometric 归一，转 8bit 灰度再二值化
    dec = back.convert("L")
    w, h = dec.size
    raw = bytearray(w * h)
    px = dec.load()
    blacks = 0
    for y in range(h):
        for x in range(w):
            v = px[x, y]
            b = 0 if v < 128 else 255
            raw[y * w + x] = b
            if b == 0:
                blacks += 1
    base = os.path.splitext(name)[0]
    with open(os.path.join(REF, base + ".raw"), "wb") as f:
        f.write(bytes(raw))
    print("    ref raw: %dx%d  black=%.2f%%" % (w, h, blacks * 100.0 / (w * h)))


def main():
    dump("g27_tiff_ccitt_g3_128x64.tiff", make_image(128, 64, 7), "group3")
    dump("g28_tiff_ccitt_g3_200x96.tiff", make_image(200, 96, 11), "group3")
    dump("g29_tiff_ccitt_g3_1728x16.tiff", make_image(1728, 16, 13), "group3")
    dump("g31_tiff_ccitt_g3_64x48.tiff", make_image(64, 48, 19), "group3")
    # G4（不在实现范围，仅记录 TIFF 实际写成什么，便于文档说明）
    img = make_image(128, 64, 17)
    p = os.path.join(OUT, "g30_tiff_ccitt_g4_128x64.tiff")
    img.save(p, compression="group4")
    back = Image.open(p)
    print(
        "%-38s size=%-9d Compression=%s (G4, 本 Sprint 不解)"
        % ("g30_tiff_ccitt_g4_128x64.tiff", os.path.getsize(p), back.tag_v2.get(259))
    )


if __name__ == "__main__":
    main()
