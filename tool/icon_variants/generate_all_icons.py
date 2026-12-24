#!/usr/bin/env python3
"""Deterministic single-command generator for all Kotone mobile icon assets.

Reads the canonical 6-style x 12-color (72-variant) master definitions from
`tool/icon_variants/generate_variants.py` and regenerates:
  - tool/icon_variants/svg/ & tool/icon_variants/liquid_glass/
  - ios/Runner/Icons/ (AppIcon.icon + 71 non-default + 1 compat kotone_ytm_sunset.icon)
    and synchronizes ios/Runner.xcodeproj/project.pbxproj
  - android/app/src/main/res/ (adaptive day/night XMLs with light/dark background,
    cutout foregrounds + mono dark white-inner contrast foregrounds, monochrome PNGs,
    legacy mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png)
  - assets/icons/previews/<style>_<color>.png (72, RGBA transparent cutout)
  - assets/icons/in_app/<style>_<color>.png (72, RGBA transparent cutout)
  - assets/icons/in_app_white/<style>_<color>.png (72, RGBA transparent outer + white inner)
  - assets/branding/app_icon.png (RGBA cutout), app_icon_white.png (RGBA white-inner),
    and tool/icon-master.png (RGBA cutout)

Usage:
  uv run --with pillow --with resvg-py --with numpy python tool/icon_variants/generate_all_icons.py
"""

from __future__ import annotations

from collections import deque
import hashlib
import io
import pathlib
import re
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
    ICON_DIR,
    STYLES,
    generate_svgs_and_bundles,
    svg_ytm,
    svg_ytm_cutout,
    svg_ytm_dark_mono_white_inner,
    svg_ytm_flat,
    svg_ytm_flat_cutout,
    svg_ytm_flat_dark_mono_white_inner,
    svg_ytm_ios,
    svg_ytm_ios_cutout,
    svg_ytm_ios_dark_mono_white_inner,
)

IOS_ASSETS = REPO_ROOT / "ios" / "Runner" / "Assets.xcassets"
IOS_ICONS_DIR = REPO_ROOT / "ios" / "Runner" / "Icons"
PBXPROJ_PATH = REPO_ROOT / "ios" / "Runner.xcodeproj" / "project.pbxproj"
ANDROID_RES = REPO_ROOT / "android" / "app" / "src" / "main" / "res"
PREVIEWS_DIR = REPO_ROOT / "assets" / "icons" / "previews"
IN_APP_DIR = REPO_ROOT / "assets" / "icons" / "in_app"
IN_APP_WHITE_DIR = REPO_ROOT / "assets" / "icons" / "in_app_white"
BRANDING_ICON = REPO_ROOT / "assets" / "branding" / "app_icon.png"
BRANDING_ICON_WHITE = REPO_ROOT / "assets" / "branding" / "app_icon_white.png"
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
# - ytm_flat: Android YT Music camouflage (Material 52dp circular keyline = 208px / 432px)
# - ytm / ytm_ios: 56dp disc (224px / 432px, 5dp margin inside 66dp safe zone)
ANDROID_DISC_SIZES_PX = {
    "ytm_flat": round(208 / (780 / 1024)),  # disc radius 390 -> 208px (52dp)
    "ytm_ios": round(224 / (780 / 1024)),   # disc radius 390 -> 224px (56dp)
    "ytm": round(224 / (800.8 / 1024)),     # disc diam 800.8 -> 224px (56dp)
}

DISC_STYLES = {"ytm", "ytm_ios", "ytm_flat"}
ICONS_GROUP_ID = "C0701E000000000000000001"
RUNNER_CONFIG_IDS = (
    "249021D4217E4FDB00AE95B9",  # Profile
    "97C147061CF9000F007C117D",  # Debug
    "97C147071CF9000F007C117D",  # Release
)


def pbx_id(kind: str, name: str) -> str:
    return hashlib.sha1(f"kotone-pbx-{kind}-{name}".encode("utf-8")).hexdigest()[:24].upper()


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
    """Build 432x432 Android 13+ monochrome foreground from iOS tinted image."""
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
    visible = 288
    resized = icon_rgba.resize((visible, visible), Image.Resampling.LANCZOS)
    arr = np.asarray(resized)
    pad = (ANDROID_CANVAS_PX - visible) // 2
    padded = np.pad(arr, ((pad, pad), (pad, pad), (0, 0)), mode="edge")
    return Image.fromarray(padded, "RGBA")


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


