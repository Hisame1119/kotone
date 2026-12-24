# デフォルトアプリアイコン Candy + Sunset 刷新・カラー拡張・iOS Clear/Tinted 修正（PR 1/2）実施報告

- **対象 Issue**: #142（`Hisame1119/kotone`）
- **ブランチ**: `feat/142-candy-sunset-default-icon`
- **計画書**: [plan-詳細計画-アプリアイコンCandySunset刷新とカラー拡張-20261224112200.md](../plans/plan-詳細計画-アプリアイコンCandySunset刷新とカラー拡張-20261224112200.md)
- **作成日**: 2026-12-24
- **状態**: **要確認**（実機確認残件・PR 2 `ytm-lyrics-site` 反映待ち・CI Xcode バージョン確認待ち）

---

## 1. 実施内容

1. **単一マスター定義による 6 系統 × 12 色 = 72 種ジェネレータ統合（`tool/icon_variants/`）**:
   - `tool/icon_variants/generate_variants.py` を 6 系統（`ytm`, `ytm_ios`, `ytm_flat`, `current`, `a`, `k3`）× 12 色（`sunset`, `rose`, `sakura`, `amber`, `lime`, `emerald`, `mint`, `ocean`, `indigo`, `violet`, `magenta`, `mono`）の単一マスター定義へ統合。
   - 1 コマンド決定論的生成オーケストレータ `tool/icon_variants/generate_all_icons.py` を追加し、既存補助スクリプト（`generate_ytm_dark_icons.py`, `generate_android_monochrome.py`, `generate_in_app_icons.py`）も統合スクリプトへ委譲。`tool/icon_variants/README.md` を 72 種仕様へ更新。
   - **iOS Clear / Tinted 明暗極性修正**:
     - `ytm`（Candy）: 縦キャンディ光沢・上部ハイライト三日月・縁ベベル階調を残した高輝度白ディスク（輝度 0.80〜1.00）＋黒抜きリング＆三角へ刷新。
     - `ytm_ios`（新・純粋 iOS 風）: 焼き込み 3D ベベルを排した Apple グリッド円（`r = 390` = 76.2%）・細めリング（`r = 214, stroke = 24`）＋シャープな黒抜き Clear/Tinted。
     - `ytm_flat`（Android 風）: iOS 1024 版を Apple グリッド `r = 390` へ補正し、Tinted も白ディスク＋黒抜き極性へ統一。
   - **Android Adaptive Icon 比率・レイヤー分離整備**:
     - `drawable/ic_launcher_bg_light.xml`（`#FFFFFF`）・`drawable/ic_launcher_bg_dark.xml`（`#141418`）と透過前景 PNG を分離。
     - `ytm_flat` は Material 52dp キーライン（`208/432px`）、`ytm` / `ytm_ios` は安全領域 66dp 内の 56dp（`224/432px`）へ揃え、Android 13+ monochrome PNG も修正済み `icon_tinted.png` から再生成。
2. **デフォルトアイコン刷新・カラー拡張・マイグレーション（Dart / iOS / Android / 18 ロケール）**:
   - `lib/features/settings/presentation/providers/app_icon_provider.dart`: `AppIconStyle.ytmIos` と新 5 色を追加、`defaultVariant` を `ytm + sunset` へ切替（`current + rose` は代替 `kotone_current_rose` として維持）、`fromNativeName('kotone_ytm_sunset')` を新デフォルトへ解決。
   - `lib/features/settings/presentation/widgets/app_icon_badge.dart`: `fallbackAssetPath` を `AppIconVariant.defaultVariant.inAppAssetPath` 参照の getter へ変更。
   - `lib/features/settings/presentation/providers/appearance_provider.dart`: `AppAccentColorOption` を 12 色へ拡張し `defaultOption` を `sunset` へ変更、全 12 色をダーク／ライト全 4 面で WCAG AA（>= 4.5:1）を満たす値へ調整（`sunset` lightAccent `#C2410C`、`rose` `#C80028`、`amber` `#9A5B04` 等）。
   - `lib/features/settings/presentation/sheet/account_sheet.dart`: アイコン設定表示順を `[ytm, ytmIos, ytmFlat, current, a, k3]`、カラー順を `sunset` 先頭の 12 色へ更新。
   - `android/app/src/main/AndroidManifest.xml` & `MainActivity.kt`: `.MainActivityDefault`＋非デフォルト 71 種エイリアスを完全同期し、アップグレード端末のショートカット保護用に無効既定の `.IconAlias_ytm_sunset` を `LEGACY_DEFAULT_ALIASES` で分離管理。
   - `ios/Runner/Assets.xcassets/`: `AppIcon.appiconset`（Candy + Sunset）＋非デフォルト 71 種＋互換 `kotone_ytm_sunset.appiconset` を生成。
   - `lib/l10n/app_*.arb`（全 18 ロケール）＋ `flutter gen-l10n`: `ytm` を Candy、`current` を Classic (note line) へ更新し、新スタイル 2 キー・新色 5 キーを追加。

