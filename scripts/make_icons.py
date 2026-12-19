#!/usr/bin/env python3
"""Generate the TouchBarPad app icon, .icns, and template menu-bar icons."""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "Resources"
DOCS = ROOT / "docs"
ICONSET = RESOURCES / "AppIcon.iconset"


def scaled_points(points: list[tuple[float, float]], factor: float) -> list[tuple[int, int]]:
    return [(round(x * factor), round(y * factor)) for x, y in points]


def vertical_gradient(width: int, height: int, top: tuple[int, int, int], bottom: tuple[int, int, int]) -> Image.Image:
    strip = Image.new("RGB", (1, height))
    pixels = strip.load()
    for y in range(height):
        t = y / max(height - 1, 1)
        pixels[0, y] = tuple(round(top[i] * (1 - t) + bottom[i] * t) for i in range(3))
    return strip.resize((width, height), Image.Resampling.BILINEAR)


def horizontal_gradient(width: int, height: int, left: tuple[int, int, int], right: tuple[int, int, int]) -> Image.Image:
    strip = Image.new("RGB", (width, 1))
    pixels = strip.load()
    for x in range(width):
        t = x / max(width - 1, 1)
        pixels[x, 0] = tuple(round(left[i] * (1 - t) + right[i] * t) for i in range(3))
    return strip.resize((width, height), Image.Resampling.BILINEAR)


def rounded_mask(size: tuple[int, int], box: tuple[int, int, int, int], radius: int) -> Image.Image:
    mask = Image.new("L", size, 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=radius, fill=255)
    return mask


