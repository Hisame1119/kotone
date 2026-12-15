#!/usr/bin/env python3
"""Kotone アプリアイコン 4デザイン × 7色（計28種）の生成スクリプト。

使い方:
    python tool/icon_variants/generate_variants.py

出力:
    1. フラット正方形 SVG（Android / Web / 従来 iOS PNG 変換用）
       tool/icon_variants/svg/<style>/<color>.svg
    2. iOS 26 Liquid Glass 対応 .icon バンドル（Icon Composer / Xcode 26 準拠）
       tool/icon_variants/liquid_glass/kotone_<style>_<color>.icon/
         ├── icon.json
         └── Assets/*.svg  (背景・前景を分離した透過レイヤー SVG)
    3. 一覧プレビュー HTML
       tool/icon_variants/index.html
"""
import json
import pathlib

OUT = pathlib.Path(__file__).resolve().parent
SVG_DIR = OUT / "svg"
ICON_DIR = OUT / "liquid_glass"

COLORS = [
    ("rose", "ローズ (標準)"),
    ("sunset", "サンセット"),
    ("amber", "アンバー"),
    ("emerald", "エメラルド"),
    ("ocean", "オーシャン"),
    ("violet", "バイオレット"),
    ("mono", "モノクロ"),
]

# A / K-3 用のアンビエント背景パレット: (base, top_left, top_right, bottom)
AMBIENT_PALETTES = {
    "rose": ("#1A1030", "#3BC9DB", "#7C5CFF", "#FF4F74"),
    "sunset": ("#26110D", "#FFD166", "#FF7B54", "#FF3D68"),
    "amber": ("#231A09", "#FFF07C", "#FFB703", "#FB8500"),
    "emerald": ("#0B221E", "#72EFDD", "#2EC4B6", "#06D6A0"),
    "ocean": ("#0B162C", "#64DFDF", "#4EA8DE", "#4361EE"),
    "violet": ("#190E2E", "#E0AAFF", "#9D4EDD", "#5A189A"),
    "mono": ("#0D0D12", "#6C7086", "#313244", "#45475A"),
}

# 現行アイコン用パレット: (bg_tl, bg_br, dark_bg_tl, dark_bg_br, ink, active_bar)
CURRENT_PALETTES = {
    "rose": ("#E3C0CE", "#BEBFE0", "#2A1B27", "#1C1B2E", "#332A43", "#FF4B6E"),
    "sunset": ("#FCE1C8", "#F9C0B5", "#2E1C16", "#261414", "#47281F", "#FF6B35"),
    "amber": ("#FAF0C5", "#F5D2A4", "#2B2210", "#24190C", "#453414", "#F59E0B"),
    "emerald": ("#C8F2E2", "#B5DDF0", "#102823", "#11212B", "#1B3B36", "#10B981"),
    "ocean": ("#CBE4FA", "#BFC8F5", "#111F33", "#151930", "#1E2F4D", "#2563EB"),
    "violet": ("#E5D1FA", "#C4C6F7", "#211533", "#181830", "#2F224A", "#8B5CF6"),
    "mono": ("#23232A", "#0E0E13", "#18181E", "#0A0A0E", "#8E8E9A", "#FFFFFF"),
}

# YouTube Music 風アイコン用パレット: (light_bg, dark_bg, disc_top, disc_bottom, glow_color, fg)
YTM_PALETTES = {
    "rose": ("#FFFFFF", "#141418", "#FF0033", "#FF4265", "#FF1A47", "#FFFFFF"),
    "sunset": ("#FFFFFF", "#141418", "#FF4D00", "#FF8A4C", "#FF5E1A", "#FFFFFF"),
    "amber": ("#FFFFFF", "#141418", "#F58A00", "#FFC43D", "#F59E0B", "#FFFFFF"),
    "emerald": ("#FFFFFF", "#141418", "#00A86B", "#34D399", "#10B981", "#FFFFFF"),
    "ocean": ("#FFFFFF", "#141418", "#1D4ED8", "#38BDF8", "#2563EB", "#FFFFFF"),
    "violet": ("#FFFFFF", "#141418", "#7C3AED", "#C084FC", "#8B5CF6", "#FFFFFF"),
    "mono": ("#FFFFFF", "#141418", "#111116", "#3A3A46", "#18181D", "#FFFFFF"),
}


def hex_to_srgb(h: str, alpha: float = 1.0) -> str:
    h = h.lstrip("#")
    r = int(h[0:2], 16) / 255.0
    g = int(h[2:4], 16) / 255.0
    b = int(h[4:6], 16) / 255.0
    return f"srgb:{r:.5f},{g:.5f},{b:.5f},{alpha:.5f}"


