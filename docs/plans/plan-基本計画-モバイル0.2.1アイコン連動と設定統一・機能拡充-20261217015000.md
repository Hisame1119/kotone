# モバイル版 Kotone 0.2.1：アイコン連動・設定統一・機能拡充・外観・多言語化 基本計画

- 作成: 2026-12-17（第 2 版: 計画監査 REVISE 16 件を反映 → 再監査 APPROVE）
- 状態: 承認済み（2026-12-17、Phase 1 実装中）
- 対象リポジトリ: `Hisame1119/ytm-lyrics-ios`（ベースライン: `main` コミット `12be392fea9eff0be424dcb8b58f5536c685a3ff`）
- 対象範囲: モバイル版 Flutter（iOS / Android）および最小限のネイティブ連携（`ios/Runner/AppDelegate.swift`, `android/app/src/main/kotlin/io/github/hisame1119/ytm_lyrics/MainActivity.kt`）
- 非競合境界: 別ブランチ `feat/pc-0.2.0` の PC 版（`pc/`, `.github/workflows/ios-build.yml` 等）には一切変更を加えない。
- 公開影響: `main` マージ後のビルドは安定版（`/version.json`・`/kotone.{ipa,apk}`）を書き換えないため、手動昇格するまで既存の安定版利用者へアップデート通知は飛ばない。
- 参照レポート: `docs/reports/report-スマホ版とPC版の設定項目統一の情報整理-20261216225020.md`

---

## 1. 目的と合意事項

PC 版との設定体験・機能ギャップを縮めつつ、既存スマホ版利用者の設定互換性と使いやすさを維持した状態で 0.2.1 を段階的に実装する。

### 合意済み仕様（未決事項なし）

| 項目 | 決定内容 |
| :--- | :--- |
| 作業場所・競合回避 | PC 版スレッドの区切りを待ってから本フォルダで `main` からブランチを切る（ハーネス準拠、worktree 不使用） |
| 実装・PR 分割 | 本計画を 1 本の全体計画とし、**Phase 1〜3 の 3 段階**に分けて実装・検証・監査・PR 化する |
| アプリ内アイコン連動 | ホーム画面タイトル横アイコンに加え、「Kotone について」画面・アプリアイコン設定行でも選択中アイコン（35 種）を即時表示・連動させる |
| 設定統一の軸 | スマホ版ベースを維持しつつカテゴリ・文言・概念を PC 版と揃える。歌詞プロバイダ 10 件（Unison 先頭・全有効）、対訳既定 `ja`、既存保存キー（`*_v1`）互換維持、`update_channel` は「通常 / 早めに受け取る」を維持 |
| 歌詞表示カスタム | 文字サイズ倍率・字の太さ・対訳/ローマ字サイズ倍率・ローマ字のみ表示・全体の歌詞タイミング調整を追加 |
| 再生の利便性 | 設定画面への自動再生追加、再生速度変更（0.5x〜2.0x、PC 版同様セッション限りで起動ごとに 1.0x へ戻す、設定画面＋全画面プレイヤーの両方から操作）、再生中の画面常時オンを追加 |
| 起動時の前回状態復元 | 現行の YouTube Music 本家履歴を参照する仕組みをそのまま維持し、独自キュー復元・起動時自動再生は追加しない |
| 外観（ライト/ダーク・アクセント） | システム / ライト / ダーク切替とアクセントカラー選択（アイコンと共通の 7 色）を追加。フルスクリーン再生／歌詞画面はカバー背景の視認性のため PC 版同様に暗め表示を維持する |
| 一般・コンテンツ | 起動時の初期タブ選択、Explicit（露骨な表現）非表示フィルタ、モバイル用設定 JSON のエクスポート / インポート（ホワイトリスト方式・認証情報/秘密鍵/キャッシュ除外）を追加 |
| 多言語化（i18n） | `flutter_localizations` + `intl`（ARB / `gen-l10n`）による日英対応と、設定での言語切替（システム / 日本語 / English）を追加 |
| 今回対象外（別フェーズまたは PC 固有） | 10 バンド EQ・LUFS 音量正規化・クロスフェード・無音スキップ・モノラル/バランス、Last.fm / ListenBrainz 連携、動画再生 / SponsorBlock、ホットキー / トレイ / タイトルバー等 |

---

## 2. 段階分割と全体ロードマップ

| Phase | 目的・スコープ | ブランチ例 | 依存 |
| :--- | :--- | :--- | :--- |
| **Phase 1** | アプリ内アイコン連動＋設定カテゴリ・文言の PC 版統一＋歌詞カスタム＋再生利便性＋一般・コンテンツ＋`pubspec.yaml` を `0.2.1+1` へ更新 | `feat/mobile-0.2.1-settings-and-icon` | `main` (`12be392`) |
| **Phase 2** | 外観テーマ（システム / ライト / ダーク切替、アクセントカラー、ライト対応対象画面のテーマトークン化） | `feat/mobile-0.2.1-appearance` | Phase 1 マージ後 |
| **Phase 3** | 多言語化（`material_ui` 互換スパイク検証 → `flutter_localizations` + `intl` ARB 日英対応、表示言語切替、更新通知/更新履歴ロケール連動） | `feat/mobile-0.2.1-i18n` | Phase 2 マージ後 |

各 Phase で「チェックポイント作成 → 実装 → `ai-verify.ps1`・受け入れ条件検証 → 監査役による最終差分監査 APPROVE → 報告・SPEC・INDEX・HANDOFF 更新 → PR マージ」を完了してから次 Phase へ進む。

