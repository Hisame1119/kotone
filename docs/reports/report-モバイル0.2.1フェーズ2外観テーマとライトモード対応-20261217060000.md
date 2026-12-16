# モバイル版 0.2.1 Phase 2（外観テーマ・アクセントカラー・ライトモード対応）実施報告

- 作成日: 2026-12-17
- ステータス: **要確認**（機械検証および最終差分監査は全合格。エミュレータ／実機でのライトモード画面目視およびステータスバー切替確認が未実施のため）
- 対象ブランチ: `feat/mobile-0.2.1-appearance`（チェックポイント: `checkpoint/pre-mobile-0.2.1-phase2-20261217`、ベース: `main` = `4886dab`）
- 関連計画: [plan-基本計画-モバイル0.2.1アイコン連動と設定統一・機能拡充-20261217015000.md](../plans/plan-基本計画-モバイル0.2.1アイコン連動と設定統一・機能拡充-20261217015000.md)
- 技術仕様書: [docs/SPEC.md](../SPEC.md)

---

## 1. 実施概要

1. **外観設定プロバイダ（`lib/features/settings/presentation/providers/appearance_provider.dart`）**
   - `appThemeModeProvider`（キー `appearance_theme_mode_v1`、`system` / `light` / `dark`、既定 `dark`）および `appAccentColorProvider`（キー `appearance_accent_color_v1`、アプリアイコンと一致する 7 色 `rose` / `sunset` / `amber` / `emerald` / `ocean` / `violet` / `mono`、既定 `rose` `#FF0033`）を新設。
   - 起動時非同期ロードとユーザー操作・設定インポート時の競合を防ぐ `_userModified` ガード、および `reloadFromPrefs()` を実装。
   - 各アクセント色の `onAccentFor` は白・暗色（`#12131A`）のうちコントラスト比が高い側を自動選定し、7 色すべてでライト・ダーク双方の視認性を確保。
2. **テーマトークン基盤と暗色固定領域（`lib/app/app_theme.dart` / `app.dart` / `router.dart` / `full_screen_player_screen.dart`）**
   - `KotoneSurfaceTheme`（`ThemeExtension`）・`buildYtmDarkTheme`・`buildYtmLightTheme` を新設し、`YtmLyricsApp` の `theme` / `darkTheme` / `themeMode` および `AnnotatedRegion<SystemUiOverlayStyle>` を連動。
   - `FullScreenPlayerScreen` と `_PlaygroundRouteScreen` はライトモード時でも暗色 `Theme` と明色ステータスバーアイコンを維持。`FullScreenPlayerScreen` は `overlayProgress` 変化でウィジェット階層が変わらない同一 `AnnotatedRegion -> Theme` 構造とし、遷移時の `ScrollController` 多重アタッチを防止。
3. **ライトモード対応移行（基盤 → 設定・更新・ログイン → メイン画面）**
   - 基盤・ガラス面・ナビ・ミニプレイヤー: `ui_glass.dart`, `floating_glass_nav_bar.dart`, `app_shell.dart`, `mini_player.dart`, `player_overlay_host.dart`
   - 設定・アカウント・更新・ログイン: `account_sheet.dart`（外観と表示カテゴリへテーマモード 3 択・アクセントカラー 7 色スウォッチを追加）, `sheet_route.dart`, `playback_speed_sheet.dart`, `app_icon_badge.dart`, `update_check_host.dart`, `version_line.dart`, `ytm_webview_login_screen.dart`, `ytm_webview_login_io.dart`
   - メイン画面・共通ウィジェット: `home_screen.dart`（ライト時に `wordmark.png` を暗色 `BlendMode.srcIn` ティント）, `search_screen.dart`, `library_screen.dart`, `ytm_collection_screen.dart`, `ytm_artist_screen.dart`, `account_settings_button.dart`, `ytm_track_tile.dart`, `library_collection_row.dart`, `ytm_shelf_section.dart`, `ytm_menu_sheet.dart`, `ytm_artwork.dart`, `ytm_playlist_actions.dart`, `library_collection_menu.dart`
4. **設定バックアップ拡張（`lib/features/settings/data/settings_backup_service.dart`）**
   - 許可ホワイトリストへ `appearance_theme_mode_v1`・`appearance_accent_color_v1` を追加（計 24 キー）、エクスポート・fail-closed 検証・スナップショットロールバック・`reloadAll`（`ref` / `container` 両経路）へ統合。テスト専用引数 `writeOverrideForTest` へ `@visibleForTesting` を付与。

---

## 2. 検証証跡

| 受け入れ条件 | 確認手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- |
| 2-1: システム / ライト / ダーク切替と 7 色アクセントの即時反映・永続化 | 単体・ウィジェットテスト（既定値・全 3 モード・全 7 色・不正値フォールバック・UI 切替・再読込） | **PASS**（エミュレータ撮影は未実施） | `test/features/settings/appearance_theme_test.dart`（`verify-20261217055631.md`） |
| 2-2: ライトモード視認性（輝度差確保・白文字同化なし・wordmark ティント）とプレイヤー暗色維持 | ウィジェットテスト（7 色全コントラスト比検査、ホーム/検索/ライブラリ/ミニプレイヤー/ナビバーのライト描画検証、`FullScreenPlayerScreen` 暗色 `Theme`・ステータスバー検証） | **PASS**（エミュレータ／実機目視は未実施） | `test/features/settings/appearance_theme_test.dart`（`verify-20261217055631.md`） |
| 2-3: 機械検証・回帰および設定入出力への外観 2 キー追加 | `ai-verify.ps1`（`dart format`, `flutter analyze`, 全 `flutter test`）＋バックアップ 24 キーテスト（正常・異常値拒否・秘密非混入） | **PASS** | `docs/verifications/verify-20261217055631.md`、`test/features/settings/settings_backup_service_test.dart` |
| 最終差分監査 | 監査役による読み取り専用レビュー（第 1 回） | **APPROVE**（高 0・中 0・低 2） | 観点 1〜5 すべて適合、`pc/`・`.github/` 非変更 |

---

## 3. 実機・エミュレータ確認手順（要確認項目）

1. 設定「外観と表示」でテーマを「ライト」へ切り替え、ホーム（`wordmark.png` 暗色表示・ムードチップ・3×3・棚）・検索・ライブラリ・コレクション・アーティスト・設定シート・ミニプレイヤー・下部ナビバーに白文字同化や不自然な黒帯がないことを確認する。
2. アクセントカラー 7 色（特に「モノクロ」「アンバー」「オーシャン」）をライト・ダーク両方で切り替え、選択中タブ・再生中タイトル・チップ・チェックマークの視認性を確認する。
3. ライトモードのまま曲を再生して全画面プレイヤー・歌詞画面を開き、背景・文字が暗色固定でありステータスバーアイコンが明色へ切り替わること、および閉じると暗色ステータスバーアイコンへ戻ることを確認する。
