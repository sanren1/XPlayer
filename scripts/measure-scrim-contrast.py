#!/usr/bin/env python3
"""Measures WCAG contrast for the player's scrim-protected labels.

The scrim is only doing its job if white text stays legible over a *bright*
video frame, so this has to be run against a frame the video is bright in. A
dark frame passes trivially and proves nothing.

The text colour is a known constant (PLAYER_CANVAS_TEXT / PLAYER_CANVAS_SECONDARY),
so only the background needs measuring: for each label's box the script takes the
darkest cluster of pixels as the scrim-behind-text and the brightest cluster as
the glyph, then reports the WCAG ratio between them.

Usage: measure-scrim-contrast.py <frame.jpeg> [--dump]
"""

import sys

from PIL import Image

# Label boxes in device px on the MRDI-W10 tablet (2800x1840 @ 2.125 px/vp).
# Taken from uitest dumpLayout origBounds, not from a scaled screenshot.
LABELS = [
    ("顶部标题", 187, 149, 2742, 199),
    ("顶部引擎状态", 187, 203, 354, 235),
    ("底部 播放进度", 68, 1421, 256, 1458),
    ("底部 时长", 2560, 1421, 2732, 1458),
]

# The band between the top label row and the video, where the scrim must already
# be gone. Sampling it proves the fade is confined to the content-free band.
FADE_PROBES = [
    ("顶部渐隐带中段", 1300, 300, 1500, 330),
    ("底部渐隐带中段", 1300, 1300, 1500, 1330),
]


def luminance(rgb):
    def channel(c):
        c = c / 255.0
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    r, g, b = (channel(v) for v in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(fg, bg):
    a, b = luminance(fg), luminance(bg)
    hi, lo = max(a, b), min(a, b)
    return (hi + 0.05) / (lo + 0.05)


def clusters(img, box):
    """Returns (dark_cluster, bright_cluster, mean) for the box."""
    region = img.crop(box).convert("RGB")
    pixels = list(region.getdata())
    pixels.sort(key=luminance)
    n = len(pixels)
    dark = pixels[: max(1, n // 5)]
    bright = pixels[-max(1, n // 20):]
    mean = tuple(sum(p[i] for p in pixels) // n for i in range(3))
    avg = lambda group: tuple(sum(p[i] for p in group) // len(group) for i in range(3))
    return avg(dark), avg(bright), mean


def main():
    path = sys.argv[1]
    dump = "--dump" in sys.argv
    img = Image.open(path)
    print(f"# {path}  {img.size[0]}x{img.size[1]}px")

    print("\n## 标签对比度（文字色 vs 文字背后的遮罩）")
    worst = None
    for name, l, t, r, b in LABELS:
        dark, bright, mean = clusters(img, (l, t, r, b))
        ratio = contrast(bright, dark)
        verdict = "OK" if ratio >= 4.5 else "FAIL(<4.5)"
        print(f"  {name:<16} 文字{bright} 遮罩{dark}  平均{mean}  {ratio:6.2f}:1  {verdict}")
        if worst is None or ratio < worst[1]:
            worst = (name, ratio)
    print(f"  → 最低：{worst[0]} {worst[1]:.2f}:1")

    print("\n## 渐隐带采样（应接近视频原色，说明遮罩已淡出）")
    for name, l, t, r, b in FADE_PROBES:
        _, _, mean = clusters(img, (l, t, r, b))
        print(f"  {name:<16} 均值 {mean}")

    if dump:
        print("\n## 竖向剖面 (x=1300..1310 均值, 每 40px)")
        for y in range(0, img.size[1], 40):
            _, _, mean = clusters(img, (1300, y, 1500, min(y + 40, img.size[1])))
            print(f"  y={y:>5}  {mean}")


if __name__ == "__main__":
    main()
