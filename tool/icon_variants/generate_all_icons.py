#!/usr/bin/env python3
"""Deterministic single-command generator for all Kotone mobile icon assets.

Reads the canonical 6-style x 12-color (72-variant) master definitions from
`tool/icon_variants/generate_variants.py` and regenerates:
  - tool/icon_variants/svg/ & tool/icon_variants/liquid_glass/
  - ios/Runner/Assets.xcassets/AppIcon.appiconset + 71 non-default + 1 compat appiconset
  - android/app/src/main/res/ (adaptive day/night XMLs, foreground/background/monochrome PNGs,
    legacy mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png)
  - assets/icons/previews/<style>_<color>.png (72)
  - assets/icons/in_app/<style>_<color>.png (72, transparent background)
  - assets/branding/app_icon.png & tool/icon-master.png

Usage:
  uv run --with pillow --with resvg-py --with numpy python tool/icon_variants/generate_all_icons.py
"""

from __future__ import annotations

from collections import deque
import io
import json
import pathlib
import shutil
import sys

import numpy as np
from PIL import Image
import resvg_py

SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
sys.path.insert(0, str(SCRIPT_DIR))

from generate_variants import (  # noqa: E402
    COLORS,
    DEFAULT_COLOR,
    DEFAULT_STYLE,
    STYLES,
    generate_svgs_and_bundles,
    svg_ytm,
    svg_ytm_dark,
    svg_ytm_flat,
    svg_ytm_flat_dark,
    svg_ytm_ios,
    svg_ytm_ios_dark,
)

IOS_ASSETS = REPO_ROOT / "ios" / "Runner" / "Assets.xcassets"
ANDROID_RES = REPO_ROOT / "android" / "app" / "src" / "main" / "res"
PREVIEWS_DIR = REPO_ROOT / "assets" / "icons" / "previews"
IN_APP_DIR = REPO_ROOT / "assets" / "icons" / "in_app"
BRANDING_ICON = REPO_ROOT / "assets" / "branding" / "app_icon.png"
TOOL_MASTER = REPO_ROOT / "tool" / "icon-master.png"

IOS_SIZE = 1024
PREVIEW_SIZE = 256
ANDROID_CANVAS_PX = 432  # 108dp @ xxxhdpi (4px/dp)
ANDROID_LEGACY_SIZES = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}

# Android Adaptive Icon safe zone (66dp diameter on 108dp canvas):
# - ytm_flat: Material Design 52dp circular keyline (208px / 432px)
# - ytm / ytm_ios: 56dp disc (224px / 432px, 5dp margin inside 66dp safe zone)
# - full-bleed styles (current / a / k3): 66dp visible content (264px / 432px) on full-bleed bg
ANDROID_DISC_SIZES_PX = {
    "ytm_flat": round(208 / (780 / 1024)),  # disc radius 390 -> 208px (52dp)
    "ytm_ios": round(224 / (780 / 1024)),   # disc radius 390 -> 224px (56dp)
    "ytm": round(224 / (800.8 / 1024)),     # disc diam 800.8 -> 224px (56dp)
}

APPICON_CONTENTS = {
    "images": [
        {
            "filename": "icon.png",
            "idiom": "universal",
            "platform": "ios",
            "size": "1024x1024",
        },
        {
            "appearances": [{"appearance": "luminosity", "value": "dark"}],
            "filename": "icon_dark.png",
            "idiom": "universal",
            "platform": "ios",
            "size": "1024x1024",
        },
        {
            "appearances": [{"appearance": "luminosity", "value": "tinted"}],
            "filename": "icon_tinted.png",
            "idiom": "universal",
            "platform": "ios",
            "size": "1024x1024",
        },
    ],
    "info": {"author": "xcode", "version": 1},
}

DISC_STYLES = {"ytm", "ytm_ios", "ytm_flat"}


def render_svg(svg: str, size: int) -> Image.Image:
    png_bytes = resvg_py.svg_to_bytes(svg_string=svg, width=size, height=size)
    return Image.open(io.BytesIO(png_bytes)).convert("RGBA")


def save_png(img: Image.Image, path: pathlib.Path, *, mode: str = "RGBA") -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    out = img if img.mode == mode else img.convert(mode)
    out.save(path, format="PNG", optimize=True, compress_level=9)


