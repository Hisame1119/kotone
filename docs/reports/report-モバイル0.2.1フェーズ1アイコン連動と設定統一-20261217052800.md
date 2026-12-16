# 実施報告：モバイル版 Kotone 0.2.1 Phase 1（アイコン連動・設定統一・機能拡充）

- 日時: 2026-12-17 05:28
- 状態: **要確認**（自動検証・最終差分監査すべて合格、iOS / Android 実機確認のみ未実施）
- 計画: [docs/plans/plan-基本計画-モバイル0.2.1アイコン連動と設定統一・機能拡充-20261217015000.md](../plans/plan-基本計画-モバイル0.2.1アイコン連動と設定統一・機能拡充-20261217015000.md)
- ブランチ: `feat/mobile-0.2.1-settings-and-icon`（ベース: `main` `12be392`）
- チェックポイント: タグ `checkpoint/pre-mobile-0.2.1-phase1-20261217`
- 監査: 計画監査（REVISE 16 件 → 改訂 → APPROVE）、実装最終差分監査（高 0・中 0・低 3 → **APPROVE**、役割: 監査役）

---

## 実施内容

1. **アプリ内アプリアイコン連動**
   - 共通ウィジェット `AppIconBadge`（`lib/features/settings/presentation/widgets/app_icon_badge.dart`）を新設し、`appIconProvider` の選択アイコン（5 デザイン × 7 色 = 35 種）を即時反映・欠損時フォールバック付きで描画。
   - ホーム画面 AppBar タイトル横（`home_screen.dart`）、設定の「Kotone について」（`AboutSettingsPage`）、設定の「外観と表示」→「アプリアイコン」行へ適用。`AppIconVariant` の 28 種コメントを 35 種へ更新。
2. **設定カテゴリ・文言の PC 版統一**
   - 設定トップを PC 版の 4 グループ構成に対応づく 6 カテゴリ（再生と音質 / 歌詞と対訳 / 外観と表示 / ストレージとダウンロード / 一般・連携 / Kotone について）へ整理。既存保存キー（`*_v1`）と主要 Widget Key は互換維持。
3. **歌詞表示カスタマイズ（5 項目）**
   - 文字サイズ倍率（70〜150%）、字の太さ（7 段階）、訳・ローマ字サイズ倍率（70〜150%）、ローマ字歌詞のみ表示（`showTransliteration == false` 時は UI 非活性＋原文表示・保存値保持、ローマ字なし行は原文フォールバック）、全体タイミング調整（-5000〜+5000ms、`LyricsSettingsState.effectiveOffsetMs` で曲別調整と合算・±15000ms クランプ）を実装。
   - `LyricsLineLayoutCache`・`LyricsView`（同期・プレーン双方）・全画面プレイヤーの曲別オフセット調整シート（全体＋曲別＝合計の併記）へ反映。
4. **再生の利便性（3 項目）**
   - 自動再生の設定画面配置（キュー画面のスイッチと双方向同期）。
   - 再生速度（0.5x〜2.0x、セッション限りで起動ごとに 1.0x 復帰）：`AudioBackend.setSpeed` を全バックエンドへ追加（`NativeAudioBackend` は曲切替・フォールバック・`play()` 後の再適用に対応）。設定画面と全画面プレイヤー下部バー双方から共通シート（`playback_speed_sheet.dart`）で変更可能。
   - 音楽の再生中は画面をオンに保つ：専用 MethodChannel `ytm_lyrics_ios/keep_screen_on`（iOS `AppDelegate.swift`・Android `MainActivity.kt`）と `KeepScreenOnHost` を実装。設定 ON かつ再生中かつ `resumed` のみ有効とし、`inactive` / `hidden` / `paused` / `detached` / 一時停止 / 破棄・iOS バックグラウンド/終了時に解除。
5. **一般・コンテンツ・バージョン更新**
   - 起動時タブ選択（ホーム / 検索 / ライブラリ、`main.dart` の async 起動＋`initialStartupTabProvider` 注入で既存テスト非破壊）。
   - Explicit（露骨な表現）非表示フィルタ：`YtmTrack.isExplicit` と `YtmInnerTubeParser` の 4 パーサーメソッドでの `MUSIC_EXPLICIT_BADGE` 検出を追加し、ホーム・検索・コレクション・アーティスト・キュー追加・自動再生へ適用（ダウンロード済み曲と現在再生中の曲は除外、全曲 Explicit 時は停止＋通知）。
   - 設定 JSON エクスポート／インポート（`SettingsBackupService`）：22 キー明示ホワイトリスト（`getKeys()` 走査なし）・64 KB 上限・fail-closed 検証・事前スナップショットによる書き込み失敗ロールバック・アイコン切替失敗時のアイコンキー旧値復元と警告通知を実装。
   - `pubspec.yaml` を `0.2.1+1` へ更新、`docs/SPEC.md` へ Phase 1 仕様を追記。

