#!/usr/bin/env python3
"""Draws the VPN Rotator app icon and packages it as AppIcon.icns.

Design: midnight-blue glass squircle with aurora glows, a shaded white
security shield bearing a gradient location pin (rotate your location), and
two glossy gradient arrows orbiting the shield in a clockwise rotation.

Usage: /usr/bin/python3 Resources/make_icon.py
Produces Resources/AppIcon.png (1024) and Resources/AppIcon.icns.
Requires Pillow; iconutil comes with macOS.
"""
import math
import os
import shutil
import subprocess
import tempfile

from PIL import Image, ImageChops, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
SS = 3                       # supersampling factor
SIZE = 1024
W = SIZE * SS
CX = CY = 512.0


def sc(v):
    return int(round(v * SS))


def sbox(x0, y0, x1, y1):
    return [sc(x0), sc(y0), sc(x1), sc(y1)]


# --------------------------------------------------------------------------
# Gradient / mask helpers
# --------------------------------------------------------------------------

def _sample_stops(stops, t):
    if t <= stops[0][0]:
        return stops[0][1]
    for i in range(len(stops) - 1):
        p0, c0 = stops[i]
        p1, c1 = stops[i + 1]
        if t <= p1:
            f = (t - p0) / (p1 - p0) if p1 > p0 else 0.0
            return tuple(c0[k] + (c1[k] - c0[k]) * f for k in range(3))
    return stops[-1][1]


def stops_image(stops, vx=0.0, vy=1.0, origin=(100.0, 100.0), span=824.0, res=160):
    """Linear multi-stop RGB gradient, stops = [(pos01, (r,g,b)), ...].

    Evaluated on a small grid and bicubically upscaled; gradients are smooth
    and flat-coloured enough that this is visually identical to per-pixel.
    """
    small = Image.new("RGB", (res, res))
    px = small.load()
    for j in range(res):
        y = (j + 0.5) / res * SIZE
        for i in range(res):
            x = (i + 0.5) / res * SIZE
            t = ((x - origin[0]) / span) * vx + ((y - origin[1]) / span) * vy
            t = min(1.0, max(0.0, t))
            r, g, b = _sample_stops(stops, t)
            px[i, j] = (int(r + 0.5), int(g + 0.5), int(b + 0.5))
    return small.resize((W, W), Image.BICUBIC)


def colored(mask, rgb, alpha=1.0):
    """RGBA layer of one color with the given L mask (alpha scaled 0..1)."""
    layer = Image.new("RGBA", mask.size, rgb + (0,))
    if alpha != 1.0:
        mask = mask.point(lambda v: int(v * alpha))
    layer.putalpha(mask)
    return layer


def offset_mask(mask, dx, dy):
    out = Image.new("L", mask.size, 0)
    out.paste(mask, (sc(dx), sc(dy)))
    return out


def blur(mask, radius):
    return mask.filter(ImageFilter.GaussianBlur(sc(radius)))


def clip_layer(layer, mask):
    layer = layer.copy()
    layer.putalpha(ImageChops.multiply(layer.getchannel("A"), mask))
    return layer


# --------------------------------------------------------------------------
# Background tile
# --------------------------------------------------------------------------

def make_background():
    """Midnight blue rounded-square tile with aurora glows and a glass rim."""
    stops = [
        (0.00, (4, 7, 24)),
        (0.38, (8, 16, 56)),
        (0.72, (14, 32, 104)),
        (1.00, (26, 56, 164)),
    ]
    # Radiance: screen-blended radial glows (centre blue, lower-right violet,
    # upper-left cyan) for a premium aurora depth behind the shield.
    glows = [
        (512, 470, 520, (56, 128, 255), 0.72, 2.3),
        (512, 440, 300, (90, 180, 255), 0.30, 2.0),
        (815, 825, 400, (96, 56, 240), 0.50, 2.2),
        (175, 160, 360, (0, 180, 255), 0.34, 2.2),
    ]

    res = 256
    small = Image.new("RGB", (res, res))
    px = small.load()
    for j in range(res):
        y = (j + 0.5) / res * SIZE
        for i in range(res):
            x = (i + 0.5) / res * SIZE
            t = ((x - 100.0) * 0.35 + (y - 100.0) * 0.65) / 824.0
            t = min(1.0, max(0.0, t))
            br, bg, bb = (c / 255.0 for c in _sample_stops(stops, t))
            for gx, gy, radius, gc, strength, power in glows:
                d = math.hypot(x - gx, y - gy) / radius
                if d < 1.0:
                    k = ((1.0 - d) ** power) * strength
                    br = 1.0 - (1.0 - br) * (1.0 - k * gc[0] / 255.0)
                    bg = 1.0 - (1.0 - bg) * (1.0 - k * gc[1] / 255.0)
                    bb = 1.0 - (1.0 - bb) * (1.0 - k * gc[2] / 255.0)
            px[i, j] = (int(br * 255 + 0.5), int(bg * 255 + 0.5), int(bb * 255 + 0.5))
    rgb = small.resize((W, W), Image.BICUBIC)
    img = rgb.convert("RGBA")

    tile_mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(tile_mask).rounded_rectangle(
        sbox(100, 100, 924, 924), radius=sc(188), fill=255
    )
    img.putalpha(tile_mask)
    return img, tile_mask


