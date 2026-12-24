# デフォルトアプリアイコン Candy + Sunset 刷新・カラー拡張・iOS Clear/Tinted 修正 詳細計画

- **対象 Issue**: #142（`Hisame1119/kotone`）
- **ブランチ / worktree**: `feat/142-candy-sunset-default-icon`
- **ベースライン**: `origin/main` = `b5184d0`
- **作成日**: 2026-12-24

---

## 1. 目的と合意済み仕様（Issue #142 + 利用者確認・参考画像 13 枚解析）

1. **デフォルトアイコンとキーカラー刷新**:
   - 新デフォルトを **Candy（内部名 `ytm`）＋ Sunset（`sunset`）** とする。
   - `ytm` スタイルの設定表示名を全 18 ロケールで **Candy**（日本語「キャンディ」）へ改名する（内部 enum 名 `AppIconStyle.ytm` は変更しない）。
   - 旧デフォルト `current` + `rose` は代替アイコン（`kotone_current_rose`）として引き続き選択可能にし、`current` の表示名も「現行（音符ライン）」から「クラシック（音符ライン） / Classic (note line)」へ更新して新デフォルトと紛らわしくならないようにする。
   - アプリ内アクセントカラーの既定値（`AppAccentColorOption.defaultOption`）も **`sunset`** へ変更する（新規インストールおよび未変更利用者は sunset、明示的に別色または rose を保存済みの利用者は選択を維持）。
2. **新スタイル追加（純粋な iOS 風を Candy と別系統で追加）**:
   - 現行 `ytm`（Candy）は SVG に立体ベベル・ハイライトを焼き込んでいるため iOS 26 の自動スペキュラーと重なってキャンディ調になる。これを活かしつつ、**焼き込みベベルを排した本家準拠の純粋な iOS 風スタイル `AppIconStyle.ytmIos`（`ytm_ios`）** を別系統（全 6 系統目）として追加する。
3. **カラー拡張（7 色 → 12 色、`AppIconColor` と `AppAccentColorOption` を 1:1 同期）**:
   - 既存 7 色（`sunset`, `rose`, `amber`, `emerald`, `ocean`, `violet`, `mono`）に **5 色**（`sakura`, `lime`, `mint`, `indigo`, `magenta`）を追加し、色相環を均等にカバーする計 12 色（6 系統 × 12 色 = 72 バリエーション）とする。
4. **参考画像 13 枚（iOS 12 枚＋Android 1 枚）に基づく幾何・Clear/Tinted 修正**:
   - **iOS Clear / Tinted の明暗反転修正**:
     - 本家の Clear / Tinted は **ディスク本体が高輝度の白（不透明前景）＋内円リングと再生三角が黒／透過（背景抜き）** になっている。現行 Kotone は暗い灰円＋白線と反転していたためくすんで見えていた。
     - **Candy（`ytm`）**: Clear / Tinted でも「本家寄りの明暗極性」を採りつつ、白ディスクに滑らかな縦キャンディ光沢・上部ハイライト三日月・柔らかな縁ベベル階調（輝度 0.80〜1.00）を残し、内円リング・三角を黒抜き（輝度 0.00）＋繊細なハイライト縁にすることで、**Candy 感を残したまま本家準拠の明るい Clear / Tinted 発色**を実現する。
     - **純粋 iOS 風（`ytm_ios`）**: フラット高輝度白ディスク（`#FFFFFF`）＋シャープな黒抜きリング・再生三角（`#000000`）。
     - **Android 風（`ytm_flat`）**: 同じく白ディスク＋黒抜きリング・再生三角へ修正。
   - **比率の公式ガイドライン準拠（手撮影の px 直読みはせず比率・公式グリッドから設計）**:
     - **iOS（1024×1024）**: Apple HIG アプリアイコングリッドの円キーライン（約 76.2%、`r = 390`、直径 780px）に合わせ、現行 `ytm_flat` の小さかった円（`r = 376` = 73.4%）を `r = 390` へ補正、`ytm_ios` も `r = 390`・細めリング（`r = 214`, `stroke = 24`）で本家比率を再現する。
     - **Android（Adaptive Icon 108dp = 432px @ xxxhdpi）**: Material Design の Adaptive Icon 仕様（可視円 72dp・安全領域 66dp・標準円キーライン 52dp = 72dp の 72.2% = 108dp の 48.1%）に合わせ、`<background>`（ライト `#FFFFFF` / ダーク `#141418`）と `<foreground>`（透過 PNG）を分離する。`ytm_flat` は本家 Android 参考画像どおり 52dp キーライン（208px / 432px）、`ytm`（Candy）と `ytm_ios` も安全領域 66dp 内に余裕を持って収まる 56dp（224px / 432px）とし、丸／スクワークル／角丸四角／涙型マスクいずれでも欠けない構造にする。
     - **Android 13+ Monochrome**: 修正済み `icon_tinted.png` から生成することで、白塗りディスク＋抜きリング＆三角の鮮明なテーマアイコンへ統一される。