def sync_ios_icon_bundles(all_bundle_names: list[str]) -> None:
    """Copy canonical .icon bundles into ios/Runner/Icons/ and remove duplicate .appiconsets."""
    IOS_ICONS_DIR.mkdir(parents=True, exist_ok=True)

    # Remove stale .icon directories in ios/Runner/Icons
    valid_dirs = {f"{name}.icon" for name in all_bundle_names}
    for existing in IOS_ICONS_DIR.glob("*.icon"):
        if existing.name not in valid_dirs:
            shutil.rmtree(existing)

    # Copy canonical .icon bundles (AppIcon.icon is copied from kotone_ytm_sunset.icon)
    default_src = ICON_DIR / f"kotone_{DEFAULT_STYLE}_{DEFAULT_COLOR}.icon"
    for name in all_bundle_names:
        src = default_src if name == "AppIcon" else ICON_DIR / f"{name}.icon"
        dst = IOS_ICONS_DIR / f"{name}.icon"
        if dst.exists():
            shutil.rmtree(dst)
        shutil.copytree(src, dst)

    # Remove legacy .appiconset folders from Assets.xcassets to prevent Xcode 26 actool conflicts
    for appiconset in IOS_ASSETS.glob("*.appiconset"):
        shutil.rmtree(appiconset)


def sync_pbxproj(all_bundle_names: list[str], alternate_names: list[str]) -> None:
    """Deterministically register all 73 .icon bundles and 72 alternate names in project.pbxproj."""
    text = PBXPROJ_PATH.read_text(encoding="utf-8")

    # Strip any prior managed blocks so re-runs are 100% idempotent
    for marker in ("BF", "FR", "GRP", "GRPCHILD", "RES"):
        text = re.sub(
            rf"\n?\t+/\* Begin Kotone Icons {marker} \*/.*?/\* End Kotone Icons {marker} \*/",
            "",
            text,
            flags=re.DOTALL,
        )
    text = re.sub(
        r"\n\t+ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = \([^)]*\);",
        "",
        text,
        flags=re.DOTALL,
    )

    bf_lines = ["\t\t/* Begin Kotone Icons BF */"]
    fr_lines = ["\t\t/* Begin Kotone Icons FR */"]
    grp_children = []
    res_lines = ["\t\t\t\t/* Begin Kotone Icons RES */"]

    for name in all_bundle_names:
        fname = f"{name}.icon"
        ref_id = pbx_id("ref", name)
        bf_id = pbx_id("bf", name)
        bf_lines.append(
            f"\t\t{bf_id} /* {fname} in Resources */ = {{isa = PBXBuildFile; fileRef = {ref_id} /* {fname} */; }};"
        )
        fr_lines.append(
            f'\t\t{ref_id} /* {fname} */ = {{isa = PBXFileReference; lastKnownFileType = folder.iconcomposer.icon; path = {fname}; sourceTree = "<group>"; }};'
        )
        grp_children.append(f"\t\t\t\t{ref_id} /* {fname} */,")
        res_lines.append(f"\t\t\t\t{bf_id} /* {fname} in Resources */,")

    bf_lines.append("\t\t/* End Kotone Icons BF */")
    fr_lines.append("\t\t/* End Kotone Icons FR */")
    res_lines.append("\t\t\t\t/* End Kotone Icons RES */")

    grp_block = (
        "\t\t/* Begin Kotone Icons GRP */\n"
        f"\t\t{ICONS_GROUP_ID} /* Icons */ = {{\n"
        "\t\t\tisa = PBXGroup;\n"
        "\t\t\tchildren = (\n"
        + "\n".join(grp_children)
        + "\n\t\t\t);\n"
        "\t\t\tpath = Icons;\n"
        '\t\t\tsourceTree = "<group>";\n'
        "\t\t};\n"
        "\t\t/* End Kotone Icons GRP */"
    )
    grp_child_line = (
        "\t\t\t\t/* Begin Kotone Icons GRPCHILD */\n"
        f"\t\t\t\t{ICONS_GROUP_ID} /* Icons */,\n"
        "\t\t\t\t/* End Kotone Icons GRPCHILD */"
    )

    # 1. Insert PBXBuildFile entries before /* End PBXBuildFile section */
    text = text.replace(
        "/* End PBXBuildFile section */",
        "\n".join(bf_lines) + "\n/* End PBXBuildFile section */",
        1,
    )
    # 2. Insert PBXFileReference entries before /* End PBXFileReference section */
    text = text.replace(
        "/* End PBXFileReference section */",
        "\n".join(fr_lines) + "\n/* End PBXFileReference section */",
        1,
    )
    # 3. Add Icons group child to Runner PBXGroup
    text = text.replace(
        "\t\t\t\t97C146FD1CF9000F007C117D /* Assets.xcassets */,",
        "\t\t\t\t97C146FD1CF9000F007C117D /* Assets.xcassets */,\n" + grp_child_line,
        1,
    )
    # 4. Insert Icons PBXGroup before /* End PBXGroup section */
    text = text.replace(
        "/* End PBXGroup section */",
        grp_block + "\n/* End PBXGroup section */",
        1,
    )
    # 5. Insert icon build files into Runner Resources build phase
    text = text.replace(
        "\t\t\t\t97C146FE1CF9000F007C117D /* Assets.xcassets in Resources */,",
        "\t\t\t\t97C146FE1CF9000F007C117D /* Assets.xcassets in Resources */,\n"
        + "\n".join(res_lines),
        1,
    )
    # 6. Insert mandatory ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES into all 3 Runner configs
    alt_block = (
        "\n\t\t\t\tASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = (\n"
        + "".join(f"\t\t\t\t\t{name},\n" for name in alternate_names)
        + "\t\t\t\t);"
    )
    for cfg_id in RUNNER_CONFIG_IDS:
        pattern = re.compile(
            rf"({cfg_id} /\* [^*]+ \*/ = \{{.*?ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS = YES;)",
            flags=re.DOTALL,
        )
        new_text, count = pattern.subn(rf"\1{alt_block}", text, count=1)
        if count != 1:
            raise RuntimeError(f"Failed to update Runner build config {cfg_id} in project.pbxproj")
        text = new_text

    PBXPROJ_PATH.write_text(text, encoding="utf-8", newline="\n")