def strip_background(image: Image.Image, threshold: int = 7) -> Image.Image:
    rgba = np.array(image.convert("RGBA")).astype(int)
    height, width, _ = rgba.shape
    rgb = rgba[:, :, :3]
    background = np.zeros((height, width), dtype=bool)
    queue: deque[tuple[int, int]] = deque()
    for x in range(width):
        for y in (0, height - 1):
            if not background[y, x]:
                background[y, x] = True
                queue.append((y, x))
    for y in range(height):
        for x in (0, width - 1):
            if not background[y, x]:
                background[y, x] = True
                queue.append((y, x))
    while queue:
        y, x = queue.popleft()
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            ny, nx = y + dy, x + dx
            if 0 <= ny < height and 0 <= nx < width and not background[ny, nx]:
                if np.max(np.abs(rgb[ny, nx] - rgb[y, x])) <= threshold:
                    background[ny, nx] = True
                    queue.append((ny, nx))
    out = rgba.astype(np.uint8)
    out[background, 3] = 0
    return Image.fromarray(out, "RGBA")


def build_monochrome_from_tinted(tinted_rgba: Image.Image) -> Image.Image:
    """Build 432x432 Android 13+ monochrome foreground from iOS tinted image.

    Fits non-black glyph luminance inside 32dp radius (64dp <= 66dp safe zone).
    """
    lum = np.asarray(tinted_rgba.convert("L")).astype(np.float64)
    h, w = lum.shape
    ys, xs = np.nonzero(lum > 12)
    if xs.size == 0:
        raise ValueError("Empty tinted icon luminance")
    cy, cx = (h - 1) / 2.0, (w - 1) / 2.0
    r_px = float(np.sqrt((xs - cx) ** 2 + (ys - cy) ** 2).max())
    dp_per_px = min(72.0 / w, 30.0 / r_px)

    size = round(w * dp_per_px * 4.0)  # xxxhdpi = 4 px/dp
    alpha = Image.fromarray(lum.astype(np.uint8), "L").resize(
        (size, size), Image.Resampling.LANCZOS
    )
    glyph = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    glyph.putalpha(alpha)

    out = Image.new("RGBA", (ANDROID_CANVAS_PX, ANDROID_CANVAS_PX), (255, 255, 255, 0))
    off = (ANDROID_CANVAS_PX - size) // 2
    out.paste(glyph, (off, off))
    return out


def build_android_disc_foreground(svg_transparent: str, style_key: str) -> Image.Image:
    inner_size = ANDROID_DISC_SIZES_PX[style_key]
    glyph = render_svg(svg_transparent, inner_size)
    canvas = Image.new("RGBA", (ANDROID_CANVAS_PX, ANDROID_CANVAS_PX), (0, 0, 0, 0))
    off = (ANDROID_CANVAS_PX - inner_size) // 2
    canvas.paste(glyph, (off, off), glyph)
    return canvas


def build_android_fullbleed_adaptive(icon_rgba: Image.Image) -> Image.Image:
    """Place full-bleed artwork (current/a/k3) safely inside 108dp canvas."""
    # Scale the 1024 artwork to 288px (72dp visible area) on edge-extended 432px canvas
    visible = 288
    resized = icon_rgba.resize((visible, visible), Image.Resampling.LANCZOS)
    # Use edge-extended background so no harsh seam appears under parallax
    arr = np.asarray(resized)
    pad = (ANDROID_CANVAS_PX - visible) // 2
    padded = np.pad(arr, ((pad, pad), (pad, pad), (0, 0)), mode="edge")
    return Image.fromarray(padded, "RGBA")


def write_ios_appiconset(
    folder: pathlib.Path,
    light_img: Image.Image,
    dark_img: Image.Image,
    tinted_img: Image.Image,
) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    # Remove any legacy unreferenced Icon-App-*.png files inside AppIcon.appiconset
    for old_png in folder.glob("Icon-App-*.png"):
        old_png.unlink()
    save_png(light_img, folder / "icon.png", mode="RGB")
    save_png(dark_img, folder / "icon_dark.png", mode="RGB")
    save_png(tinted_img, folder / "icon_tinted.png", mode="L")
    (folder / "Contents.json").write_text(
        json.dumps(APPICON_CONTENTS, indent=2) + "\n",
        encoding="utf-8",
        newline="\n",
    )


def write_adaptive_xml(
    path: pathlib.Path,
    *,
    bg_ref: str,
    fg_ref: str,
    mono_ref: str,
) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    xml = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        f'    <background android:drawable="{bg_ref}" />\n'
        f'    <foreground android:drawable="{fg_ref}" />\n'
        f'    <monochrome android:drawable="{mono_ref}" />\n'
        "</adaptive-icon>\n"
    )
    path.write_text(xml, encoding="utf-8", newline="\n")