5. **段階的 PR 構成**:
   - **PR 1（本リポジトリ `Hisame1119/kotone`、`Refs #142`）**: 上記モバイルアプリ側の全変更（6 系統 × 12 色 = 72 種、デフォルト切替、カラー拡張、18 ロケール ARB、マイグレーション、iOS Clear/Tinted＆Android/iOS 比率修正、単一マスター生成スクリプト＆README、整合・コントラスト・マイグレーション自動テスト）。PR 1 の CI `Build iOS IPA` ログで `macos-latest` の Xcode バージョンを確認する。
   - **PR 2（別リポジトリ `ytm-lyrics-site`）**: 配布サイトの favicon・`public/appicon-inapp.png`・`icon.png`・`public/og.png`・`public/og-en.png` を Candy + Sunset ブランドへ更新。
   - **PR 3（条件付きスパイク、`Hisame1119/kotone`）**: PR 1 の CI で Xcode 26 以上が利用可能と確認できた場合のみ、`.icon` レイヤーバンドル（Icon Composer 形式）を Xcode プロジェクトへ組み込む検証と実装を行う。Xcode 16 系のままなら PNG ベースをフォールバック確定とし、実機スクリーンショット比較（Light / Dark / Clear / Tinted）を待って Issue #142 をクローズする。
   - 対象外: PC 版（Windows/Linux）アイコン（別 Issue）、ワードマーク変更、stable 昇格・タグ作成（明示承認なしに行わない）。

---

## 2. 現行コードの調査結果（`b5184d0` 実測）

1. **Dart 定義・UI**:
   - `lib/features/settings/presentation/providers/app_icon_provider.dart:27,34-36`: `AppIconStyle` 5 系統（`current`, `a`, `k3`, `ytm`, `ytmFlat`）、`AppIconColor` 7 色、`defaultVariant = current + rose`、`nativeIconName => isDefault ? null : id`、`prefKey = 'app_icon_variant_v1'`。コメント・固定値も 6 系統 × 12 色 = 72 種および Candy + Sunset へ一括更新する。
   - `lib/features/settings/presentation/widgets/app_icon_badge.dart:30-31`: `fallbackAssetPath` が `static const String fallbackAssetPath = 'assets/icons/in_app/current_rose.png';` にハードコードされているため、`static String get fallbackAssetPath => AppIconVariant.defaultVariant.inAppAssetPath;`（新デフォルト `'assets/icons/in_app/ytm_sunset.png'` を参照、`const` 制約衝突を回避）へ更新する。
   - `lib/features/settings/presentation/providers/appearance_provider.dart`: `AppAccentColorOption` 7 色、`defaultOption = rose`、`setAccentColor` は選択値を常に `appearance_accent_color_v1` へ保存するため、`defaultOption` を `sunset` へ変更するだけで「未変更者→sunset、既変更者→維持」が成立する。
   - `lib/features/settings/data/settings_backup_service.dart`: `AppIconVariant.all` と `AppAccentColorOption.tryParse` を参照するため、enum 追加に自動追従する。
   - `lib/features/settings/presentation/sheet/account_sheet.dart`: `AppIconSettingsPage` と外観設定のアクセントカラー一覧。スタイル順・カラー順を新デフォルト先頭へ整える。