---

## 3. 詳細設計

### 3.1 Phase 1：アイコン連動・設定統一・機能拡充

#### A. アプリ内アプリアイコン連動
- **実データ確認済み**: `main` 上で `AppIconStyle`（5 種）× `AppIconColor`（7 色）= 35 種、`assets/icons/previews/` に 35 枚の PNG が存在することを確認済み。
- **共通ウィジェット**: `AppIconBadge`（`lib/features/settings/presentation/widgets/app_icon_badge.dart`）を新設し、`appIconProvider.select((s) => s.currentVariant)` を監視して `variant.previewAssetPath` を描画する。`errorBuilder` で `assets/branding/app_icon.png` へフォールバックする。
- **表示・連動箇所**:
  1. ホーム画面 AppBar タイトル横（`lib/features/ytm/presentation/screens/home_screen.dart`）：従来の固定 `assets/branding/app_icon.png` を `AppIconBadge(size: 28, borderRadius: 8)` に置換。
  2. 「Kotone について」画面（`AboutSettingsPage` in `account_sheet.dart`）：先頭のバージョンカード左側に `AppIconBadge(size: 48, borderRadius: 12)` を配置し、バージョン情報と並べて選択アイコンを即時反映。
  3. 設定トップの「外観と表示」→「アプリアイコン」行（`settings_app_icon_tile`）：現在選択中アイコンのサムネイル（`AppIconBadge(size: 28, borderRadius: 7)`）を表示。
- **コメント整合**: `AppIconVariant`（`app_icon_provider.dart`）の古いコメント「4 デザイン × 7 色 = 28 種」を「5 デザイン × 7 色 = 35 種」へ更新する。

#### B. 設定画面カテゴリ構成・文言の PC 版統一
PC 版の 4 グループ（リスニング / 外観 / アカウント / アプリ、`pc/locales/ja-JP/settings.ftl`）との対応関係が明確になるよう、スマホ版の設定トップ（`SettingsTopPage`）を次の 6 カテゴリへ整理する。既存 Widget Key（`settings_app_icon_tile`, `settings_about_page` 等）は回帰防止のため維持し、新規項目に明確な Key を付与する。また実装着手前に `test/` 内の旧カテゴリ文言参照（`test/app/ytm_app_shell_widget_test.dart` 等）を洗い出して新カテゴリ名に合わせて更新する。

| スマホ版カテゴリ（新） | 旧カテゴリ名 | 対応する PC 版グループ／タブ | 含まれる項目（新規は ★） |
| :--- | :--- | :--- | :--- |
| **再生と音質** | 再生と音質 | リスニング（再生・サウンド・コンテンツ） | ★自動再生（キュードロワーと同期）、★再生速度（セッション限り）、★音楽の再生中は画面をオンに保つ、音質（高音質（Premium）/ 通常）、再生履歴に記録、★露骨な表現を含む曲を非表示 |
| **歌詞と対訳** | 歌詞と対訳 | リスニング（歌詞） | 歌詞の配信元（取得順序・有効/無効、10 件・Unison 先頭）、対訳を表示、対訳の優先言語（既定 `ja`）、ローマ字・読み仮名を表示、★ローマ字歌詞のみ表示、自動ローマ字・音訳を有効化、★文字サイズ、★字の太さ、★訳・ローマ字の大きさ、★全体のタイミング調整 |
| **外観と表示** | 表示とパフォーマンス | 外観（外観・アプリアイコン） | アプリアイコン（★サムネイル連動）、（Phase 2 で ★モード、★アクセントカラーを追加）、省電力モード、横画面レイアウト、フレームタイミング計測 |
| **ストレージとダウンロード** | ストレージ | アプリ（ダウンロード・キャッシュ） | 端末内歌詞キャッシュ消去、スマートダウンロード、オフラインダウンロードすべて削除 |
| **一般・連携** | Unison / BetterLyrics | アプリ（一般・詳細）＋アカウント（連携） | ★起動時のページ（ホーム / 検索 / ライブラリ）、（Phase 3 で ★アプリの言語を追加）、★設定のエクスポート / インポート、Unison / BetterLyrics（Key ID 表示、ID エクスポート / インポート） |
| **Kotone について** | Kotone について | アプリ（アプリについて） | ★選択中アプリアイコン付きヘッダー＋バージョン表示、アップデート受け取り方（通常 / 早めに受け取る）、ライセンス・帰属表示、更新履歴、診断ログをコピー |

※ 既存の保存キー（`*_v1`）は一切変更しない。

#### C. 歌詞表示カスタマイズ（`LyricsSettingsState` / `LyricsView` / `LyricsLineLayoutCache`）
1. **文字サイズ倍率（`lyricsFontScale`）**
   - キー: `lyrics_pref_font_scale_v1`（double、既定 `1.0`、範囲 `0.70`〜`1.50`、5% 刻み、表示 `100%`）。
   - `LyricsView` の基準フォントサイズに乗算し、値変更時は `_layoutCaches`・`_measuredHeights` をクリアして再計算する。
2. **字の太さ（`lyricsFontWeight`）**
   - キー: `lyrics_pref_font_weight_v1`（string enum: `themeDefault` / `light` / `regular` / `medium` / `semiBold` / `bold` / `extraBold`、既定 `themeDefault`）。
   - `themeDefault` 時は現行どおり主行 `FontWeight.w700`・背景ボーカル `FontWeight.w600`。指定時は主行に指定ウェイトを適用し、背景ボーカルは 1 段階軽いウェイト（下限 `w300`）を適用する。変更時はレイアウトキャッシュを再計算する。