def write_android_drawables() -> None:
    drawable_dir = ANDROID_RES / "drawable"
    drawable_dir.mkdir(parents=True, exist_ok=True)
    (drawable_dir / "ic_launcher_bg_light.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">\n'
        '    <solid android:color="#FFFFFF" />\n'
        "</shape>\n",
        encoding="utf-8",
        newline="\n",
    )
    (drawable_dir / "ic_launcher_bg_dark.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">\n'
        '    <solid android:color="#141418" />\n'
        "</shape>\n",
        encoding="utf-8",
        newline="\n",
    )


def cleanup_stale_generated_files(valid_non_default_ids: set[str]) -> None:
    # Remove any old kotone_*.appiconset not in our 72-variant set (compat ytm_sunset kept)
    valid_ios = {f"kotone_{vid}.appiconset" for vid in valid_non_default_ids}
    valid_ios.add(f"kotone_{DEFAULT_STYLE}_{DEFAULT_COLOR}.appiconset")
    for appiconset in IOS_ASSETS.glob("kotone_*.appiconset"):
        if appiconset.name not in valid_ios:
            shutil.rmtree(appiconset)

    # Clean stale XMLs in mipmap-anydpi-v26 and mipmap-night-anydpi-v26
    valid_xmls = {"ic_launcher.xml", "ic_launcher_round.xml"} | {
        f"ic_launcher_{vid}.xml" for vid in valid_non_default_ids
    }
    for qualifier in ("mipmap-anydpi-v26", "mipmap-night-anydpi-v26"):
        qdir = ANDROID_RES / qualifier
        if qdir.exists():
            for xml_file in qdir.glob("ic_launcher*.xml"):
                if xml_file.name not in valid_xmls:
                    xml_file.unlink()

    # Clean stale mipmap-xxxhdpi adaptive/foreground/monochrome PNGs before writing fresh ones
    xxxhdpi = ANDROID_RES / "mipmap-xxxhdpi"
    if xxxhdpi.exists():
        for png in xxxhdpi.glob("ic_launcher_*.png"):
            if png.name != "ic_launcher.png":
                png.unlink()