2. **iOS ネイティブ（現行実測 → 拡張後）**:
   - `ios/Runner.xcodeproj/project.pbxproj`: `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;` および `ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS = YES;`。
   - 現行実測は `AppIcon.appiconset`＋代替 34 種＝計 35 個の `.appiconset`（および Flutter アセット 35 種）。本変更で 6 系統 × 12 色 = 72 種へ拡張し、`AppIcon.appiconset`（新デフォルト Candy + Sunset）＋非デフォルト 71 種（`kotone_<style>_<color>.appiconset`）＋旧版選択者向け互換 1 種（`kotone_ytm_sunset.appiconset`）の計 73 個の `.appiconset` 構成とする。
3. **Android ネイティブ（現行実測 → 拡張後）**:
   - 現行実測は `android/app/src/main/AndroidManifest.xml` / `MainActivity.kt` に `.MainActivityDefault`＋代替 34 エイリアス（計 35 種）。
   - 拡張後は `.MainActivityDefault` が新デフォルト（`@mipmap/ic_launcher`＝Candy + Sunset）を担い、`ALTERNATE_ICON_ALIASES` は **非デフォルト 71 種のみ**（`AppIconVariant.all.where((v) => !v.isDefault)` と 1 対 1 一致、`kotone_current_rose` 追加、デフォルト `kotone_ytm_sunset` は重複登録しない）。
   - 旧版で `.IconAlias_ytm_sunset` を有効化していたアップグレード端末のホームショートカットが消えないよう、`AndroidManifest.xml` に `android:enabled="false"`・`@mipmap/ic_launcher` 参照の `.IconAlias_ytm_sunset` を互換エイリアスとして残し、`MainActivity.kt` の専用定数 `LEGACY_DEFAULT_ALIASES = setOf(".IconAlias_ytm_sunset")` で管理する。`getCurrentIconName()` は `LEGACY_DEFAULT_ALIASES` が有効な場合に `null`（＝デフォルト）を返し、`applyAppIcon()` は切替時に `LEGACY_DEFAULT_ALIASES` も必ず無効化する。
4. **既存テスト（同時更新対象）**:
   - `test/features/settings/app_icon_settings_test.dart`（35 種・旧デフォルト前提 → 72 種・Candy+Sunset・マイグレーション・パリティ・Clear/Tinted 輝度極性検証へ更新＆拡充）
   - `test/features/settings/app_icon_badge_test.dart`（`:33-35` の既定アセットパス前提を `ytm_sunset` へ更新）
   - `test/features/settings/appearance_theme_test.dart`（`:78-82, 107-115, 158-221` の既定 `rose`・7 色固定を `sunset`・12 色・全色 WCAG AA コントラスト・UI 表示へ更新）
   - `test/features/settings/settings_backup_service_test.dart`・`test/l10n/` 一式（必要に応じて更新・全通過確認）。

---

## 3. 正規パレット定義（12 色・全サーフェス統一）

### 3.1 Sunset（新キーカラー・正規値）
- **アイコン（`ytm` / `ytm_ios` / `ytm_flat`）**: `disc_top = #FF4D00`、`disc_bottom = #FF8A4C`、`glow / solid = #FF5E1A`、`light_bg = #FFFFFF`、`dark_bg = #141418`
- **アプリ内アクセント（`AppAccentColorOption.sunset`）**: `seed = #FF5E1A`、`darkAccent = #FF6B35`、`lightAccent = #C2410C`、`swatch = #FF6B35`
- **アンビエント（`a` / `k3`）**: `base = #26110D`, `c1 = #FFD166`, `c2 = #FF7B54`, `c3 = #FF3D68`
- **ブランディング**: `assets/branding/app_icon.png`・`tool/icon-master.png`・サイト `icon.png`/`appicon-inapp.png`/`og*.png`