3. **訳・ローマ字の大きさ（`lyricsSubtextScale`）**
   - キー: `lyrics_pref_subtext_scale_v1`（double、既定 `1.0`、範囲 `0.70`〜`1.50`、5% 刻み、表示 `100%`）。
   - `LyricsLineLayoutCache` の対訳・ローマ字フォントサイズに乗算し、変更時はレイアウトキャッシュを再計算する。
4. **ローマ字歌詞のみ表示（`romanOnly`）**
   - キー: `lyrics_pref_roman_only_v1`（bool、既定 `false`）。
   - 固定仕様：
     - `showTransliteration == true` かつ `romanOnly == true` のとき、当該行にローマ字・音訳データがあれば原文の代わりにローマ字行をメイン位置（メイン文字サイズ・ウェイト・単語/音節ハイライト対象）で描画する。ローマ字データが無い行は原文へフォールバックし空行にしない。
     - `showTransliteration == false` のときは、UI 上で `romanOnly` スイッチを非活性（無効状態）にし、描画も常に原文とする。`romanOnly` の保存値自体は消さずに保持し、再び `showTransliteration` を ON にした際に元の選択へ戻る。
     - 設定インポートで `showTransliteration: false` かつ `romanOnly: true` の組を受け取った場合もエラーにせず受理し、上記ルールに従う。
5. **全体のタイミング調整（`globalOffsetMs`）**
   - キー: `lyrics_pref_global_offset_ms_v1`（int、既定 `0`、範囲 `-5000`〜`+5000` ms、50ms 刻み＋0 リセット）。
   - **合算位置の統一**: 現行の同期評価（`LyricsLinePainter` の `positionMsListenable.value + offsetMs` および `computeEffectivePositionMs`）と曲別オフセット（`LyricsSettingsState.offsetMs`、範囲 `-10000`〜`+10000` ms、`lyrics_offset_store.dart`）に対し、合算は `LyricsSettingsState` の算出ゲッター `int get effectiveOffsetMs => (globalOffsetMs + offsetMs).clamp(-15000, 15000);` に一本化する。
   - `LyricsView` へは `settings.effectiveOffsetMs` を渡す。`LyricsDocument.defaultOffsetMs`（LRC `[offset:]` 等）は現行の `LyricsView` で合算しておらず既存曲のズレを防ぐため、今回の合算対象には含めない（現行挙動維持）。
   - 全画面プレイヤーの曲別オフセット調整シートには「全体 ＋ 曲別 ＝ 合計」を併記して利用者が合算値を把握できるようにする。

#### D. 再生の利便性
1. **自動再生の設定画面配置**
   - 既存の `autoplayProvider`（`autoplay_enabled_v1`、既定 `true`）を「再生と音質」の先頭にも配置し、キュードロワー末尾のスイッチと双方向同期させる。
2. **再生速度（`playbackSpeed`）**
   - 永続保存なし（**セッション限り**、アプリ起動時は常に `1.0`）。`playbackSpeedProvider`（`double`、既定 `1.0`、範囲 `0.5`〜`2.0`、プリセット `0.5x, 0.75x, 1.0x, 1.25x, 1.5x, 2.0x`＋`0.05` 刻みスライダー）。
   - `AudioBackend`（`audio_backend.dart`）へ `Future<void> setSpeed(double speed)` を追加：
     - `NativeAudioBackend`: 内部フィールド `_playbackSpeed` を保持し、`handler.player.setSpeed(speed)` を呼ぶ。`_YtmAudioServiceHandler._transformEvent` はすでに `speed: player.speed` を `PlaybackState` へ出力しているためロック画面・通知メディアセッションへも自動反映される。さらに iOS `AVPlayer` で曲切替・再生再開時に `rate` が `1.0` へ戻る事象を防ぐため、`setAudioSource` 完了後および `play()` 実行後にも `_playbackSpeed != 1.0` なら `setSpeed(_playbackSpeed)` を再適用する。
     - `WebAudioBackend`: インターフェース準拠で `playbackRate` 設定（音程維持 `preservesPitch = true`）を実装する。
     - `MockAudioBackend`: `currentSpeed` を保持し、再生位置進行の単体テストで速度反映を検証可能にする。
   - 歌詞同期追従：`full_screen_player_screen.dart` の `_syncTicker` は毎フレーム `audioBackendProvider.currentPositionMs`（`just_audio` の `player.position`、内部で速度反映済み）を参照している。テストで速度変更時の `currentPositionMs` / `positionMsStream` 追従を確認する。
   - UI 配置：設定の「再生と音質」および全画面プレイヤーの両方から共通の速度選択シートを開ける（`1.0x` 以外のときはプレイヤー側に倍率バッジ表示）。