def main() -> None:
    svg_count, bundle_count = generate_svgs_and_bundles()
    write_android_drawables()

    valid_non_default_ids = {
        f"{style_key}_{color_key}"
        for style_key, *_ in STYLES
        for color_key, _ in COLORS
        if not (style_key == DEFAULT_STYLE and color_key == DEFAULT_COLOR)
    }
    cleanup_stale_generated_files(valid_non_default_ids)

    PREVIEWS_DIR.mkdir(parents=True, exist_ok=True)
    IN_APP_DIR.mkdir(parents=True, exist_ok=True)

    day_xml_dir = ANDROID_RES / "mipmap-anydpi-v26"
    night_xml_dir = ANDROID_RES / "mipmap-night-anydpi-v26"
    xxxhdpi_dir = ANDROID_RES / "mipmap-xxxhdpi"

    transparent_builders = {
        "ytm": (
            lambda c: svg_ytm(c, uid=f"yt_{c}_", transparent_bg=True),
            lambda c: svg_ytm_dark(c, uid=f"ydt_{c}_", transparent_bg=True),
        ),
        "ytm_ios": (
            lambda c: svg_ytm_ios(c, uid=f"yit_{c}_", transparent_bg=True),
            lambda c: svg_ytm_ios_dark(c, uid=f"yidt_{c}_", transparent_bg=True),
        ),
        "ytm_flat": (
            lambda c: svg_ytm_flat(c, uid=f"yft_{c}_", transparent_bg=True),
            lambda c: svg_ytm_flat_dark(c, uid=f"yfdt_{c}_", transparent_bg=True),
        ),
    }

    total_variants = 0
    for style_key, _, light_fn, dark_fn, tinted_fn, _ in STYLES:
        for color_key, _ in COLORS:
            total_variants += 1
            vid = f"{style_key}_{color_key}"
            is_default = style_key == DEFAULT_STYLE and color_key == DEFAULT_COLOR

            light_img = render_svg(light_fn(color_key, uid=f"l_{vid}_"), IOS_SIZE)
            dark_img = render_svg(dark_fn(color_key, uid=f"d_{vid}_"), IOS_SIZE)
            tinted_img = render_svg(tinted_fn(color_key, uid=f"t_{vid}_"), IOS_SIZE)

            # 1. iOS appiconsets (keep kotone_ytm_sunset.appiconset for upgrade compat too)
            write_ios_appiconset(
                IOS_ASSETS / f"kotone_{vid}.appiconset",
                light_img,
                dark_img,
                tinted_img,
            )
            if is_default:
                write_ios_appiconset(
                    IOS_ASSETS / "AppIcon.appiconset",
                    light_img,
                    dark_img,
                    tinted_img,
                )

            # 2. Flutter preview & in-app transparent badge assets
            preview_img = light_img.resize(
                (PREVIEW_SIZE, PREVIEW_SIZE), Image.Resampling.LANCZOS
            )
            save_png(preview_img, PREVIEWS_DIR / f"{vid}.png", mode="RGB")

            if style_key in transparent_builders:
                in_app_img = render_svg(
                    transparent_builders[style_key][0](color_key), PREVIEW_SIZE
                )
            else:
                in_app_img = strip_background(preview_img)
            save_png(in_app_img, IN_APP_DIR / f"{vid}.png", mode="RGBA")

            # 3. Branding & master icons for default
            if is_default:
                save_png(light_img, BRANDING_ICON, mode="RGB")
                save_png(light_img, TOOL_MASTER, mode="RGB")
                for mipmap_dir_name, px in ANDROID_LEGACY_SIZES.items():
                    legacy = light_img.resize((px, px), Image.Resampling.LANCZOS)
                    save_png(
                        legacy, ANDROID_RES / mipmap_dir_name / "ic_launcher.png", mode="RGB"
                    )
                    # Clean old ic_launcher_foreground.png from lower mipmap folders if present
                    old_fg = ANDROID_RES / mipmap_dir_name / "ic_launcher_foreground.png"
                    if old_fg.exists() and mipmap_dir_name != "mipmap-xxxhdpi":
                        old_fg.unlink()

            # 4. Android adaptive icon XMLs & PNGs (default uses ic_launcher; non-default uses ic_launcher_<vid>)
            res_base = "ic_launcher" if is_default else f"ic_launcher_{vid}"
            mono_img = build_monochrome_from_tinted(tinted_img)
            save_png(mono_img, xxxhdpi_dir / f"{res_base}_monochrome.png", mode="RGBA")

            if style_key in DISC_STYLES:
                fg_day = build_android_disc_foreground(
                    transparent_builders[style_key][0](color_key), style_key
                )
                fg_night = build_android_disc_foreground(
                    transparent_builders[style_key][1](color_key), style_key
                )
                save_png(fg_day, xxxhdpi_dir / f"{res_base}_foreground.png", mode="RGBA")
                save_png(
                    fg_night,
                    xxxhdpi_dir / f"{res_base}_dark_foreground.png",
                    mode="RGBA",
                )
                day_bg = "@drawable/ic_launcher_bg_light"
                day_fg = f"@mipmap/{res_base}_foreground"
                night_bg = "@drawable/ic_launcher_bg_dark"
                night_fg = f"@mipmap/{res_base}_dark_foreground"
            else:
                ad_day = build_android_fullbleed_adaptive(light_img)
                ad_night = build_android_fullbleed_adaptive(dark_img)
                save_png(ad_day, xxxhdpi_dir / f"{res_base}_adaptive.png", mode="RGB")
                save_png(
                    ad_night, xxxhdpi_dir / f"{res_base}_dark_adaptive.png", mode="RGB"
                )
                day_bg = f"@mipmap/{res_base}_adaptive"
                day_fg = "@android:color/transparent"
                night_bg = f"@mipmap/{res_base}_dark_adaptive"
                night_fg = "@android:color/transparent"

            mono_ref = f"@mipmap/{res_base}_monochrome"
            write_adaptive_xml(
                day_xml_dir / f"{res_base}.xml",
                bg_ref=day_bg,
                fg_ref=day_fg,
                mono_ref=mono_ref,
            )
            write_adaptive_xml(
                night_xml_dir / f"{res_base}.xml",
                bg_ref=night_bg,
                fg_ref=night_fg,
                mono_ref=mono_ref,
            )
            if is_default:
                write_adaptive_xml(
                    day_xml_dir / "ic_launcher_round.xml",
                    bg_ref=day_bg,
                    fg_ref=day_fg,
                    mono_ref=mono_ref,
                )
                write_adaptive_xml(
                    night_xml_dir / "ic_launcher_round.xml",
                    bg_ref=night_bg,
                    fg_ref=night_fg,
                    mono_ref=mono_ref,
                )

    print(
        f"done: {total_variants} variants ({svg_count} svgs, {bundle_count} .icon bundles, "
        f"iOS appiconsets, Android adaptive/monochrome, Flutter previews/in_app, branding)"
    )


if __name__ == "__main__":
    main()
