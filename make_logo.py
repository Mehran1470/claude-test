"""Skydive logo generator: a white parachute over a dark blue background with a mouse cursor below.
Output: assets/logo.png and assets/icon.ico
Run: python make_logo.py
"""

import math
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ASSETS = os.path.join(HERE, "assets")

S = 1024  # draw large, then downscale for smooth edges


def build():
    bg = Image.new("RGBA", (S, S))
    draw_bg = ImageDraw.Draw(bg)
    top = (12, 20, 46)
    bottom = (30, 64, 175)
    for y in range(S):
        t = y / (S - 1)
        color = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
        draw_bg.line([(0, y), (S, y)], fill=color)

    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, S - 1, S - 1], radius=230, fill=255)

    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    img.paste(bg, (0, 0), mask)
    d = ImageDraw.Draw(img)

    cx, cy = 512, 430
    rx, ry = 300, 240
    d.pieslice([cx - rx, cy - ry, cx + rx, cy + ry], start=180, end=360, fill=(255, 255, 255, 255))

    line_color = (140, 190, 255, 255)
    for angle in (200, 225, 250, 270, 290, 315, 340):
        rad = math.radians(angle)
        x = cx + rx * math.cos(rad)
        y = cy + ry * math.sin(rad)
        d.line([(cx, cy), (x, y)], fill=line_color, width=10)

    tip = (512, 740)
    for angle in (200, 340):
        rad = math.radians(angle)
        x = cx + rx * math.cos(rad)
        y = cy + ry * math.sin(rad)
        d.line([(x, y), tip], fill=(255, 255, 255, 230), width=8)

    cursor = [(500, 720), (500, 880), (560, 826), (604, 912), (640, 894), (596, 808), (676, 808)]
    d.polygon(cursor, fill=(255, 255, 255, 255))

    return img.resize((512, 512), Image.LANCZOS)


def main():
    os.makedirs(ASSETS, exist_ok=True)
    logo = build()
    logo.save(os.path.join(ASSETS, "logo.png"))
    logo.save(
        os.path.join(ASSETS, "icon.ico"),
        sizes=[(256, 256), (128, 128), (64, 64), (48, 48), (32, 32), (16, 16)],
    )
    # ASCII only: the Windows CI runner's console encoding (cp1252) cannot print Persian
    print("logo.png and icon.ico created.")


if __name__ == "__main__":
    main()