### 3.2 全 12 色アクセシビリティ・コントラスト設計（実測計算値・全色 WCAG AA >= 4.5:1）
| color key | 日本語 / EN | seed | darkAccent（対 `#09090D` / `#14151E`） | lightAccent（対 `#FFFFFF` / `#F5F6FA`） |
| :--- | :--- | :--- | :--- | :--- |
| `sunset`（既定） | サンセット / Sunset | `#FF5E1A` | `#FF6B35`（7.01 / 6.41） | `#C2410C`（5.18 / 4.80） |
| `rose` | ローズ / Rose | `#FF0033` | `#FF2D55`（5.45 / 4.98） | `#C80028`（6.02 / 5.58） |
| `sakura`（新） | サクラ / Sakura | `#EC4899` | `#F472B6`（7.50 / 6.86） | `#BE185D`（6.04 / 5.59） |
| `amber` | アンバー / Amber | `#F59E0B` | `#F59E0B`（9.26 / 8.46） | `#9A5B04`（5.42 / 5.02） |
| `lime`（新） | ライム / Lime | `#84CC16` | `#A3E635`（13.18 / 12.05） | `#4D7C0F`（4.99 / 4.62） |
| `emerald` | エメラルド / Emerald | `#10B981` | `#10B981`（7.84 / 7.16） | `#047857`（5.48 / 5.08） |
| `mint`（新） | ミント / Mint | `#14B8A6` | `#2DD4BF`（10.68 / 9.76） | `#0F766E`（5.47 / 5.07） |
| `ocean` | オーシャン / Ocean | `#2563EB` | `#38BDF8`（9.28 / 8.48） | `#1D4ED8`（6.70 / 6.21） |
| `indigo`（新） | インディゴ / Indigo | `#4F46E5` | `#818CF8`（6.66 / 6.09） | `#4338CA`（7.90 / 7.32） |
| `violet` | バイオレット / Violet | `#8B5CF6` | `#A78BFA`（7.30 / 6.68） | `#6D28D9`（7.10 / 6.58） |
| `magenta`（新） | マゼンタ / Magenta | `#D946EF` | `#E879F9`（8.08 / 7.38） | `#A21CAF`（6.32 / 5.85） |
| `mono` | モノクロ / Monochrome | `#6C7086` | `#FFFFFF`（19.88 / 18.17） | `#18181D`（17.69 / 16.38） |

※ 上記 12 色すべて、ダーク面 2 種（`#09090D`, `#14151E`）とライト面 2 種（`#FFFFFF`, `#F5F6FA`）の計 4 面に対して WCAG AA `>= 4.5:1` を満たすことを `appearance_theme_test.dart` で自動検証する。

---

## 4. PR 1 実装詳細（`Hisame1119/kotone`）

### 4.1 単一マスター定義による再現可能ジェネレータ（`tool/icon_variants/`）
1. **`tool/icon_variants/generate_variants.py` を 6 系統 × 12 色の単一マスター定義にする**:
   - `STYLES` を全 6 系統（`ytm`, `ytm_ios`, `ytm_flat`, `current`, `a`, `k3`）、`COLORS` を全 12 色へ統合する。
   - 各系統の Light / Dark / Tinted SVG ビルダーおよび `.icon` バンドルビルダーをすべて `generate_variants.py` に集約し、重複定義を置かない:
     - `ytm`（Candy）: 立体グロス＋カラーグロウの Light / Dark、および高輝度白キャンディディスク（縦光沢・上部ハイライト三日月・柔らかな縁ベベル階調）＋黒抜きリング＆三角の Tinted。
     - `ytm_ios`（新・純粋 iOS 風）: Apple グリッド円 `r = 390`（76.2%）、細めリング `r = 214, stroke = 24`、シャープな再生三角、焼き込み 3D ベベルなし、Light＝白地＋ディスク＋白記号、Dark＝`#141418` 地＋ディスク＋`#141418` 抜き記号、Tinted＝`#000000` 地＋`#FFFFFF` ディスク＋`#000000` 抜き記号、透過レイヤー分離済み `.icon` バンドル生成。
     - `ytm_flat`（Android 風）: iOS 1024 版の円半径を `r = 376` → `r = 390`（76.2%）へ引き上げ、Tinted を `#000000` 地＋`#FFFFFF` ディスク＋`#000000` 抜き記号へ修正。
     - `current` / `a` / `k3`: 新 5 色パレットを追加し、既存の Light / Dark / Tinted を 12 色へ拡張。
