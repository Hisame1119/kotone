# 0.2.3 リリース準備 基本計画

- Issue: #383
- 目的: build 588 相当を土台に、表示バージョン 0.2.3 とリリースノートを用意する
- 変更: `pubspec.yaml` を `0.2.3+1` にし、`release-notes/0.2.3.ja.md` / `0.2.3.en.md` を追加する
- ノート範囲: スマホ版のみ。Google TV と PC 版は載せない
- 対象外: stable 昇格、タグ、公開。昇格は別途確認を取る
- 検証: `ai-verify.ps1` と CI（iOS IPA 含む）
