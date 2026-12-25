#!/usr/bin/env python3
"""Canonical master definitions for all Kotone app icons (6 styles x 12 colors = 72 variants).

Generates:
  1. Flat square SVGs (1024x1024): tool/icon_variants/svg/<style>/<color>.svg
  2. iOS 26 Liquid Glass .icon bundles: tool/icon_variants/liquid_glass/kotone_<style>_<color>.icon/
  3. Light / Dark / Tinted SVG builders consumed by tool/icon_variants/generate_all_icons.py

Usage:
  python tool/icon_variants/generate_variants.py
"""

from __future__ import annotations

import json
import pathlib

OUT = pathlib.Path(__file__).resolve().parent
SVG_DIR = OUT / "svg"
ICON_DIR = OUT / "liquid_glass"

DEFAULT_STYLE = "ytm"
DEFAULT_COLOR = "sunset"

# Canonical 12-color lineup (synced 1:1 with AppIconColor and AppAccentColorOption).
COLORS: list[tuple[str, str]] = [
    ("sunset", "Sunset (Default)"),
    ("rose", "Rose"),
    ("sakura", "Sakura"),
    ("amber", "Amber"),
    ("lime", "Lime"),
    ("emerald", "Emerald"),
    ("mint", "Mint"),
    ("ocean", "Ocean"),
    ("indigo", "Indigo"),
    ("violet", "Violet"),
    ("magenta", "Magenta"),
    ("mono", "Monochrome"),
]

# Ambient palettes for styles `a` and `k3`: (base, top_left, top_right, bottom)
AMBIENT_PALETTES: dict[str, tuple[str, str, str, str]] = {
    "sunset": ("#26110D", "#FFD166", "#FF7B54", "#FF3D68"),
    "rose": ("#1A1030", "#3BC9DB", "#7C5CFF", "#FF4F74"),
    "sakura": ("#241022", "#FBCFE8", "#F472B6", "#DB2777"),
    "amber": ("#231A09", "#FFF07C", "#FFB703", "#FB8500"),
    "lime": ("#14200A", "#D9F99D", "#A3E635", "#65A30D"),
    "emerald": ("#0B221E", "#72EFDD", "#2EC4B6", "#06D6A0"),
    "mint": ("#092124", "#99F6E4", "#2DD4BF", "#0D9488"),
    "ocean": ("#0B162C", "#64DFDF", "#4EA8DE", "#4361EE"),
    "indigo": ("#101330", "#C7D2FE", "#818CF8", "#4F46E5"),
    "violet": ("#190E2E", "#E0AAFF", "#9D4EDD", "#5A189A"),
    "magenta": ("#240E2B", "#F5D0FE", "#E879F9", "#C026D3"),
    "mono": ("#0D0D12", "#6C7086", "#313244", "#45475A"),
}

# K-3 dark sweep gradient: (start, end)
K3_DARK_SWEEP: dict[str, tuple[str, str]] = {
    "sunset": ("#FFD166", "#FF3D68"),
    "rose": ("#FF4F74", "#7C5CFF"),
    "sakura": ("#FBCFE8", "#EC4899"),
    "amber": ("#FFF07C", "#FB8500"),
    "lime": ("#D9F99D", "#65A30D"),
    "emerald": ("#72EFDD", "#06D6A0"),
    "mint": ("#99F6E4", "#0D9488"),
    "ocean": ("#64DFDF", "#4361EE"),
    "indigo": ("#C7D2FE", "#4F46E5"),
    "violet": ("#E0AAFF", "#8B5CF6"),
    "magenta": ("#F5D0FE", "#C026D3"),
    "mono": ("#FFFFFF", "#9CA3AF"),
}

# Classic (current) palettes: (bg_tl, bg_br, dark_bg_tl, dark_bg_br, ink, active_bar)
CURRENT_PALETTES: dict[str, tuple[str, str, str, str, str, str]] = {
    "sunset": ("#FCE1C8", "#F9C0B5", "#2E1C16", "#261414", "#47281F", "#FF6B35"),
    "rose": ("#E3C0CE", "#BEBFE0", "#2A1B27", "#1C1B2E", "#332A43", "#FF4B6E"),
    "sakura": ("#FCDCEB", "#F5C2E7", "#2B1626", "#211428", "#4A213C", "#EC4899"),
    "amber": ("#FAF0C5", "#F5D2A4", "#2B2210", "#24190C", "#453414", "#F59E0B"),
    "lime": ("#E4F6C4", "#C9EEB8", "#1B2611", "#142014", "#2B4016", "#84CC16"),
    "emerald": ("#C8F2E2", "#B5DDF0", "#102823", "#11212B", "#1B3B36", "#10B981"),
    "mint": ("#C8F5F0", "#B5E4F4", "#0E2629", "#0E1D2A", "#153D40", "#14B8A6"),
    "ocean": ("#CBE4FA", "#BFC8F5", "#111F33", "#151930", "#1E2F4D", "#2563EB"),
    "indigo": ("#D4DAFC", "#C9C6FA", "#161936", "#1A1633", "#262A52", "#4F46E5"),
    "violet": ("#E5D1FA", "#C4C6F7", "#211533", "#181830", "#2F224A", "#8B5CF6"),
    "magenta": ("#F5D0FA", "#DFC0F8", "#2B1433", "#201330", "#471E52", "#D946EF"),
    "mono": ("#23232A", "#0E0E13", "#18181E", "#0A0A0E", "#8E8E9A", "#FFFFFF"),
}

# Disc palettes shared by `ytm` (Candy), `ytm_ios` (Pure iOS), and `ytm_flat` (Android):
# (light_bg, dark_bg, disc_top, disc_bottom, glow_or_flat, fg)
YTM_PALETTES: dict[str, tuple[str, str, str, str, str, str]] = {
    "sunset": ("#FFFFFF", "#141418", "#FF4D00", "#FF8A4C", "#FF5E1A", "#FFFFFF"),
    "rose": ("#FFFFFF", "#141418", "#FF0033", "#FF4265", "#FF0033", "#FFFFFF"),
    "sakura": ("#FFFFFF", "#141418", "#DB2777", "#F472B6", "#EC4899", "#FFFFFF"),
    "amber": ("#FFFFFF", "#141418", "#F58A00", "#FFC43D", "#F59E0B", "#FFFFFF"),
    "lime": ("#FFFFFF", "#141418", "#65A30D", "#A3E635", "#84CC16", "#FFFFFF"),
    "emerald": ("#FFFFFF", "#141418", "#00A86B", "#34D399", "#10B981", "#FFFFFF"),
    "mint": ("#FFFFFF", "#141418", "#0D9488", "#2DD4BF", "#14B8A6", "#FFFFFF"),
    "ocean": ("#FFFFFF", "#141418", "#1D4ED8", "#38BDF8", "#2563EB", "#FFFFFF"),
    "indigo": ("#FFFFFF", "#141418", "#4338CA", "#818CF8", "#4F46E5", "#FFFFFF"),
    "violet": ("#FFFFFF", "#141418", "#7C3AED", "#C084FC", "#8B5CF6", "#FFFFFF"),
    "magenta": ("#FFFFFF", "#141418", "#C026D3", "#E879F9", "#D946EF", "#FFFFFF"),
    "mono": ("#FFFFFF", "#141418", "#111116", "#3A3A46", "#18181D", "#FFFFFF"),
}