def ambient_defs(uid: str, color_key: str) -> tuple[str, str]:
    base, c1, c2, c3 = AMBIENT_PALETTES[color_key]
    defs = (
        f'<radialGradient id="{uid}a" cx="22%" cy="18%" r="75%">'
        f'<stop offset="0" stop-color="{c1}"/><stop offset="1" stop-color="{c1}" stop-opacity="0"/>'
        f'</radialGradient>'
        f'<radialGradient id="{uid}b" cx="85%" cy="30%" r="70%">'
        f'<stop offset="0" stop-color="{c2}"/><stop offset="1" stop-color="{c2}" stop-opacity="0"/>'
        f'</radialGradient>'
        f'<radialGradient id="{uid}c" cx="55%" cy="95%" r="80%">'
        f'<stop offset="0" stop-color="{c3}"/><stop offset="1" stop-color="{c3}" stop-opacity="0"/>'
        f'</radialGradient>'
    )
    bg = (
        f'<rect width="64" height="64" fill="{base}"/>'
        f'<rect width="64" height="64" fill="url(#{uid}a)"/>'
        f'<rect width="64" height="64" fill="url(#{uid}b)"/>'
        f'<rect width="64" height="64" fill="url(#{uid}c)"/>'
    )
    return defs, bg


# --- フラット正方形 SVG 生成 ---