---

## 2. 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A1 | デフォルト Candy+Sunset、18 ロケール Candy 改名、内部 enum 不変、`current+rose` 代替維持、`ytm_ios`＋12 色（72 種）、`AppIconBadge` フォールバック | 単体・ウィジェット・l10n テスト（`app_icon_settings_test.dart`, `app_icon_badge_test.dart`, `arb_consistency_test.dart`） | PASS | `docs/verifications/verify-20261224125807.md` |
| A2 | アクセント既定 `sunset`、既存 `rose` 保存維持、全 12 色 × 4 面 WCAG AA >= 4.5:1 | 単体・UI テスト（`appearance_theme_test.dart`, `settings_backup_service_test.dart`） | PASS | `docs/verifications/verify-20261224125807.md` |
| A3 | Candy / Pure iOS / Android 風 `icon_tinted.png` の白ディスク＋黒抜き極性（Candy 光沢階調維持）、Android 13+ monochrome 同期 | ピクセル輝度極性テスト（`app_icon_settings_test.dart`）＋実機確認 | 自動 PASS / 実機未検証 | `docs/verifications/verify-20261224125807.md`（実機確認残件） |
| A4 | Apple グリッド `r=390`・Material Adaptive 52dp/56dp 安全領域・背景前景分離・360pt 1.3x / RTL(ar) / 915×412 レイアウト | パリティ・レイアウトテスト（`app_icon_settings_test.dart`）＋実機確認 | 自動 PASS / 実機未検証 | `docs/verifications/verify-20261224125807.md`（実機確認残件） |
| A5 | 単一マスター定義からの Dart / iOS / Android 非デフォルト 71 alias（＋`.MainActivityDefault`＋`LEGACY_DEFAULT_ALIASES`）/ XML / PNG / Flutter 資産 100% 一致・再生成ゼロ差分 | パリティテスト＋`generate_all_icons.py` 再実行後 `git diff --stat` 空確認 | PASS | `docs/verifications/verify-20261224125807.md`・再実行差分 0 |
| A6 | 既存端末マイグレーション（未保存→新デフォルト、代替維持、`kotone_ytm_sunset` 互換解決） | 単体テスト（`app_icon_settings_test.dart`）＋実機上書き確認 | 自動 PASS / 実機未検証 | `docs/verifications/verify-20261224125807.md`（実機確認残件） |
| A7 | `ytm-lyrics-site` の favicon / `icon.png` / `appicon-inapp.png` / `og*.png` 更新 | PR 2（別リポジトリ `ytm-lyrics-site`）で実施予定 | 未検証（PR 2 対象） | 次工程で実施 |
| A8 | CI Xcode バージョン確認による `.icon` バンドル可否スパイク・実機スクリーンショット比較 | PR 1 マージ後の `Build iOS IPA` ログ確認＋実機確認 | 未検証 | PR 1 マージ後に確認 |

- **機械検証**: `pwsh ~/Developments/.ai/scripts/ai-verify.ps1` — `dart format` PASS、`flutter analyze` PASS、`flutter test` 全件 PASS（`docs/verifications/verify-20261224125807.md`）。
- **計画監査**: 別担当（medium）Round 1 REVISE → Round 2 REVISE → Round 3 APPROVE。
- **PR 差分監査**: PR 作成後に別担当（medium）で実施・記録予定。

---

## 3. 実機確認 残件（要確認）

- [ ] iOS 実機（iOS 26 含む）で Light / Dark / Clear / Tinted の 4 表示を比較し、Candy（デフォルト）・純粋 iOS 風（`ytm_ios`）・Android 風（`ytm_flat`）がくすまず発色すること、比率が本家と違和感なく揃うことを確認
- [ ] iOS / Android 実機で動的アプリアイコン切替（新デフォルト Candy+Sunset ↔ 旧デフォルト Classic+Rose ↔ 純粋 iOS 風 ↔ 新 5 色）およびホーム／設定／About バッジの即時連動を確認
- [ ] Android 実機（2 種以上のランチャーマスク形状＋Android 13+ テーマアイコン）で Adaptive Icon の欠け・余白・モノクロ発色を確認
- [ ] 既存ビルドからの上書き更新で、旧デフォルト利用者が Candy+Sunset へ移行し、代替アイコン選択者・`kotone_ytm_sunset` 選択者のショートカットが消失しないことを確認
- [ ] PR 1 マージ後の GitHub Actions `Build iOS IPA` ログで `macos-latest` の Xcode バージョンを確認し、`.icon` レイヤーバンドル導入（PR 3）の可否を確定
