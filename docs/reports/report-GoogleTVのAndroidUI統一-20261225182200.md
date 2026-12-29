# Google TV 版 UI の Android 本体 UI 統一（折りたたみサイドレール＋Android 本体 UI 全寄せ）実施報告

- **対象 Issue**: #162（PR #184 の続編・`Refs #162`）
- **状態**: 要確認（A9: Google TV 実機確認が残件）
- **作成日**: 2026-12-25
- **計画書**: [plans/plan-詳細計画-GoogleTVのAndroidUI統一-20261225173655.md](../plans/plan-詳細計画-GoogleTVのAndroidUI統一-20261225173655.md)

---

## 1. 実施概要

実機 Google TV（論理 `960×540 dp`）での全画面比較を踏まえ、PR #184 で別作りしていた TV 専用 5 画面を廃止し、既存の Android 本体横画面 UI（`MaterialApp.router`・ステーション・ホーム・検索・ライブラリ・全画面プレイヤー＆歌詞ドロワー・グループ化設定）へ一本化した。TV 向けの差分は以下の最小基盤に限定し、スマホ・タブレット（`isTvModeProvider == false`）の挙動・見た目を一切変更していない。

### 主な変更点
1. **Android 本体 UI 一本化・横画面常時強制**
   - `lib/app/app.dart`: TV 専用 `MaterialApp` 分岐を廃止して `MaterialApp.router` へ統合。TV 時のみ `applyTvFocusTheme` と `TvInputHost` を適用。
   - `lib/app/app_layout.dart` ほか 5 呼び出し箇所（`router.dart`, `player_overlay_host.dart`, `player_overlay_provider.dart`, `station_screen.dart`, `full_screen_player_screen.dart`）: `forceLandscape: isTvMode` を追加し、実機 `960×540 dp` でも保存値 `landscapeLayout: false` に関わらず常に `AppLayoutClass.wide` を維持。`DisplaySettingsPage` では TV 時に横画面スイッチを非表示化。
2. **折りたたみ左サイドレール（`TvNavRail`）とオーバースキャン・ミニプレイヤー整合**
   - `lib/features/tv/presentation/widgets/tv_nav_rail.dart`: YouTube TV 風の折りたたみサイドレール（収納時 `64dp` アイコン列／展開時 `216dp` オーバーレイ、`LayoutBuilder` による開閉アニメーション中のオーバーフロー防止、動的「再生中」ショートカット、設定＋アカウント／バージョン要約）を新設。
   - `lib/features/tv/presentation/widgets/tv_focus_theme.dart`: `TvInputHost` で `NavigationMode.directional` とオーバースキャン安全余白（左右 `24dp`・上下 `14dp`）を `MediaQuery.padding` / `viewPadding` へ下限保証し、全画面プレイヤーやステーションの全面背景を額縁化させず操作部品のみ安全領域へ収める構成を実装。メインタブおよびサブ画面 5 画面（`YtmCollectionScreen`, `YtmArtistScreen`, `YtmEpisodeScreen`, `YtmPodcastShowScreen`, `LibraryHistoryScreen`）へ左右 `SafeArea` / `SliverSafeArea` を適用。
   - `lib/app/app_shell.dart`・`lib/features/player/presentation/widgets/player_overlay_host.dart`・`player_overlay_provider.dart`: TV 時は `IndexedStack`＋非選択タブ `ExcludeFocus`、`hasNav = false`・`navCollapsed = false` 固定、ミニプレイヤー本体と飛行アートワーク矩形の帯内中央寄せ（LTR/RTL 一致）、展開レール時の下部グラデーション非表示（端段差防止の開始側のみオフセット）、TV 用スナックバー余白（`appTvMessageMargin`）を実装。
3. **D-pad 操作・フォーカス視認性・Back 一元調停**
   - `TvFocusSurface`: 画像カード（ホームのムードチップ・クイックピック、`YtmShelfCard`、`YtmTrackTile`、`LibraryGridCard`）・ミニプレイヤー・シークバーへ前面 3dp アクセント枠を重ねて描画。
   - `lib/features/tv/presentation/widgets/tv_back_coordinator.dart`: `ShellRoute.builder` 内 `TvBackHost`（`BackButtonListener`＋`HardwareKeyboard` Escape/GoBack ハンドラ）と `AppShell` の予測型「戻る」対策 `PopScope(canPop: false)` により、「ルートモーダル → プレイヤーのドロワー → 全画面最小化 → シェルモーダル（ワイドのステーションコメント含む）／サブ画面 → サイドレール展開 → `showAppConfirmDialog` 終了確認」の優先順を一元調停。
   - `PlayerOverlayHost` / `MiniPlayer` / `StationMiniPlayer`: 本文最下端の下キー→ミニプレイヤー／上キー→本文復帰の境界ハンドオフと、全画面・ドロワー展開時の裏画面 `ExcludeFocus` およびフォーカス復元を実装。
   - `FullScreenPlayerScreen`: Android と同一構造（歌詞ボタン押下で歌詞ドロワー展開）。TV 時は `PlayerCapsuleScrubBar` の左右 ±10 秒シーク（RTL でも左＝戻る）、歌詞フォント 1.25x（上限 1.85x）、Unison 歌詞での `TvUnisonAttributionBar` 常時表示を実装。
   - `StationScreen`: TV 用更新ボタン・空画面再試行ボタン、および `PageView` 外固定の前後ステーションボタン（連続切替時のフォーカス維持・境界到達時の反対側ボタン移行）を追加。
   - `SearchScreen`: 検索欄の下キー／確定／先頭左キーでの離脱を実装。
   - `YtmShelfSection`: 文字倍率拡大（1.3x）時のカルーセル高さ 9px オーバーフローを `MediaQuery.textScalerOf` 連動へ修正。