def svg_a(color_key: str, uid: str = "a") -> str:
    defs, bg = ambient_defs(uid, color_key)
    body = (
        f'<defs>{defs}</defs>'
        f'<g transform="scale(16)">'
        f'{bg}'
        f'<rect x="10" y="18" width="44" height="28" rx="14" '
        f'fill="rgba(255,255,255,.2)" stroke="rgba(255,255,255,.6)" stroke-width="1.2"/>'
        f'<rect x="18" y="26.5" width="17" height="4.5" rx="2.25" fill="#fff"/>'
        f'<rect x="36" y="26.5" width="10" height="4.5" rx="2.25" fill="rgba(255,255,255,.42)"/>'
        f'<rect x="18" y="35" width="22" height="3.4" rx="1.7" fill="rgba(255,255,255,.55)"/>'
        f'</g>'
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


# K-3 ダークモード（黒地＋テーマカラーの K スイープ）用グラデーション: (start, end)
K3_DARK_SWEEP = {
    "rose": ("#FF4F74", "#7C5CFF"),      # 元の K-2 準拠
    "sunset": ("#FFD166", "#FF3D68"),
    "amber": ("#FFF07C", "#FB8500"),
    "emerald": ("#72EFDD", "#06D6A0"),
    "ocean": ("#64DFDF", "#4361EE"),
    "violet": ("#E0AAFF", "#8B5CF6"),
    "mono": ("#FFFFFF", "#9CA3AF"),
}


def svg_k3_dark(color_key: str, uid: str = "kd") -> str:
    """案 K-3 ダークモード: 黒地 (#0A0A10) + テーマカラーで左から塗られる K（元の K-2 方向）。"""
    c1, c2 = K3_DARK_SWEEP[color_key]
    body = (
        f'<defs>'
        f'<mask id="{uid}m" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
        f'<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
        f'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
        f'<linearGradient id="{uid}g" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="{c1}"/><stop offset="0.58" stop-color="{c2}"/>'
        f'<stop offset="0.66" stop-color="rgba(255,255,255,.24)"/>'
        f'<stop offset="1" stop-color="rgba(255,255,255,.24)"/></linearGradient>'
        f'</defs>'
        f'<g transform="scale(16)">'
        f'<rect width="64" height="64" fill="#0A0A10"/>'
        f'<rect width="64" height="64" fill="url(#{uid}g)" mask="url(#{uid}m)"/>'
        f'</g>'
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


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
        f'<defs>{defs}{extra_defs}</defs>'
        f'<g transform="scale(16)">'
        f'{bg}'
        f'<rect width="64" height="64" fill="url(#{uid}g)" mask="url(#{uid}m)"/>'
        f'</g>'
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


def svg_current(color_key: str, uid: str = "c") -> str:
    bg1, bg2, _, _, ink, accent = CURRENT_PALETTES[color_key]
    body = (
        f'<defs>'
        f'<linearGradient id="{uid}bg" x1="0" y1="0" x2="1" y2="1">'
        f'<stop offset="0" stop-color="{bg1}"/><stop offset="1" stop-color="{bg2}"/>'
        f'</linearGradient>'
        f'</defs>'
        f'<rect width="1024" height="1024" fill="url(#{uid}bg)"/>'
        f'<rect x="92" y="202" width="840" height="130" rx="65" fill="{ink}"/>'
        f'<rect x="92" y="447" width="572" height="130" rx="65" fill="{accent}"/>'
        f'<rect x="92" y="692" width="840" height="130" rx="65" fill="{ink}"/>'
        f'<g fill="{ink}">'
        f'<ellipse cx="758" cy="582" rx="66" ry="53" transform="rotate(-24 758 582)"/>'
        f'<rect x="798" y="346" width="26" height="236" rx="13"/>'
        f'<path d="M798 360 C798 346 818 342 824 352 '
        f'C840 378 880 390 906 420 C926 444 922 478 896 496 '
        f'C902 468 892 448 866 436 C848 428 830 426 824 426 Z"/>'
        f'</g>'
    )
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{body}</svg>'


def _ytm_disc_svg_inner(
    uid: str,
    bg: str,
    c_top: str,
    c_bot: str,
    glow: str,
    fg: str,
    tri_fill: str = "#FFFFFF",
    tri_stroke: str = "rgba(255,255,255,.95)",
) -> str:
    """添付の公式 Liquid Glass 版 YouTube Music アイコンの特徴を再現した SVG 中身。
    - 外円（Disc）: 直径約 78%、縦グラデ、カラーグロウ、外周の立体ガラスベベル＆リム光沢
    - 内円（Inner Ring）: ドーナツ型の立体ガラスリング（外ふち・内ふちのハイライト＆シェード＋影）
    - 再生三角: わずかに浮いた立体ガラス三角（ハイライトふち＋影）
    """
    return (
        f'<defs>'
        f'<linearGradient id="{uid}dg" x1="0.35" y1="0" x2="0.65" y2="1">'
        f'<stop offset="0" stop-color="{c_top}"/><stop offset="1" stop-color="{c_bot}"/>'
        f'</linearGradient>'
        f'<radialGradient id="{uid}gl" cx="50%" cy="52%" r="50%">'
        f'<stop offset="68%" stop-color="{glow}" stop-opacity=".38"/>'
        f'<stop offset="86%" stop-color="{glow}" stop-opacity=".14"/>'
        f'<stop offset="100%" stop-color="{glow}" stop-opacity="0"/>'
        f'</radialGradient>'
        # 外円の立体ベベル用リムグラデーション
        f'<linearGradient id="{uid}orim" x1="0.18" y1="0" x2="0.82" y2="1">'
        f'<stop offset="0" stop-color="#FFFFFF" stop-opacity=".78"/>'
        f'<stop offset="0.30" stop-color="#FFFFFF" stop-opacity=".22"/>'
        f'<stop offset="0.68" stop-color="#FFFFFF" stop-opacity=".08"/>'
        f'<stop offset="1" stop-color="#FFFFFF" stop-opacity=".55"/>'
        f'</linearGradient>'
        f'<radialGradient id="{uid}oshade" cx="50%" cy="50%" r="50%">'
        f'<stop offset="84%" stop-color="#000000" stop-opacity="0"/>'
        f'<stop offset="96%" stop-color="#000000" stop-opacity=".14"/>'
        f'<stop offset="100%" stop-color="#000000" stop-opacity=".24"/>'
        f'</radialGradient>'
        f'<radialGradient id="{uid}sheen" cx="34%" cy="20%" r="62%">'
        f'<stop offset="0" stop-color="#FFFFFF" stop-opacity=".24"/>'
        f'<stop offset="0.55" stop-color="#FFFFFF" stop-opacity="0"/>'
        f'</radialGradient>'
        # 内円リングの立体ベベル（外ふち・内ふち）
        f'<linearGradient id="{uid}rbody" x1="0.2" y1="0" x2="0.8" y2="1">'
        f'<stop offset="0" stop-color="{fg}" stop-opacity=".92"/>'
        f'<stop offset="0.5" stop-color="{fg}" stop-opacity=".72"/>'
        f'<stop offset="1" stop-color="{fg}" stop-opacity=".88"/>'
        f'</linearGradient>'
        f'<linearGradient id="{uid}rhi" x1="0.15" y1="0" x2="0.85" y2="1">'
        f'<stop offset="0" stop-color="#FFFFFF" stop-opacity=".98"/>'
        f'<stop offset="0.45" stop-color="#FFFFFF" stop-opacity=".25"/>'
        f'<stop offset="0.75" stop-color="#000000" stop-opacity=".18"/>'
        f'<stop offset="1" stop-color="#FFFFFF" stop-opacity=".65"/>'
        f'</linearGradient>'
        f'<linearGradient id="{uid}rin" x1="0.15" y1="0" x2="0.85" y2="1">'
        f'<stop offset="0" stop-color="#000000" stop-opacity=".20"/>'
        f'<stop offset="0.45" stop-color="#FFFFFF" stop-opacity=".15"/>'
        f'<stop offset="1" stop-color="#FFFFFF" stop-opacity=".85"/>'
        f'</linearGradient>'
        # 再生三角の立体グラデ
        f'<linearGradient id="{uid}tri" x1="0.2" y1="0" x2="0.8" y2="1">'
        f'<stop offset="0" stop-color="{tri_fill}" stop-opacity=".98"/>'
        f'<stop offset="1" stop-color="{tri_fill}" stop-opacity=".84"/>'
        f'</linearGradient>'
        f'<filter id="{uid}sh" x="-25%" y="-25%" width="150%" height="150%">'
        f'<feDropShadow dx="0" dy="2.6" stdDeviation="3.4" flood-color="#000000" flood-opacity=".28"/>'
        f'</filter>'
        f'</defs>'
        f'<rect width="1024" height="1024" fill="{bg}"/>'
        f'<circle cx="512" cy="524" r="466" fill="url(#{uid}gl)"/>'
        # メインディスク（176 * 4.55 = 800.8px, offset = 111.6）
        f'<g transform="translate(111.6 111.6) scale(4.55)">'
        # 1. 外円（Disc）本体＋立体ふち
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}dg)"/>'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}sheen)"/>'
        f'<circle cx="88" cy="88" r="88" fill="url(#{uid}oshade)"/>'
        f'<circle cx="88" cy="88" r="85.2" fill="none" stroke="url(#{uid}orim)" stroke-width="4.4"/>'
        f'<circle cx="88" cy="88" r="87.3" fill="none" stroke="rgba(0,0,0,.16)" stroke-width="1.3"/>'
        # 2. 内円（Inner Ring）本体＋外ふち・内ふちの立体ベベル
        f'<g filter="url(#{uid}sh)">'
        f'<circle cx="88" cy="88" r="44.5" fill="none" stroke="url(#{uid}rbody)" stroke-width="6.4"/>'
        f'<circle cx="88" cy="88" r="47.4" fill="none" stroke="url(#{uid}rhi)" stroke-width="1.35"/>'
        f'<circle cx="88" cy="88" r="41.6" fill="none" stroke="url(#{uid}rin)" stroke-width="1.25"/>'
        f'</g>'
        # 3. 再生三角（立体ふち＋影）
        f'<g filter="url(#{uid}sh)">'
        f'<polygon fill="url(#{uid}tri)" stroke="{tri_stroke}" stroke-width="1.4" '
        f'stroke-linejoin="round" points="72,111 112,88 72,65"/>'
        f'</g>'
        f'</g>'
    )


