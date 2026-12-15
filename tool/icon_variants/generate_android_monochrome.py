"""Android 13+ のテーマアイコン用モノクロレイヤーを生成する。

iOS の tinted 画像（`ios/Runner/Assets.xcassets/<name>.appiconset/icon_tinted.png`、
黒地にグレースケールの図形）を元に、輝度をアルファにした白い 432x432 PNG
（108dp @ xxxhdpi）を `mipmap-xxxhdpi/ic_launcher[_<variant>]_monochrome.png` に出力し、
`mipmap-anydpi-v26` / `mipmap-night-anydpi-v26` の適応アイコン XML に
`<monochrome>` を追加する。図形は中心から半径 32dp 以内（安全領域 66dp 内）に収める。

    python tool/icon_variants/generate_android_monochrome.py   # Pillow / numpy が必要
"""

from __future__ import annotations

import pathlib

import numpy as np
from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[2]
IOS_ASSETS = ROOT / "ios/Runner/Assets.xcassets"
RES = ROOT / "android/app/src/main/res"

CANVAS_DP = 108
PX_PER_DP = 4  # xxxhdpi
MAX_ICON_DP = 72  # 可視領域
SAFE_RADIUS_DP = 32  # 安全領域（直径 66dp）に少し余白を残す
THRESHOLD = 12


def variant_names() -> list[tuple[str, str]]:
    """(appiconset ディレクトリ名, Android リソース名) の一覧。"""
    pairs = [("AppIcon", "ic_launcher")]
    for d in sorted(IOS_ASSETS.glob("kotone_*.appiconset")):
        variant = d.name[len("kotone_") : -len(".appiconset")]
        pairs.append((d.name[: -len(".appiconset")], f"ic_launcher_{variant}"))
    return pairs


def build_monochrome(tinted: pathlib.Path) -> Image.Image:
    lum = np.asarray(Image.open(tinted).convert("L")).astype(np.float64)
    h, w = lum.shape
    ys, xs = np.nonzero(lum > THRESHOLD)
    if xs.size == 0:
        raise ValueError(f"図形が見つかりません: {tinted}")
    cy, cx = (h - 1) / 2, (w - 1) / 2
    r_px = float(np.sqrt((xs - cx) ** 2 + (ys - cy) ** 2).max())
    dp_per_px = min(MAX_ICON_DP / w, SAFE_RADIUS_DP / r_px)

    size = round(w * dp_per_px * PX_PER_DP)
    alpha = Image.fromarray(lum.astype(np.uint8), "L").resize((size, size), Image.LANCZOS)
    glyph = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    glyph.putalpha(alpha)

    canvas_px = CANVAS_DP * PX_PER_DP
    out = Image.new("RGBA", (canvas_px, canvas_px), (255, 255, 255, 0))
    off = (canvas_px - size) // 2
    out.paste(glyph, (off, off))  # 透明キャンバスへそのまま置く（マスク付きだとアルファが二乗になる）
    return out


def add_monochrome(xml_path: pathlib.Path, drawable: str) -> None:
    raw = xml_path.read_bytes()
    bom = raw.startswith(b"\xef\xbb\xbf")
    text = raw.decode("utf-8-sig")
    if "<monochrome" not in text:
        line = f'    <monochrome android:drawable="@mipmap/{drawable}" />\n'
        text = text.replace("</adaptive-icon>", line + "</adaptive-icon>")
    xml_path.write_bytes((b"\xef\xbb\xbf" if bom else b"") + text.encode("utf-8"))


def main() -> None:
    out_dir = RES / "mipmap-xxxhdpi"
    for iconset, res_name in variant_names():
        mono = f"{res_name}_monochrome"
        build_monochrome(IOS_ASSETS / f"{iconset}.appiconset/icon_tinted.png").save(
            out_dir / f"{mono}.png", optimize=True
        )
        targets = [f"{res_name}.xml"]
        if res_name == "ic_launcher":
            targets.append("ic_launcher_round.xml")
        for qualifier in ("mipmap-anydpi-v26", "mipmap-night-anydpi-v26"):
            for t in targets:
                path = RES / qualifier / t
                if path.exists():
                    add_monochrome(path, mono)
        print(mono)


if __name__ == "__main__":
    main()