def draw_app_icon() -> Image.Image:
    """Render a light, layered icon on Apple's 824 px macOS tile grid.

    The 824x824 tile (radius ~185) is centered in the 1024 canvas with 100 px
    transparent margins. The palette is deliberately light and airy: a cool
    frosted-white tile, one deep-blue pointer, and one pastel Touch Bar pill.
    """
    ss = 2
    side = 1024 * ss
    canvas = Image.new("RGBA", (side, side), (0, 0, 0, 0))

    def s(value: float) -> int:
        return round(value * ss)

    tile_box = (s(100), s(100), s(924), s(924))
    tile_radius = s(185.4)

    # Broad, soft blue-tinted shadow gives the light tile separation from a
    # white Finder background without the heaviness of a black shadow.
    shadow = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.rounded_rectangle(
        [s(108), s(128), s(916), s(956)],
        radius=tile_radius,
        fill=(24, 78, 138, 82),
    )
    shadow = shadow.filter(ImageFilter.GaussianBlur(s(30)))
    canvas = Image.alpha_composite(canvas, shadow)

    contact_shadow = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    ImageDraw.Draw(contact_shadow).rounded_rectangle(
        [s(112), s(118), s(912), s(934)],
        radius=tile_radius,
        fill=(30, 86, 150, 52),
    )
    contact_shadow = contact_shadow.filter(ImageFilter.GaussianBlur(s(12)))
    canvas = Image.alpha_composite(canvas, contact_shadow)

    body_mask = rounded_mask(
        (side, side),
        tile_box,
        tile_radius,
    )

    # Frosted-white to pale-blue vertical gradient.
    background = vertical_gradient(side, side, (251, 253, 255), (211, 229, 249)).convert("RGBA")

    glow = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([s(460), s(10), s(1080), s(610)], fill=(132, 198, 255, 88))
    gd.ellipse([s(-120), s(560), s(560), s(1060)], fill=(142, 236, 224, 72))
    gd.ellipse([s(-80), s(-180), s(560), s(440)], fill=(255, 255, 255, 150))
    glow = glow.filter(ImageFilter.GaussianBlur(s(125)))
    background = Image.alpha_composite(background, glow)
    canvas.paste(background, (0, 0), body_mask)

    # White inner rim, cool hairline, and a tiny top specular highlight.
    detail = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    dd = ImageDraw.Draw(detail)
    dd.rounded_rectangle(
        [s(104), s(104), s(920), s(920)],
        radius=s(181.5),
        outline=(255, 255, 255, 230),
        width=s(4),
    )
    dd.rounded_rectangle(
        [s(111), s(111), s(913), s(913)],
        radius=s(175),
        outline=(125, 171, 225, 70),
        width=s(2),
    )
    canvas = Image.alpha_composite(canvas, Image.composite(detail, Image.new("RGBA", (side, side), (0, 0, 0, 0)), body_mask))

    # Soft diffused light under the lower Touch Bar pill.
    bar_glow = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    bgd = ImageDraw.Draw(bar_glow)
    bgd.rounded_rectangle(
        [s(166), s(594), s(858), s(760)],
        radius=s(82),
        fill=(88, 166, 255, 110),
    )
    bar_glow = bar_glow.filter(ImageFilter.GaussianBlur(s(36)))
    bar_glow.putalpha(Image.composite(bar_glow.getchannel("A"), Image.new("L", (side, side), 0), body_mask))
    canvas = Image.alpha_composite(canvas, bar_glow)

    # Pill shadow.
    bar_shadow = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    ImageDraw.Draw(bar_shadow).rounded_rectangle(
        [s(184), s(628), s(844), s(768)],
        radius=s(70),
        fill=(35, 96, 172, 92),
    )
    bar_shadow = bar_shadow.filter(ImageFilter.GaussianBlur(s(20)))
    canvas = Image.alpha_composite(canvas, bar_shadow)

    # Pastel cyan-to-periwinkle Touch Bar pill.
    bar_box = (s(176), s(602), s(848), s(734))
    bar_width = bar_box[2] - bar_box[0]
    bar_height = bar_box[3] - bar_box[1]
    bar_fill = horizontal_gradient(bar_width, bar_height, (94, 222, 233), (111, 153, 255)).convert("RGBA")
    bar_rgba = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    bar_rgba.paste(bar_fill, (bar_box[0], bar_box[1]))
    bar_mask = rounded_mask((side, side), bar_box, s(66))
    bar_rgba.putalpha(bar_mask)
    canvas = Image.alpha_composite(canvas, bar_rgba)

    # Top glass reflection inside the pill.
    bar_glass = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    bgld = ImageDraw.Draw(bar_glass)
    bgld.rounded_rectangle(
        [s(190), s(611), s(834), s(704)],
        radius=s(58),
        fill=(255, 255, 255, 62),
    )
    bar_glass = bar_glass.filter(ImageFilter.GaussianBlur(s(9)))
    bar_glass.putalpha(Image.composite(bar_glass.getchannel("A"), Image.new("L", (side, side), 0), bar_mask))
    canvas = Image.alpha_composite(canvas, bar_glass)

    bar_detail = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    bdd = ImageDraw.Draw(bar_detail)
    bdd.rounded_rectangle(bar_box, radius=s(66), outline=(255, 255, 255, 215), width=s(4))
    bdd.rounded_rectangle(
        [s(182), s(608), s(842), s(728)],
        radius=s(60),
        outline=(38, 104, 190, 36),
        width=s(2),
    )
    canvas = Image.alpha_composite(canvas, bar_detail)

    # Original preferred light design: deep-blue pointer floating above the
    # clean gradient Touch Bar pill, with a soft shadow and white rim.
    arrow_relative = [
        (0, 0),
        (0, 326),
        (86, 250),
        (151, 405),
        (234, 368),
        (169, 220),
        (286, 220),
    ]
    arrow_scale = 0.90
    arrow = [
        (376 + x * arrow_scale, 195 + y * arrow_scale)
        for x, y in arrow_relative
    ]

    arrow_shadow = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    ImageDraw.Draw(arrow_shadow).polygon(
        scaled_points([(x, y + 16) for x, y in arrow], ss),
        fill=(15, 54, 112, 88),
    )
    arrow_shadow = arrow_shadow.filter(ImageFilter.GaussianBlur(s(18)))
    canvas = Image.alpha_composite(canvas, arrow_shadow)

    arrow_points = scaled_points(arrow, ss)
    arrow_mask = Image.new("L", (side, side), 0)
    ImageDraw.Draw(arrow_mask).polygon(arrow_points, fill=255)
    arrow_gradient = vertical_gradient(side, side, (39, 77, 142), (16, 41, 86)).convert("RGBA")
    arrow_fill = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    arrow_fill.paste(arrow_gradient, (0, 0), arrow_mask)

    arrow_rim = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    ImageDraw.Draw(arrow_rim).line(
        arrow_points + [arrow_points[0]],
        fill=(255, 255, 255, 235),
        width=s(18),
        joint="curve",
    )
    # The fill covers the inner half of the stroke, leaving a slim white rim.
    canvas = Image.alpha_composite(canvas, arrow_rim)
    canvas = Image.alpha_composite(canvas, arrow_fill)

    return canvas.resize((1024, 1024), Image.Resampling.LANCZOS)