3. **音楽の再生中は画面をオンに保つ（`keepScreenOn`）**
   - キー: `playback_keep_screen_on_v1`（bool、既定 `false`）。
   - 外部パッケージを追加せず、専用 MethodChannel `ytm_lyrics_ios/keep_screen_on`（メソッド `setEnabled(bool enabled)`）を実装する：
     - iOS（`ios/Runner/AppDelegate.swift`）: `DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = enabled }`。加えて `applicationDidEnterBackground` および `applicationWillTerminate` でも `UIApplication.shared.isIdleTimerDisabled = false` を呼ぶ保険を入れる。
     - Android（`android/app/src/main/kotlin/io/github/hisame1119/ytm_lyrics/MainActivity.kt`）: `runOnUiThread { if (enabled) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }`。
   - ライフサイクル制御（`KeepScreenOnHost`、`app.dart` 配下）：
     - `keepScreenOnProvider`・再生状態（`PlayerPlaybackStatus.playing`）・`AppLifecycleState` を監視する。
     - **`keepScreenOn == true` かつ `isPlaying == true` かつ `AppLifecycleState.resumed` のときのみ `setEnabled(true)`**。
     - `inactive`（コントロールセンター／通知シェード表示中）・`hidden`・`paused`・`detached`・一時停止・停止・設定 OFF・Widget 破棄のいずれでも即座に `setEnabled(false)` を呼び、`resumed` 復帰時に条件を満たしていれば再度 `setEnabled(true)` を適用する。

#### E. 一般・コンテンツ
1. **起動時のページ（`startupTab`）**
   - キー: `general_startup_tab_v1`（string enum: `home` / `search` / `library`、既定 `home`）。
   - **初期値注入設計（既存テスト非破壊）**:
     - `initialStartupTabProvider = Provider<StartupTab>((ref) => StartupTab.home);` を定義する。
     - `lib/main.dart` の `main()` を `Future<void> main() async` にし、`WidgetsFlutterBinding.ensureInitialized()` 後に `SharedPreferences.getInstance()` から `general_startup_tab_v1` を読み込み（未保存・不正値は `StartupTab.home`）、`ProviderScope(overrides: [initialStartupTabProvider.overrideWithValue(initialTab)], child: const YtmLyricsApp())` で起動する。
     - `appRouterProvider`（`lib/app/router.dart`）では `ref.read(initialStartupTabProvider)`（`watch` ではなく `read` とし、設定変更時に稼働中の `GoRouter` が再構築されないようにする）から `initialLocation`（`/home`, `/search`, `/library`）を設定する。
     - `initialStartupTabProvider` が既定値 `StartupTab.home` を持つため、`overrides` なしで `ProviderScope(child: YtmLyricsApp())` を組む既存ウィジェットテストはすべてそのまま動作する。
     - スマホ版は未ログインでもライブラリでダウンロード済みを閲覧できるため、未ログイン時でも選択されたタブをそのまま開く。
2. **露骨な表現を含む曲を非表示（`hideExplicit`）**
   - キー: `content_hide_explicit_v1`（bool、既定 `false`）。
   - **モデル・パーサー拡張**:
     - `YtmTrack`（`ytm_models.dart`）に `final bool isExplicit;`（既定 `false`、`toJson` / `fromJson` / `copyWith` / `==` / `hashCode` 対応、既存キャッシュ JSON にキー欠落時は `false` 扱いで後方互換）を追加する。
     - `ytm_innertube_parser.dart` の実在トラック抽出 4 メソッド（`_parseResponsiveListItem`, `_parseTwoRowItem`, `_parsePlaylistPanelVideo`, `_parseTopResultCard`）すべてで、`badges` / `subtitleBadges` 内の `musicInlineBadgeRenderer.icon.iconType == 'MUSIC_EXPLICIT_BADGE'` を検出し `isExplicit: true` を設定する。
   - **フィルタ適用範囲と境界仕様**:
     - 適用対象：ホーム棚・検索結果・アルバム/プレイリスト/アーティスト画面の曲一覧（`YtmItemType.song` / `video` / `unknown` の再生可能トラック）、キュー追加、自動再生候補取得。
     - 適用除外（隠さない）：ライブラリ内のオフラインダウンロード済み曲およびユーザーが明示保存したコレクション自体。
     - 再生中・全曲 Explicit 時の挙動：設定を ON にしても再生中の曲は途中で止めず最後まで流し、次曲遷移時に `isExplicit` な曲をスキップする。キュー内の残り全曲が `isExplicit` で次曲が見つからない場合は、無限ループせず停止（`PlayerPlaybackStatus.paused` 相当で再生終了）し、「露骨な表現を含む曲をスキップしました」と一度だけ通知する。
3. **設定のエクスポート / インポート（`SettingsBackupService`）**
   - **JSON フォーマット**:
     ```json
     {
       "app": "kotone-mobile-settings",
       "version": 1,
       "exportedAt": "2026-12-17T00:00:00Z",
       "settings": { "...": "..." }
     }
     ```
   - **厳格なホワイトリスト方式（全列挙は §4）**: エクスポートもインポートも §4 で「対象」と明記した許可キーのみを扱う。`SharedPreferences.getKeys()` の総当たり走査は行わず、許可リストのキーだけを明示的に読み書きする。
   - **fail-closed 検証仕様**:
     - 入力文字列サイズ上限は **64 KB（65,536 文字）** とし、超過時は JSON パース前に拒否する。
     - JSON パース失敗、ルートが Map でない、`app != "kotone-mobile-settings"`、`version` が整数でないまたは `version != 1`、`settings` が Map でない場合は即拒否する。
     - 各許可キーごとに型と値域を検証する：
       - `double` キー: JSON の `int`（例: `1`）も `num` として受理して `toDouble()` するが、`isNaN` / `isInfinite` および範囲外は拒否。
       - `int` キー: `int` のみ受理（小数の `double` は拒否）し範囲外は拒否。
       - `bool` / `string` / `List<String>` キー: 厳密型一致かつ列挙値・要素検証を行う。
     - 1 キーでも型・値域違反があれば**全体を拒否**し既存設定を一切変更しない。将来版との前方互換のため「ホワイトリスト外の未知キー」は無視し、適用件数を結果として返す。
   - **一括反映・ロールバック・アイコン不整合防止**:
     - 全検証を通過したら、書き込み前に現行の許可キー値をメモリへスナップショット退避する。
     - `SharedPreferences` へ書き込み、途中で例外が発生した場合は退避スナップショットへ復元してエラーを返す。
     - 書き込み完了後、対象 Riverpod プロバイダを再読込（`reloadFromPrefs()` / `ref.invalidate`）し、初期ロード完了前に呼ばれても競合しないようにする。
     - `app_icon_variant_v1` が変更対象に含まれ端末が動的アイコン対応の場合、ネイティブ切替を実行する。ネイティブ切替が失敗した場合は保存値と実アイコンの乖離を防ぐため **`app_icon_variant_v1` のみ旧値へ戻したうえで**、他設定の適用は維持して警告メッセージを表示する。
   - **UI 導線**: エクスポートは `share_plus`（既存依存）での共有またはクリップボードコピー、インポートはテキスト貼り付けダイアログ＋適用前の変更件数確認ダイアログとする（新規ファイルピッカー依存は追加しない）。