def add_tile_finish(tile, tile_mask):
    """Glass sheen, rim light and soft outer shadow for the tile."""
    out = Image.new("RGBA", (W, W), (0, 0, 0, 0))

    # Soft outer shadow under the tile.
    sh_mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(sh_mask).rounded_rectangle(
        sbox(100, 122, 924, 948), radius=sc(188), fill=140
    )
    sh_mask = sh_mask.filter(ImageFilter.GaussianBlur(sc(30)))
    sh_mask = sh_mask.point(lambda v: int(v * 0.62))
    out = Image.alpha_composite(out, colored(sh_mask, (2, 4, 14)))
    out = Image.alpha_composite(out, tile)

    # Diagonal glass sheen in the upper-left of the tile.
    sheen = Image.new("L", (W, W), 0)
    ImageDraw.Draw(sheen).ellipse(sbox(60, 10, 760, 430), fill=16)
    sheen = sheen.filter(ImageFilter.GaussianBlur(sc(55)))
    sheen = ImageChops.multiply(sheen, tile_mask)
    out = Image.alpha_composite(out, colored(sheen, (255, 255, 255)))

    # Rim light: brighter at the top, fading around the glass edge.
    inner = Image.new("L", (W, W), 0)
    ImageDraw.Draw(inner).rounded_rectangle(
        sbox(104.5, 104.5, 919.5, 919.5), radius=sc(183.5), fill=255
    )
    rim = ImageChops.subtract(tile_mask, inner)
    rim = rim.filter(ImageFilter.GaussianBlur(sc(0.6)))
    strip = Image.new("L", (1, 512))
    for j in range(512):
        yn = j / 511.0
        val = min(0.55, max(0.10, 0.16 + 0.30 * (1.0 - (yn * 1.15 - 0.08))))
        strip.putpixel((0, j), int(val * 255))
    fade = strip.resize((W, W), Image.BILINEAR)
    rim_img = ImageChops.multiply(rim, fade)
    out = Image.alpha_composite(out, colored(rim_img, (255, 255, 255)))
    return out


# --------------------------------------------------------------------------
# Orbiting rotation arrows
# --------------------------------------------------------------------------

RING_OUTER = 326.0
RING_WIDTH = 42.0
RING_MID = RING_OUTER - RING_WIDTH / 2.0


def ring_point(angle_deg, radius=RING_MID):
    a = math.radians(angle_deg)
    return (CX + radius * math.cos(a), CY + radius * math.sin(a))


def arrow_mask(start, end, head_len=92.0, head_half=56.0):
    """One clockwise circular-arrow ribbon: round start cap + wedge head."""
    m = Image.new("L", (W, W), 0)
    d = ImageDraw.Draw(m)
    # Arc band (PIL strokes inward from the bounding box).
    d.arc(
        sbox(CX - RING_OUTER, CY - RING_OUTER, CX + RING_OUTER, CY + RING_OUTER),
        start=start,
        end=end,
        fill=255,
        width=sc(RING_WIDTH),
    )
    # Round start cap.
    sx, sy = ring_point(start)
    cap = RING_WIDTH / 2.0
    d.ellipse([sc(sx - cap), sc(sy - cap), sc(sx + cap), sc(sy + cap)], fill=255)
    # Arrowhead at the clockwise end: base perpendicular to the path.
    ex, ey = ring_point(end)
    a = math.radians(end)
    tx, ty = -math.sin(a), math.cos(a)      # clockwise forward tangent
    nx, ny = math.cos(a), math.sin(a)       # radial outward
    tip = (CX + (ex - CX) * 1.0 + tx * head_len, CY + (ey - CY) * 1.0 + ty * head_len)
    back = 2.0
    b1 = (ex - tx * back + nx * head_half, ey - ty * back + ny * head_half)
    b2 = (ex - tx * back - nx * head_half, ey - ty * back - ny * head_half)
    d.polygon([(sc(tip[0]), sc(tip[1])), (sc(b1[0]), sc(b1[1])), (sc(b2[0]), sc(b2[1]))], fill=255)
    return m