DARK_BG = "#141418"
YTM_MONO_DARK_TOP = "#262630"
YTM_MONO_DARK_BOT = "#4C4C5C"
YTM_IOS_MONO_DARK_TOP = "#5A5A6B"
YTM_IOS_MONO_DARK_BOT = "#32323D"
YTM_FLAT_MONO_DARK = "#3A3A46"

# iOS YT Music camouflage geometry on 1024x1024 canvas (measured from official iOS 26 Light/Dark/Clear/Tinted):
# - Disc outer radius: 392 (diameter 784/1024 = 76.56%, Apple HIG circular keyline)
# - Cutout ring: center r=232 (59.2% of outer radius), stroke=28 (inner r=218, outer r=246)
# - Cutout play triangle: equilateral (h/w = 228/198 = 1.152), centroid x=506, y=512
YTM_IOS_R_OUTER = 392
YTM_IOS_RING_CENTER = 232
YTM_IOS_RING_STROKE = 28
YTM_IOS_RING_OUTER = YTM_IOS_RING_CENTER + YTM_IOS_RING_STROKE // 2  # 246
YTM_IOS_RING_INNER = YTM_IOS_RING_CENTER - YTM_IOS_RING_STROKE // 2  # 218
YTM_IOS_TRI_POINTS = "440,626 638,512 440,398"
YTM_IOS_DARK_DEPTH_FACTOR = 0.67


def hex_to_srgb(h: str, alpha: float = 1.0) -> str:
    h = h.lstrip("#")
    r = int(h[0:2], 16) / 255.0
    g = int(h[2:4], 16) / 255.0
    b = int(h[4:6], 16) / 255.0
    return f"srgb:{r:.5f},{g:.5f},{b:.5f},{alpha:.5f}"


def scale_hex_rgb(h: str, factor: float) -> str:
    h = h.lstrip("#")
    r = min(255, max(0, round(int(h[0:2], 16) * factor)))
    g = min(255, max(0, round(int(h[2:4], 16) * factor)))
    b = min(255, max(0, round(int(h[4:6], 16) * factor)))
    return f"#{r:02X}{g:02X}{b:02X}"


def ambient_defs(uid: str, color_key: str, *, dark_base: bool = False) -> tuple[str, str]:
    base, c1, c2, c3 = AMBIENT_PALETTES[color_key]
    eff_base = "#09090F" if dark_base else base
    op = "0.78" if dark_base else "1"
    defs = (
        f'<radialGradient id="{uid}a" cx="22%" cy="18%" r="75%">'
        f'<stop offset="0" stop-color="{c1}" stop-opacity="{op}"/>'
        f'<stop offset="1" stop-color="{c1}" stop-opacity="0"/>'
        f"</radialGradient>"
        f'<radialGradient id="{uid}b" cx="85%" cy="30%" r="70%">'
        f'<stop offset="0" stop-color="{c2}" stop-opacity="{op}"/>'
        f'<stop offset="1" stop-color="{c2}" stop-opacity="0"/>'
        f"</radialGradient>"
        f'<radialGradient id="{uid}c" cx="55%" cy="95%" r="80%">'
        f'<stop offset="0" stop-color="{c3}" stop-opacity="{op}"/>'
        f'<stop offset="1" stop-color="{c3}" stop-opacity="0"/>'
        f"</radialGradient>"
    )
    bg = (
        f'<rect width="64" height="64" fill="{eff_base}"/>'
        f'<rect width="64" height="64" fill="url(#{uid}a)"/>'
        f'<rect width="64" height="64" fill="url(#{uid}b)"/>'
        f'<rect width="64" height="64" fill="url(#{uid}c)"/>'
    )
    return defs, bg


# --- Style `a` (Glass & Lyrics) ---


