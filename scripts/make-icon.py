#!/usr/bin/env python3
"""Renders assets/AppIcon.icns: the Duet 3 silhouette (proportions taken from
assets/Duet3Icon@2x.png, redrawn as vector because the source is only 24x32 px)
on a macOS-style rounded tile. Requires Pillow and iconutil."""
import os
import shutil
import subprocess
import tempfile

from PIL import Image, ImageDraw, ImageFilter

S = 4096                      # supersampled canvas, downscaled to 1024
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "AppIcon.icns")


def vgrad(size, top, bottom):
    g = Image.new("RGB", (1, 256))
    for y in range(256):
        t = y / 255
        g.putpixel((0, y), tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return g.resize(size, Image.BILINEAR)


def mask_rrect(box, r):
    m = Image.new("L", (S, S), 0)
    ImageDraw.Draw(m).rounded_rectangle(box, r, fill=255)
    return m


def mask_circle(cx, cy, r):
    m = Image.new("L", (S, S), 0)
    ImageDraw.Draw(m).ellipse((cx - r, cy - r, cx + r, cy + r), fill=255)
    return m


img = Image.new("RGBA", (S, S), (0, 0, 0, 0))

# Tile: 824/1024 of the canvas with the standard macOS corner radius.
m = round(S * 100 / 1024)
tile = (m, m, S - m, S - m)
tile_mask = mask_rrect(tile, round(S * 185 / 1024))

# Soft drop shadow
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
shadow.paste((0, 0, 0, 110), mask=tile_mask)
shadow = shadow.filter(ImageFilter.GaussianBlur(S * 0.012))
img.alpha_composite(shadow, (0, round(S * 0.01)))

tile_img = vgrad((S, S), (250, 250, 252), (205, 207, 214)).convert("RGBA")
img.paste(tile_img, mask=tile_mask)

# Duet body: 23x30 aspect, centred on the tile.
bh = round(S * 0.60)
bw = round(bh * 23 / 30)
bx, by = (S - bw) // 2, (S - bh) // 2
body_mask = mask_rrect((bx, by, bx + bw, by + bh), round(bw * 0.10))
body = vgrad((S, S), (52, 53, 58), (14, 14, 16)).convert("RGBA")

# Speaker ring (translucent in the source) and centre cap
cx, cy = S // 2, by + round(bh * 20 / 30)
r_out, r_mid, r_in = round(bh * 0.215), round(bh * 0.125), round(bh * 0.095)
d = ImageDraw.Draw(body)
ring = vgrad((S, S), (178, 180, 188), (110, 112, 120))
body.paste(ring, mask=mask_circle(cx, cy, r_out))
body.paste((22, 22, 25), mask=mask_circle(cx, cy, r_mid))
body.paste(vgrad((S, S), (60, 61, 66), (10, 10, 12)), mask=mask_circle(cx, cy, r_in))

# Subtle bezel highlight along the right edge, as in the source artwork
edge = Image.new("L", (S, S), 0)
ImageDraw.Draw(edge).rounded_rectangle((bx + bw - round(bw * 0.06), by, bx + bw, by + bh), round(bw * 0.10), fill=34)
body.paste((255, 255, 255), mask=Image.composite(edge, Image.new("L", (S, S), 0), body_mask))

img.paste(body, mask=body_mask)
base = img.resize((1024, 1024), Image.LANCZOS)

with tempfile.TemporaryDirectory() as tmp:
    iconset = os.path.join(tmp, "AppIcon.iconset")
    os.makedirs(iconset)
    for size in (16, 32, 128, 256, 512):
        base.resize((size, size), Image.LANCZOS).save(os.path.join(iconset, f"icon_{size}x{size}.png"))
        base.resize((size * 2, size * 2), Image.LANCZOS).save(os.path.join(iconset, f"icon_{size}x{size}@2x.png"))
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", OUT], check=True)
    shutil.copy(os.path.join(iconset, "icon_512x512@2x.png"), os.path.join(tmp, "preview.png"))
    if os.environ.get("ICON_PREVIEW"):
        shutil.copy(os.path.join(tmp, "preview.png"), os.environ["ICON_PREVIEW"])
print("Wrote", os.path.normpath(OUT))
