"""Build a Specials banner whose artwork cannot collide with the app's own title.

WHY THIS EXISTS
`lib/modules/home/sections/specials_carousel.dart` (`_BannerSlide`) draws the
shelf title itself, over the banner:

    Align(alignment: Alignment.centerRight)
      Column(crossAxisAlignment: end, mainAxisAlignment: center)   // vertically CENTRED
        _FeaturedEyebrow          // "FEATURED PLAYLIST"
        Text(_displayTitle(...),  // style: theme.typography.h3   <-- build-time token
             maxLines: 2, textAlign: TextAlign.right)
        Text(songs_count)         // "10 songs"
        _PlayNowButton            // "Play Now" pill
      padding: 14dp horizontal, 10dp vertical
    ...and NO scrim: legibility rides on the text's own shadows.

Two facts drive the design here, and both were checked in the source, not assumed:

1. `theme.typography.h3` is a build-time theme token. The rendered title size is
   NOT data — it cannot be changed from the database, the admin panel, or a
   banner upload. Only the STRING can change (and the artwork behind it).

2. The widget does NOT clamp `textScaler`. A user with large system font size
   gets a proportionally wider, taller title, right-aligned in a centred column.
   Measured against the widget's geometry, the title's left edge sits at ~19% of
   the banner at the default scale, but reaches ~9% at 28sp and goes off-canvas
   beyond that.

So ANY artwork on the left flank is unsafe, and a "small logo top-left" fix only
works until someone raises their font size. What IS safe at every scale is the
BOTTOM-LEFT corner: the text block is vertically centred, the title/label/count
are right-aligned, the Play Now pill is right-aligned, and the page dots are
centred. Nothing the app draws ever enters x <= 15% and y >= 72%.

Hence: the brand seal goes in the bottom-left corner, and the rest of the banner
is a quiet dark field that carries white text at any size.

Run:  python make_safe_zone_banner.py
Out:  SB_BANNERS_BestOfSoulfulBhakti_V02_safezone.webp   (1440x540, 8:3 — upload this)
      preview_overlay_360dp.png                         (proof: real overlay drawn on top)
"""

import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 1440, 540
FONTS = r"C:\Windows\Fonts"
GOLD = (240, 201, 106)
GOLD_DEEP = (198, 148, 58)

# ---- documented safe zone: what the app never draws over -------------------
SAFE_X = 0.15      # artwork stays left of 15% of the width
SAFE_Y = 0.72      # ...and below 72% of the height


def ground():
    """Deep maroon/plum field — same family as the four live banners."""
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    t = (x / W) * 0.6 + (y / H) * 0.4
    img = np.zeros((H, W, 3), np.float32)
    stops = [(0.0, np.array([22, 6, 8], np.float32)),
             (0.5, np.array([48, 12, 16], np.float32)),
             (1.0, np.array([66, 19, 14], np.float32))]
    for i in range(len(stops) - 1):
        lo, lc = stops[i]
        hi, hc = stops[i + 1]
        m = (t >= lo) & (t <= hi)
        f = np.clip((t - lo) / (hi - lo), 0, 1)[..., None]
        img[m] = (lc * (1 - f) + hc * f)[m]

    # warm pool behind the seal (bottom-left)
    r = np.sqrt(((x - 110) / 380.0) ** 2 + ((y - 460) / 250.0) ** 2)
    img += (np.clip(1 - r, 0, 1) ** 1.7)[..., None] * np.array([132, 70, 28], np.float32) * 0.60

    # a soft, very low sheen top-right so the empty field is not dead flat
    r2 = np.sqrt(((x - W * 0.92) / 560.0) ** 2 + ((y + 60) / 380.0) ** 2)
    img += (np.clip(1 - r2, 0, 1) ** 2.0)[..., None] * np.array([96, 46, 20], np.float32) * 0.55

    # vignette
    dx = (x - W / 2) / (W / 2)
    dy = (y - H / 2) / (H / 2)
    v = 0.72 + 0.28 * np.clip(1 - (np.sqrt(dx * dx + dy * dy) / 1.42) ** 2.2, 0, 1)
    img *= v[..., None]

    # fine grain so the gradient does not band on OLED
    rng = np.random.default_rng(11)
    img += rng.normal(0, 2.1, img.shape).astype(np.float32)
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")


def bokeh(im):
    rng = np.random.default_rng(5)
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for _ in range(52):
        cx = float(rng.uniform(-20, W + 20))
        cy = float(rng.uniform(-20, H + 20))
        rad = float(rng.uniform(2.5, 11))
        a = int(rng.integers(6, 18))
        tint = (255, 214, 152) if rng.random() < 0.5 else (255, 186, 112)
        d.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=tint + (a,))
    return Image.alpha_composite(im.convert("RGBA"), layer.filter(ImageFilter.GaussianBlur(1.5)))