def make_orbit_layer():
    """Dotted orbit track + glowing gradient arrows + glossy highlight."""
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))

    # Faint dotted orbit track just outside the arrows.
    dots = Image.new("L", (W, W), 0)
    dd = ImageDraw.Draw(dots)
    n = 84
    r_track = 380.0
    for i in range(n):
        ang = math.radians(i * 360.0 / n - 4.0)
        x = CX + r_track * math.cos(ang)
        y = CY + r_track * math.sin(ang)
        rr = 2.3
        dd.ellipse([sc(x - rr), sc(y - rr), sc(x + rr), sc(y + rr)], fill=255)
    dots = dots.point(lambda v: int(v * 0.16))
    layer = Image.alpha_composite(layer, colored(dots, (200, 225, 255)))

    top_mask = arrow_mask(194.0, 320.0)
    bot_mask = arrow_mask(14.0, 140.0)

    # Coloured outer glows behind each arrow.
    top_glow = blur(top_mask, 16).point(lambda v: int(v * 0.50))
    bot_glow = blur(bot_mask, 16).point(lambda v: int(v * 0.46))
    layer = Image.alpha_composite(layer, colored(top_glow, (46, 196, 255)))
    layer = Image.alpha_composite(layer, colored(bot_glow, (96, 120, 255)))

    # Soft dark contact shadow under the arrows gives the ring depth.
    top_sh = blur(offset_mask(top_mask, 0, 8), 8).point(lambda v: int(v * 0.35))
    bot_sh = blur(offset_mask(bot_mask, 0, 8), 8).point(lambda v: int(v * 0.35))
    layer = Image.alpha_composite(layer, colored(top_sh, (2, 6, 24)))
    layer = Image.alpha_composite(layer, colored(bot_sh, (2, 6, 24)))

    # Gradient fills: top cyan -> azure, bottom violet -> azure (clockwise flow).
    top_rgb = stops_image(
        [(0.0, (70, 240, 255)), (0.5, (46, 190, 255)), (1.0, (44, 124, 255))],
        vx=1.0, vy=0.0, origin=(170.0, 0.0), span=684.0,
    )
    bot_rgb = stops_image(
        [(0.0, (146, 108, 255)), (0.5, (106, 124, 255)), (1.0, (62, 150, 255))],
        vx=1.0, vy=0.0, origin=(170.0, 0.0), span=684.0,
    )
    top_layer = top_rgb.convert("RGBA")
    top_layer.putalpha(top_mask)
    bot_layer = bot_rgb.convert("RGBA")
    bot_layer.putalpha(bot_mask)

    # Gloss highlight along the outer third of each ribbon, clipped to it.
    def gloss(mask):
        g = Image.new("L", (W, W), 0)
        gd = ImageDraw.Draw(g)
        gd.arc(
            sbox(CX - RING_OUTER + 5, CY - RING_OUTER + 5, CX + RING_OUTER - 5, CY + RING_OUTER - 5),
            start=0, end=360, fill=255, width=sc(7),
        )
        g = blur(g, 1.2)
        g = ImageChops.multiply(g, mask)
        return g.point(lambda v: int(v * 0.42))

    gl_top = clip_layer(colored(gloss(top_mask), (255, 255, 255)), top_mask)
    gl_bot = clip_layer(colored(gloss(bot_mask), (255, 255, 255)), bot_mask)

    layer = Image.alpha_composite(layer, top_layer)
    layer = Image.alpha_composite(layer, bot_layer)
    layer = Image.alpha_composite(layer, gl_top)
    layer = Image.alpha_composite(layer, gl_bot)
    return layer


# --------------------------------------------------------------------------
# Shield + location pin
# --------------------------------------------------------------------------

