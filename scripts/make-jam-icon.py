#!/usr/bin/env python3
"""Renders assets/JamPlusIcon.png and assets/JamPlusIcon@2x.png: the JAM Plus front panel (proportions taken
from the product photo: 0.36 : 1 body, three LEDs, a button, the large gain wheel and the logo mark) as a
template image, like Duet3Icon. Translucent shapes are the see-through parts. Requires Pillow."""
import os

from PIL import Image, ImageChops, ImageDraw

SCALE = 16                       # supersampling factor
W2, H2 = 14, 32                  # @2x size in pixels; @1x is half of it
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets")


def render():
    w, h = W2 * SCALE, H2 * SCALE
    px = SCALE                   # one @2x pixel

    body = Image.new("L", (w, h), 0)
    ImageDraw.Draw(body).rounded_rectangle((0, 0, w - 1, h - 1), round(2 * px), fill=255)

    cut = Image.new("L", (w, h), 0)    # how much of the body is removed (255 = fully see-through)
    d = ImageDraw.Draw(cut)
    cx = w / 2

    def dot(x, y, r, value):
        d.ellipse((x - r, y - r, x + r, y + r), fill=value)

    for dx in (-3.2, 0, 3.2):                                    # LEDs
        dot(cx + dx * px, 0.24 * h, 0.8 * px, 190)
    bw, bh = 5 * px, 1.8 * px                                    # button
    d.rounded_rectangle((cx - bw / 2, 0.34 * h - bh / 2, cx + bw / 2, 0.34 * h + bh / 2), bh / 2, fill=190)
    wheel_y = 0.57 * h                                           # wheel: translucent ring around a solid cap
    dot(cx, wheel_y, 4.5 * px, 190)
    dot(cx, wheel_y, 2.4 * px, 0)
    top, base, half = 0.81 * h, 0.88 * h, 2.2 * px               # logo mark
    d.polygon([(cx, top), (cx + half, base), (cx - half, base)], fill=190)

    alpha = ImageChops.multiply(body, ImageChops.invert(cut))
    icon = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    icon.putalpha(alpha)
    return icon


if __name__ == "__main__":
    big = render()
    big.resize((W2, H2), Image.LANCZOS).save(os.path.join(OUT, "JamPlusIcon@2x.png"))
    big.resize((W2 // 2, H2 // 2), Image.LANCZOS).save(os.path.join(OUT, "JamPlusIcon.png"))
