#!/usr/bin/env python3
"""YouTube Music 風（ytm / ytm_flat × 7 色 = 14 種）のダーク版アイコンを再生成するスクリプト。

内側のリングと再生三角を背景の暗い色（#141418）にし、iOS（1024x1024）と
Android ダーク適応アイコン（288x288）の計 28 枚を書き出す。

必要なパッケージ:
    pip install resvg-py Pillow

使い方:
    python tool/icon_variants/generate_ytm_dark_icons.py
"""
from __future__ import annotations

import io
import pathlib
import sys

from PIL import Image
import resvg_py

SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
sys.path.insert(0, str(SCRIPT_DIR))

from generate_variants import COLORS, YTM_PALETTES, _ytm_disc_svg_inner  # noqa: E402

DARK_BG = "#141418"
DARK_BG_RGB = (0x14, 0x14, 0x18)
YTM_FLAT_MONO_DARK_DISC = "#3A3A46"
IOS_SIZE = 1024
ANDROID_CANVAS_SIZE = 288
ANDROID_INNER_SIZE = 204
ANDROID_OFFSET = (ANDROID_CANVAS_SIZE - ANDROID_INNER_SIZE) // 2  # 42


def build_ytm_dark_svg(color_key: str) -> str:
    """ガラス風（ytm）ダーク版 SVG。光沢・ふちの光・にじみを残し、リングと三角を背景色にする。"""
    _, dark_bg, c_top, c_bot, glow, _ = YTM_PALETTES[color_key]
    dt = c_top if color_key != "mono" else "#23232B"
    db = c_bot if color_key != "mono" else "#484856"
    dg = glow if color_key != "mono" else "#525262"
    inner = _ytm_disc_svg_inner(
        f"yd_{color_key}_",
        dark_bg,
        dt,
        db,
        dg,
        dark_bg,
        tri_fill=dark_bg,
        tri_stroke=dark_bg,
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{inner}</svg>'


def build_ytm_flat_dark_svg(color_key: str) -> str:
    """フラット（ytm_flat）ダーク版 SVG。元 SVG の白（背景・リング・三角）を背景色にし、mono は円を明るくする。"""
    src = SCRIPT_DIR / "svg" / "ytm_flat" / f"{color_key}.svg"
    svg = src.read_text(encoding="utf-8")
    svg = svg.replace("#FFFFFF", DARK_BG)
    if color_key == "mono":
        svg = svg.replace("#18181D", YTM_FLAT_MONO_DARK_DISC)
    return svg


def render_svg_to_image(svg: str, size: int = IOS_SIZE) -> Image.Image:
    png_bytes = resvg_py.svg_to_bytes(svg_string=svg, width=size, height=size)
    return Image.open(io.BytesIO(png_bytes)).convert("RGBA")


def build_android_adaptive(icon_rgba: Image.Image) -> Image.Image:
    canvas = Image.new("RGBA", (ANDROID_CANVAS_SIZE, ANDROID_CANVAS_SIZE), (*DARK_BG_RGB, 255))
    resized = icon_rgba.resize((ANDROID_INNER_SIZE, ANDROID_INNER_SIZE), Image.Resampling.LANCZOS)
    canvas.paste(resized, (ANDROID_OFFSET, ANDROID_OFFSET), resized)
    return canvas


def main() -> None:
    ios_root = REPO_ROOT / "ios" / "Runner" / "Assets.xcassets"
    android_root = REPO_ROOT / "android" / "app" / "src" / "main" / "res" / "mipmap-xxxhdpi"

    written = 0
    for style_key, builder in (
        ("ytm", build_ytm_dark_svg),
        ("ytm_flat", build_ytm_flat_dark_svg),
    ):
        for color_key, _ in COLORS:
            svg = builder(color_key)
            icon_rgba = render_svg_to_image(svg, IOS_SIZE)

            ios_path = ios_root / f"kotone_{style_key}_{color_key}.appiconset" / "icon_dark.png"
            icon_rgba.convert("RGB").save(ios_path, format="PNG", optimize=True)
            written += 1

            android_path = android_root / f"ic_launcher_{style_key}_{color_key}_dark_adaptive.png"
            build_android_adaptive(icon_rgba).save(android_path, format="PNG", optimize=True)
            written += 1

    print(f"wrote {written} dark icon PNGs (14 iOS + 14 Android)")


if __name__ == "__main__":
    main()