def svg_ytm(color_key: str, uid: str = "y") -> str:
    bg, _, c_top, c_bot, glow, fg = YTM_PALETTES[color_key]
    return f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">{_ytm_disc_svg_inner(uid, bg, c_top, c_bot, glow, fg)}</svg>'


# --- iOS 26 Liquid Glass (.icon バンドル) 生成 ---

def build_liquid_glass_a(color_key: str) -> tuple[dict, dict[str, str]]:
    base, _, _, _ = AMBIENT_PALETTES[color_key]
    defs, bg = ambient_defs("bg_", color_key)
    bg_svg = f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg"><defs>{defs}</defs><g transform="scale(16)">{bg}</g></svg>'
    capsule_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<g transform="scale(16)">'
        '<rect x="10" y="18" width="44" height="28" rx="14" fill="rgba(255,255,255,.26)" '
        'stroke="rgba(255,255,255,.7)" stroke-width="1.2"/>'
        '</g></svg>'
    )
    lyrics_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<g transform="scale(16)">'
        '<rect x="18" y="26.5" width="17" height="4.5" rx="2.25" fill="#FFFFFF"/>'
        '<rect x="36" y="26.5" width="10" height="4.5" rx="2.25" fill="rgba(255,255,255,.45)"/>'
        '<rect x="18" y="35" width="22" height="3.4" rx="1.7" fill="rgba(255,255,255,.6)"/>'
        '</g></svg>'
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
        '<defs>'
        '<mask id="km" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
        '<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
        'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
        '<linearGradient id="kg" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
        '<stop offset="0" stop-color="#fff"/><stop offset="0.54" stop-color="#fff"/>'
        '<stop offset="0.62" stop-color="rgba(255,255,255,.36)"/>'
        '<stop offset="1" stop-color="rgba(255,255,255,.36)"/></linearGradient>'
        '</defs>'
        '<g transform="scale(16)"><rect width="64" height="64" fill="url(#kg)" mask="url(#km)"/></g>'
        '</svg>'
    )
    k_dark_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<defs>'
        '<mask id="kdm" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
        '<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
        'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
        '<linearGradient id="kdg" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
        f'<stop offset="0" stop-color="{c1}"/><stop offset="0.58" stop-color="{c2}"/>'
        '<stop offset="0.66" stop-color="rgba(255,255,255,.24)"/>'
        '<stop offset="1" stop-color="rgba(255,255,255,.24)"/></linearGradient>'
        '</defs>'
        '<g transform="scale(16)"><rect width="64" height="64" fill="url(#kdg)" mask="url(#kdm)"/></g>'
        '</svg>'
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
        'C840 378 880 390 906 420 C926 444 922 478 896 496 '
        'C902 468 892 448 866 436 C848 428 830 426 824 426 Z"/>'
        '</g></svg>'
    )
    active_line_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        f'<rect x="92" y="447" width="572" height="130" rx="65" fill="{accent}"/>'
        '</svg>'
    )
    # ダークモード時は上下行・音符を明るく視認できるように別レイヤーも用意可能だが、
    # fill-specializations で背景グラデーションをダーク対応させ、前景にガラス光沢を付与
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