---

## 検証証跡

| # | 受け入れ条件 | 手段 | 結果 | 証跡 |
| :--- | :--- | :--- | :--- | :--- |
| 1-1 | アプリ内アイコン連動（35 種存在・即時切替・欠損フォールバック） | 単体・ウィジェットテスト `test/features/settings/app_icon_badge_test.dart` | PASS | `docs/verifications/verify-20261217052500.md` |
| 1-1b | 動的アプリアイコン切替時のホーム・設定画面連動（実機） | iOS / Android 実機確認 | 未検証 | 実機ビルド後に手動確認が必要 |
| 1-2 | 設定 6 カテゴリ統一・既存 Key・保存値互換 | ウィジェットテスト `test/app/ytm_app_shell_widget_test.dart` ほか既存設定テスト全件 | PASS | `docs/verifications/verify-20261217052500.md` |
| 1-3 | 歌詞表示カスタム（サイズ・太さ・訳サイズ・`romanOnly` フォールバック/値保持） | 単体・ウィジェットテスト `test/features/lyrics/lyrics_customization_test.dart` | PASS | `docs/verifications/verify-20261217052500.md` |
| 1-4 | 全体タイミング調整の合算・クランプ・`defaultOffsetMs` 非干渉 | 単体テスト `test/features/lyrics/lyrics_customization_test.dart` | PASS | `docs/verifications/verify-20261217052500.md` |
| 1-5 | 自動再生双方向同期・再生速度（曲切替/再開維持・再起動 1.0x・位置追従） | 単体・ウィジェットテスト `test/features/settings/playback_convenience_test.dart` | PASS | `docs/verifications/verify-20261217052500.md` |
| 1-5b | iOS `AVPlayer` での曲切替・再開後の再生速度維持（実機） | iPhone 実機確認 | 未検証 | 実機ビルド後に手動確認が必要 |
| 1-6 | 画面常時オンのライフサイクル制御（`resumed` のみ ON・遷移/破棄で OFF） | ウィジェットテスト `test/features/settings/playback_convenience_test.dart` | PASS | `docs/verifications/verify-20261217052500.md` |
| 1-6b | 再生中の画面スリープ抑止（実機） | iOS / Android 実機確認 | 未検証 | 実機ビルド後に手動確認が必要 |
| 1-7 | 起動時タブ注入・Explicit 4 レンダラ検出・フィルタ・全曲 Explicit 停止 | 単体テスト `test/features/settings/general_and_explicit_test.dart` | PASS | `docs/verifications/verify-20261217052500.md` |
| 1-8 | 設定エクスポート/インポート（22 キー一致・秘密非混入・異常系拒否・ロールバック・アイコン失敗復元） | 単体テスト `test/features/settings/settings_backup_service_test.dart` | PASS | `docs/verifications/verify-20261217052500.md` |
| 1-9 | `ai-verify.ps1`（`dart format`, `flutter analyze`, `flutter test`）全合格 | `pwsh -File ~/Developments/.ai/scripts/ai-verify.ps1` | PASS | `docs/verifications/verify-20261217052500.md`（format 3s / analyze 7s / test 41s、全件合格） |

---

## 監査での軽微指摘（記録）

- 実装最終差分監査（監査役）は高 0・中 0・低 3 で **APPROVE**。
  1. `repeat all` かつ Explicit 非表示でキュー内の非 Explicit 曲が現在曲のみの場合は安全側として停止する挙動（無限ループ防止優先）。
  2. `SettingsBackupService.applyBackup` のテスト用引数 `writeOverrideForTest` は将来的に `@visibleForTesting` 整理の余地あり。
  3. `reloadAll` 失敗時はロールバック対象外（各 `reloadFromPrefs` 内で例外吸収済みのため実害小）。

---

## 実機確認手順（ユーザー確認用）

1. **アプリ内アイコン連動**: 設定 →「外観と表示」→「アプリアイコン」から別アイコンへ切り替え、ホーム画面タイトル横・設定の「Kotone について」・アイコン設定行が即座に同じアイコンへ変わることを確認。
2. **再生中の画面常時オン**: 設定 →「再生と音質」→「音楽の再生中は画面をオンに保つ」を ON にして再生し、端末の自動ロック時間を過ぎても画面が消えないこと、一時停止後は通常どおりスリープすることを確認。
3. **再生速度**: 全画面プレイヤー下部バーおよび設定から `1.25x` 等へ変更し、次曲送り・一時停止→再開後も速度が維持され、アプリ再起動で `1.0x` に戻ることを確認。
