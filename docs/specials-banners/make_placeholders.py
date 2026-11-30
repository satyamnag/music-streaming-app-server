"""Generate the 8 placeholder Specials banners.

Strict format the server enforces for kind=special_banner (see server/app.js
~line 4663 and server/webp_size.js):
    * WebP
    * landscape, aspect 8:3 within 2%   (1440x540 is exact)

Visual language copied from the four live banners
(https://music.soulfulbhakti.com/images/1791263184818-SB_BANNERS_Soulful_V01.webp):
    * deep maroon -> plum diagonal ground, warm amber light from the left
    * soft bokeh on the right
    * gold beaded medallion with the shelf name, anchored LEFT

The right half is deliberately left empty: HomeSpecialsCarousel draws its own
title over Alignment.centerRight, so text there would collide.
"""

import math
import os
import random

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1440, 540
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)))

GOLD = (240, 201, 106)
GOLD_DEEP = (198, 148, 58)
CREAM = (255, 243, 214)

BANNERS = [
    # (file stem, line1, line2, accent rgb)
    ("SB_BANNERS_BestOfSoulfulBhakti", "Best of", "Soulful Bhakti", (176, 92, 30)),
    ("SB_BANNERS_SoulfulMelodies", "Soulful", "Melodies", (126, 74, 158)),
    ("SB_BANNERS_SoulfulChanting", "Soulful", "Chanting", (178, 122, 34)),
    ("SB_BANNERS_DaivaNamalu", "Daiva", "Namalu", (44, 132, 120)),
    ("SB_BANNERS_FestiveBhakti", "Festive", "Bhakti", (190, 74, 52)),
    ("SB_BANNERS_Sharanagati", "Sharanagati", "", (86, 106, 168)),
    ("SB_BANNERS_DeviVaibhavam", "Devi", "Vaibhavam", (176, 58, 96)),
    ("SB_BANNERS_VenkatesaVaibhavam", "Venkatesa", "Vaibhavam", (168, 132, 44)),
]

FONT_DIR = r"C:\Windows\Fonts"


def ground(accent):
    """Deep maroon ground, diagonal, with warm amber light pooling on the left."""
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    t = (x / W) * 0.55 + (y / H) * 0.45
    # three-stop ramp: near-black plum -> maroon -> burnt panel
    stops = [(0.0, np.array([26, 8, 10], np.float32)),
             (0.55, np.array([58, 14, 18], np.float32)),
             (1.0, np.array([74, 22, 16], np.float32))]
    img = np.zeros((H, W, 3), np.float32)
    for i in range(len(stops) - 1):
        lo, lc = stops[i]
        hi, hc = stops[i + 1]
        m = (t >= lo) & (t <= hi)
        f = np.clip((t - lo) / (hi - lo), 0, 1)[..., None]
        img[m] = (lc * (1 - f) + hc * f)[m]

    # warm light pooling from the left edge, plus a faint accent wash on the right
    dx = (x - 210.0) / 620.0
    dy = (y - 300.0) / 430.0
    r = np.sqrt(dx * dx + dy * dy)
    glow = np.clip(1.0 - r, 0, 1) ** 1.7
    img += glow[..., None] * np.array(accent, np.float32) * 0.55

    dx2 = (x - 1180.0) / 520.0
    dy2 = (y - 120.0) / 300.0
    r2 = np.sqrt(dx2 * dx2 + dy2 * dy2)
    img += (np.clip(1.0 - r2, 0, 1) ** 2.2)[..., None] * np.array([92, 40, 26], np.float32) * 0.45

    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")


def bokeh(im, seed):
    """Fine, warm, out-of-focus highlights — the reference look, not big blobs."""
    rnd = random.Random(seed)
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(64):
        cx = rnd.uniform(W * 0.40, W * 1.04)
        cy = rnd.uniform(-40, H + 40)
        rad = rnd.uniform(3, 15)
        a = rnd.randint(9, 26)
        col = rnd.choice([(255, 214, 152, a), (255, 186, 112, a), (255, 242, 210, a)])
        d.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=col)
    layer = layer.filter(ImageFilter.GaussianBlur(1.7))
    return Image.alpha_composite(im.convert("RGBA"), layer)


def vignette(im):
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    dx = (x - W / 2) / (W / 2)
    dy = (y - H / 2) / (H / 2)
    r = np.sqrt(dx * dx + dy * dy) / 1.42
    v = 0.62 + 0.38 * np.clip(1.0 - r ** 2.2, 0, 1)
    arr = np.asarray(im.convert("RGB"), np.float32) * v[..., None]
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB")