#### F. バージョン番号更新
- `pubspec.yaml` の `version: 0.2.0+1` を `version: 0.2.1+1` へ更新する。あわせて `docs/SPEC.md` に本 Phase で追加した仕様を反映する（`release-notes/0.2.1.{ja,en}.md` は 0.2.1 安定版昇格準備時に作成）。

---

### 3.2 Phase 2：外観（システム / ライト / ダーク切替・アクセントカラー）

1. **外観設定プロバイダ（`appearanceProvider`）**
   - `themeMode`: キー `appearance_theme_mode_v1`（`system` / `light` / `dark`、既定 `dark` で既存ユーザーの見た目を変えない）。
   - `accentColor`: キー `appearance_accent_color_v1`（`rose`（既定 `#FF0033`）/ `sunset` / `amber` / `emerald` / `ocean` / `violet` / `mono` — アプリアイコンの 7 色パレットと一致）。
2. **暗色固定領域とライト対応領域の明確な線引き**
   - `main` 実測では `Colors.white` が 27 ファイル 424 箇所＋`Color(0xFF...)` が存在する。誤置換を避けるため領域を明確に 2 分割する：
     - **暗色固定領域（`Theme(data: buildYtmDarkTheme(seedColor))` で明示ラップ、既存視認性を維持）**: `full_screen_player_screen.dart`, `lyrics_view.dart`, `lyrics_line_painter.dart`, `ambient_background.dart`, `lyrics_playground_screen.dart`, `unison_attribution_footer.dart`。
     - **ライト対応領域（段階順にテーマトークン `ColorScheme` / `KotoneSurfaceTheme` へ移行）**:
       1. 基盤・ナビ・ミニプレイヤー：`app.dart`, `app_theme.dart`（新設）, `ui_glass.dart`, `floating_glass_nav_bar.dart`, `mini_player.dart`
       2. 設定・アカウント・更新 UI：`account_sheet.dart`, `update_dialog.dart`, `version_line.dart` 等
       3. メイン画面群：`home_screen.dart`（ライト時は `wordmark.png` をダーク色でティント）, `search_screen.dart`, `library_screen.dart`, `ytm_collection_screen.dart`, `ytm_artist_screen.dart`, ダウンロード関連画面
   - ステータスバー／ナビバーの `SystemUiOverlayStyle` はライトテーマ時に `dark` アイコンへ切り替え、フルスクリーンプレイヤー表示中は `light` アイコンを維持する。

---

### 3.3 Phase 3：多言語化（i18n・日英対応）

1. **着手時スパイク検証（必須ゲート）**
   - 本リポジトリは `material_ui` / `cupertino_ui` を直接 import している。Phase 3 実装開始の最初に、最小テストで `GlobalMaterialLocalizations.delegate`・`GlobalCupertinoLocalizations.delegate`・`GlobalWidgetsLocalizations.delegate` が `material_ui` の `MaterialApp.router` と型・実行時ともに互換動作することを検証する。万一 delegate の型不整合が起きた場合は、`AppLocalizations.delegate`＋`GlobalWidgetsLocalizations.delegate`（および必要なら薄いラッパー delegate）構成へ切り替える。
2. **依存と生成基盤**
   - `pubspec.lock` 上ですでに推移依存として存在する `flutter_localizations`（Flutter SDK）と `intl` を `pubspec.yaml` の `dependencies` に明記し、`generate: true` と `l10n.yaml` を追加する（新規の未知外部ライブラリ追加なし）。
   - `lib/l10n/app_ja.arb`（正本）と `lib/l10n/app_en.arb`（PC 版 `pc/locales/en-US/*.ftl` の語彙に合わせる）を作成し、`AppLocalizations` を生成する。
3. **表示言語設定と連動**
   - `appLocaleProvider`: キー `general_app_locale_v1`（`system` / `ja` / `en`、既定 `system`）。変更時に再起動なしで即時反映する。
   - **更新通知・更新履歴の連動修正**: 現在 `WidgetsBinding.instance.platformDispatcher.locale.languageCode` を直接参照している `lib/features/update/presentation/widgets/update_check_host.dart` および更新履歴表示箇所を、`appLocaleProvider` の有効ロケール（`system` 時は OS ロケール、`ja`/`en` 時は選択言語）を参照するよう統一する。

---

