#!/usr/bin/env python3
"""Generate 1F / 2F / 3F badged module icons (.tga) for jpst_station.

Run from anywhere:  python3 tools/gen_icons.py
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

OUT = Path(__file__).resolve().parent.parent / "jpst_station/content/stations/jpst/icons"
SIZE = 128

FONT_CANDIDATES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
]


def load_font(size):
    for p in FONT_CANDIDATES:
        if Path(p).exists():
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


# level key -> (label, badge fill RGBA, accent RGBA, viaduct tier count)
LEVELS = {
    "ground": ("1F", (46, 125, 50, 255), (129, 199, 132, 255), 0),
    "elevated": ("2F", (21, 101, 192, 255), (100, 181, 246, 255), 1),
    "high": ("3F", (216, 67, 21, 255), (255, 138, 101, 255), 2),
}

# track type -> (short label, sleeper color, rail color, ballast/slab color)
TRACKS = {
    "simple": ("S", (130, 96, 64, 255), (185, 190, 195, 255), (84, 78, 72, 255)),
    "standard": ("", (155, 160, 166, 255), (225, 230, 236, 255), (72, 76, 82, 255)),
    "high_speed": ("HS", (200, 210, 220, 255), (245, 250, 255, 255), (90, 110, 130, 255)),
}


def draw_rounded_badge(draw, xy, text, fill, font, text_color=(255, 255, 255, 255)):
    x0, y0, x1, y1 = xy
    draw.rounded_rectangle([x0, y0, x1, y1], radius=8, fill=fill, outline=(255, 255, 255, 210), width=2)
    bbox = draw.textbbox((0, 0), text, font=font)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    tx = (x0 + x1 - tw) / 2 - bbox[0]
    ty = (y0 + y1 - th) / 2 - bbox[1]
    draw.text((tx, ty), text, fill=text_color, font=font)


def draw_bolt(draw, cx, cy, s=1.0, fill=(255, 214, 0, 255)):
    pts = [
        (cx + 2 * s, cy - 12 * s),
        (cx - 8 * s, cy + 1 * s),
        (cx - 1 * s, cy + 1 * s),
        (cx - 4 * s, cy + 12 * s),
        (cx + 8 * s, cy - 2 * s),
        (cx + 1 * s, cy - 2 * s),
    ]
    draw.polygon(pts, fill=fill)


def draw_base_card(accent):
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle([4, 4, SIZE - 5, SIZE - 5], radius=14, fill=(32, 37, 44, 245), outline=accent, width=3)
    return img, draw


def draw_viaduct(draw, tiers, y_top):
    if tiers <= 0:
        # ground line
        draw.rectangle([12, y_top, SIZE - 13, y_top + 6], fill=(95, 102, 92, 255))
        return
    # deck girder
    draw.rectangle([14, y_top, SIZE - 15, y_top + 9], fill=(150, 158, 166, 255))
    # pillars
    h = 16 if tiers == 1 else 28
    for px in (28, 60, 92):
        draw.rectangle([px, y_top + 9, px + 8, min(SIZE - 10, y_top + 9 + h)], fill=(120, 128, 136, 255))
    if tiers == 2:
        # mid-level 2F concourse hint line
        mid_y = y_top + 18
        draw.rectangle([18, mid_y, SIZE - 19, mid_y + 4], fill=(200, 206, 212, 200))


def make_track_icon(level, track_type, catenary, nopole):
    label, badge_fill, accent, tiers = LEVELS[level]
    short_tag, sleeper_col, rail_col, bed_col = TRACKS[track_type]
    img, draw = draw_base_card(accent)

    # track bed in centre-bottom
    y_track = 74 if tiers == 0 else (66 if tiers == 1 else 58)
    draw.rectangle([16, y_track - 14, SIZE - 17, y_track + 10], fill=bed_col)
    # sleepers (perspective-like vertical bars)
    for x in range(22, SIZE - 20, 12):
        draw.rectangle([x, y_track - 12, x + 5, y_track + 8], fill=sleeper_col)
    # twin rails
    draw.rectangle([14, y_track - 8, SIZE - 15, y_track - 4], fill=rail_col)
    draw.rectangle([14, y_track + 1, SIZE - 15, y_track + 5], fill=rail_col)

    # viaduct / ground underneath
    draw_viaduct(draw, tiers, y_track + 11)

    # top-left level badge
    font_lvl = load_font(26)
    draw_rounded_badge(draw, (10, 10, 62, 46), label, badge_fill, font_lvl)

    # top-right catenary indicator
    if catenary:
        if nopole:
            draw.rounded_rectangle([66, 10, 118, 44], radius=8, fill=(69, 90, 100, 255), outline=(255, 224, 130, 220), width=2)
            draw_bolt(draw, 77, 27, s=0.75)
            f_np = load_font(16)
            bbox = draw.textbbox((0, 0), "NP", font=f_np)
            ty = (10 + 44 - (bbox[3] - bbox[1])) / 2 - bbox[1]
            draw.text((87, ty), "NP", fill=(255, 224, 130, 255), font=f_np)
        else:
            draw.rounded_rectangle([84, 10, 118, 44], radius=8, fill=(55, 62, 70, 255), outline=(255, 214, 0, 220), width=2)
            draw_bolt(draw, 101, 27, s=0.95)

    # bottom-right track type badge (S / HS)
    if short_tag:
        tag_fill = (121, 85, 72, 255) if short_tag == "S" else (0, 131, 143, 255)
        draw_rounded_badge(draw, (74, 92, 118, 118), short_tag, tag_fill, load_font(18))

    return img


def make_platform_icon(level, width):
    label, badge_fill, accent, tiers = LEVELS[level]
    img, draw = draw_base_card(accent)

    y_plat = 72 if tiers == 0 else (64 if tiers == 1 else 56)
    h_plat = 16 if width == 5 else 24
    y0 = y_plat - h_plat // 2
    y1 = y0 + h_plat
    # platform slab
    draw.rectangle([16, y0, SIZE - 17, y1], fill=(185, 190, 196, 255), outline=(230, 234, 238, 255), width=1)
    # yellow tactile paving strips along both edges
    draw.rectangle([18, y0 + 2, SIZE - 19, y0 + 5], fill=(255, 202, 40, 255))
    draw.rectangle([18, y1 - 5, SIZE - 19, y1 - 2], fill=(255, 202, 40, 255))

    draw_viaduct(draw, tiers, y1 + 2)

    # top-left level badge
    draw_rounded_badge(draw, (10, 10, 62, 46), label, badge_fill, load_font(26))

    # bottom-right width badge (5m / 10m)
    w_label = f"{width}m"
    draw_rounded_badge(draw, (66, 90, 118, 118), w_label, (69, 90, 100, 255), load_font(18))

    return img


def save_tga(img, path):
    img.convert("RGBA").save(path, format="TGA", compression=None)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    count = 0
    for level in LEVELS:
        for t in TRACKS:
            for cat, nopole in ((False, False), (True, False), (True, True)):
                suffix = ("_cat" if cat else "") + ("_np" if nopole else "")
                fname = f"track_{level}_{t}{suffix}.tga"
                save_tga(make_track_icon(level, t, cat, nopole), OUT / fname)
                count += 1
        for w in (5, 10):
            fname = f"platform_{level}_{w}.tga"
            save_tga(make_platform_icon(level, w), OUT / fname)
            count += 1
    print(f"generated {count} icons into {OUT}")


if __name__ == "__main__":
    main()
