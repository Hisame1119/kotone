# モバイル版 0.2.1 Phase 3（日英多言語化 i18n）実施報告

- 作成日: 2026-12-17
- 状態: **要確認**（機械検証・最終差分監査は全合格。iOS / Android 実機・エミュレータでの英語／日本語表示および実機更新通知ダイアログの目視確認のみ未実施）
- ブランチ: `feat/mobile-0.2.1-i18n`（ベース: `main` `72a653b`）
- チェックポイントタグ: `checkpoint/pre-mobile-0.2.1-phase3-20261217`
- 対応計画: [plan-基本計画-モバイル0.2.1アイコン連動と設定統一・機能拡充-20261217015000.md](../plans/plan-基本計画-モバイル0.2.1アイコン連動と設定統一・機能拡充-20261217015000.md)（§3.3 / Phase 3 受け入れ条件 3-1〜3-4）

## 1. 実施概要

モバイル版 Kotone 0.2.1 の 3 段階計画の最終フェーズ（Phase 3）として、日本語・英語のアプリ内多言語化（i18n）を実装しました。

1. **互換スパイク検証とローカライズ基盤（3-1）**
   - `pubspec.yaml` に `flutter_localizations`（SDK）・`intl: ^0.20.2`（`pubspec.lock` に既存のため新規外部依存ゼロ）・`generate: true` を追加し、`l10n.yaml`（基準 ARB: `lib/l10n/app_ja.arb`、生成先: `lib/l10n/generated/`、`header: "// ignore_for_file: deprecated_member_use"`）を整備しました。
   - `material_ui` / `cupertino_ui` が独自エクスポートする `GlobalMaterialLocalizations` / `GlobalCupertinoLocalizations` と `flutter_localizations` の名前衝突を回避するため、`lib/l10n/app_l10n.dart` に 4 つの delegates を合成した `kAppLocalizationsDelegates` と、`Localizations` 未注入テストでも安全に日本語へフォールバックする `context.l10n` を実装し、スパイクテスト（`test/l10n/l10n_spike_test.dart`）で互換性を検証しました。
   - `AppLocaleNotifier`（`lib/features/settings/presentation/providers/app_locale_provider.dart`、保存キー `general_app_locale_v1`: `system` / `ja` / `en`、既定 `system`）を実装し、`YtmLyricsApp` の `MaterialApp.router` と設定「一般・連携 › 一般 › 表示言語」チップへ接続しました。再起動なしで即時切替・永続化されます。

2. **日英 ARB と主要画面の多言語化（3-2）**
   - `lib/l10n/app_ja.arb` および `lib/l10n/app_en.arb` に全画面共通・ナビ・アカウント・設定 6 カテゴリ・ホーム・検索・ライブラリ・ミニ／全画面プレイヤー・メニュー・コレクション・アーティスト・更新通知・プレイグラウンドのキーを完全一致で整備しました。
   - ホームのムードチップ（`home_mood_chip_*`）や設定シートの既存 Widget Key・内部キャッシュキーは互換維持したまま、表示ラベルのみを多言語化しました。
   - 狭幅（360×800）英語ロケールでの `RenderFlex overflow` 回帰テストを設定各ページ・ナビ・主要 3 タブで追加し、全件異常なしを確認しました。

3. **更新通知・リリースノートのロケール連動（3-3）**
   - `lib/features/update/presentation/widgets/update_check_host.dart` と `version_line.dart` について、`platformDispatcher.locale` 直接参照をやめ、`appLocaleProvider.effectiveLanguageCode(...)` で解決した言語に応じて更新通知／更新完了ダイアログ文言および `ChangelogFeed` の日英リリースノートを切り替えるようにしました。

4. **設定バックアップ 25 キー化（3-4）**
   - `SettingsBackupService` の明示ホワイトリストに `general_app_locale_v1` を追加（計 25 キー）し、エクスポート正規化・fail-closed 検証（未知の言語コードは全体拒否）・ロールバック・`reloadAll`（`ref` / `container` 両経路）へ組み込みました。

5. **非競合・仕様同期**
   - `pc/` および `.github/` には一切変更を加えていません。
   - `docs/SPEC.md` に §5.6（日英多言語化仕様）を追記し、§5.4 のバックアップ許可キー数を 25 キーへ更新しました。

## 2. 検証証跡

| 検証項目 | 手段・コマンド | 結果 | 証跡 |
| :--- | :--- | :--- | :--- |
| フォーマット | `dart format --output=none --set-exit-if-changed lib test` | PASS (3s) | `docs/verifications/verify-20261217102035.md` |
| 静的解析 | `flutter analyze` | PASS (8s, 0 issues) | `docs/verifications/verify-20261217102035.md` |
| 全自動テスト | `flutter test`（606 件 + スキップ 5 件） | PASS (46s) | `docs/verifications/verify-20261217102035.md` |
| 互換スパイク・ARB 一致・切替・英語 360dp オーバーフロー・更新通知連動 | `test/l10n/l10n_spike_test.dart`, `test/l10n/app_l10n_test.dart` | PASS | 上記全テストに含む |
| 設定バックアップ 25 キー検証 | `test/features/settings/settings_backup_service_test.dart` | PASS | 上記全テストに含む |
| 最終差分監査 | 読み取り専用クロス監査（第 1 回） | **APPROVE**（高 0 件・中 0 件のブロッカー、任意メモ 2 件・低 2 件のみ） | 監査完了 |
| 実機・エミュレータ目視 | iOS / Android 実機での日英切替・更新通知表示 | **要確認**（未実施） | — |

## 3. 未確認・引き継ぎ事項

- iOS / Android 実機またはエミュレータ上での日本語／英語切替後の表示バランス・更新通知ダイアログの目視確認は未実施のため、本報告の状態は「要確認」としています。
- モバイル版 0.2.1 の Phase 1〜3 はすべて実装完了しています。安定版（0.2.0 / 0.1.48）利用者へ不要な更新通知が飛ばないよう、リリースタグ（`v*`）は作成していません。