def bezier(p0, p1, p2, p3, steps=56):
    pts = []
    for i in range(1, steps + 1):
        t = i / steps
        mt = 1.0 - t
        x = mt**3 * p0[0] + 3 * mt**2 * t * p1[0] + 3 * mt * t**2 * p2[0] + t**3 * p3[0]
        y = mt**3 * p0[1] + 3 * mt**2 * t * p1[1] + 3 * mt * t**2 * p2[1] + t**3 * p3[1]
        pts.append((sc(x), sc(y)))
    return pts


def shield_points():
    # 312 wide x 512 tall shield, vertically centred slightly above middle.
    pts = [(sc(512), sc(266))]
    pts += bezier((512, 266), (574, 266), (638, 280), (668, 302))
    pts += [(sc(668), sc(520))]
    pts += bezier((668, 520), (668, 642), (608, 736), (512, 780))
    pts += bezier((512, 780), (416, 736), (356, 642), (356, 520))
    pts += [(sc(356), sc(302))]
    pts += bezier((356, 302), (386, 280), (450, 266), (512, 266))
    return pts


def pin_points():
    # Map pin: circle bulb (512, 480) r=80, tangent lines to tip (512, 640).
    cx, cy, r = 512.0, 480.0, 80.0
    tip = (512.0, 640.0)
    d = tip[1] - cy
    yoff = r * r / d
    xoff = r * math.sqrt(max(1.0 - (r / d) ** 2, 0.0))
    a_start = math.degrees(math.atan2(yoff, xoff))          # ~ +30 deg
    a_end = a_start - 240.0                                   # over the top
    pts = [(sc(tip[0]), sc(tip[1]))]
    steps = 96
    for i in range(steps + 1):
        a = math.radians(a_start + (a_end - a_start) * i / steps)
        pts.append((sc(cx + r * math.cos(a)), sc(cy + r * math.sin(a))))
    return pts


def make_shield_layer():
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    pts = shield_points()
    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).polygon(pts, fill=255)

    # Soft blue-white halo behind the shield.
    halo = blur(mask, 26).point(lambda v: int(v * 0.22))
    layer = Image.alpha_composite(layer, colored(halo, (140, 195, 255)))

    # Layered drop shadow (wide ambient + tight contact).
    wide = blur(offset_mask(mask, 0, 20), 24).point(lambda v: int(v * 0.58))
    tight = blur(offset_mask(mask, 0, 7), 7).point(lambda v: int(v * 0.45))
    layer = Image.alpha_composite(layer, colored(wide, (2, 6, 26)))
    layer = Image.alpha_composite(layer, colored(tight, (2, 6, 26)))

    # Ceramic gradient: bright top -> cool periwinkle bottom.
    rgb = stops_image(
        [(0.0, (255, 255, 255)), (0.48, (242, 248, 255)), (0.82, (219, 232, 255)), (1.0, (190, 212, 255))],
        vx=0.12, vy=0.88, origin=(350.0, 260.0), span=520.0,
    )
    shield = rgb.convert("RGBA")
    shield.putalpha(mask)
    layer = Image.alpha_composite(layer, shield)

    # Inner bottom-right cool shade for thickness, clipped to the shield.
    shade_rgb = stops_image(
        [(0.0, (255, 255, 255)), (0.55, (222, 234, 255)), (1.0, (165, 194, 250))],
        vx=0.35, vy=0.65, origin=(430.0, 420.0), span=420.0,
    )
    # Only the lower-right portion contributes: evaluate a soft diagonal
    # mask on a small grid, upscale, then clip it to the shield.
    res = 128
    soft_small = Image.new("L", (res, res))
    sp = soft_small.load()
    for j in range(res):
        y = (j + 0.5) / res * SIZE
        for i in range(res):
            x = (i + 0.5) / res * SIZE
            f = ((x - 512.0) / 190.0 + (y - 505.0) / 320.0) * 0.5
            f = min(1.0, max(0.0, f)) ** 1.6
            sp[i, j] = int(f * 84)
    soft_mask = soft_small.resize((W, W), Image.BICUBIC)
    soft_mask = ImageChops.multiply(soft_mask, mask)
    shade = shade_rgb.convert("RGBA")
    shade.putalpha(soft_mask)
    layer = Image.alpha_composite(layer, shade)

    # White rim highlight around the shield edge.
    rim_mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(rim_mask).line(pts + [pts[0]], fill=255, width=sc(4.5), joint="curve")
    rim_mask = ImageChops.multiply(rim_mask, mask)
    rim_mask = blur(rim_mask, 0.5).point(lambda v: int(v * 0.85))
    layer = Image.alpha_composite(layer, colored(rim_mask, (255, 255, 255)))
    return layer, mask