2. **統合オーケストレータ `tool/icon_variants/generate_all_icons.py`**:
   - `generate_variants.py` の単一マスター定義だけを読み込み、`uv run --with pillow --with resvg-py --with numpy python tool/icon_variants/generate_all_icons.py` 1 コマンドで以下を決定的（タイムスタンプ非依存）に一括生成する:
     - `tool/icon_variants/svg/`・`tool/icon_variants/liquid_glass/`（72 種）
     - `ios/Runner/Assets.xcassets/AppIcon.appiconset/`（Candy + Sunset）＋非デフォルト 71 種＋互換 1 種（`kotone_ytm_sunset.appiconset`）の `.appiconset/`（最適化済み RGB PNG・`icon_tinted.png` は 8bit グレースケール PNG）
     - `android/app/src/main/res/`:
       - `mipmap-anydpi-v26/`・`mipmap-night-anydpi-v26/` の全 XML（`ic_launcher.xml`, `ic_launcher_round.xml`, 非デフォルト 71 種の `ic_launcher_<style>_<color>.xml`）
       - `mipmap-xxxhdpi/` の foreground / background（または adaptive）PNG・monochrome PNG（`ytm_flat` は Material 52dp キーライン＝432px 中 208px、`ytm`/`ytm_ios` は安全領域内 56dp＝224px、白地／暗地分離）
       - 従来サイズ `mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png`（Candy + Sunset）
     - `assets/icons/previews/<style>_<color>.png`（72 枚、256×256）・`assets/icons/in_app/<style>_<color>.png`（72 枚、透過背景）・`assets/branding/app_icon.png`（Candy + Sunset 1024×1024）・`tool/icon-master.png`
   - 既存補助スクリプト（`generate_ytm_dark_icons.py`, `generate_android_monochrome.py`, `generate_in_app_icons.py`）も `generate_variants.py` の単一定義を参照するか統合スクリプトへ委譲し、生成元の分裂を無くす。
   - `tool/icon_variants/README.md` を 6 系統 × 12 色 = 72 種・同梱資産・1 コマンド再生成手順へ更新。

### 4.2 Flutter アプリ・Android・18 ロケール更新
1. `lib/features/settings/presentation/providers/app_icon_provider.dart`:
   - `AppIconStyle` に `ytmIos('ytm_ios')` を追加（既存 5 識別子は不変）。
   - `AppIconColor` に `sakura`, `lime`, `mint`, `indigo`, `magenta` を追加（既存 7 識別子は不変）。
   - `defaultVariant = const AppIconVariant(style: AppIconStyle.ytm, color: AppIconColor.sunset);`、`isDefault`・コメント更新。
   - `fromNativeName(String? name)`: `null` / 空 / `'kotone_ytm_sunset'` はいずれも `defaultVariant`、`'kotone_current_rose'` は `AppIconVariant(style: current, color: rose)` を返す。
2. `lib/features/settings/presentation/widgets/app_icon_badge.dart`:
   - `static const String fallbackAssetPath` を `static String get fallbackAssetPath => AppIconVariant.defaultVariant.inAppAssetPath;` へ変更し（`inAppAssetPath` が非 `const` getter であるため `const` 制約と衝突しない設計）、常に新デフォルト `'assets/icons/in_app/ytm_sunset.png'` を単一ソースから参照する。
