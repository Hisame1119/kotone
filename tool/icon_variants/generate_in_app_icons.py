"""アプリ内表示用アイコン（背景透過）をプレビュー画像から生成する。

ランチャー用アプリアイコンと、設定画面のアイコン選択プレビュー
（``assets/icons/previews/``）は背景つきのまま変えない。ホーム画面
タイトル横や About などアプリ内で使う ``AppIconBadge`` 用に、背景
だけを透過にした複製を ``assets/icons/in_app/`` へ書き出す。

背景は画像の縁からつながる、色の変化が緩やかな領域として取り除く
（グラデーション背景・白背景のどちらにも効く）。前景の輪郭で色が
急に変わるため、そこを越えては広がらない。

使い方:
    python tool/icon_variants/generate_in_app_icons.py
"""

from __future__ import annotations

from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
PREVIEWS = ROOT / "assets" / "icons" / "previews"
OUT = ROOT / "assets" / "icons" / "in_app"

# 隣り合う画素の色差（最大チャンネル）がこれ以下なら背景の続きとみなす。
# 背景グラデーションは 1 画素あたり数階調しか変わらず、前景の輪郭では
# 数十階調変わるため、その中間に置く。
THRESHOLD = 7


def strip_background(image: Image.Image) -> Image.Image:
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
                if np.max(np.abs(rgb[ny, nx] - rgb[y, x])) <= THRESHOLD:
                    background[ny, nx] = True
                    queue.append((ny, nx))
    out = rgba.astype(np.uint8)
    out[background, 3] = 0
    return Image.fromarray(out, "RGBA")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for source in sorted(PREVIEWS.glob("*.png")):
        strip_background(Image.open(source)).save(OUT / source.name)
        print(f"wrote {OUT / source.name}")


if __name__ == "__main__":
    main()