def make_pin_layer(shield_mask):
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    pts = pin_points()

    pin_mask = Image.new("L", (W, W), 0)
    pd = ImageDraw.Draw(pin_mask)
    pd.polygon(pts, fill=255)
    # Punch the round center hole out so the shield shows through.
    hx, hy, hr = 512.0, 482.0, 32.0
    pd.ellipse(sbox(hx - hr, hy - hr, hx + hr, hy + hr), fill=0)
    # Tiny specular dot cut? no -- keep the pin clean.

    # Coloured drop shadow on the shield.
    sh = blur(offset_mask(pin_mask, 0, 8), 8).point(lambda v: int(v * 0.26))
    sh = ImageChops.multiply(sh, shield_mask)
    layer = Image.alpha_composite(layer, colored(sh, (6, 16, 62)))

    # Gradient fill: deep navy at the bulb -> electric azure at the tip.
    rgb = stops_image(
        [(0.0, (8, 22, 82)), (0.45, (18, 52, 168)), (0.8, (34, 100, 245)), (1.0, (72, 165, 255))],
        vx=0.0, vy=1.0, origin=(0.0, 396.0), span=248.0,
    )
    pin = rgb.convert("RGBA")
    pin.putalpha(pin_mask)
    layer = Image.alpha_composite(layer, pin)

    # Subtle glossy highlight on the pin's upper-left edge.
    hi_mask = Image.new("L", (W, W), 0)
    hd = ImageDraw.Draw(hi_mask)
    # Arc along the top-left of the bulb.
    hd.arc(sbox(512 - 74, 480 - 74, 512 + 74, 480 + 74), start=196, end=262, fill=255, width=sc(6))
    hi_mask = blur(hi_mask, 1.2)
    hi_mask = ImageChops.multiply(hi_mask, pin_mask)
    hi_mask = ImageChops.multiply(hi_mask, shield_mask)
    layer = Image.alpha_composite(layer, colored(hi_mask.point(lambda v: int(v * 0.30)), (210, 240, 255)))

    # Soft inner shading around the hole for a die-cut feel.
    hole_ring = Image.new("L", (W, W), 0)
    hd2 = ImageDraw.Draw(hole_ring)
    hd2.ellipse(sbox(hx - hr - 2, hy - hr - 2, hx + hr + 2, hy + hr + 2), outline=255, width=sc(5))
    hole_ring = blur(hole_ring, 1.5)
    hole_ring = ImageChops.multiply(hole_ring, pin_mask)
    layer = Image.alpha_composite(layer, colored(hole_ring.point(lambda v: int(v * 0.35)), (6, 18, 70)))
    return layer


# --------------------------------------------------------------------------
# Assembly
# --------------------------------------------------------------------------

def build_icon():
    bg, tile_mask = make_background()
    canvas = add_tile_finish(bg, tile_mask)
    canvas = Image.alpha_composite(canvas, make_orbit_layer())
    shield, shield_mask = make_shield_layer()
    canvas = Image.alpha_composite(canvas, shield)
    canvas = Image.alpha_composite(canvas, make_pin_layer(shield_mask))
    return canvas.resize((SIZE, SIZE), Image.LANCZOS)


def main():
    icon = build_icon()
    png_path = os.path.join(HERE, "AppIcon.png")
    icon.save(png_path, "PNG")
    print("wrote", png_path)

    iconset = tempfile.mkdtemp(prefix="vpnrotator-icon-")
    iconset_dir = os.path.join(iconset, "AppIcon.iconset")
    os.makedirs(iconset_dir)
    for base in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = base * scale
            name = f"icon_{base}x{base}{'@2x' if scale == 2 else ''}.png"
            icon.resize((px, px), Image.LANCZOS).save(os.path.join(iconset_dir, name), "PNG")
    icns_path = os.path.join(HERE, "AppIcon.icns")
    subprocess.run(["iconutil", "-c", "icns", iconset_dir, "-o", icns_path], check=True)
    shutil.rmtree(iconset, ignore_errors=True)
    print("wrote", icns_path)


if __name__ == "__main__":
    main()