## 4. 保存キーと設定入出力ホワイトリスト（完全列挙）

### 4.1 許可キー一覧（エクスポート・インポートはこの表の「対象」のみ）

| キー | 区分 / Phase | SharedPreferences 型 | JSON 表現・値域 | 既定値 |
| :--- | :--- | :--- | :--- | :--- |
| `autoplay_enabled_v1` | 既存 / P1 | bool | bool | `true` |
| `audio_quality_v1` | 既存 / P1 | string | `"high"` \| `"normal"` | `"high"` |
| `record_playback_history_v1` | 既存 / P1 | bool | bool | `true` |
| `app_icon_variant_v1` | 既存 / P1 | string（既定時削除） | 35 種 ID（`kotone_<style>_<color>`） | `"kotone_current_rose"` |
| `library_grid_view_v1` | 既存 / P1 | bool | bool | `false` |
| `lyrics_pref_show_translation_v1` | 既存 / P1 | bool | bool | `true` |
| `lyrics_pref_show_translit_v1` | 既存 / P1 | bool | bool | `true` |
| `lyrics_pref_low_power_v1` | 既存 / P1 | bool | bool | `false` |
| `lyrics_pref_target_lang_v1` | 既存 / P1 | string | `"ja"` \| `"en"` \| `"ko"` \| `"zh-CN"` | `"ja"` |
| `lyrics_pref_auto_translit_v1` | 既存 / P1 | bool | bool | `true` |
| `lyrics_pref_perf_overlay_v1` | 既存 / P1 | bool | bool | `false` |
| `lyrics_pref_landscape_layout_v1` | 既存 / P1 | bool（未保存=端末初期値） | bool \| `null` | `null` |
| `lyrics_pref_provider_order_v1` | 既存 / P1 | string（JSON 配列） | `List<String>`（有効プロバイダ名のみ・重複不可） | 既定 10 件順 |
| `lyrics_pref_disabled_providers_v1` | 既存 / P1 | string（JSON 配列） | `List<String>`（有効プロバイダ名のみ） | `[]` |
| `lyrics_pref_font_scale_v1` | 新規 / P1 | double | number `0.70`〜`1.50` | `1.0` |
| `lyrics_pref_font_weight_v1` | 新規 / P1 | string | `themeDefault` / `light` / `regular` / `medium` / `semiBold` / `bold` / `extraBold` | `"themeDefault"` |
| `lyrics_pref_subtext_scale_v1` | 新規 / P1 | double | number `0.70`〜`1.50` | `1.0` |
| `lyrics_pref_roman_only_v1` | 新規 / P1 | bool | bool | `false` |
| `lyrics_pref_global_offset_ms_v1` | 新規 / P1 | int | integer `-5000`〜`5000` | `0` |
| `playback_keep_screen_on_v1` | 新規 / P1 | bool | bool | `false` |
| `general_startup_tab_v1` | 新規 / P1 | string | `"home"` \| `"search"` \| `"library"` | `"home"` |
| `content_hide_explicit_v1` | 新規 / P1 | bool | bool | `false` |
| `appearance_theme_mode_v1` | 新規 / P2 | string | `"system"` \| `"light"` \| `"dark"` | `"dark"` |
| `appearance_accent_color_v1` | 新規 / P2 | string | `rose` / `sunset` / `amber` / `emerald` / `ocean` / `violet` / `mono` | `"rose"` |
| `general_app_locale_v1` | 新規 / P3 | string | `"system"` \| `"ja"` \| `"en"` | `"system"` |

### 4.2 明示的に除外するキー・データ（絶対に出力・取込しない）
- `update_channel_v1`（`early` は別保存の認証情報と対になるため、単体移行による不整合を避けるため除外）
- `ytm_player_volume_v1`（モバイル UI 未搭載の内部値）
- `ytm_liked_video_ids_v1`, `ytm_recent_tracks_v1`, `ytm_search_history_v1`（履歴・高評価キャッシュ）
- `download_pending_queue_v1`, `smart_download_*_v1`, `downloads_standalone_track_ids_v1`, `lyrics_offset_ms::*`, `update_dismissed_build*`, `update_last_seen_build*`, `ytm_recent_played_at_v1`
- ログイン Cookie / 認証情報・Unison 秘密鍵 / Key ID・アップデート early 認証情報（`FlutterSecureStorage`）・歌詞キャッシュ・オフライン音源
- 再生速度（セッション限りのため保存キーなし）

---

## 5. 主な変更対象ファイル

### Phase 1
- `pubspec.yaml`（`0.2.1+1`）, `docs/SPEC.md`
- `lib/features/settings/presentation/widgets/app_icon_badge.dart`（新規）
- `lib/features/settings/presentation/providers/app_icon_provider.dart`（コメント更新）
- `lib/features/settings/presentation/providers/keep_screen_on_provider.dart`（新規）
- `lib/features/settings/presentation/providers/playback_speed_provider.dart`（新規）
- `lib/features/settings/presentation/providers/general_settings_provider.dart`（新規）
- `lib/features/settings/data/settings_backup_service.dart`（新規）
- `lib/features/settings/presentation/sheet/account_sheet.dart`
- `lib/features/ytm/presentation/screens/home_screen.dart`（アイコン連動・Explicit フィルタ）
- `lib/features/ytm/domain/ytm_models.dart`, `lib/features/ytm/data/ytm_innertube_parser.dart`
- `lib/features/ytm/presentation/screens/`（検索・コレクション・アーティスト一覧の Explicit フィルタ）
- `lib/features/lyrics/presentation/providers/lyrics_providers.dart`
- `lib/features/lyrics/presentation/widgets/lyrics_view.dart`, `lib/features/lyrics/presentation/painters/lyrics_line_painter.dart`
- `lib/features/player/data/audio_backend.dart`, `native_audio_backend.dart`, `web_audio_backend.dart`, `mock_audio_backend.dart`
- `lib/features/player/presentation/controllers/player_controller.dart`, `lib/features/player/presentation/screens/full_screen_player_screen.dart`
- `lib/app/router.dart`, `lib/app/app.dart`, `lib/main.dart`
- `ios/Runner/AppDelegate.swift`, `android/app/src/main/kotlin/io/github/hisame1119/ytm_lyrics/MainActivity.kt`
- `test/`（新規テスト追加＋カテゴリ名参照のある `test/app/ytm_app_shell_widget_test.dart` 等の更新）