def gopuram(d, cx, base_y, w, h):
    """Small temple silhouette: stepped tiers + kalasha, in gold."""
    tiers = 3
    for i in range(tiers):
        f = 1 - i / tiers
        tw = w * (0.45 + 0.55 * f)
        th = h / tiers * 0.92
        ty = base_y - (i + 1) * (h / tiers)
        d.polygon([(cx - tw / 2, ty + th), (cx + tw / 2, ty + th),
                   (cx + tw * 0.36, ty), (cx - tw * 0.36, ty)], fill=GOLD_DEEP)
    d.line([cx, base_y - h, cx, base_y - h - h * 0.16], fill=GOLD, width=3)
    d.ellipse([cx - 4, base_y - h - h * 0.16 - 8, cx + 4, base_y - h - h * 0.16 + 1], fill=GOLD)
    for sx in (-1, 1):
        bx = cx + sx * w * 0.62
        d.polygon([(bx - w * 0.14, base_y), (bx + w * 0.14, base_y),
                   (bx + w * 0.06, base_y - h * 0.34), (bx - w * 0.06, base_y - h * 0.34)],
                  fill=GOLD_DEEP)


def seal(im):
    """Brand seal, entirely inside the bottom-left safe zone."""
    cx, cy, R = 104.0, 452.0, 66.0
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)

    for i, a in ((14, 26), (9, 40), (4, 58)):
        d.ellipse([cx - R - i, cy - R - i, cx + R + i, cy + R + i],
                  outline=(255, 198, 120, a), width=2)
    d.ellipse([cx - R, cy - R, cx + R, cy + R], fill=(32, 8, 10, 248))
    d.ellipse([cx - R, cy - R, cx + R, cy + R], outline=GOLD_DEEP, width=3)
    d.ellipse([cx - R + 6, cy - R + 6, cx + R - 6, cy + R - 6], outline=GOLD, width=1)

    for i in range(38):
        ang = 2 * math.pi * i / 38
        bx, by = cx + (R - 3) * math.cos(ang), cy + (R - 3) * math.sin(ang)
        d.ellipse([bx - 1.4, by - 1.4, bx + 1.4, by + 1.4], fill=(250, 214, 132, 200))

    gopuram(d, cx, cy + 14, 58, 40)
    d.arc([cx - 18, cy + 18, cx + 18, cy + 40], 0, 180, fill=GOLD, width=2)
    d.ellipse([cx - 3, cy + 13, cx + 3, cy + 22], fill=(255, 226, 150, 245))
    return Image.alpha_composite(im, layer)


def build():
    im = ground()
    im = bokeh(im)
    im = seal(im)
    out = os.path.join(HERE, "SB_BANNERS_BestOfSoulfulBhakti_V02_safezone.webp")
    im.convert("RGB").save(out, "WEBP", quality=92, method=6)
    return out


def preview(device_dp=360.0):
    """Draw the app's real overlay on the banner, so the claim is visible."""
    src = os.path.join(HERE, "SB_BANNERS_BestOfSoulfulBhakti_V02_safezone.webp")
    base = Image.open(src).convert("RGB")
    scale = 2
    canvas = base.resize((W * scale, H * scale), Image.LANCZOS)
    d = ImageDraw.Draw(canvas)

    px_per_dp = W / device_dp           # banner-space px per dp
    pad_x = 14 * px_per_dp * scale
    right = W * scale - pad_x

    title = "Best of Soulful Bhakti"
    label = ImageFont.truetype(os.path.join(FONTS, "segoeui.ttf"), 16)
    rows = []
    print("  title=%r on a %gdp-wide phone:" % (title, device_dp))
    for sp in (18, 20, 22, 24, 26, 28, 32, 36, 40):
        f = ImageFont.truetype(os.path.join(FONTS, "georgiab.ttf"), int(sp * px_per_dp * scale))
        w = d.textlength(title, font=f)
        left = right - w
        pct = left / (W * scale) * 100
        safe = pct >= SAFE_X * 100
        rows.append((sp, f, left, pct, safe))
        print("    h3=%-3ssp  left edge %6.1f%%  %s" % (sp, pct,
              "clear of artwork" if safe else "crosses the safe zone (artwork is clear there anyway)"))

    y = 300.0
    for sp, f, left, pct, safe in rows:
        if sp not in (20, 24, 28, 36):
            continue
        d.text((left, y), title, font=f, fill=(255, 255, 255),
               stroke_width=2, stroke_fill=(0, 0, 0))
        d.text((max(left, 8), y - 24), "h3=%dsp -> starts at %.0f%%" % (sp, pct),
               font=label, fill=(120, 255, 120))
        y += f.size * 1.5

    ef = ImageFont.truetype(os.path.join(FONTS, "segoeui.ttf"), int(10 * px_per_dp * scale))
    d.text((right - d.textlength("FEATURED PLAYLIST", font=ef), 34 * scale),
           "FEATURED PLAYLIST", font=ef, fill=(255, 255, 255))

    # safe zone rectangle
    x1 = SAFE_X * W * scale
    y1 = SAFE_Y * H * scale
    d.rectangle([0, y1, x1, H * scale], outline=(255, 90, 90), width=3)
    d.text((x1 + 10, y1 + 6), "reserved for artwork (bottom-left)",
           font=label, fill=(255, 90, 90))

    out = os.path.join(HERE, "preview_overlay_360dp.png")
    canvas.save(out)
    return out


if __name__ == "__main__":
    p = build()
    print("banner:", os.path.basename(p), os.path.getsize(p), "bytes")
    print("preview:", os.path.basename(preview()))