def build_liquid_glass_ytm(color_key: str) -> tuple[dict, dict[str, str]]:
    """外円・内円リング・再生三角を3つの独立した Liquid Glass グループに分離。
    内円リングは外径 47.7 / 内径 41.3 のドーナツ面パスにして、OS が外ふち・内ふち両方に
    立体ベベルを掛けられるようにする。
    """
    light_bg, dark_bg, c_top, c_bot, _, fg = YTM_PALETTES[color_key]
    circle_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<defs><linearGradient id="dg" x1="0.35" y1="0" x2="0.65" y2="1">'
        f'<stop offset="0" stop-color="{c_top}"/><stop offset="1" stop-color="{c_bot}"/>'
        '</linearGradient></defs>'
        '<g transform="translate(111.6 111.6) scale(4.55)">'
        '<circle fill="url(#dg)" cx="88" cy="88" r="88"/>'
        '</g></svg>'
    )
    ring_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<g transform="translate(111.6 111.6) scale(4.55)">'
        f'<path fill="{fg}" fill-rule="evenodd" '
        'd="M88,40.3 A47.7,47.7 0 1,0 88,135.7 A47.7,47.7 0 1,0 88,40.3 Z '
        'M88,46.7 A41.3,41.3 0 1,1 88,129.3 A41.3,41.3 0 1,1 88,46.7 Z"/>'
        '</g></svg>'
    )
    triangle_svg = (
        '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
        '<g transform="translate(111.6 111.6) scale(4.55)">'
        f'<polygon fill="{fg}" points="72,111 112,88 72,65"/>'
        '</g></svg>'
    )
    manifest = {
        "fill-specializations": [
            {"value": {"solid": hex_to_srgb(light_bg)}},
            {"appearance": "dark", "value": {"solid": hex_to_srgb(dark_bg)}},
        ],
        "groups": [
            {
                "name": "Outer Disc",
                "layers": [{"name": "circle", "image-name": "circle.svg"}],
                "shadow": {"kind": "layer-color", "opacity": 0.45},
                "specular": True,
                "translucency": {"enabled": True, "value": 0.55},
            },
            {
                "name": "Inner Ring",
                "layers": [{"name": "ring", "image-name": "ring.svg"}],
                "shadow": {"kind": "neutral", "opacity": 0.35},
                "specular": True,
                "translucency": {"enabled": True, "value": 0.5},
            },
            {
                "name": "Play Triangle",
                "layers": [{"name": "triangle", "image-name": "triangle.svg"}],
                "shadow": {"kind": "neutral", "opacity": 0.35},
                "specular": True,
                "translucency": {"enabled": True, "value": 0.35},
            },
        ],
        "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
    }
    return manifest, {
        "circle.svg": circle_svg,
        "ring.svg": ring_svg,
        "triangle.svg": triangle_svg,
    }


STYLES = [
    ("a", "案 A（ガラスと歌詞）", svg_a, build_liquid_glass_a),
    ("k3", "案 K-3（アンビエント K）", svg_k3, build_liquid_glass_k3),
    ("current", "現行アイコン", svg_current, build_liquid_glass_current),
    ("ytm", "YouTube Music 風", svg_ytm, build_liquid_glass_ytm),
]


def main() -> None:
    rows_html = []
    svg_count = 0
    bundle_count = 0

    for style_key, style_label, flat_fn, lg_fn in STYLES:
        style_dir = SVG_DIR / style_key
        style_dir.mkdir(parents=True, exist_ok=True)
        cells = []
        for idx, (color_key, color_label) in enumerate(COLORS):
            uid = f"{style_key}_{idx}_"
            raw_svg = flat_fn(color_key, uid=uid)
            (style_dir / f"{color_key}.svg").write_text(raw_svg + "\n", encoding="utf-8", newline="\n")
            svg_count += 1

            # Liquid Glass .icon バンドルを出力
            bundle_dir = ICON_DIR / f"kotone_{style_key}_{color_key}.icon"
            assets_dir = bundle_dir / "Assets"
            assets_dir.mkdir(parents=True, exist_ok=True)
            manifest, assets = lg_fn(color_key)
            (bundle_dir / "icon.json").write_text(
                json.dumps(manifest, indent=2, ensure_ascii=False) + "\n",
                encoding="utf-8",
                newline="\n",
            )
            for fname, content in assets.items():
                (assets_dir / fname).write_text(content + "\n", encoding="utf-8", newline="\n")
            bundle_count += 1

            cells.append(
                f'<div class="cell">'
                f'<div class="ic">{raw_svg}</div>'
                f'<div class="lbl">{color_label}</div>'
                f'</div>'
            )
        rows_html.append(
            f'<section class="group">'
            f'<h2>{style_label}</h2>'
            f'<div class="grid">{"".join(cells)}</div>'
            f'</section>'
        )

    html = (
        '<!doctype html><html lang="ja"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width,initial-scale=1">'
        '<title>Kotone アイコン 4種 × 7色 バリエーション</title>'
        '<style>'
        'body{margin:0;font-family:var(--font-sans,system-ui,-apple-system,"Hiragino Sans","Noto Sans JP",sans-serif);color:var(--foreground,#1f2328)}'
        '.wrap{display:flex;flex-direction:column;gap:18px}'
        '.group{background:var(--card,#f6f8fa);border:1px solid var(--border,rgba(128,128,128,.22));border-radius:var(--radius,14px);padding:16px}'
        'h2{margin:0 0 12px;font-size:14px;font-weight:600;letter-spacing:.01em}'
        '.grid{display:grid;grid-template-columns:repeat(7,minmax(0,1fr));gap:10px}'
        '.cell{display:flex;flex-direction:column;align-items:center;gap:6px}'
        '.ic{width:100%;aspect-ratio:1/1;border-radius:22.5%;overflow:hidden;box-shadow:0 3px 10px rgba(0,0,0,.16);border:1px solid rgba(128,128,128,.16)}'
        '.ic svg{display:block;width:100%;height:100%}'
        '.lbl{font-size:11px;color:var(--muted-foreground,#666);text-align:center;line-height:1.25}'
        '@media (max-width:520px){.grid{grid-template-columns:repeat(4,minmax(0,1fr))}}'
        '</style></head><body><div class="wrap">'
        + "".join(rows_html)
        + '</div></body></html>'
    )
    (OUT / "index.html").write_text(html, encoding="utf-8", newline="\n")
    print(f"generated {svg_count} flat svgs and {bundle_count} Liquid Glass .icon bundles in {OUT}")