### Phase 2
- `lib/features/settings/presentation/providers/appearance_provider.dart`（新規）
- `lib/app/app_theme.dart`（新規）, `lib/app/app.dart`, `lib/app/ui_glass.dart`, `lib/app/floating_glass_nav_bar.dart`
- `lib/features/player/presentation/widgets/mini_player.dart`, `lib/features/player/presentation/screens/full_screen_player_screen.dart`（暗色 Theme ラップ）
- `lib/features/settings/presentation/sheet/account_sheet.dart`, `lib/features/settings/data/settings_backup_service.dart`
- ライト対応対象の `lib/features/**/presentation/**/*.dart`（基盤→設定系→メイン画面の順で移行）
- `test/`（モード切替・アクセントカラー・ライト/ダーク輝度コントラスト・プレイヤー暗色維持テスト）

### Phase 3
- `pubspec.yaml`（`flutter_localizations`, `intl`, `generate: true`）, `l10n.yaml`（新規）
- `lib/l10n/app_ja.arb`, `lib/l10n/app_en.arb`（新規）
- `lib/features/settings/presentation/providers/app_locale_provider.dart`（新規）
- `lib/app/app.dart`, `lib/features/update/presentation/widgets/update_check_host.dart`, `lib/features/settings/data/settings_backup_service.dart`
- 全 `lib/features/**/presentation/**/*.dart`（UI 文字列移行）
- `test/`（スパイク検証・ARB キー一致・日英切替・英語オーバーフロー回帰・更新通知ロケール連動テスト）

---

## 6. 受け入れ条件と確認手段

### Phase 1 受け入れ条件
| # | 要件 | 受け入れ条件（期待結果） | 確認手段 |
| :--- | :--- | :--- | :--- |
| 1-1 | アプリ内アイコン連動 | アイコン変更時にホーム画面タイトル横・設定の「Kotone について」・アプリアイコン設定行が即座に選択アイコンへ切り替わる。全 35 種のプレビューアセットが存在し、アセット欠損時もフォールバックでクラッシュしない | 単体・ウィジェットテスト（全 35 種存在確認、デフォルト→別種→戻し、欠損フォールバック）＋実機確認 |
| 1-2 | 設定カテゴリ・文言統一 | 6 カテゴリが計画どおりの構成・名称で表示され、既存 Widget Key・既存保存値（`*_v1`）が破壊されない | ウィジェットテスト（既存設定テスト更新・全通過＋新カテゴリ遷移） |
| 1-3 | 歌詞表示カスタム | 文字サイズ（70〜150%）・字の太さ（7 段階）・対訳サイズ（70〜150%）変更でレイアウトキャッシュが再計算され反映される。`romanOnly` はローマ字がある行のみ置換し、無い行は原文へフォールバックする。`showTransliteration == false` 時は `romanOnly` が非活性かつ原文表示となり、`romanOnly` の保存値は維持される | 単体・ウィジェットテスト（最小/最大値、ローマ字なし行、`showTransliteration` 切替時の値保持） |
| 1-4 | 全体タイミング調整 | `LyricsSettingsState.effectiveOffsetMs` が `globalOffsetMs`（-5000〜+5000ms）と曲別 `offsetMs`（-10000〜+10000ms）を合算・±15000ms クランプし、`LyricsView` へ渡される。`defaultOffsetMs` の扱いに回帰がない | 単体・ウィジェットテスト（負/0/正の合算、境界超過クランプ、0 リセット） |
| 1-5 | 自動再生・再生速度 | 自動再生が設定画面とキュードロワーで双方向同期する。再生速度（0.5x〜2.0x）が設定画面・全画面プレイヤーの両方から変更でき、曲切替・`play()` 再開後も維持され、再起動時は 1.0x に戻る。速度変更に `currentPositionMs` / `positionMsStream` と歌詞同期が追従する | 単体・ウィジェットテスト（速度変更→次曲遷移→再開→再初期化 1.0x、補間/位置進行検証） |
| 1-6 | 再生中の画面常時オン | 設定 ON かつ再生中かつ `resumed` のときのみ MethodChannel `setEnabled(true)` が呼ばれ、一時停止・停止・設定 OFF・`inactive`/`hidden`/`paused`/`detached` 遷移・破棄で `setEnabled(false)`、`resumed` 復帰で再適用される | 単体・ウィジェットテスト（モック MethodChannel で全ライフサイクル遷移検証）＋実機確認 |
| 1-7 | 起動時タブ・Explicit 非表示 | 保存した起動時タブ（home/search/library、不正値は home）で初期表示され、既存テスト（`overrides` なし）が壊れない。4 パーサーメソッドで `MUSIC_EXPLICIT_BADGE` が検出され、`hideExplicit == true` 時に一覧・検索・自動再生から除外される（ダウンロード済み曲は除外しない）。再生中の曲は中断されず、全曲 Explicit でも無限ループせず停止・通知される | 単体・ウィジェットテスト（起動注入・既存テスト回帰・4 レンダラパース・全曲 Explicit 停止） |
| 1-8 | 設定エクスポート / インポート | 出力 JSON のキー集合が §4.1 許可リストの部分集合であり、除外キー・秘密情報が一切含まれない。64 KB 超過・破損 JSON・別アプリ・未対応版・型違い（int 期待に小数、double に NaN/Infinity）・範囲外は全体拒否され既存値が変わらない。未知キーは無視。途中失敗時は旧値へロールバック。アイコン切替失敗時はアイコンキーのみ旧値へ戻し他設定は反映・警告表示 | 単体・ウィジェットテスト（許可集合一致、秘密キー混在環境での非混入、全異常系、ロールバック、アイコン失敗時挙動） |
| 1-9 | 機械検証・回帰 | `pwsh ~/Developments/.ai/scripts/ai-verify.ps1`（`dart format`, `flutter analyze`, `flutter test`）が全合格 | `ai-verify.ps1` 実行ログ（`docs/verifications/`） |