def write_iconset(icon: Image.Image) -> None:
    if ICONSET.exists():
        shutil.rmtree(ICONSET)
    ICONSET.mkdir(parents=True)
    sizes = {
        "icon_16x16.png": 16,
        "icon_16x16@2x.png": 32,
        "icon_32x32.png": 32,
        "icon_32x32@2x.png": 64,
        "icon_128x128.png": 128,
        "icon_128x128@2x.png": 256,
        "icon_256x256.png": 256,
        "icon_256x256@2x.png": 512,
        "icon_512x512.png": 512,
        "icon_512x512@2x.png": 1024,
    }
    for name, size in sizes.items():
        icon.resize((size, size), Image.Resampling.LANCZOS).save(ICONSET / name)
    subprocess.run(
        ["iconutil", "-c", "icns", str(ICONSET), "-o", str(RESOURCES / "AppIcon.icns")],
        check=True,
    )


def draw_menubar_icon(active: bool) -> Image.Image:
    """Render a 36 px template icon at 4x, then downsample."""
    ss = 4
    side = 36 * ss
    mask = Image.new("L", (side, side), 0)
    draw = ImageDraw.Draw(mask)

    def p(value: float) -> int:
        return round(value * ss)

    # Pointer above the bar.
    arrow = [
        (10.5, 2.2),
        (10.5, 19.4),
        (15.1, 15.2),
        (18.4, 22.5),
        (22.5, 20.6),
        (19.2, 13.7),
        (25.7, 13.7),
    ]
    draw.polygon(scaled_points(arrow, ss), fill=255)

    bar_box = [p(4.5), p(25.5), p(31.5), p(32.6)]
    if active:
        draw.rounded_rectangle(bar_box, radius=p(3.5), fill=255)
        # Small status dot marks the active state without adding text.
        draw.ellipse([p(27.0), p(3.2), p(34.0), p(10.2)], fill=255)
    else:
        draw.rounded_rectangle(bar_box, radius=p(3.5), outline=255, width=p(1.9))

    result = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    result.putalpha(mask)
    return result.resize((36, 36), Image.Resampling.LANCZOS)


def main() -> None:
    RESOURCES.mkdir(parents=True, exist_ok=True)
    DOCS.mkdir(parents=True, exist_ok=True)

    icon = draw_app_icon()
    icon.save(DOCS / "app-icon-1024.png")
    write_iconset(icon)

    for active in (False, True):
        suffix = "Active" if active else "Idle"
        image_2x = draw_menubar_icon(active=active)
        image_2x.save(RESOURCES / f"MenuBarIcon{suffix}@2x.png")
        image_1x = image_2x.resize((18, 18), Image.Resampling.LANCZOS)
        image_1x.save(RESOURCES / f"MenuBarIcon{suffix}.png")

    print("Generated AppIcon.icns, MenuBarIcon*.png, and docs/app-icon-1024.png")


if __name__ == "__main__":
    main()