def build_web_preview() -> str:
    """kotone.hisameria.com/proposals/icons-variants.html 用のインタラクティブプレビュー HTML を生成。"""
    sections = []
    for style_key, style_label, flat_fn, lg_fn in STYLES:
        cards = []
        for idx, (color_key, color_label) in enumerate(COLORS):
            uid = f"w_{style_key}_{idx}_"
            flat_svg = flat_fn(color_key, uid=uid)
            # ダークモード用の再現 SVG（背景のみダーク化＋ガラス光沢をCSSで付与）
            if style_key == "current":
                _, _, dbg1, dbg2, ink, accent = CURRENT_PALETTES[color_key]
                dark_ink = "#E6E4F0" if color_key != "mono" else "#8E8E9A"
                dark_svg = (
                    f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
                    f'<defs><linearGradient id="{uid}dbg" x1="0" y1="0" x2="1" y2="1">'
                    f'<stop offset="0" stop-color="{dbg1}"/><stop offset="1" stop-color="{dbg2}"/>'
                    f'</linearGradient></defs>'
                    f'<rect width="1024" height="1024" fill="url(#{uid}dbg)"/>'
                    f'<rect x="92" y="202" width="840" height="130" rx="65" fill="{dark_ink}"/>'
                    f'<rect x="92" y="447" width="572" height="130" rx="65" fill="{accent}"/>'
                    f'<rect x="92" y="692" width="840" height="130" rx="65" fill="{dark_ink}"/>'
                    f'<g fill="{dark_ink}">'
                    f'<ellipse cx="758" cy="582" rx="66" ry="53" transform="rotate(-24 758 582)"/>'
                    f'<rect x="798" y="346" width="26" height="236" rx="13"/>'
                    f'<path d="M798 360 C798 346 818 342 824 352 C840 378 880 390 906 420 '
                    f'C926 444 922 478 896 496 C902 468 892 448 866 436 C848 428 830 426 824 426 Z"/>'
                    f'</g></svg>'
                )
            elif style_key == "ytm":
                _, dark_bg, c_top, c_bot, glow, _ = YTM_PALETTES[color_key]
                dt = c_top if color_key != "mono" else "#23232B"
                db = c_bot if color_key != "mono" else "#484856"
                dg = glow if color_key != "mono" else "#525262"
                dark_svg = (
                    f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
                    f'{_ytm_disc_svg_inner(uid + "d_", dark_bg, dt, db, dg, dark_bg, tri_fill=dark_bg, tri_stroke=dark_bg)}'
                    f'</svg>'
                )
            elif style_key == "k3":
                dark_svg = svg_k3_dark(color_key, uid=uid + "d_")
            else:
                dark_svg = flat_svg

            # クリア（ガラス透過）モード用の前景シルエット SVG
            if style_key == "a":
                clear_svg = (
                    '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
                    '<g transform="scale(16)">'
                    '<rect x="10" y="18" width="44" height="28" rx="14" fill="rgba(255,255,255,.18)" '
                    'stroke="rgba(255,255,255,.78)" stroke-width="1.3"/>'
                    '<rect x="18" y="26.5" width="17" height="4.5" rx="2.25" fill="rgba(255,255,255,.95)"/>'
                    '<rect x="36" y="26.5" width="10" height="4.5" rx="2.25" fill="rgba(255,255,255,.45)"/>'
                    '<rect x="18" y="35" width="22" height="3.4" rx="1.7" fill="rgba(255,255,255,.62)"/>'
                    '</g></svg>'
                )
            elif style_key == "k3":
                clear_svg = (
                    f'<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
                    f'<defs><mask id="{uid}cm" maskUnits="userSpaceOnUse" x="0" y="0" width="64" height="64">'
                    f'<path d="M20 14 V50 M21 33 L46 14 M27 28.5 L47 50" fill="none" stroke="#fff" '
                    f'stroke-width="8.5" stroke-linecap="round" stroke-linejoin="round"/></mask>'
                    f'<linearGradient id="{uid}cg" x1="10" x2="52" gradientUnits="userSpaceOnUse">'
                    f'<stop offset="0" stop-color="#fff"/><stop offset="0.54" stop-color="#fff"/>'
                    f'<stop offset="0.62" stop-color="rgba(255,255,255,.38)"/>'
                    f'<stop offset="1" stop-color="rgba(255,255,255,.38)"/></linearGradient></defs>'
                    f'<g transform="scale(16)"><rect width="64" height="64" fill="url(#{uid}cg)" mask="url(#{uid}cm)"/></g>'
                    f'</svg>'
                )
            elif style_key == "current":
                clear_svg = (
                    '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
                    '<rect x="92" y="202" width="840" height="130" rx="65" fill="rgba(255,255,255,.65)"/>'
                    '<rect x="92" y="447" width="572" height="130" rx="65" fill="rgba(255,255,255,.96)"/>'
                    '<rect x="92" y="692" width="840" height="130" rx="65" fill="rgba(255,255,255,.65)"/>'
                    '<g fill="rgba(255,255,255,.82)">'
                    '<ellipse cx="758" cy="582" rx="66" ry="53" transform="rotate(-24 758 582)"/>'
                    '<rect x="798" y="346" width="26" height="236" rx="13"/>'
                    '<path d="M798 360 C798 346 818 342 824 352 C840 378 880 390 906 420 '
                    'C926 444 922 478 896 496 C902 468 892 448 866 436 C848 428 830 426 824 426 Z"/>'
                    '</g></svg>'
                )
            else:
                clear_svg = (
                    '<svg viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">'
                    '<g transform="translate(124.8 124.8) scale(4.4)">'
                    '<circle fill="rgba(255,255,255,.22)" stroke="rgba(255,255,255,.7)" stroke-width="3" cx="88" cy="88" r="86"/>'
                    '<path fill="rgba(255,255,255,.92)" d="M88,46c23.1,0,42,18.8,42,42s-18.8,42-42,42s-42-18.8-42-42S64.9,46,88,46 '
                    'M88,42c-25.4,0-46,20.6-46,46s20.6,46,46,46s46-20.6,46-46S113.4,42,88,42L88,42z"/>'
                    '<polygon fill="rgba(255,255,255,.95)" points="72,111 111,87 72,65"/>'
                    '</g></svg>'
                )

            cards.append(
                f'<div class="cell">'
                f'<div class="ic">'
                f'<span class="v v-default">{flat_svg}</span>'
                f'<span class="v v-dark">{dark_svg}</span>'
                f'<span class="v v-clear">{clear_svg}</span>'
                f'<span class="glass-rim" aria-hidden="true"></span>'
                f'</div>'
                f'<div class="app-name">Kotone</div>'
                f'<div class="lbl">{color_label}</div>'
                f'</div>'
            )
        sections.append(
            f'<section class="group">'
            f'<h2>{style_label}</h2>'
            f'<div class="grid">{"".join(cards)}</div>'
            f'</section>'
        )

    return f"""<!doctype html>
<html lang="ja">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Kotone アイコン 4種 × 7色 バリエーション（Liquid Glass 対応）</title>
<style>
  :root {{
    --bg: #0c0d12;
    --panel: rgba(255,255,255,.06);
    --border: rgba(255,255,255,.12);
    --fg: #f3f4f8;
    --muted: #a1a4b3;
    --ic-size: 112px;
  }}
  body {{
    margin: 0;
    min-height: 100vh;
    background: var(--bg);
    color: var(--fg);
    font-family: system-ui, -apple-system, "Hiragino Sans", "Noto Sans JP", sans-serif;
    line-height: 1.6;
    transition: background .25s ease, color .25s ease;
  }}
  body[data-wall="light"] {{
    --bg: #f1f2f6;
    --panel: rgba(255,255,255,.78);
    --border: rgba(0,0,0,.08);
    --fg: #1d1e24;
    --muted: #5d6070;
  }}
  body[data-wall="aurora"] {{
    background: radial-gradient(circle at 18% 15%, #ff6b9d55, transparent 48%),
                radial-gradient(circle at 82% 20%, #5b8cff66, transparent 50%),
                radial-gradient(circle at 50% 88%, #8f5cff55, transparent 55%),
                #131126;
    --panel: rgba(255,255,255,.10);
    --border: rgba(255,255,255,.18);
    --fg: #ffffff;
    --muted: rgba(255,255,255,.76);
  }}
  main {{
    width: min(1040px, 100% - 32px);
    margin: 0 auto;
    padding: 36px 0 64px;
  }}
  h1 {{ margin: 0 0 6px; font-size: 24px; }}
  .lead {{ margin: 0 0 22px; color: var(--muted); font-size: 14px; }}
  .toolbar {{
    display: flex;
    flex-wrap: wrap;
    gap: 10px 18px;
    align-items: center;
    padding: 12px 16px;
    border-radius: 16px;
    background: var(--panel);
    border: 1px solid var(--border);
    backdrop-filter: blur(18px);
    -webkit-backdrop-filter: blur(18px);
    margin-bottom: 20px;
  }}
  .ctrl {{ display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }}
  .ctrl span {{ font-size: 12px; color: var(--muted); margin-right: 4px; }}
  button {{
    appearance: none;
    border: 1px solid var(--border);
    background: transparent;
    color: var(--fg);
    padding: 6px 12px;
    border-radius: 999px;
    font-size: 12.5px;
    cursor: pointer;
    transition: background .15s, border-color .15s;
  }}
  button:hover {{ background: rgba(128,128,128,.16); }}
  button.active {{
    background: var(--fg);
    color: #0c0d12;
    border-color: var(--fg);
    font-weight: 600;
  }}
  body[data-wall="light"] button.active {{ color: #ffffff; }}
  .group {{
    background: var(--panel);
    border: 1px solid var(--border);
    border-radius: 22px;
    padding: 20px;
    margin-top: 16px;
    backdrop-filter: blur(16px);
    -webkit-backdrop-filter: blur(16px);
  }}
  .group h2 {{ margin: 0 0 14px; font-size: 16px; font-weight: 600; }}
  .grid {{
    display: grid;
    grid-template-columns: repeat(7, minmax(0, 1fr));
    gap: 14px;
    justify-items: center;
  }}
  .cell {{
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 6px;
    width: 100%;
  }}
  .ic {{
    position: relative;
    width: min(100%, var(--ic-size));
    aspect-ratio: 1 / 1;
    border-radius: 22.5%;
    overflow: hidden;
    box-shadow: 0 8px 22px rgba(0,0,0,.28);
    transition: transform .18s ease, box-shadow .18s ease;
  }}
  .ic:hover {{ transform: translateY(-2px) scale(1.03); }}
  .ic .v {{ display: none; width: 100%; height: 100%; }}
  .ic svg {{ display: block; width: 100%; height: 100%; }}
  body[data-mode="default"] .v-default {{ display: block; }}
  body[data-mode="dark"] .v-dark {{ display: block; }}
  body[data-mode="clear"] .v-clear {{ display: block; }}
  body[data-mode="clear"] .ic {{
    background: linear-gradient(145deg, rgba(255,255,255,.26), rgba(255,255,255,.08));
    backdrop-filter: blur(22px) saturate(160%);
    -webkit-backdrop-filter: blur(22px) saturate(160%);
  }}
  .glass-rim {{
    pointer-events: none;
    position: absolute;
    inset: 0;
    border-radius: inherit;
    box-shadow: inset 0 1.2px 1.2px rgba(255,255,255,.55),
                inset 0 -1px 1.5px rgba(0,0,0,.25),
                inset 1px 0 1px rgba(255,255,255,.2);
    background: linear-gradient(145deg, rgba(255,255,255,.22) 0%, rgba(255,255,255,0) 42%);
    opacity: 0;
    transition: opacity .2s ease;
  }}
  body[data-mode="dark"] .glass-rim,
  body[data-mode="clear"] .glass-rim {{ opacity: 1; }}
  .app-name {{
    display: none;
    font-size: 11px;
    font-weight: 500;
    margin-top: -1px;
  }}
  body[data-size="home"] .app-name {{ display: block; }}
  body[data-size="home"] {{ --ic-size: 62px; }}
  body[data-size="small"] {{ --ic-size: 40px; }}
  .lbl {{ font-size: 11.5px; color: var(--muted); text-align: center; }}
  .foot {{ margin-top: 28px; font-size: 13px; color: var(--muted); }}
  .foot a {{ color: inherit; }}
  @media (max-width: 740px) {{
    .grid {{ grid-template-columns: repeat(4, minmax(0, 1fr)); }}
  }}
</style>
</head>
<body data-mode="default" data-wall="dark" data-size="large">
<main>
  <h1>Kotone アイコン 4種 × 7色</h1>
  <p class="lead">案 A・案 K-3・現行アイコン・YouTube Music 風の 4 デザインを各 7 色で用意しました。Liquid Glass（ダーク / クリア）やホーム画面サイズでの見え方を切り替えられます。</p>

  <div class="toolbar">
    <div class="ctrl" data-group="mode">
      <span>表示モード</span>
      <button type="button" data-val="default" class="active">通常</button>
      <button type="button" data-val="dark">Liquid Glass (ダーク)</button>
      <button type="button" data-val="clear">Liquid Glass (クリア)</button>
    </div>
    <div class="ctrl" data-group="wall">
      <span>壁紙</span>
      <button type="button" data-val="dark" class="active">ダーク</button>
      <button type="button" data-val="light">ライト</button>
      <button type="button" data-val="aurora">カラー壁紙</button>
    </div>
    <div class="ctrl" data-group="size">
      <span>サイズ</span>
      <button type="button" data-val="large" class="active">大 (112px)</button>
      <button type="button" data-val="home">ホーム (62px)</button>
      <button type="button" data-val="small">小 (40px)</button>
    </div>
  </div>

  {"".join(sections)}

  <p class="foot">ほかの案: <a href="icons.html">最初の 7 案</a> · <a href="icons-k.html">K の塗り</a> · <a href="icons-lines.html">歌詞の 3 行と音符</a></p>
</main>
<script>
document.querySelectorAll('.ctrl').forEach((ctrl) => {{
  const key = ctrl.dataset.group;
  ctrl.querySelectorAll('button').forEach((btn) => {{
    btn.addEventListener('click', () => {{
      ctrl.querySelectorAll('button').forEach((b) => b.classList.remove('active'));
      btn.classList.add('active');
      document.body.dataset[key] = btn.dataset.val;
    }});
  }});
}});
</script>
</body>
</html>
"""


if __name__ == "__main__":
    main()
    (OUT / "web_preview.html").write_text(build_web_preview(), encoding="utf-8", newline="\n")
    print(f"wrote {OUT / 'web_preview.html'}")