### Phase 2 受け入れ条件
| # | 要件 | 受け入れ条件（期待結果） | 確認手段 |
| :--- | :--- | :--- | :--- |
| 2-1 | モード・アクセント切替 | システム / ライト / ダーク（既定ダーク）と 7 色アクセントが即時反映・永続化される | ウィジェットテスト＋エミュレータ撮影 |
| 2-2 | ライト視認性・プレイヤー固定 | ライトモード時の主要画面（ホーム・検索・ライブラリ・設定・ミニプレイヤー）で前景/背景の輝度差が確保され白文字同化がない。フルスクリーンプレイヤー・歌詞画面はライトモードでも暗色 `Theme` を維持する | ウィジェットテスト（主要画面の輝度検証＋プレイヤー暗色固定検証）＋エミュレータ撮影＋実機確認 |
| 2-3 | 機械検証・回帰 | `ai-verify.ps1` 全合格、設定入出力に外観 2 キーが追加されている | `ai-verify.ps1` 実行ログ |

### Phase 3 受け入れ条件
| # | 要件 | 受け入れ条件（期待結果） | 確認手段 |
| :--- | :--- | :--- | :--- |
| 3-1 | `material_ui` 互換スパイク | `flutter_localizations` の delegate 構成が `material_ui` の `MaterialApp.router` でエラーなく動作する | スパイク単体・ウィジェットテスト |
| 3-2 | 日英切替・崩れ防止 | システム / 日本語 / English が再起動なしで即時切替・永続化され、`app_ja.arb` と `app_en.arb` のキーが完全一致し、英語表示時に主要画面で `RenderFlex overflow` が起きない | テスト（ARB キー一致検証＋英語ロケールでの主要画面ウィジェットテスト）＋エミュレータ撮影 |
| 3-3 | 更新通知・更新履歴連動 | `update_check_host.dart` と更新履歴表示が `appLocaleProvider` の選択言語に従い日英ノートを切り替える | ウィジェットテスト |
| 3-4 | 機械検証・回帰 | `ai-verify.ps1` 全合格、設定入出力に言語キーが追加されている | `ai-verify.ps1` 実行ログ |

---

## 7. リスクと対策

1. **PC 版ブランチ（`feat/pc-0.2.0`）との競合**:
   - 対策: PC 版スレッドの区切り後に本フォルダを `main` に切り替えて作業する。`pc/`・`.github/` には触れない。`docs/INDEX.md`・`docs/SPEC.md` は `main` ベースで最小限の更新にとどめる。
2. **依存関係とオフライン検証**:
   - 対策: Phase 1〜2 は新規外部パッケージ依存ゼロ。Phase 3 はすでに `pubspec.lock` に存在する Flutter SDK 同梱 `flutter_localizations` と `intl` のみ直接依存へ明記し、着手前に `material_ui` 互換スパイクを通す。
3. **ライトモード置換の抜け漏れ（Phase 2）**:
   - 対策: 全画面プレイヤー・歌詞系を暗色 `Theme` ラップで安全に隔離し、ライト対応対象を「基盤 → 設定系 → メイン画面」の 3 段階に絞って順次移行・輝度検証テスト・エミュレータ撮影を行う。
4. **実機確認が必要な項目**:
   - 動的アプリアイコン切替、画面常時オン（スリープ抑止）、iOS `AVPlayer` の再生速度維持、ライトモード実画面視認性は、自動テスト＋エミュレータ確認に加え、実機確認手順を報告書に明記する（実機未確認項目が残る間は報告書・HANDOFF のステータスを「要確認」とする）。

---

## 8. 戻し方

- 各 Phase の着手前にチェックポイントタグ（例: `checkpoint/pre-mobile-0.2.1-phase1-yyyymmdd`）と専用ブランチを作成する。
- 問題発生時はチェックポイントタグへ戻すか PR をリバートして完全に復元できる。
- 新規保存キーは旧版アプリが参照しないため、ダウングレードしても旧版の動作に影響しない。また既存キー（`autoplay_enabled_v1`・`lyrics_pref_*` 等）には旧版が解釈できない新値を書き込まないため、後方互換が保たれる。