def cleanup_stale_generated_files(valid_non_default_ids: set[str]) -> None:
    valid_xmls = {"ic_launcher.xml", "ic_launcher_round.xml"} | {
        f"ic_launcher_{vid}.xml" for vid in valid_non_default_ids
    }
    for qualifier in ("mipmap-anydpi-v26", "mipmap-night-anydpi-v26"):
        qdir = ANDROID_RES / qualifier
        if qdir.exists():
            for xml_file in qdir.glob("ic_launcher*.xml"):
                if xml_file.name not in valid_xmls:
                    xml_file.unlink()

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
    IN_APP_WHITE_DIR.mkdir(parents=True, exist_ok=True)

    day_xml_dir = ANDROID_RES / "mipmap-anydpi-v26"
    night_xml_dir = ANDROID_RES / "mipmap-night-anydpi-v26"
    xxxhdpi_dir = ANDROID_RES / "mipmap-xxxhdpi"

    cutout_builders = {
        "ytm": lambda c: svg_ytm_cutout(c, uid=f"yc_{c}_"),
        "ytm_ios": lambda c: svg_ytm_ios_cutout(c, uid=f"yic_{c}_"),
        "ytm_flat": lambda c: svg_ytm_flat_cutout(c, uid=f"yfc_{c}_"),
    }
    white_inner_builders = {
        "ytm": lambda c: svg_ytm(c, uid=f"yw_{c}_", transparent_bg=True),
        "ytm_ios": lambda c: svg_ytm_ios(c, uid=f"yiw_{c}_", transparent_bg=True),
        "ytm_flat": lambda c: svg_ytm_flat(c, uid=f"yfw_{c}_", transparent_bg=True),
    }
    dark_mono_white_builders = {
        "ytm": lambda: svg_ytm_dark_mono_white_inner(uid="ydmw_"),
        "ytm_ios": lambda: svg_ytm_ios_dark_mono_white_inner(uid="yidmw_"),
        "ytm_flat": lambda: svg_ytm_flat_dark_mono_white_inner(uid="yfdmw_"),
    }

    alternate_names = sorted(
        f"kotone_{style_key}_{color_key}"
        for style_key, *_ in STYLES
        for color_key, _ in COLORS
    )
    all_bundle_names = ["AppIcon"] + alternate_names
    sync_ios_icon_bundles(all_bundle_names)
    sync_pbxproj(all_bundle_names, alternate_names)

    total_variants = 0
    for style_key, _, light_fn, dark_fn, tinted_fn, _ in STYLES:
        for color_key, _ in COLORS:
            total_variants += 1
            vid = f"{style_key}_{color_key}"
            is_default = style_key == DEFAULT_STYLE and color_key == DEFAULT_COLOR

            light_img = render_svg(light_fn(color_key, uid=f"l_{vid}_"), IOS_SIZE)
            dark_img = render_svg(dark_fn(color_key, uid=f"d_{vid}_"), IOS_SIZE)
            tinted_img = render_svg(tinted_fn(color_key, uid=f"t_{vid}_"), IOS_SIZE)

            # 1. Flutter RGBA transparent assets (render directly at 256px to avoid Lanczos halo in cutouts)
            if style_key in DISC_STYLES:
                cutout_256 = render_svg(cutout_builders[style_key](color_key), PREVIEW_SIZE)
                white_256 = render_svg(white_inner_builders[style_key](color_key), PREVIEW_SIZE)
                cutout_1024 = (
                    render_svg(cutout_builders[style_key](color_key), IOS_SIZE)
                    if is_default
                    else None
                )
                white_1024 = (
                    render_svg(white_inner_builders[style_key](color_key), IOS_SIZE)
                    if is_default
                    else None
                )
            else:
                cutout_1024 = strip_background(light_img) if is_default else None
                white_1024 = cutout_1024
                cutout_256 = strip_background(
                    light_img.resize((PREVIEW_SIZE, PREVIEW_SIZE), Image.Resampling.LANCZOS)
                )
                white_256 = cutout_256

            save_png(cutout_256, PREVIEWS_DIR / f"{vid}.png", mode="RGBA")
            save_png(cutout_256, IN_APP_DIR / f"{vid}.png", mode="RGBA")
            save_png(white_256, IN_APP_WHITE_DIR / f"{vid}.png", mode="RGBA")

            # 2. Branding & master icons for default (RGBA transparent cutout + white-inner)
            if is_default:
                assert cutout_1024 is not None and white_1024 is not None
                save_png(cutout_1024, BRANDING_ICON, mode="RGBA")
                save_png(white_1024, BRANDING_ICON_WHITE, mode="RGBA")
                save_png(cutout_1024, TOOL_MASTER, mode="RGBA")
                for mipmap_dir_name, px in ANDROID_LEGACY_SIZES.items():
                    legacy = light_img.resize((px, px), Image.Resampling.LANCZOS)
                    save_png(
                        legacy, ANDROID_RES / mipmap_dir_name / "ic_launcher.png", mode="RGB"
                    )
                    old_fg = ANDROID_RES / mipmap_dir_name / "ic_launcher_foreground.png"
                    if old_fg.exists() and mipmap_dir_name != "mipmap-xxxhdpi":
                        old_fg.unlink()

            # 3. Android Adaptive Icon XMLs & PNGs (keep Light/Dark background per official Android)
            res_base = "ic_launcher" if is_default else f"ic_launcher_{vid}"
            mono_img = build_monochrome_from_tinted(tinted_img)
            save_png(mono_img, xxxhdpi_dir / f"{res_base}_monochrome.png", mode="RGBA")

            if style_key in DISC_STYLES:
                fg_cutout = build_android_disc_foreground(
                    cutout_builders[style_key](color_key), style_key
                )
                save_png(fg_cutout, xxxhdpi_dir / f"{res_base}_foreground.png", mode="RGBA")
                day_bg = "@drawable/ic_launcher_bg_light"
                day_fg = f"@mipmap/{res_base}_foreground"
                night_bg = "@drawable/ic_launcher_bg_dark"
                if color_key == "mono":
                    # Dark mono needs white inner ring/triangle for >= 4.5:1 contrast on dark bg
                    fg_night_mono = build_android_disc_foreground(
                        dark_mono_white_builders[style_key](), style_key
                    )
                    save_png(
                        fg_night_mono,
                        xxxhdpi_dir / f"{res_base}_dark_foreground.png",
                        mode="RGBA",
                    )
                    night_fg = f"@mipmap/{res_base}_dark_foreground"
                else:
                    night_fg = day_fg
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
        f"done: {total_variants} variants ({svg_count} svgs, {bundle_count} liquid_glass, "
        f"{len(all_bundle_names)} ios .icon bundles + pbxproj synced, Android adaptive/monochrome, "
        "Flutter cutout/white_inner/previews, branding)"
    )


if __name__ == "__main__":
    main()
