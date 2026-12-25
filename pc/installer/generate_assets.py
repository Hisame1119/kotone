#!/usr/bin/env python3
"""Generate the PC icon and the installer wizard images from the shared icon master.

Everything is drawn from the candy-style sunset icon defined in
tool/icon_variants/generate_variants.py, so the PC edition stays in step with the
other platforms. Run it from anywhere:

    uv run --no-project --with pillow --with resvg-py python pc/installer/generate_assets.py

Outputs:
  pc/assets/icon/kotone.ico              16-48 px bitmaps with a mask, 64-256 px PNGs
  pc/assets/icon/kotone.png              256 px, transparent
  pc/installer/assets/wizard-banner-*.png  328x628 (164:314), light and dark
  pc/installer/assets/wizard-small.png   128 px, transparent

pc/assets/icon/icon.ico is kept untouched for the legacy Classic (Note Line) Rose
option (pc/src/appicon.rs) and verified distinct from kotone.ico.
"""

import io
import pathlib
import struct
import sys

import resvg_py
from PIL import Image, ImageDraw, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tool" / "icon_variants"))

from generate_variants import svg_ytm  # noqa: E402

ICON_DIR = ROOT / "pc" / "assets" / "icon"
WIZARD_DIR = ROOT / "pc" / "installer" / "assets"
WORDMARK = ROOT / "assets" / "branding" / "wordmark.png"

BITMAP_SIZES = (16, 20, 24, 32, 48)
PNG_SIZES = (64, 128, 256)
BANNER = (328, 628)
# The disc is 400 units around the middle of the 1024 master, plus its rim.
DISC = (512 - 412, 512 - 412, 512 + 412, 512 + 412)


def master() -> Image.Image:
    """The icon on a transparent background, cut to its disc."""
    svg = svg_ytm("sunset", uid="pc_", transparent_bg=True)
    png = resvg_py.svg_to_bytes(svg_string=svg, width=2048, height=2048)
    image = Image.open(io.BytesIO(bytes(png))).convert("RGBA")
    return image.crop(tuple(2 * v for v in DISC))


_CLAMP_GB_LUT = (
    list(range(256))
    + [1, *range(1, 256)]
    + [1, *range(1, 256)]
    + list(range(256))
)


def clamp_gb_min_1(image: Image.Image) -> Image.Image:
    """Keep G >= 1 and B >= 1 on every pixel (including transparent corners) to avoid Windows taskbar black patches."""
    return image.convert("RGBA").point(_CLAMP_GB_LUT)


def png_bytes(image: Image.Image) -> bytes:
    out = io.BytesIO()
    image.save(out, format="PNG", optimize=True)
    return out.getvalue()


def bitmap_bytes(image: Image.Image) -> bytes:
    """A 32-bit bottom-up bitmap followed by its 1-bit AND mask, as an ICO holds it."""
    size = image.width
    px = image.load()
    colors = bytearray()
    mask = bytearray()
    stride = (size + 31) // 32 * 4
    for y in range(size - 1, -1, -1):
        row = bytearray(stride)
        for x in range(size):
            r, g, b, a = px[x, y]
            colors += bytes((b, g, r, a))
            if a == 0:
                row[x // 8] |= 0x80 >> (x % 8)
        mask += row
    header = struct.pack("<IiiHHIIiiII", 40, size, size * 2, 1, 32, 0, len(colors) + len(mask), 0, 0, 0, 0)
    return header + bytes(colors) + bytes(mask)


def write_ico(icon: Image.Image, path: pathlib.Path) -> None:
    entries = []
    for size in BITMAP_SIZES + PNG_SIZES:
        scaled = clamp_gb_min_1(icon.resize((size, size), Image.Resampling.LANCZOS))
        entries.append((size, bitmap_bytes(scaled) if size in BITMAP_SIZES else png_bytes(scaled)))
    offset = 6 + 16 * len(entries)
    head = struct.pack("<HHH", 0, 1, len(entries))
    body = b""
    for size, data in entries:
        head += struct.pack("<BBBBHHII", size % 256, size % 256, 0, 0, 1, 32, len(data), offset + len(body))
        body += data
    path.write_bytes(head + body)


def rgb(value: str) -> tuple[int, int, int]:
    return tuple(int(value[i : i + 2], 16) for i in (1, 3, 5))


def wordmark(width: int, letters: str, note: str) -> Image.Image:
    """The Kotone wordmark with its letters and its note in the given colors."""
    source = Image.open(WORDMARK).convert("RGBA")
    px = source.load()
    for y in range(source.height):
        for x in range(source.width):
            r, g, b, a = px[x, y]
            color = rgb(note) if max(r, g, b) - min(r, g, b) > 60 else rgb(letters)
            px[x, y] = (*color, a)
    out = source.crop(source.getbbox())
    return out.resize((width, round(out.height * width / out.width)), Image.Resampling.LANCZOS)


def banner(icon: Image.Image, *, top: str, bottom: str, accent: str, letters: str, line: str) -> Image.Image:
    width, height = BANNER
    column = Image.new("RGB", (1, height))
    a, b = rgb(top), rgb(bottom)
    for y in range(height):
        t = y / (height - 1)
        column.putpixel((0, y), tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3)))
    image = column.resize(BANNER).convert("RGBA")

    glow = Image.new("RGBA", BANNER, (*rgb(accent), 0))
    alpha = Image.new("L", BANNER, 0)
    ImageDraw.Draw(alpha).ellipse((44, 86, 284, 326), fill=96)
    glow.putalpha(alpha.filter(ImageFilter.GaussianBlur(36)))
    image.alpha_composite(glow)

    disc = icon.resize((184, 184), Image.Resampling.LANCZOS)
    image.alpha_composite(disc, ((width - disc.width) // 2, 114))
    mark = wordmark(176, letters, accent)
    image.alpha_composite(mark, ((width - mark.width) // 2, 336))

    # Lines of lyrics, the one being sung in the accent color. Drawn large, for smooth ends.
    scale = 4
    lines = Image.new("RGBA", (width * scale, height * scale), (*rgb(line), 0))
    draw = ImageDraw.Draw(lines)
    for y, length, color, opacity in ((462, 132, line, 90), (492, 188, accent, 255), (522, 156, line, 90), (552, 104, line, 50)):
        left = (width - length) / 2
        box = [round(v * scale) for v in (left, y, left + length, y + 10)]
        draw.rounded_rectangle(box, radius=5 * scale, fill=(*rgb(color), opacity))
    image.alpha_composite(lines.resize(BANNER, Image.Resampling.LANCZOS))
    return image.convert("RGB")


def main() -> None:
    WIZARD_DIR.mkdir(parents=True, exist_ok=True)
    icon = master()
    write_ico(icon, ICON_DIR / "kotone.ico")
    (ICON_DIR / "kotone.png").write_bytes(png_bytes(clamp_gb_min_1(icon.resize((256, 256), Image.Resampling.LANCZOS))))
    (WIZARD_DIR / "wizard-small.png").write_bytes(png_bytes(icon.resize((128, 128), Image.Resampling.LANCZOS)))
    light = banner(icon, top="#FFF7F2", bottom="#FCE1C8", accent="#FF5E1A", letters="#3A1A10", line="#3A1A10")
    dark = banner(icon, top="#26110D", bottom="#141418", accent="#FF6B35", letters="#FFFFFF", line="#FFFFFF")
    (WIZARD_DIR / "wizard-banner-light.png").write_bytes(png_bytes(light))
    (WIZARD_DIR / "wizard-banner-dark.png").write_bytes(png_bytes(dark))


if __name__ == "__main__":
    main()