def svg_a(color_key: str, uid: str = "a", *, dark: bool = False) -> str:
    defs, bg = ambient_defs(uid, color_key, dark_base=dark)
    body = (
        f"<defs>{defs}</defs>"
        f'<g transform="scale(16)">'
        f"{bg}"
        f'<rect x="10" y="18" width="44" height="28" rx="14" '
        f'fill="rgba(255,255,255,.2)" stroke="rgba(255,255,255,.6)" stroke-width="1.2"/>'
        f'<rect x="18" y="26.5" width="17" height="4.5" rx="2.25" fill="#fff"/>'
        f'<rect x="36" y="26.5" width="10" height="4.5" rx="2.25" fill="rgba(255,255,255,.42)"/>'
        f'<rect x="18" y="35" width="22" height="3.4" rx="1.7" fill="rgba(255,255,255,.55)"/>'
        f"</g>"
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


def svg_a_tinted(color_key: str, uid: str = "at") -> str:
    return (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<rect width="1024" height="1024" fill="#000000"/>'
        '<g transform="scale(16)">'
        '<rect x="10" y="18" width="44" height="28" rx="14" '
        'fill="rgba(255,255,255,.28)" stroke="#FFFFFF" stroke-width="1.6"/>'
        '<rect x="18" y="26.5" width="17" height="4.5" rx="2.25" fill="#FFFFFF"/>'
        '<rect x="36" y="26.5" width="10" height="4.5" rx="2.25" fill="rgba(255,255,255,.52)"/>'
        '<rect x="18" y="35" width="22" height="3.4" rx="1.7" fill="rgba(255,255,255,.68)"/>'
        "</g></svg>"
    )


# --- Style `k3` (Ambient K) ---


def svg_k3(color_key: str, uid: str = "k") -> str:
    defs, bg = ambient_defs(uid, color_key)
    extra_defs = (
        f'<mask id="{uid}m" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
        f'<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
        f'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
        f'<linearGradient id="{uid}g" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="#fff"/><stop offset="0.54" stop-color="#fff"/>'
        f'<stop offset="0.62" stop-color="rgba(255,255,255,.34)"/>'
        f'<stop offset="1" stop-color="rgba(255,255,255,.34)"/></linearGradient>'
    )
    body = (
        f"<defs>{defs}{extra_defs}</defs>"
        f'<g transform="scale(16)">'
        f"{bg}"
        f'<rect width="64" height="64" fill="url(#{uid}g)" mask="url(#{uid}m)"/>'
        f"</g>"
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


def svg_k3_dark(color_key: str, uid: str = "kd") -> str:
    c1, c2 = K3_DARK_SWEEP[color_key]
    body = (
        f"<defs>"
        f'<mask id="{uid}m" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
        f'<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
        f'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
        f'<linearGradient id="{uid}g" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="{c1}"/><stop offset="0.58" stop-color="{c2}"/>'
        f'<stop offset="0.66" stop-color="rgba(255,255,255,.24)"/>'
        f'<stop offset="1" stop-color="rgba(255,255,255,.24)"/></linearGradient>'
        f"</defs>"
        f'<g transform="scale(16)">'
        f'<rect width="64" height="64" fill="#0A0A10"/>'
        f'<rect width="64" height="64" fill="url(#{uid}g)" mask="url(#{uid}m)"/>'
        f"</g>"
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


def svg_k3_tinted(color_key: str, uid: str = "kt") -> str:
    body = (
        f"<defs>"
        f'<mask id="{uid}m" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
        f'<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
        f'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
        f'<linearGradient id="{uid}g" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="#FFFFFF"/><stop offset="0.56" stop-color="#FFFFFF"/>'
        f'<stop offset="0.64" stop-color="#A8A8A8"/>'
        f'<stop offset="1" stop-color="#A8A8A8"/></linearGradient>'
        f"</defs>"
        f'<g transform="scale(16)">'
        f'<rect width="64" height="64" fill="#000000"/>'
        f'<rect width="64" height="64" fill="url(#{uid}g)" mask="url(#{uid}m)"/>'
        f"</g>"
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


# --- Style `current` (Classic / Note Line) ---


def svg_current(color_key: str, uid: str = "c") -> str:
    bg1, bg2, _, _, ink, accent = CURRENT_PALETTES[color_key]
    body = (
        f"<defs>"
        f'<linearGradient id="{uid}bg" x1="0" y1="0" x2="1" y2="1">'
        f'<stop offset="0" stop-color="{bg1}"/><stop offset="1" stop-color="{bg2}"/>'
        f"</linearGradient>"
        f"</defs>"
        f'<rect width="1024" height="1024" fill="url(#{uid}bg)"/>'
        f'<rect x="92" y="202" width="840" height="130" rx="65" fill="{ink}"/>'
        f'<rect x="92" y="447" width="572" height="130" rx="65" fill="{accent}"/>'
        f'<rect x="92" y="692" width="840" height="130" rx="65" fill="{ink}"/>'
        f'<g fill="{ink}">'
        f'<ellipse cx="758" cy="582" rx="66" ry="53" transform="rotate(-24 758 582)"/>'
        f'<rect x="798" y="346" width="26" height="236" rx="13"/>'
        f'<path d="M798 360 C798 346 818 342 824 352 '
        f"C840 378 880 390 906 420 C926 444 922 478 896 496 "
        f'C902 468 892 448 866 436 C848 428 830 426 824 426 Z"/>'
        f"</g>"
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


def svg_current_dark(color_key: str, uid: str = "cd") -> str:
    _, _, dbg1, dbg2, _, accent = CURRENT_PALETTES[color_key]
    dark_ink = "#E6E4F0" if color_key != "mono" else "#8E8E9A"
    body = (
        f"<defs>"
        f'<linearGradient id="{uid}bg" x1="0" y1="0" x2="1" y2="1">'
        f'<stop offset="0" stop-color="{dbg1}"/><stop offset="1" stop-color="{dbg2}"/>'
        f"</linearGradient>"
        f"</defs>"
        f'<rect width="1024" height="1024" fill="url(#{uid}bg)"/>'
        f'<rect x="92" y="202" width="840" height="130" rx="65" fill="{dark_ink}"/>'
        f'<rect x="92" y="447" width="572" height="130" rx="65" fill="{accent}"/>'
        f'<rect x="92" y="692" width="840" height="130" rx="65" fill="{dark_ink}"/>'
        f'<g fill="{dark_ink}">'
        f'<ellipse cx="758" cy="582" rx="66" ry="53" transform="rotate(-24 758 582)"/>'
        f'<rect x="798" y="346" width="26" height="236" rx="13"/>'
        f'<path d="M798 360 C798 346 818 342 824 352 '
        f"C840 378 880 390 906 420 C926 444 922 478 896 496 "
        f'C902 468 892 448 866 436 C848 428 830 426 824 426 Z"/>'
        f"</g>"
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


def svg_current_tinted(color_key: str, uid: str = "ct") -> str:
    return (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<rect width="1024" height="1024" fill="#000000"/>'
        '<rect x="92" y="202" width="840" height="130" rx="65" fill="#D8D8D8"/>'
        '<rect x="92" y="447" width="572" height="130" rx="65" fill="#FFFFFF"/>'
        '<rect x="92" y="692" width="840" height="130" rx="65" fill="#D8D8D8"/>'
        '<g fill="#EFEFEF">'
        '<ellipse cx="758" cy="582" rx="66" ry="53" transform="rotate(-24 758 582)"/>'
        '<rect x="798" y="346" width="26" height="236" rx="13"/>'
        '<path d="M798 360 C798 346 818 342 824 352 '
        "C840 378 880 390 906 420 C926 444 922 478 896 496 "
        'C902 468 892 448 866 436 C848 428 830 426 824 426 Z"/>'
        "</g></svg>"
    )


# --- Style `ytm` (Candy — New Default with `sunset`) ---


def _ytm_disc_svg_inner(
    uid: str,
    bg: str | None,
    c_top: str,
    c_bot: str,
    glow: str,
    fg: str,
    *,
    tri_fill: str | None = None,
    tri_stroke: str | None = None,
    include_glow: bool = True,
) -> str:
    tri_fill = tri_fill or fg
    tri_stroke = tri_stroke or "rgba(255,255,255,.72)"
    bg_rect = f'<rect width="1024" height="1024" fill="{bg}"/>' if bg is not None else ""
    glow_circle = f'<circle cx="512" cy="524" r="466" fill="url(#{uid}gl)"/>' if include_glow else ""
    return (
        f"<defs>"
        f'<radialGradient id="{uid}gl" cx="50%" cy="51%" r="48%">'
        f'<stop offset="0.72" stop-color="{glow}" stop-opacity=".34"/>'
        f'<stop offset="0.88" stop-color="{glow}" stop-opacity=".14"/>'
        f'<stop offset="1" stop-color="{glow}" stop-opacity="0"/>'
        f"</radialGradient>"
        f'<linearGradient id="{uid}dg" x1="0.35" y1="0" x2="0.65" y2="1">'
        f'<stop offset="0" stop-color="{c_top}"/><stop offset="1" stop-color="{c_bot}"/>'
        f"</linearGradient>"
        f'<linearGradient id="{uid}orim" x1="0.15" y1="0" x2="0.85" y2="1">'
        f'<stop offset="0" stop-color="#FFFFFF" stop-opacity=".95"/>'
        f'<stop offset="0.28" stop-color="#FFFFFF" stop-opacity=".28"/>'
        f'<stop offset="0.72" stop-color="#000000" stop-opacity=".20"/>'
        f'<stop offset="1" stop-color="#FFFFFF" stop-opacity=".52"/>'
        f"</linearGradient>"
        f'<radialGradient id="{uid}oshade" cx="50%" cy="50%" r="50%">'
        f'<stop offset="0.86" stop-color="#000000" stop-opacity="0"/>'
        f'<stop offset="0.96" stop-color="#000000" stop-opacity=".16"/>'
        f'<stop offset="1" stop-color="#000000" stop-opacity=".32"/>'
        f"</radialGradient>"
        f'<radialGradient id="{uid}sheen" cx="34%" cy="20%" r="62%">'
        f'<stop offset="0" stop-color="#FFFFFF" stop-opacity=".24"/>'
        f'<stop offset="0.55" stop-color="#FFFFFF" stop-opacity="0"/>'
        f"</radialGradient>"
        f'<linearGradient id="{uid}rbody" x1="0.2" y1="0" x2="0.8" y2="1">'
        f'<stop offset="0" stop-color="{fg}" stop-opacity="1"/>'
        f'<stop offset="0.5" stop-color="{fg}" stop-opacity=".97"/>'
        f'<stop offset="1" stop-color="{fg}" stop-opacity="1"/>'
        f"</linearGradient>"
        f'<linearGradient id="{uid}rhi" x1="0.15" y1="0" x2="0.85" y2="1">'
        f'<stop offset="0" stop-color="#FFFFFF" stop-opacity=".98"/>'
        f'<stop offset="0.45" stop-color="#FFFFFF" stop-opacity=".25"/>'
        f'<stop offset="0.75" stop-color="#000000" stop-opacity=".18"/>'
        f'<stop offset="1" stop-color="#FFFFFF" stop-opacity=".65"/>'
        f"</linearGradient>"
        f'<linearGradient id="{uid}rin" x1="0.15" y1="0" x2="0.85" y2="1">'
        f'<stop offset="0" stop-color="#000000" stop-opacity=".20"/>'
        f'<stop offset="0.45" stop-color="#FFFFFF" stop-opacity=".15"/>'
        f'<stop offset="1" stop-color="#FFFFFF" stop-opacity=".85"/>'
        f"</linearGradient>"
        f'<linearGradient id="{uid}tri" x1="0.2" y1="0" x2="0.8" y2="1">'
        f'<stop offset="0" stop-color="{tri_fill}" stop-opacity="1"/>'
        f'<stop offset="1" stop-color="{tri_fill}" stop-opacity=".97"/>'
        f"</linearGradient>"
        f'<filter id="{uid}sh" x="-25%" y="-25%" width="150%" height="150%">'
        f'<feDropShadow dx="0" dy="2.6" stdDeviation="3.4" flood-color="#000000" flood-opacity=".28"/>'
        f"</filter>"
        f"</defs>"
        f"{bg_rect}"
        f"{glow_circle}"
        f'<g transform="translate(111.6 111.6) scale(4.55)">'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}dg)"/>'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}sheen)"/>'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}oshade)"/>'
        f'<circle cx="88" cy="88" r="85.2" fill="none" stroke="url(#{uid}orim)" stroke-width="4.4"/>'
        f'<circle cx="88" cy="88" r="87.3" fill="none" stroke="rgba(0,0,0,.16)" stroke-width="1.3"/>'
        f'<g filter="url(#{uid}sh)">'
        f'<circle cx="88" cy="88" r="44.5" fill="none" stroke="url(#{uid}rbody)" stroke-width="6.4"/>'
        f'<circle cx="88" cy="88" r="47.4" fill="none" stroke="url(#{uid}rhi)" stroke-width="1.35"/>'
        f'<circle cx="88" cy="88" r="41.6" fill="none" stroke="url(#{uid}rin)" stroke-width="1.25"/>'
        f"</g>"
        f'<g filter="url(#{uid}sh)">'
        f'<polygon fill="url(#{uid}tri)" stroke="{tri_stroke}" stroke-width="1.4" '
        f'stroke-linejoin="round" points="72,111 112,88 72,65"/>'
        f"</g>"
        f"</g>"
    )


def svg_ytm(color_key: str, uid: str = "y", *, transparent_bg: bool = False) -> str:
    bg, _, c_top, c_bot, glow, fg = YTM_PALETTES[color_key]
    inner = _ytm_disc_svg_inner(
        uid,
        None if transparent_bg else bg,
        c_top,
        c_bot,
        glow,
        fg,
        include_glow=not transparent_bg,
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{inner}</svg>'


def svg_ytm_dark(color_key: str, uid: str = "yd", *, transparent_bg: bool = False) -> str:
    _, dark_bg, c_top, c_bot, glow, _ = YTM_PALETTES[color_key]
    dt = c_top if color_key != "mono" else YTM_MONO_DARK_TOP
    db = c_bot if color_key != "mono" else YTM_MONO_DARK_BOT
    dg = glow if color_key != "mono" else "#525262"
    inner = _ytm_disc_svg_inner(
        uid,
        None if transparent_bg else dark_bg,
        dt,
        db,
        dg,
        dark_bg,
        tri_fill=dark_bg,
        tri_stroke=dark_bg,
        include_glow=not transparent_bg,
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{inner}</svg>'


def svg_ytm_dark_mono_white_inner(uid: str = "ydmw") -> str:
    """Dark mono Candy disc with white inner ring/triangle for high contrast on dark surfaces."""
    inner = _ytm_disc_svg_inner(
        uid,
        None,
        YTM_MONO_DARK_TOP,
        YTM_MONO_DARK_BOT,
        "#525262",
        "#FFFFFF",
        tri_fill="#FFFFFF",
        tri_stroke="rgba(255,255,255,.72)",
        include_glow=False,
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{inner}</svg>'


def svg_ytm_cutout(color_key: str, uid: str = "yc") -> str:
    """Candy glossy disc with true transparent (alpha=0) cutout inner ring and play triangle."""
    _, _, c_top, c_bot, _, _ = YTM_PALETTES[color_key]
    return (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        "<defs>"
        f'<linearGradient id="{uid}dg" x1="0.35" y1="0" x2="0.65" y2="1">'
        f'<stop offset="0" stop-color="{c_top}"/><stop offset="1" stop-color="{c_bot}"/>'
        "</linearGradient>"
        f'<linearGradient id="{uid}orim" x1="0.15" y1="0" x2="0.85" y2="1">'
        '<stop offset="0" stop-color="#FFFFFF" stop-opacity=".95"/>'
        '<stop offset="0.28" stop-color="#FFFFFF" stop-opacity=".28"/>'
        '<stop offset="0.72" stop-color="#000000" stop-opacity=".20"/>'
        '<stop offset="1" stop-color="#FFFFFF" stop-opacity=".52"/>'
        "</linearGradient>"
        f'<radialGradient id="{uid}oshade" cx="50%" cy="50%" r="50%">'
        '<stop offset="0.86" stop-color="#000000" stop-opacity="0"/>'
        '<stop offset="0.96" stop-color="#000000" stop-opacity=".16"/>'
        '<stop offset="1" stop-color="#000000" stop-opacity=".32"/>'
        "</radialGradient>"
        f'<radialGradient id="{uid}sheen" cx="34%" cy="20%" r="62%">'
        '<stop offset="0" stop-color="#FFFFFF" stop-opacity=".24"/>'
        '<stop offset="0.55" stop-color="#FFFFFF" stop-opacity="0"/>'
        "</radialGradient>"
        f'<mask id="{uid}cm" maskUnits="userSpaceOnUse" x="0" y="0" width="1024" height="1024">'
        '<rect x="0" y="0" width="1024" height="1024" fill="#FFFFFF"/>'
        '<circle cx="512" cy="512" r="202.5" fill="none" stroke="#000000" stroke-width="29"/>'
        '<polygon fill="#000000" points="439,617 621,512 439,407"/>'
        "</mask>"
        "</defs>"
        f'<g mask="url(#{uid}cm)">'
        '<g transform="translate(111.6 111.6) scale(4.55)">'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}dg)"/>'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}sheen)"/>'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}oshade)"/>'
        f'<circle cx="88" cy="88" r="85.2" fill="none" stroke="url(#{uid}orim)" stroke-width="4.4"/>'
        '<circle cx="88" cy="88" r="87.3" fill="none" stroke="rgba(0,0,0,.16)" stroke-width="1.3"/>'
        "</g></g></svg>"
    )


def svg_ytm_tinted(color_key: str, uid: str = "yt") -> str:
    """Candy Clear/Tinted: bright glossy white disc + cutout black ring & play triangle.

    Preserves the plump candy sheen and bevel depth while matching the official iOS
    bright-disc / dark-cutout luminance polarity for Clear and Tinted modes.
    """
    return (
        f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f"<defs>"
        f'<linearGradient id="{uid}dg" x1="0.30" y1="0" x2="0.70" y2="1">'
        f'<stop offset="0" stop-color="#FFFFFF"/>'
        f'<stop offset="0.55" stop-color="#F2F2F2"/>'
        f'<stop offset="1" stop-color="#DCDCDC"/>'
        f"</linearGradient>"
        f'<radialGradient id="{uid}sheen" cx="34%" cy="22%" r="58%">'
        f'<stop offset="0" stop-color="#FFFFFF" stop-opacity="0.95"/>'
        f'<stop offset="0.6" stop-color="#FFFFFF" stop-opacity="0"/>'
        f"</radialGradient>"
        f'<radialGradient id="{uid}oshade" cx="50%" cy="50%" r="50%">'
        f'<stop offset="0.84" stop-color="#000000" stop-opacity="0"/>'
        f'<stop offset="0.95" stop-color="#000000" stop-opacity="0.10"/>'
        f'<stop offset="1" stop-color="#000000" stop-opacity="0.22"/>'
        f"</radialGradient>"
        f'<linearGradient id="{uid}orim" x1="0.15" y1="0" x2="0.85" y2="1">'
        f'<stop offset="0" stop-color="#FFFFFF" stop-opacity="1"/>'
        f'<stop offset="0.35" stop-color="#E6E6E6" stop-opacity="0.5"/>'
        f'<stop offset="0.75" stop-color="#B8B8B8" stop-opacity="0.5"/>'
        f'<stop offset="1" stop-color="#FFFFFF" stop-opacity="0.85"/>'
        f"</linearGradient>"
        f"</defs>"
        f'<rect width="1024" height="1024" fill="#000000"/>'
        f'<g transform="translate(111.6 111.6) scale(4.55)">'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}dg)"/>'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}sheen)"/>'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}oshade)"/>'
        f'<circle cx="88" cy="88" r="85.2" fill="none" stroke="url(#{uid}orim)" stroke-width="4.2"/>'
        # Cutout ring & play triangle in pure black with subtle bright outer candy bevel lip
        f'<circle cx="88" cy="88" r="47.8" fill="none" stroke="#FFFFFF" stroke-opacity="0.55" stroke-width="1.2"/>'
        f'<circle cx="88" cy="88" r="44.5" fill="none" stroke="#000000" stroke-width="6.4"/>'
        f'<polygon fill="#000000" points="72,111 112,88 72,65"/>'
        f"</g></svg>"
    )


# --- Style `ytm_ios` (iOS 26 YT Music camouflage — official proportions + native Liquid Glass lighting) ---


def svg_ytm_ios(color_key: str, uid: str = "yi", *, transparent_bg: bool = False) -> str:
    """iOS YT Music camouflage disc: solid color without baked gradient or outer glow."""
    bg, _, _, _, solid, fg = YTM_PALETTES[color_key]
    bg_rect = "" if transparent_bg else f'<rect width="1024" height="1024" fill="{bg}"/>'
    return (
        f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f"{bg_rect}"
        f'<circle cx="512" cy="512" r="{YTM_IOS_R_OUTER}" fill="{solid}"/>'
        f'<circle cx="512" cy="512" r="{YTM_IOS_RING_CENTER}" fill="none" stroke="{fg}" stroke-width="{YTM_IOS_RING_STROKE}"/>'
        f'<polygon fill="{fg}" points="{YTM_IOS_TRI_POINTS}"/>'
        f"</svg>"
    )


def svg_ytm_ios_dark(color_key: str, uid: str = "yid", *, transparent_bg: bool = False) -> str:
    _, dark_bg, _, _, solid, _ = YTM_PALETTES[color_key]
    if color_key == "mono":
        dt, db = YTM_IOS_MONO_DARK_TOP, YTM_IOS_MONO_DARK_BOT
    else:
        dt, db = solid, scale_hex_rgb(solid, YTM_IOS_DARK_DEPTH_FACTOR)
    bg_defs = (
        ""
        if transparent_bg
        else (
            f'<linearGradient id="{uid}bg" x1="0.5" y1="0" x2="0.5" y2="1">'
            '<stop offset="0" stop-color="#313131"/><stop offset="1" stop-color="#141414"/>'
            "</linearGradient>"
        )
    )
    bg_rect = "" if transparent_bg else f'<rect width="1024" height="1024" fill="url(#{uid}bg)"/>'
    return (
        f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f"<defs>"
        f"{bg_defs}"
        f'<linearGradient id="{uid}dg" x1="0.5" y1="0" x2="0.5" y2="1">'
        f'<stop offset="0" stop-color="{dt}"/><stop offset="1" stop-color="{db}"/>'
        f"</linearGradient>"
        f"</defs>"
        f"{bg_rect}"
        f'<circle cx="512" cy="512" r="{YTM_IOS_R_OUTER}" fill="url(#{uid}dg)"/>'
        f'<circle cx="512" cy="512" r="{YTM_IOS_RING_CENTER}" fill="none" stroke="{dark_bg}" stroke-width="{YTM_IOS_RING_STROKE}"/>'
        f'<polygon fill="{dark_bg}" points="{YTM_IOS_TRI_POINTS}"/>'
        f"</svg>"
    )


def svg_ytm_ios_dark_mono_white_inner(uid: str = "yidmw") -> str:
    return (
        f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f"<defs>"
        f'<linearGradient id="{uid}dg" x1="0.5" y1="0" x2="0.5" y2="1">'
        f'<stop offset="0" stop-color="{YTM_IOS_MONO_DARK_TOP}"/><stop offset="1" stop-color="{YTM_IOS_MONO_DARK_BOT}"/>'
        f"</linearGradient>"
        f"</defs>"
        f'<circle cx="512" cy="512" r="{YTM_IOS_R_OUTER}" fill="url(#{uid}dg)"/>'
        f'<circle cx="512" cy="512" r="{YTM_IOS_RING_CENTER}" fill="none" stroke="#FFFFFF" stroke-width="{YTM_IOS_RING_STROKE}"/>'
        f'<polygon fill="#FFFFFF" points="{YTM_IOS_TRI_POINTS}"/>'
        f"</svg>"
    )


def svg_ytm_ios_cutout(color_key: str, uid: str = "yic") -> str:
    """iOS YT Music camouflage disc (r=392, ring r=232 stroke=28) with solid fill and true evenodd cutout."""
    _, _, _, _, solid, _ = YTM_PALETTES[color_key]
    p0, p1, p2 = YTM_IOS_TRI_POINTS.split()
    return (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f'<path fill="{solid}" fill-rule="evenodd" '
        f'd="M512,{512 - YTM_IOS_R_OUTER} A{YTM_IOS_R_OUTER},{YTM_IOS_R_OUTER} 0 1,0 512,{512 + YTM_IOS_R_OUTER} '
        f"A{YTM_IOS_R_OUTER},{YTM_IOS_R_OUTER} 0 1,0 512,{512 - YTM_IOS_R_OUTER} Z "
        f"M512,{512 - YTM_IOS_RING_OUTER} A{YTM_IOS_RING_OUTER},{YTM_IOS_RING_OUTER} 0 1,1 512,{512 + YTM_IOS_RING_OUTER} "
        f"A{YTM_IOS_RING_OUTER},{YTM_IOS_RING_OUTER} 0 1,1 512,{512 - YTM_IOS_RING_OUTER} Z "
        f"M512,{512 - YTM_IOS_RING_INNER} A{YTM_IOS_RING_INNER},{YTM_IOS_RING_INNER} 0 1,0 512,{512 + YTM_IOS_RING_INNER} "
        f"A{YTM_IOS_RING_INNER},{YTM_IOS_RING_INNER} 0 1,0 512,{512 - YTM_IOS_RING_INNER} Z "
        f'M{p0} L{p1} L{p2} Z"/>'
        "</svg>"
    )


def svg_ytm_ios_tinted(color_key: str, uid: str = "yit") -> str:
    return (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<rect width="1024" height="1024" fill="#000000"/>'
        f'<circle cx="512" cy="512" r="{YTM_IOS_R_OUTER}" fill="#FFFFFF"/>'
        f'<circle cx="512" cy="512" r="{YTM_IOS_RING_CENTER}" fill="none" stroke="#000000" stroke-width="{YTM_IOS_RING_STROKE}"/>'
        f'<polygon fill="#000000" points="{YTM_IOS_TRI_POINTS}"/>'
        "</svg>"
    )


# --- Style `ytm_flat` (Android YT Music camouflage — Material 52dp on Android) ---


def svg_ytm_flat(color_key: str, uid: str = "yf", *, transparent_bg: bool = False) -> str:
    bg, _, _, _, solid, fg = YTM_PALETTES[color_key]
    bg_rect = "" if transparent_bg else f'<rect width="1024" height="1024" fill="{bg}"/>'
    return (
        f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f"{bg_rect}"
        f'<circle cx="512" cy="512" r="390" fill="{solid}"/>'
        f'<circle cx="512" cy="512" r="228" fill="none" stroke="{fg}" stroke-width="32"/>'
        f'<polygon fill="{fg}" points="446,614 628,512 446,410"/>'
        f"</svg>"
    )


def svg_ytm_flat_dark(color_key: str, uid: str = "yfd", *, transparent_bg: bool = False) -> str:
    _, dark_bg, _, _, solid, _ = YTM_PALETTES[color_key]
    disc = solid if color_key != "mono" else YTM_FLAT_MONO_DARK
    bg_rect = "" if transparent_bg else f'<rect width="1024" height="1024" fill="{dark_bg}"/>'
    return (
        f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f"{bg_rect}"
        f'<circle cx="512" cy="512" r="390" fill="{disc}"/>'
        f'<circle cx="512" cy="512" r="228" fill="none" stroke="{dark_bg}" stroke-width="32"/>'
        f'<polygon fill="{dark_bg}" points="446,614 628,512 446,410"/>'
        f"</svg>"
    )


def svg_ytm_flat_dark_mono_white_inner(uid: str = "yfdmw") -> str:
    return (
        f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f'<circle cx="512" cy="512" r="390" fill="{YTM_FLAT_MONO_DARK}"/>'
        f'<circle cx="512" cy="512" r="228" fill="none" stroke="#FFFFFF" stroke-width="32"/>'
        f'<polygon fill="#FFFFFF" points="446,614 628,512 446,410"/>'
        f"</svg>"
    )


def svg_ytm_flat_cutout(color_key: str, uid: str = "yfc") -> str:
    """Android YT Music camouflage disc (r=390, ring r=228 stroke=32) with true evenodd cutout."""
    _, _, _, _, solid, _ = YTM_PALETTES[color_key]
    return (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f'<path fill="{solid}" fill-rule="evenodd" '
        'd="M512,122 A390,390 0 1,0 512,902 A390,390 0 1,0 512,122 Z '
        "M512,268 A244,244 0 1,1 512,756 A244,244 0 1,1 512,268 Z "
        "M512,300 A212,212 0 1,0 512,724 A212,212 0 1,0 512,300 Z "
        'M446,614 L628,512 L446,410 Z"/>'
        "</svg>"
    )


def svg_ytm_flat_tinted(color_key: str, uid: str = "yft") -> str:
    return (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<rect width="1024" height="1024" fill="#000000"/>'
        '<circle cx="512" cy="512" r="390" fill="#FFFFFF"/>'
        '<circle cx="512" cy="512" r="228" fill="none" stroke="#000000" stroke-width="32"/>'
        '<polygon fill="#000000" points="446,614 628,512 446,410"/>'
        "</svg>"
    )


# --- iOS 26 Liquid Glass (.icon bundle) builders ---


def build_liquid_glass_a(color_key: str) -> tuple[dict, dict[str, str]]:
    base, _, _, _ = AMBIENT_PALETTES[color_key]
    defs, bg = ambient_defs("bg_", color_key)
    bg_svg = f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg"><defs>{defs}</defs><g transform="scale(16)">{bg}</g></svg>'
    capsule_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<g transform="scale(16)">'
        '<rect x="10" y="18" width="44" height="28" rx="14" fill="rgba(255,255,255,.26)" '
        'stroke="rgba(255,255,255,.7)" stroke-width="1.2"/>'
        "</g></svg>"
    )
    lyrics_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<g transform="scale(16)">'
        '<rect x="18" y="26.5" width="17" height="4.5" rx="2.25" fill="#FFFFFF"/>'
        '<rect x="36" y="26.5" width="10" height="4.5" rx="2.25" fill="rgba(255,255,255,.45)"/>'
        '<rect x="18" y="35" width="22" height="3.4" rx="1.7" fill="rgba(255,255,255,.6)"/>'
        "</g></svg>"
    )
    manifest = {
        "fill": {"solid": hex_to_srgb(base)},
        "groups": [
            {
                "name": "Ambient Background",
                "layers": [{"name": "ambient", "image-name": "background.svg"}],
                "shadow": {"kind": "none", "opacity": 0.0},
                "specular": False,
            },
            {
                "name": "Glass Capsule",
                "layers": [{"name": "capsule", "image-name": "capsule.svg"}],
                "shadow": {"kind": "neutral", "opacity": 0.35},
                "specular": True,
                "translucency": {"enabled": True, "value": 0.65},
            },
            {
                "name": "Lyrics",
                "layers": [{"name": "lyrics", "image-name": "lyrics.svg"}],
                "shadow": {"kind": "neutral", "opacity": 0.25},
                "specular": True,
            },
        ],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    return manifest, {
        "background.svg": bg_svg,
        "capsule.svg": capsule_svg,
        "lyrics.svg": lyrics_svg,
    }


def build_liquid_glass_k3(color_key: str) -> tuple[dict, dict[str, str]]:
    base, _, _, _ = AMBIENT_PALETTES[color_key]
    c1, c2 = K3_DARK_SWEEP[color_key]
    defs, bg = ambient_defs("bg_", color_key)
    bg_svg = f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg"><defs>{defs}</defs><g transform="scale(16)">{bg}</g></svg>'
    k_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        "<defs>"
        '<mask id="km" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
        '<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
        'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
        '<linearGradient id="kg" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
        '<stop offset="0" stop-color="#fff"/><stop offset="0.54" stop-color="#fff"/>'
        '<stop offset="0.62" stop-color="rgba(255,255,255,.36)"/>'
        '<stop offset="1" stop-color="rgba(255,255,255,.36)"/></linearGradient>'
        "</defs>"
        '<g transform="scale(16)"><rect width="64" height="64" fill="url(#kg)" mask="url(#km)"/></g>'
        "</svg>"
    )
    k_dark_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        "<defs>"
        '<mask id="kdm" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
        '<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
        'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
        '<linearGradient id="kdg" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="{c1}"/><stop offset="0.58" stop-color="{c2}"/>'
        '<stop offset="0.66" stop-color="rgba(255,255,255,.24)"/>'
        '<stop offset="1" stop-color="rgba(255,255,255,.24)"/></linearGradient>'
        "</defs>"
        '<g transform="scale(16)"><rect width="64" height="64" fill="url(#kdg)" mask="url(#kdm)"/></g>'
        "</svg>"
    )
    manifest = {
        "fill-specializations": [
            {"value": {"solid": hex_to_srgb(base)}},
            {"appearance": "dark", "value": {"solid": hex_to_srgb("#0A0A10")}},
        ],
        "groups": [
            {
                "name": "Ambient Background",
                "layers": [{"name": "ambient", "image-name": "background.svg"}],
                "shadow": {"kind": "none", "opacity": 0.0},
                "specular": False,
            },
            {
                "name": "K Sweep Mark",
                "layers": [{"name": "k-mark", "image-name": "k_mark.svg"}],
                "shadow": {"kind": "neutral", "opacity": 0.4},
                "specular": True,
                "translucency": {"enabled": True, "value": 0.4},
            },
        ],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    return manifest, {
        "background.svg": bg_svg,
        "k_mark.svg": k_svg,
        "k_mark_dark.svg": k_dark_svg,
    }


def build_liquid_glass_current(color_key: str) -> tuple[dict, dict[str, str]]:
    bg1, bg2, dbg1, dbg2, ink, accent = CURRENT_PALETTES[color_key]
    lines_note_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f'<rect x="92" y="202" width="840" height="130" rx="65" fill="{ink}"/>'
        f'<rect x="92" y="692" width="840" height="130" rx="65" fill="{ink}"/>'
        f'<g fill="{ink}">'
        '<ellipse cx="758" cy="582" rx="66" ry="53" transform="rotate(-24 758 582)"/>'
        '<rect x="798" y="346" width="26" height="236" rx="13"/>'
        '<path d="M798 360 C798 346 818 342 824 352 '
        "C840 378 880 390 906 420 C926 444 922 478 896 496 "
        'C902 468 892 448 866 436 C848 428 830 426 824 426 Z"/>'
        "</g></svg>"
    )
    active_line_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f'<rect x="92" y="447" width="572" height="130" rx="65" fill="{accent}"/>'
        "</svg>"
    )
    manifest = {
        "fill-specializations": [
            {"value": {"linear-gradient": [hex_to_srgb(bg1), hex_to_srgb(bg2)]}},
            {
                "appearance": "dark",
                "value": {"linear-gradient": [hex_to_srgb(dbg1), hex_to_srgb(dbg2)]},
            },
        ],
        "groups": [
            {
                "name": "Lyrics & Note",
                "layers": [{"name": "lines-and-note", "image-name": "lines_and_note.svg"}],
                "shadow": {"kind": "neutral", "opacity": 0.3},
                "specular": True,
                "translucency": {"enabled": True, "value": 0.35},
            },
            {
                "name": "Active Line",
                "layers": [{"name": "active-line", "image-name": "active_line.svg"}],
                "shadow": {"kind": "layer-color", "opacity": 0.45},
                "specular": True,
                "translucency": {"enabled": True, "value": 0.45},
            },
        ],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    return manifest, {
        "lines_and_note.svg": lines_note_svg,
        "active_line.svg": active_line_svg,
    }


def build_liquid_glass_disc(color_key: str, *, style_key: str) -> tuple[dict, dict[str, str]]:
    """Separated transparent SVG layers for iOS 26 Icon Composer (.icon) bundles."""
    light_bg, dark_bg, _, _, solid, _ = YTM_PALETTES[color_key]
    if style_key == "ytm_ios":
        disc_cutout_svg = svg_ytm_ios_cutout(color_key, uid="lg_")
        if color_key == "mono":
            dark_top = hex_to_srgb(YTM_IOS_MONO_DARK_TOP)
            dark_bot = hex_to_srgb(YTM_IOS_MONO_DARK_BOT)
        else:
            dark_top = hex_to_srgb(solid)
            dark_bot = hex_to_srgb(scale_hex_rgb(solid, YTM_IOS_DARK_DEPTH_FACTOR))
        manifest = {
            "fill-specializations": [
                {"value": "system-light"},
                {"appearance": "dark", "value": "system-dark"},
            ],
            "groups": [
                {
                    "name": "Disc Cutout",
                    "blur-material": 0.15,
                    "lighting": "individual",
                    "layers": [
                        {
                            "name": "disc",
                            "image-name": "disc.svg",
                            "glass": True,
                            "fill-specializations": [
                                {"value": {"solid": hex_to_srgb(solid)}},
                                {
                                    "appearance": "dark",
                                    "value": {"linear-gradient": [dark_top, dark_bot]},
                                },
                                {
                                    "appearance": "tinted",
                                    "value": {"solid": "extended-gray:1.00000,1.00000"},
                                },
                            ],
                        }
                    ],
                    "shadow-specializations": [
                        {"value": {"kind": "layer-color", "opacity": 0.55}},
                        {
                            "appearance": "dark",
                            "value": {"kind": "neutral", "opacity": 0.65},
                        },
                        {
                            "appearance": "tinted",
                            "value": {"kind": "neutral", "opacity": 0.35},
                        },
                    ],
                    "specular": True,
                    "translucency-specializations": [
                        {"value": {"enabled": True, "value": 0.5}},
                        {
                            "appearance": "dark",
                            "value": {"enabled": True, "value": 0.4},
                        },
                        {
                            "appearance": "tinted",
                            "value": {"enabled": True, "value": 0.35},
                        },
                    ],
                },
            ],
            "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
        }
        return manifest, {"disc.svg": disc_cutout_svg}

    if style_key == "ytm_flat":
        disc_cutout_svg = svg_ytm_flat_cutout(color_key, uid="lg_")
        manifest = {
            "fill-specializations": [
                {"value": {"solid": hex_to_srgb(light_bg)}},
                {"appearance": "dark", "value": {"solid": hex_to_srgb(dark_bg)}},
            ],
            "groups": [
                {
                    "name": "Disc Cutout",
                    "layers": [{"name": "disc", "image-name": "disc.svg"}],
                    "shadow": {"kind": "layer-color", "opacity": 0.35},
                    "specular": False,
                    "translucency": {"enabled": False, "value": 0.45},
                },
            ],
            "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
        }
        return manifest, {"disc.svg": disc_cutout_svg}

    # ytm (Candy) — glossy Candy sheen/bevel + true cutout mask on system light/dark
    disc_cutout_svg = svg_ytm_cutout(color_key, uid="lg_")
    manifest = {
        "fill-specializations": [
            {"value": "system-light"},
            {"appearance": "dark", "value": "system-dark"},
        ],
        "groups": [
            {
                "name": "Disc Cutout",
                "lighting": "individual",
                "layers": [
                    {
                        "name": "disc",
                        "image-name": "disc.svg",
                        "glass": True,
                    }
                ],
                "shadow-specializations": [
                    {"value": {"kind": "layer-color", "opacity": 0.4}},
                    {
                        "appearance": "dark",
                        "value": {"kind": "neutral", "opacity": 0.55},
                    },
                    {
                        "appearance": "tinted",
                        "value": {"kind": "neutral", "opacity": 0.35},
                    },
                ],
                "specular": True,
                "translucency": {"enabled": True, "value": 0.45},
            },
        ],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    return manifest, {"disc.svg": disc_cutout_svg}


# Canonical 6-style registry:
# (style_key, display_label, light_svg_fn, dark_svg_fn, tinted_svg_fn, liquid_glass_fn)
STYLES = [
    (
        "ytm",
        "Candy",
        svg_ytm,
        svg_ytm_dark,
        svg_ytm_tinted,
        lambda c: build_liquid_glass_disc(c, style_key="ytm"),
    ),
    (
        "ytm_ios",
        "Music (iOS style)",
        svg_ytm_ios,
        svg_ytm_ios_dark,
        svg_ytm_ios_tinted,
        lambda c: build_liquid_glass_disc(c, style_key="ytm_ios"),
    ),
    (
        "ytm_flat",
        "Music (Android style)",
        svg_ytm_flat,
        svg_ytm_flat_dark,
        svg_ytm_flat_tinted,
        lambda c: build_liquid_glass_disc(c, style_key="ytm_flat"),
    ),
    (
        "current",
        "Classic (note line)",
        svg_current,
        svg_current_dark,
        svg_current_tinted,
        build_liquid_glass_current,
    ),
    (
        "a",
        "Glass and lyrics",
        svg_a,
        lambda c, uid="ad": svg_a(c, uid=uid, dark=True),
        svg_a_tinted,
        build_liquid_glass_a,
    ),
    (
        "k3",
        "Ambient K",
        svg_k3,
        svg_k3_dark,
        svg_k3_tinted,
        build_liquid_glass_k3,
    ),
]


def generate_svgs_and_bundles() -> tuple[int, int]:
    svg_count = 0
    bundle_count = 0
    for style_key, _, light_fn, _, _, lg_fn in STYLES:
        style_dir = SVG_DIR / style_key
        style_dir.mkdir(parents=True, exist_ok=True)
        for idx, (color_key, _) in enumerate(COLORS):
            uid = f"{style_key}_{idx}_"
            raw_svg = light_fn(color_key, uid=uid)
            (style_dir / f"{color_key}.svg").write_text(
                raw_svg + "\n", encoding="utf-8", newline="\n"
            )
            svg_count += 1

            bundle_dir = ICON_DIR / f"kotone_{style_key}_{color_key}.icon"
            assets_dir = bundle_dir / "Assets"
            assets_dir.mkdir(parents=True, exist_ok=True)
            # Clean stale asset files from older bundle layouts
            manifest, assets = lg_fn(color_key)
            for existing in assets_dir.glob("*.svg"):
                if existing.name not in assets:
                    existing.unlink()
            (bundle_dir / "icon.json").write_text(
                json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
                encoding="utf-8",
                newline="\n",
            )
            for fname, content in assets.items():
                (assets_dir / fname).write_text(
                    content + "\n", encoding="utf-8", newline="\n"
                )
            bundle_count += 1
    return svg_count, bundle_count


def main() -> None:
    svg_count, bundle_count = generate_svgs_and_bundles()
    print(f"generated {svg_count} flat svgs and {bundle_count} Liquid Glass .icon bundles in {OUT}")


if __name__ == "__main__":
    main()
