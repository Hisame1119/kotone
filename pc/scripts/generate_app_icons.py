#!/usr/bin/env python3
"""Generate all 72 PC app icon variants, Discord badges, and default branding icon.

Reads the canonical 6 styles x 12 colors master definitions from
tool/icon_variants/generate_variants.py so PC icons stay in sync with mobile.

Run from the repository root:

    uv run --no-project --with pillow --with resvg-py python pc/scripts/generate_app_icons.py
"""

from __future__ import annotations

import argparse
import io
import pathlib
import sys

import resvg_py
from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parents[2]
PC = ROOT / "pc"
INSTALLER_DIR = PC / "installer"
ICON_DIR = PC / "assets" / "icon"
VARIANTS_DIR = ICON_DIR / "variants"
BADGE_DIR = PC / "site" / "badge"
BRANDING_ICON = PC / "assets" / "branding" / "app_icon.png"

RENDER_SIZE = 2048
# Disc crop boxes in 1024-unit master coordinates.
DISC_CROPS = {
    "ytm": (512 - 412, 512 - 412, 512 + 412, 512 + 412),
    "ytm_ios": (512 - 392, 512 - 392, 512 + 392, 512 + 392),
    "ytm_flat": (512 - 390, 512 - 390, 512 + 390, 512 + 390),
}
# Rounded-square corner radius in 1024-unit coordinates for full-bleed styles.
SQUIRCLE_RX_1024 = 192


def render_svg(svg: str) -> Image.Image:
    png = resvg_py.svg_to_bytes(svg_string=svg, width=RENDER_SIZE, height=RENDER_SIZE)
    return Image.open(io.BytesIO(bytes(png))).convert("RGBA")


def apply_rounded_mask(image: Image.Image) -> Image.Image:
    scale = 2
    mask_size = image.width * scale
    radius = round(SQUIRCLE_RX_1024 * (mask_size / 1024))
    mask = Image.new("L", (mask_size, mask_size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, mask_size - 1, mask_size - 1),
        radius=radius,
        fill=255,
    )
    mask = mask.resize(image.size, Image.Resampling.LANCZOS)
    out = image.copy()
    alpha = out.getchannel("A")
    combined = Image.composite(alpha, Image.new("L", image.size, 0), mask)
    out.putalpha(combined)
    return out


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate all 72 PC app icon variants.")
    parser.add_argument(
        "--variants-dir",
        type=pathlib.Path,
        default=ROOT / "tool" / "icon_variants",
        help="Directory containing generate_variants.py",
    )
    args = parser.parse_args()

    sys.path.insert(0, str(args.variants_dir))
    from generate_variants import (  # noqa: E402
        COLORS,
        svg_a,
        svg_current,
        svg_k3,
        svg_ytm,
        svg_ytm_flat,
        svg_ytm_ios,
    )

    sys.path.insert(0, str(INSTALLER_DIR))
    import generate_assets  # noqa: E402

    # 1. Regenerate kotone.ico, kotone.png, and installer wizard assets (default: Candy + Sunset).
    generate_assets.main()

    VARIANTS_DIR.mkdir(parents=True, exist_ok=True)
    BADGE_DIR.mkdir(parents=True, exist_ok=True)

    builders = {
        "ytm": lambda c: svg_ytm(c, uid=f"pc_ytm_{c}_", transparent_bg=True),
        "ytm_ios": lambda c: svg_ytm_ios(c, uid=f"pc_ios_{c}_", transparent_bg=True),
        "ytm_flat": lambda c: svg_ytm_flat(c, uid=f"pc_flat_{c}_", transparent_bg=True),
        "current": lambda c: svg_current(c, uid=f"pc_cur_{c}_"),
        "a": lambda c: svg_a(c, uid=f"pc_a_{c}_"),
        "k3": lambda c: svg_k3(c, uid=f"pc_k3_{c}_"),
    }

    expected_icos: set[str] = set()
    expected_badges: set[str] = {"classic.png"}

    for style, build_svg in builders.items():
        for color, _ in COLORS:
            image = render_svg(build_svg(color))
            if style in DISC_CROPS:
                scale = RENDER_SIZE // 1024
                image = image.crop(tuple(scale * v for v in DISC_CROPS[style]))
            else:
                image = apply_rounded_mask(image)

            badge_img = generate_assets.clamp_gb_min_1(
                image.resize((128, 128), Image.Resampling.LANCZOS)
            )
            badge_bytes = generate_assets.png_bytes(badge_img)

            if style == "ytm" and color == "sunset":
                (BADGE_DIR / "classic.png").write_bytes(badge_bytes)
                BRANDING_ICON.write_bytes(badge_bytes)
                continue

            variant_id = f"kotone_{style}_{color}"
            badge_name = f"{variant_id}.png"
            expected_badges.add(badge_name)
            (BADGE_DIR / badge_name).write_bytes(badge_bytes)

            # kotone_current_rose reuses pc/assets/icon/icon.ico (which verify_installer.py keeps distinct from kotone.ico).
            if variant_id == "kotone_current_rose":
                continue

            ico_name = f"{variant_id}.ico"
            expected_icos.add(ico_name)
            generate_assets.write_ico(image, VARIANTS_DIR / ico_name)

    for stale in sorted(VARIANTS_DIR.glob("*.ico")):
        if stale.name not in expected_icos:
            stale.unlink()
    for stale in sorted(BADGE_DIR.glob("*.png")):
        if stale.name not in expected_badges:
            stale.unlink()

    print(f"Generated {len(expected_icos)} variant ICOs and {len(expected_badges)} badges.")


if __name__ == "__main__":
    main()
