"""VP8 lossy 探针：真 libwebp 产物 → imgtool 解码 → 与 Pillow 解码逐像素比对。

用途：S37「VP8 lossy 决策」的证据生成器。结论只认像素，不认"没抛错"。

用法（仓库根目录）：
    python scripts/proto/vp8_lossy_probe.py                 # 生成样本 + 跑默认 imgtool
    python scripts/proto/vp8_lossy_probe.py --keep          # 保留 _build/vp8probe
    python scripts/proto/vp8_lossy_probe.py --imgtool _build/native/debug/build/.../imgtool.exe

依赖：Pillow（生成样本、做参照解码）。imgtool 二进制不存在时回退到 `moon run cmd/imgtool --`。
输出：JSON（样本数 / 解码成功数 / 逐样本最大误差），退出码 0 永远为 0——这是探针不是门禁。
"""

import argparse
import glob
import json
import os
import random
import shutil
import subprocess
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
WORK = os.path.join(ROOT, "_build", "vp8probe")


def grad(w, h):
    im = Image.new("RGB", (w, h))
    px = im.load()
    for y in range(h):
        for x in range(w):
            px[x, y] = (x * 255 // max(1, w - 1), y * 255 // max(1, h - 1), (x + y) % 256)
    return im


def flat(w, h):
    return Image.new("RGB", (w, h), (200, 40, 90))


def bars(w, h):
    im = Image.new("RGB", (w, h))
    px = im.load()
    cols = [(255, 255, 255), (255, 255, 0), (0, 255, 255), (0, 255, 0),
            (255, 0, 255), (255, 0, 0), (0, 0, 255), (0, 0, 0)]
    for y in range(h):
        for x in range(w):
            px[x, y] = cols[(x * 8 // w) % 8]
    return im


def noise(w, h):
    random.seed(7)
    im = Image.new("RGB", (w, h))
    px = im.load()
    for y in range(h):
        for x in range(w):
            px[x, y] = (random.randrange(256), random.randrange(256), random.randrange(256))
    return im


def checker(w, h):
    im = Image.new("RGB", (w, h))
    px = im.load()
    for y in range(h):
        for x in range(w):
            px[x, y] = (240, 240, 240) if ((x // 16) + (y // 16)) % 2 == 0 else (20, 20, 20)
    return im


CASES = [("grad", grad), ("flat", flat), ("bars", bars), ("noise", noise), ("checker", checker)]
SIZES = [(64, 48), (256, 192), (15, 13)]   # 含奇数尺寸（GAP-17 的回归位）
QUALITIES = (80, 40)


def gen_samples():
    os.makedirs(WORK, exist_ok=True)
    made = []
    for name, fn in CASES:
        for (w, h) in SIZES:
            for q in QUALITIES:
                p = os.path.join(WORK, f"{name}_{w}x{h}_q{q}.webp")
                fn(w, h).save(p, "WEBP", quality=q)
                made.append(p)
    return made


def find_imgtool(explicit):
    """默认走 `moon run`，保证跑的是当前源码；`--imgtool` 只给已构建二进制时用。

    不要自动去 `_build` 里捡 imgtool.exe：源码改过但二进制是旧的，
    探针会拿旧实现的数据当结论（这个坑踩过）。
    """
    if explicit:
        return [explicit]
    return ["moon", "run", "cmd/imgtool", "--"]


def run(cmd, timeout=120):
    p = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    return p.returncode, (p.stdout or "") + (p.stderr or "")


def compare(ref_path, out_path):
    ref = Image.open(ref_path).convert("RGB")
    got = Image.open(out_path).convert("RGB")
    if ref.size != got.size:
        return {"ok": False, "reason": f"size {ref.size} vs {got.size}"}
    a = list(ref.getdata())
    b = list(got.getdata())
    mx = 0
    diff = 0
    total = 0
    for pa, pb in zip(a, b):
        for i in range(3):
            d = abs(pa[i] - pb[i])
            total += 1
            if d:
                diff += 1
            if d > mx:
                mx = d
    return {"ok": mx == 0, "max_delta": mx, "diff_bytes": diff, "total_bytes": total}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--imgtool", default=None)
    ap.add_argument("--keep", action="store_true")
    args = ap.parse_args()

    if not args.keep and os.path.isdir(WORK):
        shutil.rmtree(WORK)

    samples = gen_samples()
    tool = find_imgtool(args.imgtool)
    outdir = os.path.join(WORK, "out")
    os.makedirs(outdir, exist_ok=True)

    rows = []
    decoded = 0
    for wp in sorted(samples):
        base = os.path.basename(wp)[:-5]
        op = os.path.join(outdir, base + ".png")
        if os.path.exists(op):
            os.remove(op)
        rc, log = run(tool + ["convert", wp, op, "--format", "png"])
        if os.path.exists(op):
            decoded += 1
            rows.append({"sample": base, **compare(wp, op)})
        else:
            msg = ""
            for line in log.splitlines():
                if '"code"' in line:
                    msg = line.strip()
                    break
            rows.append({"sample": base, "ok": False, "reason": msg or f"rc={rc}"})

    exact = sum(1 for r in rows if r.get("ok"))
    report = {
        "samples": len(samples),
        "decoded": decoded,
        "pixel_exact": exact,
        "conclusion": (
            "标准 lossy WebP 可解且像素一致" if exact == len(samples)
            else "解码器不接受/不精确：按 docs/vp8-lossy-decision.md 的路线表决策"
        ),
        "rows": rows,
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