3. `lib/features/settings/presentation/providers/appearance_provider.dart`:
   - `AppAccentColorOption` に 5 色追加、`defaultOption = AppAccentColorOption.sunset;`、`sunset` / `rose` / `amber` の `lightAccent` を §3.2 の AA 準拠値へ更新。
4. `lib/features/settings/presentation/sheet/account_sheet.dart`:
   - アイコン設定の表示順を `[ytm, ytmIos, ytmFlat, current, a, k3]`、カラー表示順を `[sunset, rose, sakura, amber, lime, emerald, mint, ocean, indigo, violet, magenta, mono]` とし、新スタイル・新 5 色ラベルを接続。
5. `android/app/src/main/AndroidManifest.xml` & `MainActivity.kt`:
   - `.MainActivityDefault`（`@mipmap/ic_launcher`）維持、非デフォルト 71 種の `<activity-alias>` と `ALTERNATE_ICON_ALIASES`（71 件）を完全同期し、`.IconAlias_ytm_sunset` は `LEGACY_DEFAULT_ALIASES`（無効既定・`@mipmap/ic_launcher` 参照・アップグレード互換専用）として分離管理する。
6. **18 ロケール ARB 更新（`lib/l10n/app_*.arb`＋`flutter gen-l10n`）**:
   - `settingsAppIconStyleMusicIos` → Candy（日本語「キャンディ」等）
   - `settingsAppIconStyleCurrent` → Classic (note line)（日本語「クラシック（音符ライン）」等）
   - 新規 7 キー × 18 ロケール: `settingsAppIconStyleMusicIosLiquid`, `settingsAppIconStyleMusicIosLiquidDescription`, `settingsAccentSakura`, `settingsAccentLime`, `settingsAccentMint`, `settingsAccentIndigo`, `settingsAccentMagenta`。

### 4.3 テストと整合性保証
- `test/features/settings/app_icon_settings_test.dart`:
  1. **72 バリエーション一意性・デフォルト確認**: `AppIconVariant.all.length == 72`、`defaultVariant == ytm + sunset`、`kotone_current_rose` 代替選択可、`fromNativeName('kotone_ytm_sunset') == defaultVariant`。
  2. **マイグレーション検証**: 未保存（旧デフォルト）→ Candy+Sunset、代替アイコン選択済み（`kotone_k3_violet`）→ 維持、旧 `kotone_ytm_sunset` 選択済み → Candy+Sunset 解決、`appearance_accent_color_v1 = 'rose'` 保存済み → `rose` 維持。
  3. **厳密パリティ自動検査**:
     - Dart 非デフォルト 71 種 ⇔ Android `MainActivity.kt` の `ALTERNATE_ICON_ALIASES`（71 件・デフォルト重複禁止）⇔ `AndroidManifest.xml` の非デフォルト 71 `<activity-alias>`（＋`.MainActivityDefault`＋`LEGACY_DEFAULT_ALIASES` の `.IconAlias_ytm_sunset`）
     - iOS `AppIcon.appiconset`＋非デフォルト 71 `kotone_*.appiconset`（＋互換 `kotone_ytm_sunset.appiconset`）、各 `icon.png` / `icon_dark.png` / `icon_tinted.png` / `Contents.json` 存在
     - Android `mipmap-anydpi-v26` / `mipmap-night-anydpi-v26` の全 XML と参照 PNG、Flutter `assets/icons/previews/`・`assets/icons/in_app/` 全 72 枚、`assets/branding/app_icon.png`
  4. **Clear/Tinted 輝度極性検証（ピクセル検査）**:
     - `AppIcon.appiconset/icon_tinted.png`（Candy+Sunset）、`kotone_ytm_ios_sunset.appiconset/icon_tinted.png`、`kotone_ytm_flat_sunset.appiconset/icon_tinted.png` で四隅背景黒（`< 15`）・ディスク部高輝度白（`> 200`）・内円リング抜き部黒（`< 30`）を検証。
  5. **UI レイアウト検証**: `AppIconSettingsPage`（72 種）と外観設定（12 色）が 360pt・1.3x・RTL（`ar`）・横画面（915×412）でオーバーフローしないことを検証。