def medallion(im, seed):
    """Gold beaded ring + dark inner disc, anchored left (matches live banners)."""
    cx, cy, R = 268.0, 270.0, 214.0
    # radial darkening inside the ring (soft, no visible hard disc edge)
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    dd = np.sqrt((x - cx) ** 2 + (y - cy) ** 2)
    disc = np.clip((R - 6 - dd) / 26.0, 0, 1) ** 0.85
    base = np.asarray(im.convert("RGB"), np.float32)
    base = base * (1 - 0.72 * disc[..., None]) + np.array([34, 9, 11], np.float32) * (0.72 * disc[..., None])
    im = Image.fromarray(np.clip(base, 0, 255).astype(np.uint8), "RGB").convert("RGBA")

    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    # soft outer halo
    for i, a in ((26, 26), (18, 40), (10, 58)):
        rr = R + i
        d.ellipse([cx - rr, cy - rr, cx + rr, cy + rr], outline=(255, 198, 120, a), width=3)
    # double ring
    d.ellipse([cx - R, cy - R, cx + R, cy + R], outline=GOLD_DEEP, width=5)
    d.ellipse([cx - R + 16, cy - R + 16, cx + R - 16, cy + R - 16], outline=GOLD, width=2)
    # beaded border, like the reference medallion
    beads = 72
    for i in range(beads):
        ang = 2 * math.pi * i / beads
        bx = cx + (R - 8) * math.cos(ang)
        by = cy + (R - 8) * math.sin(ang)
        d.ellipse([bx - 2.4, by - 2.4, bx + 2.4, by + 2.4], fill=(250, 214, 132, 210))
    # little lotus rosette above the text
    for k, (rr, a) in enumerate(((30, 210), (20, 190), (11, 235))):
        d.arc([cx - rr, cy - 118 - rr, cx + rr, cy - 118 + rr], 200, 340,
              fill=(250, 210, 130, a), width=3)
    d.ellipse([cx - 5, cy - 123, cx + 5, cy - 113], fill=(252, 220, 150, 240))
    layer = layer.filter(ImageFilter.GaussianBlur(0.4))
    return Image.alpha_composite(im, layer)


def fit(draw, lines, box_w, box_h, font_path, max_size=76, min_size=34):
    size = max_size
    while size >= min_size:
        font = ImageFont.truetype(font_path, size)
        widths = [draw.textlength(t, font=font) for t in lines if t]
        w = max(widths) if widths else 0
        line_h = size * 1.16
        h = line_h * len([t for t in lines if t])
        if w <= box_w and h <= box_h:
            return font, size, line_h
        size -= 2
    return ImageFont.truetype(font_path, min_size), min_size, min_size * 1.16


def compose(stem, l1, l2, accent, seed):
    im = ground(accent)
    im = bokeh(im, seed)
    im = vignette(im)
    im = medallion(im, seed)

    lines = [t for t in (l1, l2) if t]
    sharp = georgia_bold
    # measure with a scratch draw so we can centre precisely
    scratch = ImageDraw.Draw(im)
    font, size, line_h = fit(scratch, lines, 340, 150, sharp, max_size=78, min_size=30)

    # gold text with a dark soft shadow, inside the medallion
    txt = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    td = ImageDraw.Draw(txt)
    total_h = line_h * len(lines)
    y0 = 270.0 - total_h / 2 + (16 if len(lines) == 2 else 26)
    for i, t in enumerate(lines):
        w = td.textlength(t, font=font)
        td.text((268 - w / 2, y0 + i * line_h), t, font=font, fill=(20, 6, 6, 205))
    txt = txt.filter(ImageFilter.GaussianBlur(2.6))
    im = Image.alpha_composite(im, txt)

    td = ImageDraw.Draw(im)
    for i, t in enumerate(lines):
        w = td.textlength(t, font=font)
        td.text((268 - w / 2, y0 + i * line_h), t, font=font, fill=GOLD + (255,))

    # thin gold rule under the name + small caps tag
    rule_w = 132
    ry = int(y0 + total_h + 22)
    td.line([268 - rule_w / 2, ry, 268 + rule_w / 2, ry], fill=(232, 186, 104, 170), width=2)
    td.ellipse([268 - 3, ry - 3, 268 + 3, ry + 3], fill=(250, 220, 150, 210))

    small = ImageFont.truetype(os.path.join(FONT_DIR, "segoeui.ttf"), 17)
    tag = "PLACEHOLDER  ·  replace with final artwork"
    td.text((46, H - 44), tag, font=small, fill=(255, 226, 176, 120))

    out = os.path.join(OUT, stem + "_V01.webp")
    im.convert("RGB").save(out, "WEBP", quality=90, method=6)
    return out


georgia_bold = os.path.join(FONT_DIR, "georgiab.ttf")

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for i, (stem, l1, l2, accent) in enumerate(BANNERS):
        p = compose(stem, l1, l2, accent, seed=1000 + i)
        print("wrote", os.path.basename(p), os.path.getsize(p), "bytes")