4. **既存設定統合・不要コード整理・18 ロケール整理・仕様同期**
   - `AccountPage` に TV 未ログイン時のみ「スマホでログイン」（`Scaffold`＋`SafeArea` ラップの `TvPhoneLoginView`）、`AboutSettingsPage` に TV 専用「アップデートを確認」（`showTvUpdateDialog` 連携）を統合。
   - 旧 TV 独自 5 画面（`tv_app_shell.dart`, `tv_stations_view.dart`, `tv_home_view.dart`, `tv_now_playing_view.dart`, `tv_settings_view.dart`）を削除し、未参照となった旧 TV 用 ARB 12 キーを全 18 ロケールと許可リストから整理して `flutter gen-l10n` を再生成。
   - `docs/COMMON_SPEC.md` を新構成へ同期更新。

---

## 2. 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| A1 | Android 本体 UI 一本化・旧 5 画面削除 | ウィジェットテスト `test/features/tv/tv_shell_widget_test.dart` | PASS | `docs/verifications/verify-20261229121450.md` |
| A2 | 実機 `960×540` ワイド固定・保存値耐性・横画面スイッチ非表示 | 単体・ウィジェットテスト `test/features/tv/tv_platform_test.dart`, `tv_shell_widget_test.dart` | PASS | `docs/verifications/verify-20261229121450.md` |
| A3 | 折りたたみ左サイドレール（`64dp`⇔`216dp`）・ミニプレイヤー下端／帯内中央寄せ（LTR/RTL）・グラデーション非重複・サブ画面オーバースキャン | 単体・ウィジェットテスト `tv_platform_test.dart`, `tv_shell_widget_test.dart`（`sendKeyEvent`） | PASS | `docs/verifications/verify-20261229121450.md` |
| A4 | D-pad フォーカス枠・ミニプレイヤー往復・全画面／ドロワー `ExcludeFocus`・シーク ±10 秒・検索欄／スライダー離脱・フォーカス復元 | ウィジェットテスト `tv_shell_widget_test.dart`（`sendKeyEvent`） | PASS | `docs/verifications/verify-20261229121450.md` |
| A5 | ステーション連続切替（フォーカス維持）・更新／再試行ボタン・Back 一元調停（ワイドコメントシート／サブ画面／ドロワー／終了確認） | ウィジェットテスト `tv_shell_widget_test.dart`（`sendKeyEvent`） | PASS | `docs/verifications/verify-20261229121450.md` |
| A6 | Android 準拠歌詞ドロワー・TV 文字拡大 1.25x・Unison 常時帰属バー（RTL `ar`・1.3x オーバーフローなし） | ウィジェットテスト `tv_shell_widget_test.dart` | PASS | `docs/verifications/verify-20261229121450.md` |
| A7 | 既存設定へのスマホ連携ログイン（未ログイン時のみ）＆ TV 自己更新確認統合 | ウィジェットテスト `tv_shell_widget_test.dart`・単体テスト `tv_login_*`, `tv_apk_updater_test.dart` | PASS | `docs/verifications/verify-20261229121450.md` |
| A8 | 既存スマホ UI・多言語 18 ロケール・リポジトリ全テスト回帰なし | `pwsh ~/Developments/.ai/scripts/ai-verify.ps1`（`format` / `analyze` / 全 `flutter test`） | PASS | `docs/verifications/verify-20261229121450.md` |
| A9 | Google TV 実機確認（全画面見た目・オーバースキャン・折りたたみレール・D-pad 操作・ステーション再生・同期歌詞・スマホ連携ログイン・自己更新） | Google TV 実機での手動確認 | 未検証 | 実機確認残件（PR は `Refs #162`） |

---

## 3. 監査記録

- **計画監査（独立監査・medium）**: Round 1〜Round 5 の指摘をすべて計画書へ反映し、Round 6 で `APPROVE` を取得（非ブロッキング Low 1 件の TV スナックバー左右マージン二重加算回避も実装済み）。
- **差分監査（独立監査・medium）**:
  - Round 1: `REVISE`（High 1 件・Medium 4 件・Low 7 件）→ 全 12 件およびテスト検証で判明した `TvFocusSurface` フォーカス切替時の子再マウント防止・本文 `FocusScope` 分離を修正し、`ai-verify.ps1` 再通過済み。
  - Round 2: `REVISE`（Medium 1 件: `YtmTrackTile` の操作可能 `trailingWidget` 分割、Low 1 件: `AppShell` `FocusScope` の先頭子フォーカス転送）→ 両件修正＋キー操作テスト追加、`ai-verify.ps1` 再通過済み。Round 3 再監査実施予定。

---

## 4. 残件・ロールバック

- **残件**: A9（Google TV 実機での最終目視・リモコン操作確認）。そのため PR 本文は `Refs #162` とし、Issue #162 はオープン維持とする。
- **ロールバック**: 本 PR のマージコミットを revert することで PR #184 時点の構成へ戻せる。永続データ形式・ネイティブ Android/iOS コード・暗号プロトコル・APK 検証ロジックは未変更。