- `test/features/settings/app_icon_badge_test.dart`: 既定アセットパス・フォールバック（`ytm_sunset.png`）へ更新。
- `test/features/settings/appearance_theme_test.dart`: 既定 `sunset`・12 色保存／復元／フォールバック・全 12 色の WCAG AA コントラスト比（`>= 4.5` 対 `#09090D`, `#14151E`, `#FFFFFF`, `#F5F6FA`）・UI 表示へ更新。
- 再生成クリーン確認: ジェネレータ再実行後の `git diff` が空であることを確認。

---

## 5. 受け入れ基準（Issue #142 対応）

| # | 受け入れ基準 | 確認手段 | 担当 PR |
|---|---|---|---|
| A1 | デフォルトが Candy（`ytm`）+ Sunset、スタイル表示名が全 18 ロケールで Candy、内部 enum 名不変、`current`+`rose` が代替選択可能、新系統 `ytm_ios` と 12 色（72 種）が揃う。`AppIconBadge` フォールバックも `ytm_sunset` を参照 | `app_icon_settings_test.dart`・`app_icon_badge_test.dart`・`test/l10n/` | PR 1 |
| A2 | Sunset がアプリ内アクセント既定色になり、未変更者→sunset、既変更者→維持。全 12 色がダーク／ライト全 4 面で WCAG AA（>= 4.5:1）を満たす | `appearance_theme_test.dart`・`settings_backup_service_test.dart` | PR 1 |
| A3 | Candy・純粋 iOS 風・Android 風の `icon_tinted.png` が「白ディスク＋黒抜きリング＆三角」極性（Candy は光沢階調維持）へ修正され、Android 13+ monochrome も同期再生成される | 輝度極性テスト・実機確認残件 | PR 1 |
| A4 | `ytm_flat` / `ytm_ios` の iOS 比率が Apple グリッド（`r=390` = 76.2%）、Android Adaptive Icon が Material 安全領域（`ytm_flat` 52dp キーライン、`ytm`/`ytm_ios` 56dp、背景／前景分離）へ整備される | パリティテスト・実機確認残件（2 種以上ランチャー） | PR 1 |
| A5 | 単一マスター定義（`generate_variants.py`）から生成した Dart enum・iOS appiconset・Android 非デフォルト 71 alias（＋`.MainActivityDefault`＋`LEGACY_DEFAULT_ALIASES`）・XML/PNG・Flutter assets が 100% 一致し、クリーン再生成で `git diff` が空。`tool/icon_variants/README.md` が実態一致 | パリティテスト・再生成検証 | PR 1 |
| A6 | 既存端末マイグレーション（旧デフォルト→新デフォルト、代替アイコン維持、`kotone_ytm_sunset` ショートカット非欠損）が成立する | マイグレーションテスト・実機確認残件 | PR 1 |
| A7 | `ytm-lyrics-site` の favicon・`appicon-inapp.png`・`icon.png`・`og.png`・`og-en.png` が Candy + Sunset へ更新される | `ytm-lyrics-site` PR・検証 | PR 2 |
| A8 | CI Xcode バージョン確認による `.icon` レイヤーバンドル可否スパイク結果を記録（対応可なら PR 3、非対応なら PNG フォールバック記録）。実機（iOS Light/Dark/Clear/Tinted・Android 2 種以上ランチャー）は実機確認残件として報告書・Issue へ記録（状態: 要確認） | CI ログ・報告書・Issue コメント | PR 1 / PR 3 |

---

## 6. ロールバック方針

アプリアイコン資産・enum 既定値・ジェネレータの追加更新であり、Android の `.MainActivityDefault` や既存エイリアス・既存 enum 名を破壊していないため、問題時はマージコミットの revert で安全に復元できる。
