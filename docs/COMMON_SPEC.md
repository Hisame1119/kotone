# 共通仕様（COMMON_SPEC）

実装前に読んで守る規約。`main` の実コードを正とし、ここと食い違えばコードを確認してこのファイルを直す。毎回このファイルを上書き更新する（日付付きの写しは作らない。経緯は Git・`docs/plans/`・`docs/reports/`）。

- 基準: `main` `200d528`＋段階D（ホーム・最近再生の単曲再生統一）（2026-12-21）＋#93（ステーション専用プレイヤー、2026-12-22）
- 製品全体の設計・歌詞仕様の詳細: `docs/SPEC.md`
- 作業ルール（計画・監査・報告・コミット名義）: グローバルルールと `docs/HANDOFF.md`

---

## 0. 着工前チェック（監査で毎回差し戻される点）

1. 下記「4. 再利用すべき共通部品」に同じ役割の部品があれば使う。新しく作らない。
2. 寸法を変えるときは、その寸法を前提にした**見積もり値・釣り合い余白・位置の定数**と、テストの `expect` で比べる値を同じ変更で直す（「5. 同時更新が必要なファイル群」）。
3. 文言は ARB に足す。18 ロケールすべてに入れ、用語集に従う（「1.3 多言語」）。日本語の直書きは `test/l10n/hardcoded_japanese_test.dart` で落ちる。
4. 永続化・ダウンロード・再生の状態に触るときは「2. 正本」「3. 不変条件」の該当行を読み、順序と競合の規則を守る。
5. 狭幅 360pt・RTL（ar）・文字拡大 1.3・横長レイアウト（915×412 など）でオーバーフローしないことを確認する。既存の一式テストがある（`test/l10n/locale_final_acceptance_test.dart`、`test/l10n/rtl_layout_test.dart`、`test/app/ytm_app_shell_widget_test.dart` の `Landscape layout phase 3`）。
6. 完了の条件は `pwsh ~/Developments/.ai/scripts/ai-verify.ps1` の全通過（`.agents/verify.json`: `dart format --output=none --set-exit-if-changed lib test` → `flutter analyze` → `flutter test`）と、受け入れ基準ごとの証拠。

---

## 1. UI/UX 共通仕様

### 1.1 タップ領域・当たり判定

- タップ領域は 44×44pt 以上。定数と部品は `lib/app/tap_target.dart` だけを使う。
  - `kMinTapTarget`（44）、`kMinTapTargetConstraints`（`IconButton` の `constraints` 用）。
  - `MinTapTarget`: 見た目の子をそのまま中央に置き、外側 44 でタップを受ける。`semanticLabel` を渡すと読み上げを外側にまとめ、内側の読み上げは除外する。
- **見た目は変えず、タップ領域だけ広げる。** 背景のあるボタン（ピル・円）は、見た目の部品を `IgnorePointer` で下に敷き、44 のボタンを重ねる（例: `full_screen_player_screen.dart` の `_BottomActionIcon` はピル 46×36＋タップ 46×44、`sheet_route.dart` の `SheetCircleButton` は円 34＋タップ 44）。
- 40・34・36 などの固定寸法でタップ領域を書かない。`MaterialTapTargetSize.shrinkWrap` を使う場合は `minimumSize` を `kMinTapTarget` にする。
- `IconButton` の実際のタップ領域は `constraints` だけでは決まらない。Android・iOS では既定の余白で 48 まで広がるが、Windows・パソコンのブラウザでは広がらない。また、親の高さが 44 未満だと、どの環境でもその高さに抑えられる。`constraints` を `kMinTapTargetConstraints` にし、親にも 44 以上の高さを持たせる（例: `search_screen.dart` の `_SearchFieldPill` は枠 42＋列 44）。確認は `test/app/small_tap_targets_test.dart` のように Android・iOS・Windows で行う。
- 隣接ボタンはタップ領域を重ねない。誤操作の影響が大きい対（歌詞ヘッダーの高評価・低評価）は中心間距離 44 以上で隣接させる。
- 文字列の一部がリンクの行（`TextSpan` の一部を押す）は、行の高さを変えずに当たり判定を重ねる。再生中画面のアーティスト・アルバム行は `lib/features/player/presentation/widgets/track_artist_album_line.dart`:
  - 断片は `buildTrackArtistAlbumSegments` で 1 か所から作り、表示 `TrackArtistAlbumLine` と当たり判定 `TrackArtistAlbumHitLayer` で共有する。
  - 当たり判定はタイトル列に `Stack`＋`Positioned.fill` で重ね、描画と同じスタイル・`textScaler`・`textAlign`・文字方向・幅の `TextPainter` で各名前の範囲を求め、高さ 44 の箱を行の下端にそろえて置く。
  - 表示側の `Text.rich` は読み上げ除外・`TapGestureRecognizer` なし。名前が 1 つも無い行だけ表示側が読み上げを持つ。
- メインプレイヤーのタイトル行にある高評価（ハート）ボタンは `_buildMainPlayerLikeButton`（`full_screen_player_screen.dart`）に分離し、タップ領域 `44×44` の下部に件数用の領域を常時確保（全体 `44×54`、件数の有無で行の高さ・中央揃えを変えない、表示は `formatCompactLikeCount` の `K`/`M`/`B`/`T` 固定・0 は非表示、読み上げは `playerLikeCount`）。`QueueMiniBar`（`_buildLikeButton`）および `MiniPlayer` には件数を出さない。
- スクロールでタブバーを折りたたむのは仕様（`lib/app/nav_bar_scroll_tracker.dart` の `NavBarScrollTracker`）。折りたたみ中は元のタブ位置にミニプレイヤーが広がる。
- リスト末尾の余白は `PlayerArtworkLayout.floatingBottomInset(isMainTabRoute:, miniPlayerCount:)`＋`MediaQuery.paddingOf(context).bottom`（`player_overlay_provider.dart`）。段数は `miniPlayerCountProvider`（0・1・2）を渡す。ステーション再生中に曲もあると 2 段で、余白・メッセージの位置・下部のぼかし帯（`appBottomChromeHeight`）が 66pt 増える（#252）。スクロール途中に行がミニプレイヤー・タブの下へ潜るのは仕様。
- Android（非 TV）の戻る操作（#309）: 優先順は「ルートモーダル／設定シート・ダイアログ → プレイヤーのシート（歌詞・キュー・おすすめ）→ 全画面プレイヤー格納 → サブ画面／シェルモーダル → タブ内状態（検索結果・入力中→検索スタートページ、ステーション 16:9 展開→縦表示）→ ホーム（`/home`）→ アプリ終了」。`PlayerOverlayController` は目標状態（`_OverlayTarget`）で `isOpenForBack` を判定し（`animateTo(0.0)` の `AnimationStatus.forward` に依存しない）、展開前半は即格納・格納途中の 2 回目は裏のサブ画面・タブへ通す。`PlayerOverlayHost` は `Router` あり非 TV 時のみ `BackButtonListener` でサブ画面上の全画面プレイヤーを裏のサブ画面より優先し（ルートモーダルは `rootNavigator.canPop()` で常に最優先）、内側 `shellNavigator` の `NavigationNotification.canHandlePop` を `_shellCanHandlePop` へ引き継いでルート側 `PopScope.canPop` に含めることで、非ホームタブ／サブ画面上でプレイヤー格納後やルートモーダル終了後も `SystemNavigator.setFrameworkHandlesBack(true)` を維持する。`AppShell`（非 TV）はホーム以外で `PopScope(canPop: false)` を持ち、配下タブ固有の戻る処理は `onRegisterBackHandler` で登録する（`StationScreen` の既存 `PopScope` は `widget.isPageVisible` とマイクロタスクガードで調停する）。TV モード（`TvBackCoordinator`）と iOS の戻る挙動は変えない。

### 1.2 アクセシビリティ

- アイコンだけのボタンには読み上げ名を付ける。`IconButton.tooltip` だけでは iOS の読み上げ名が空になった実績がある（build188 のダウンロードボタン）ため、主要操作は `Semantics(label:, button: true)` を明示し、内側は `excludeSemantics: true` で二重にしない。
  - 再生／一時停止: `Key('player_play_pause_semantics')`、ラベルは `commonPlay`／`commonPause`／読み込み中 `menuLoading`。
  - ダウンロード: `Key('player_download_semantics')`、ラベルはツールチップと同じ文言（状態・待機順序を含む）。
- 選択状態のあるチップは `MinTapTarget(selected:)` で選択状態を読み上げに出す。
- 検索画面の種類チップ（`SearchScreen`）はアイコンと文字ラベル（`searchFilter*`）を並べて横スクロール表示し、固定高さにせず文字拡大に合わせて伸ばす（#347）。
- 設定シートのヘッダー（`SheetHeaderBar`）は、先頭側に戻る（`SheetCircleButton` 塗りあり）、下位ページの末尾側に閉じる（`filled: false`、シート全体を閉じる）。配置は変えない。両端の置き位置は見た目の円の端が 12 になる 7（`_edgeInset`）。
- 破壊的操作（ログアウト・削除）は確認ダイアログを挟む（`account_sheet.dart` の `_confirmSignOut`、`destructive: true`）。
- 再生時間 `mm:ss`、シークバー、再生操作の並びは RTL でも反転しない（`Directionality(textDirection: TextDirection.ltr)` で固定）。

### 1.3 多言語（i18n）

- ロケールは 18: ja（テンプレート `lib/l10n/app_ja.arb`）、en、ko、zh、zh_Hant、ar、es、pt、fr、de、it、ru、uk、hi、id、th、vi、tr。生成は `l10n.yaml`（出力 `lib/l10n/generated/`、クラス `AppLocalizations`）。
- 表示言語の選択肢は `AppLocaleOption`（`app_locale_provider.dart`、system＋18）。iOS の宣言は `ios/Runner/Info.plist` の `CFBundleLocalizations`。
- 新規キーの必須手順:
  1. `app_ja.arb` にキーと `@キー` メタデータ（表示画面・品詞・プレースホルダの意味）を足す。
  2. 残り 17 ロケールすべてに同じキーを足す。空文字・未翻訳を残さない。
  3. 英語と同じ値にする場合は、`test/l10n/arb_consistency_test.dart` の許可リスト（ロケールとキーの組）に理由付きで足す。
  4. 定訳が新しく決まったら `lib/l10n/glossary.md` に追記し、スポットチェック表の対象なら表も更新する。
  5. `flutter gen-l10n`（または `flutter pub get` 時の生成）後に `test/l10n/` 一式を通す。
- `test/l10n/arb_consistency_test.dart` が強制すること: ロケール集合の一致（ARB・生成物・enum）、キー集合の完全一致、ICU 構文・プレースホルダ名と型・複数形カテゴリの整合、英語同一値は許可リストのみ、非ラテン文字ロケールの文字体系、用語集スポットチェック。
- 用語統一: `lib/l10n/glossary.md`（核用語、訳さない固有名詞、文体方針、数字・表記）。ラベルは名詞、ボタンは動詞。感嘆符なし。数を含む文は ICU 複数形。
- 表示言語は、歌詞の対訳言語・ローマ字設定・YouTube Music への検索クエリ・InnerTube のリクエスト言語を変えない。ムード名・ジャンル名は表示ラベルだけ訳し、クエリ文字列は固定。
- エラー文言は `AppMessage`／`AppMessageKind`（`lib/core/app_message.dart`）で種別として持ち、表示時に `app_message_l10n.dart` で翻訳する。例外文字列を直接表示しない。
- 件数・日付・時刻はロケール整形（`lib/l10n/locale_format.dart`）。再生時間・容量単位・ビットレート・バージョン番号はラテン数字のまま。

### 1.4 描画制約・アセット

- 背景のブラーは `shaders/ambient_blur.frag`（`pubspec.yaml` の `shaders:` に登録）を `ambient_background.dart` で `FragmentProgram.fromAsset` から使い、入力はジャケットを縮小した 128px テクスチャ（`_artworkTexSize`）。テクスチャ差し替え・削除・配色変更・シェーダー初回ロードは表示中の混合率・重み・配色から連続に遷移する一回限りのクロスフェード（33ms 刻み、約 0.6 秒、完了で停止）で即時切替をしない。定常更新は PC（ブラウザを含む）だけ約 30Hz で行い、スマホのブラウザと iOS / Android アプリ（タブレット・TV を含む）は発熱対策で静止させる（`AmbientBackgroundWidget.hasSteadyMotion`。画面幅ではなく `defaultTargetPlatform` で判定し、上のクロスフェードは静止する端末でも行う）。ネイティブ（`!kIsWeb`）の静止端末および省電力時は遷移完了後に実画面比（長辺 256px・短辺 8px 刻み）の同期オフスクリーン焼き込み（`Picture.toImageSync`）へ切り替え、毎フレームのフラグメントシェーダー再実行を避ける（Web の CanvasKit は対象外、PC の動的／一時停止時は現行ライブシェーダー維持）。Google TV（`preferStaticBake: true`）では初回・遷移中を含め常時この低解像度焼き込み画像同士のクロスフェードで描画し、全画面ライブシェーダーを実行しない。`FragmentShader` は State が 1 個だけ保持して使い回し、`paint` 内で作らず、明示的に `dispose` もしない（Web の CanvasKit では描画済みの Picture が uniform 領域を参照し続け、先に解放されると背景が黒や砂嵐になる。#388）。歌詞位置同期は Web と Google TV で約 30Hz（33ms）へ間引く。遷移完了後は片側サンプルのみ、重み 0 ではサンプルしない。全画面プレイヤーが閉じている等の完全非表示（`visible: false`）では遷移も止めてフレームを発生させず、表示に戻った時点で続きから遷移する。
- Google TV（`isTvModeProvider == true`）は省電力モード設定（`effectiveLowPowerProvider`）に関係なく常時軽量描画を適用する（先読み・動画画質上限・発熱バッジ・ステーション稼働確認には波及させない）: `LyricsView` の `ShaderMask`・非アクティブ行ブラー／濃淡／拡大・グロー・`LyricsLinePainter` の `saveLayer` 省略、`AutoScrollText` 静止、`TvNavRail`／`TvFocusable` の即応切替と影省略、`MiniPlayer`／`StationMiniPlayer` の影と小サムネイル動画停止、`lib/main.dart` の `configureTvImageCache` による画像キャッシュ上限（32 MiB / 150 件）。
- 大きな半径の `BackdropFilter`／`ImageFilter.blur` を毎フレーム、または歌詞の全行に掛けない。歌詞行の描画は事前レイアウトのキャッシュと可視行だけの描画（`docs/SPEC.md` 6.4）。一時メッセージ窓（`AppGlassMessageSurface`）の `floating` はぼかし半径 16（省電力時・Android はぼかしなし＋高不透明度色面）、`inline` バナーはぼかしなし（`enableBlur: false`）。
- 省電力（`lowPowerMode`／発熱対策 `thermal_power_provider.dart` の `effectiveLowPowerProvider`）が有効なときは、アニメーション・ブラーを止める側に倒す。新しい常時アニメーションはこの判定に従う。自動省電力（#95・#240）は、設定 ON かつ発熱段階が serious 以上のとき充電状態によらず入り、fair 以下・unknown・設定 OFF で切れる。
- ダウンロードページの 3 リストの絵は同梱アセット固定（`download_models.dart` の定数、`pubspec.yaml` に個別登録）:
  - 最近再生した曲: `recentlyPlayedArtworkAsset` = `assets/downloads/recently_played.png`
  - ダウンロードミックス: `downloadMixArtworkAsset` = `assets/downloads/download_mix.png`
  - ダウンロードした曲: `downloadedSongsArtworkAsset` = `assets/downloads/downloaded_songs.png`
- まとまりの絵の解決は `DownloadsState.collectionArtworkUrlFor` だけを通す。上の 3 リストは同梱アセットを最優先し、代表曲のジャケットへ戻さない（行・グリッド・ヘッダー・メニューで同じ）。新しいアセットは `pubspec.yaml` へ個別に登録する。
- 起動スプラッシュ（#223・#244・#270、`lib/app/startup_splash_overlay.dart`）: iOS / Android のコールド起動時のみ有効（TV モード・PC・Web は対象外で `startupTabReadyProvider` も未購読）。`lib/main.dart` で `StartupTab`・`AppThemeModeOption`・`AppAccentColorOption`・`AppIconVariant` を `runApp` 前に事前読込・解決済みアイコン画像を事前デコード（上限 250ms・失敗時フォールバック）し、選択中のテーマに合う `AppIconBadge`（96pt）を中央に表示する。背景は 1 フレーム目から不透明で、ネイティブ起動画面と同じ `StartupSplashOverlay.launchBackground`（`#030306`）から `context.kotoneTheme.scaffoldBg`（ライト `#F5F6FA` / ダーク `#030306`）へ、アイコンの不透明度 0→1 と同じ `AppMotion.medium`（240ms）で 1 回だけ移り、待機中は保持する（反復・拡大縮小なし）。アニメーション軽減時と、初回フレーム前に解除が始まっているときは最初から完了状態にする。途中で解除が始まったら背景とアイコンはその値で止め、解除を遅らせない。表示中は全面タップ吸収＋`BlockSemantics` で下層の露出を防ぎ、認証完了＋起動タブ表示可能（Riverpod 3.x の自動再試行中エラーも含む `hasValue || hasError`、ライブラリは未ログイン即解除・ログイン時は項目ありまたは初回リモート完了）の後、`StartupSplashThumbnailTracker` で画面内に見えている非同梱 `YtmArtwork`（`assets/` 同梱画像は追跡対象外、上端→左端順・`effective` URL 重複排除・先頭最大 12 件）の約 80%（`ceil(count * 0.8)`）が描画完了またはエラー終端に達するまで待機する（可視 0 件は即解除、可視 1 件以上は `SmoothContentSwitcher` 切替安定待ち 280ms・データ完了後最大 3 秒・全体最大 10 秒の内数）。解除時は `AppMotion.medium`（240ms、アニメーション軽減時は即時）フェードアウト開始と同時に操作透過し、完了後にアンマウント（ウォーム復帰では再表示しない）。ネイティブ起動画面はアプリのテーマもアイコンも反映できないため、OS 外観に関係なく `#030306` の無地に固定する（iOS は `LaunchBackground.colorset` の両外観と `LaunchScreen.storyboard` / `Main.storyboard` の予備色、Android は `values/`・`values-night/` の `launch_background_color`。`launchBackground` を含めて同時に更新する）。iOS に静的アイコンは置かない（代替アイコン選択時に既定アイコンから切り替わって見えるため #256 の方式を廃止）。Android のスタイルの親は標準ダイアログへの影響を避けるため OS 外観別のまま変えない。Android 11 以下は選択中アイコンを静的表示できないため無地背景、Android 12+（`values-v31`）は `windowSplashScreenAnimatedIcon` を上書きせず起動 `<activity-alias>` のアダプティブアイコン表示を活かす。

---

## 2. データ管理・永続化・正本

### 2.1 正本と解決順

| データ | 正本 | 解決・規則 |
|---|---|---|
| ダウンロード曲の尺 | ダウンロード記録 `DownloadedTrackRecord.durationMs`（保存時のストリーム尺） | `resolveDuration`（`lib/features/player/domain/duration_resolution.dart`）: ストリーム尺 ＞ 記録 ms ＞ 記録の `track.durationSeconds` ＞ 入口の秒数。記録がある曲では入口へ戻さない（`allowEntryFallback: false`）。どれも無ければ尺なし（推測しない） |
| 確定尺の反映 | `ResolvedDuration`（ms＋出所） | 報告尺の照合基準（`PlayerController._expectedDurationMs`）・表示・バックエンドへ渡す曲・キュー・シャッフル副本・最近再生を同じ値から作る（`applyResolvedDuration`）。掃除は `applyRecordDurations`（記録と照合できる曲だけ上書き、照合できない曲の尺は消さない） |
| 端末内の最近再生 | `PlayerController` の `recentTracks`（最大 30、`_maxRecentTracks`） | 再生開始時は確定尺で、未確定なら尺なしで入れ、確定後に更新する。入口の尺をそのまま保存しない。公式履歴との並びは `mergeRecentTracks` が決め、記録オフの間は端末内の再生をすべて先頭に置く（公式に載らないため。#345）。並びは `playbackHistoryProvider` の値にも依存するので、値が変わったら `_applyMergedRecent` で作り直す |
| 歌詞（取得結果） | `LyricsRepository`（メモリ）＋`LyricsCacheStore`（SharedPreferences、LRU 60 件、キー `lyrics_doc_cache_v2::`） | ヒット 7 日・未ヒット 15 分・一時失敗 3 分（`LyricsRepository` の `hitCacheTtl`／`missCacheTtl`／`transientMissTtl`）。プロバイダ構成を変えたら `LyricsCacheStore.currentProviderSetVersion` を上げる |
| 歌詞のタイミング補正 | `LyricsOffsetStore`（曲 `lyrics_offset_ms::<videoId>`・動画 `lyrics_video_offset_ms::<videoId>`、設定バックアップ対象外） | 曲ごと・正規曲 ID（`canonicalCurrentTrack`）基準。同期評価は `playbackPosMs + offsetMs`。曲と動画で分けるのはペア曲（`paired`）で実際に動画バックエンド再生中のみ（`videoOnly`・`songOnly`・TV キャスト・オフライン音声フォールバックは曲側を使う）。動画側が未保存（`null`）の間は曲側を引き継ぎ、動画側で調整または 0 に戻した時点で `0` を含め独立保存する。保存範囲は ±10000 ms、スライダーは ±2000 ms（全体の調整は両方 ±5000 ms。違いは意図したもの）。スライダーの範囲外の保存値は丸めず、実際の値と注記を出し、利用者が操作したときだけ変える。自動ペアリング補正（`activeVideoLyricsOffsetMs`）は全体＋曲/動画のクランプ後へ加算する |
| 非表示にした歌詞 | `HiddenLyricsStore`（キー `hidden_lyrics_v1`、SharedPreferences） | 端末内のみ（設定バックアップ対象外）。Unison は `videoId`＋`unisonLyricsId`、非 Unison は正規化 `videoId`＋プロバイダ＋`syncLevel`・原文行の SHA-256 ハッシュで判定。全公開 API は内部直列チェーンで初回ロード完了を待ってから応答する。自動選択・キャッシュ復元・オフライン埋め込み歌詞から除外し、キャッシュ削除では消さない |
| ダウンロード済みの音声・ジャケット・歌詞 | `OfflineMediaStore`（IO: アプリ文書領域 `ytm_offline/` の `audio/`・`artwork/`・`lyrics/`・`images/` と `index.json`、Web: IndexedDB） | 記録は `listRecords`／`getRecord` で読む |
| ダウンロードのキュー・まとまり・設定 | SharedPreferences: `download_pending_queue_v1`、`download_collections_v1`、`smart_download_settings_v1`、`downloads_standalone_track_ids_v1`、歌詞の待機キュー `download_pending_lyrics_queue_v1`、スマートの除外まとまり `smart_download_excluded_collection_ids_v1` | 旧形式の読み込み互換を保つ（下記 3.2） |
| 認証情報 | `AuthCredentialStore`（IO: `flutter_secure_storage`、Keychain `first_unlock`）・`IosDiscordCredentialStore`（キー `ios_discord_pair_credentials_v1`、Keychain `first_unlock`） | SharedPreferences やログ・設定バックアップへ出さない |
| 設定 | 各設定プロバイダ（SharedPreferences） | バックアップは `SettingsBackupService.allowedKeys` の明示許可リストだけ（動画画質設定 `video_quality_v1`・Android Discord Presence 設定 `discord_presence_enabled_v1`・iOS Discord Presence 設定 `ios_discord_presence_enabled_v1` を含む。stale 記録 `discord_presence_dirty_v1` と iOS ペアリング資格情報は端末内のみで対象外）。`getKeys()` で走査しない。新しい設定をバックアップ対象にするなら許可リストと検証を同じ変更で足す |
| YouTube Music 再生履歴 | サーバー（`fetchPlaybackHistory`） | 公式履歴は書き換えない（例外は利用者による削除だけ。`PlayerController.removeFromHistory`、#301）。表示上の尺だけ記録で補正する |
| 表示しないステーション | `StationHiddenStore`（キー `station_hidden_v1`、最大 200） | 端末で共通、設定バックアップ対象外。追加と解除は `stationHiddenProvider` だけが行い、読み込みの後に順に書く |
| クイックアクセスで「興味なし」にした項目 | `quickAccessHiddenProvider`（アカウント別、`ytm_quick_access_hidden_v1_*`、最大 200） | 自動補充の候補から除くだけで、固定は常に出す。画面側で個別に隠さない |

### 2.2 永続化順序・原子的更新・汚染防止

- `OfflineMediaStore` の書き込みは直列化する（IO・Web とも `PrioritizedSerialQueue`、`offline_media_store.dart`）。音声保存・削除・インデックス更新は高優先、画像保存（`saveImage`）だけ低優先。同一優先度内は投入順。**画像保存と同じキーの削除が逆順に実行され得る**ので、画像を保存したら保存後に有効性を再確認し、無効なら削除する（`_fetchCollectionImages` の形）。
- `saveTrack` は一時ファイルへ書いてから置き換える。歌詞・ジャケットを渡さない保存では既存を保持する（null で上書きして消さない）。明示的に消すのは `deleteTrack`／`clearAll` だけ。
- 記録の部分更新は照合つきの原子的更新を使う（例: `updateRecordDuration` は保存日時と現在の尺が一致した時だけ書き、適用／破棄を返す）。コントローラの状態は適用が返った時だけ更新する。
- ダウンロードコントローラの記録の変更は `_withRecordLock`（`_recordChain`）で直列化する。中で鍵を取る公開関数を呼ばない（待ち合わせで止まる）。
- SharedPreferences への書き込みは `_persistChain` に投入順で積む。単曲の印（standalone）→ 待機キューの順に投入する。読み込み完了前の要求は dirty フラグで保留し、読み込み後に同じ順で書く。
- 保存時の尺はストリーム尺、無ければ既存記録の確定尺。入口（一覧・履歴・スマート候補）の秒数を記録へ正本化しない。
- 診断ログ `DeviceLog.write`（`lib/core/diagnostics/device_log.dart`）に曲名・videoId・URL・Cookie を出さない（経路名・状態・件数・時間だけ）。
- `YtmTrack` の `album` にはアルバム・シングル名のみを入れ、いいね数・視聴回数・年号を混入させない（`YtmInnerTubeParser` で `MUSIC_PAGE_TYPE_ALBUM` リンク由来テキストを優先し、非アルバム語を除外）。既存永続化データは `YtmTrack.fromJson` のロード時に `ytmSanitizePersistedAlbum` でサニタイズし、`albumVerified` と副題・リンク情報で純粋な数字アルバム名を保護する。曲のいいね数（`YtmTrack.likeCount` / `PlayerQueueState.currentTrackLikeCount`）は永続化しない（オフライン再生で古い件数を出さない）。

---

## 3. コアロジックの不変条件

### 3.1 再生

- 再生の入口は `PlayerController.playTrack(track, queue:)` に集約する。曲行は `YtmTrackTile` の `queueContext`、棚は `YtmShelfSection` で渡すキューを決める。
  - キュー内の 1 曲移動・1 曲削除は `PlayerController.moveQueueItem(from, to)`（`to` は取り除いた後の位置）と `PlayerController.removeFromQueue(index, videoId:)` に集約する。どちらも `queue` と `currentIndex`（添字で追従）だけを 1 回更新し、再生エンジン・再生位置・再生世代・`_unshuffledQueue` には触れない。再生中の曲は削除対象外とし、`videoId` 不一致は無視する（#321）。シャッフル中の各項目の元の位置（`_shuffleOrigins`）だけは同じ編集をする。
  - 同じ曲はキューに 2 つ以上入り得る（#348）。キュー内の移動は `videoId` で探さず、`_playTrack(queueIndex:)` で位置を渡す。キューの項目を増減・並べ替える処理を足す時は `_editShuffleOrigins` で `_shuffleOrigins` も同じように変え、キューを作り直す時は `null` にする（シャッフル解除で各項目を元の位置へ戻すため）。
  - キューへの追加（`enqueueNext`・`addToQueue`・`enqueueNextAll`・`addAllToQueue`）は `QueueAddResult`（追加曲数・露骨な曲の非表示設定による全曲除外か・空キューから再生を開始したか）を返し、曲メニュー・プレイヤーのメニュー・まとまりのメニューすべてで `showQueueAddFeedback`／`queueAddFeedbackMessage`（`queue_add_feedback.dart`）から通知する（#322）。
  - `queue` に選んだ 1 曲だけを渡す（明示キュー）: キューはその 1 曲のまま保たれ、続きは自動再生（`_syncAutoplay` が末尾の曲を種に `RDAMVM<videoId>` を取得して `autoplayTracks` へ）になる。検索・ホームの全リスト・最近再生はこの形。
  - `queue` にリストを渡す: そのリストがキューになる（プレイリスト・アルバム・アーティスト詳細、ダウンロードミックス、ダウンロードした曲、保存コレクション、明示的な全曲再生・シャッフル・サイコロ）。
  - `queue` を渡さない（null）: watch-next の結果でキューが作り直される（`preserveExplicitQueue: false`）。1 曲だけ再生したい入口で null を使わない。
- 1 曲選んだら単曲再生にする入口（段階D）: ホームのクイックアクセスのタイル、ホームの棚（最近再生した曲・おすすめのミュージックビデオ・その他すべて。`YtmShelfSection(singleTrackQueue: true)`）、ムード表示の先頭タイルと残りの行、ライブラリの再生履歴、ダウンロードページの最近再生リスト（`downloadedGroupKind == recentlyPlayed` のコレクション画面）。アーティスト画面は「動画」「トップソング」棚だけ単曲再生にする（#115。判定は `ytmIsArtistSingleTrackShelf`: 曲一覧棚、または棚タイトル「動画」「Videos」「トップソング」「人気曲」「Top songs」。InnerTube は `hl: ja` 固定で棚タイトルは日本語で返り、項目種別ではポッドキャストのエピソード棚と区別できないためタイトルで判定する。アルバム・シングル・プレイリスト・ポッドキャスト等の棚と、棚タイトル横の「＞」から開くプレイリストは従来どおり全体がキュー）。`YtmShelfSection` の既定（`singleTrackQueue: false`）は棚全体がキューで、検索の探索棚・プレイヤーの関連棚とアーティスト画面の対象外棚はこの既定を使う。新しい入口を足す時は、どちらの形か決めてテストで固定する。
- ホームのミックス（#81）: 段階Dの例外として、ミックス項目（自動生成ミックスへの参照を曲として扱うもの、`YtmTrack.isMixReference`）と「曲のミックス」棚（全項目が自分のミックス `RDAMVM<videoId>` を再生先に持つ棚、`ytmIsSongMixShelf`。見出しの文言では判定しない）の曲は `queue` を渡さず（null）、watch-next でそのミックスの曲群をキューにする（判定は `ytmShouldQueueMix`）。クイックアクセスはミックス項目だけが対象。ホームの他の項目がまとめてキューに入ることはない。アーティスト画面の単曲再生棚（#115）でも同じ例外が効く。
- 曲とコレクションの判定（`YtmTrack.isCollection` / `isPlayable` / `opensCollectionPage`）: browseId を持つ項目はコレクション（タップで画面遷移）、それ以外で videoId を持つ項目は曲（タップで再生）。例外として、自動生成のミックス（`VL` を除いて `RD` で始まり `RDCLAK` 以外。例 `RDAMVM<videoId>`）は browse で中身が取れないため、起点の曲（再生ボタンの videoId、無ければ `RDAMVM` の後ろ 11 文字）が分かればコレクションとして扱わず曲として再生する（#80）。アルバム・プレイリストのカード（ホームのクイックアクセスと棚、アーティスト画面の棚）はタイトル横に遷移アイコン（`chevron_right_rounded`）を出し、曲・ミックス・アーティストには出さない（#79）。
- エピソードと番組（#97・#159、解析は `YtmInnerTubeParser` と `YtmPodcastParser`）:
  - エピソードページ（pageType `MUSIC_PAGE_TYPE_NON_MUSIC_AUDIO_TRACK_PAGE`、browseId `MPED<videoId>`）への参照を持つ項目は、**再生可能な曲のまま**（`browseId` は null）、参照を `YtmTrack.episodeBrowseId` に持つ。判定は `YtmTrack.isEpisode`（参照があるか、`musicVideoType` が `podcastEpisode`）。どちらも無い旧データは通常の曲として扱う。pageType が別の値の項目は browseId の接頭辞が同じでも触らない。
  - エピソードのタップは**詳細ページ**（`/episode`、`showYtmEpisode`）を開く。直接再生のままなのは、ホームのクイックアクセス、アーティスト画面の「動画」棚（`ytmIsArtistVideoShelf`）、プレイヤー内のキュー・自動再生の行、「曲を追加」シートだけ（`playEpisodesDirectly: true`）。曲の一覧を足す時は `YtmTrackTile`／`YtmShelfCard` を使い、独自にタップ処理を書く場合は `isEpisode` を先に見る。
  - 番組（pageType `MUSIC_PAGE_TYPE_PODCAST_SHOW_DETAIL_PAGE`、browseId `MPSP<playlistId>`）は `browseId` を `VL<playlistId>` のまま持ち（ピン・ダウンロードの識別子）、`isPodcastShow` を付ける。開く時は `showYtmBrowseSheet(isPodcastShow: true)` で番組画面（`/podcast`）へ行き、そこで `ytmPodcastShowBrowseId` により `MPSP…` に戻して取得する。ダウンロード済みとして開く経路は従来の `/browse`。
  - `musicMultiRowListItemRenderer` だけの棚は `YtmShelf.episodes` を持つエピソード棚になり、3 行 1 列（`YtmEpisodeShelfList`）で出す。`items` と `episodes` は同じ順・同じ曲で、棚を作り直す時は必ず `YtmShelf.withItems` を使う。保存データで両者が合わなければ `episodes` を捨てる。
  - 詳細ページ・番組の行・エピソード棚の再生は `toggleEpisodePlayback`（選んだ 1 話だけの明示キュー。現在の曲なら一時停止／再開）。番組の全話再生は、並べ替え・絞り込みを適用した一覧を最後まで読んでからキューにする。
  - 再開位置: YouTube Music は視聴済みの割合（整数）しか返さないため、1〜99% は総尺 × 割合、0%・100%・尺不明は先頭から（`YtmEpisodeProgress.resumePositionMs`）。`playTrack(startPositionMs:)` は渡した曲自身の位置で、尺以上なら 0 にする。履歴の視聴区間には渡さない（実際の再生位置から作られる）。
  - 並べ替え・絞り込みは応答のチップのトークンを使う。絞り込みのトークンは、それを返した応答の並び順を引き継ぐため、絞り込みなしの応答のチップ（`_controls`）から取る。「ダウンロード済み」だけは端末側で絞る。
  - 「後で視聴するエピソード」はプレイリスト `SE` の編集。変更は `SavedEpisodesNotifier.setSaved` だけを通す（取得から送信までを 1 件ずつ・同じアカウントの間だけ行う）。変更後の状態は `savedEpisodesProvider` を先に見る。再生済みの回を保存する時は、公式と同じく先に未再生へ戻す。
  - 棚からの削除と「興味なし」（#301）: 「〈棚名〉から削除」は、公式に削除がある再生履歴と、アプリだけで持つ記録（端末内の最近再生、ステーション履歴）にだけ出す。クイックアクセスは「興味なし」で、公式のトークン（`YtmTrack.notInterestedToken`）がある項目だけ。ほかの棚にはどちらも出さない。
    - 履歴の曲を並べる画面は `YtmHistoryScope`（`ytm_menu_origin.dart`）で包む。行やカードには引数を足さない。
    - 公式履歴の削除は `YtmFeedbackApi.removeFromPlaybackHistory`。履歴を取り直し、その曲の全トークンを送る。削除後も数秒は古い応答が返るので、`HistoryRemovals` が完了から 1 分は表示から除く。この端末で直近 15 分以内に再生した曲だけは、その再生から 15 分まで、遅れて載った記録をもう一度消す。それ以外は再送しない（他の端末の新しい再生を消さないため）。
    - 失敗したら対象の曲だけを元の位置へ戻す。一覧全体を古い写しに戻さない。
    - 「興味なし」の項目は、この端末での再生・固定、他の端末での再生（公式履歴の並びで判断、曲だけ）で戻す。まとまりを再生する入口を足すときは `onCollectionPlayed` を呼ぶか、`YtmPlaySourceScope` で包む。
  - エピソードは新しくクイックアクセスに固定できない（メニューに出さず、`togglePin` でも拒否）。旧版で固定済みのものは残し、解除だけできる。
- ステーション・配信中ライブ（#93）: 一覧の LIVE バッジから `YtmTrack.liveKind`（`station` / `live`、`isLiveStream`）を判定する（`YtmInnerTubeParser.liveKindOf`、ラベル「ステーション」は `hl: ja` 固定前提）。画面から選んだライブ配信は `playTrack` の先頭で `stationOpenRequestProvider` へ渡し、曲の状態・キューに触れない（`routeLiveToStation`、既定 true）。キュー内の遷移（次へ・前へ・キュー選択・自動再生・完了時）は `routeLiveToStation: false` で、ライブは現行どおり長さ 0 秒で次へ進む。明示キュー・`playQueue`・次に再生／キューに追加・ダウンロード（`downloadTrack` / `downloadTracks`）からライブ配信を除く。曲メニューでもキュー・プレイリスト・ダウンロード・ミックスを出さない。
  - 再生エンジン（`AudioBackend`）は曲と共用し、`playbackOwnerProvider`（`song` / `station`）で所有者を決める。`PlayerController` はステーション所有中、バックエンドの購読 7 本をすべて読み捨てる。ステーションへ渡すときは `suspendForStation()`（一時停止・位置保存・読み直しの印）、曲へ戻るときは次の再生で音源を決め直して保存位置から再開する（`_reloadAfterStation`。期限切れの取り直し `_recoverExpiredStream` は使わない）。読み直し待ちのシークは位置の更新だけ。
  - OS の再生要求は、ステーション所有中と曲の読み直し待ちの間だけ `setRemotePlayHandledExternally(true)` で `playRequestedStream` へ流し、所有者が再生する。アプリ内の再生は `playFromBackend()` で外部処理の判定を通らない。ライブは `setAudioSource(isLive: true)` で長さとシーク操作を出さない。
  - ステーションの音源は `YtmLiveStreamApi.resolveLiveAudioStream`（匿名経路、HLS の音声だけのプレイリスト、Premium・代替曲なし）、映像は `YtmVideoStreamApi.resolveLiveVideoStream`。映像の解決では HLS マスターを取りに行かず、映像ありとみなして返す（#296。プレイヤーが同じものを取り直すため。曲の動画は今までどおり中身を確かめる）。開始の内訳は `[station] start`、iOS の通信の内訳は `[video-backend] start stats` に数値だけを残す。匿名の経路でストリームが得られず `LOGIN_REQUIRED` が混ざった時だけ、ログイン中ならログイン経路（`SignedInLiveResolver.resolveLiveHls`）で HLS マスターを取る（#104）。URL のパスの `n` は曲と同じ解読器で変換し、Cookie と認証ヘッダーは `player` の要求以外に付けない。曲の連続失敗回数と解決の順番待ちには関わらせない。配信の終了が分かれば `YtmLiveEndedException`、それ以外で取れなければ `YtmLiveRefusedException` を投げ、`StationController` は配信確認と音声の取得を省いて 0.8 秒後に 1 回だけ取り直す。履歴への記録は下の「ステーションの履歴と記録」に従う（YouTube Music へは開始の記録だけを送る）。ステーション履歴は画面の「その他」から消せる。消した局は、表示中・再生中なら移るまで一覧に残す。
  - ステーション一覧（#112）: 固定→「一緒に聴く」の棚（`YtmShelf.isListenTogether`。今の棚の局、`stationShelfProvider` が覚えた局）→自分で開いた局の順に並べ、ステーション以外は入れない（#295）。ほかの棚の局は固定でない限り入れない。検索の局は、棚（配信終了を除く）も固定も無い時だけ加える（`stationSearchNeededProvider`。表示しない局は「ある」と数える）。取得は `StationSearchDiscoveryNotifier.ensureNeeded` が、棚の確認→必要なら検索の順に行う。棚の確認は失敗・30 分以内の省略でも済んだものとし、ページへ戻るたび・アカウントが変わった時・更新と再試行のボタン（30 分の制限を無視）で呼ぶ。同じ局は `mergeStations` で 1 つにまとめる（videoId が同じか、題名とチャンネル名が同じ。空なら videoId だけ）。配信中の方を残し、全部が終了なら固定だけを残す。一時項目と保存にも同じ `isSameStation` を使う。表示中・再生中の局は、一覧から外れても離れるまで残す。ホーム取得（`fetchHome`）は初回応答の棚数によらず続きを辿り、「一緒に聴く」棚が入った時点で止める（上限4ページ・棚24件、続きの失敗時はそこまでで返す）。続き応答は旧形式 `sectionListContinuation` と新形式 `appendContinuationItemsAction` の両方を読む。`stationShelfProvider` は棚に出た局をアカウントごとに最大60局、`YtmFeedCacheStore`（`stations_v2`、90日。全部の棚から取っていた `stations` は読まずに消す）へ保存し、配信終了の局を外す。アカウントの切り替え中（`AsyncValue.isLoading`）の値は前のアカウントのものなので取り込まない。ステーションの画面を開いた時、ホームに局が無ければ30分に1回まで取り直し、局だけを使う（#295）。検索発見は「ステーション」1語を未ログイン扱い（`YtmSignedOutSearchApi`。Web 版だけは通常の検索）・動画の絞り込み（`YtmSearchFilter.videos`）で行い、見つかれば6時間、0件成功は10分だけ保持する。先頭と末尾は循環し（#288。縦型・16:9・ワイドのスワイプと、ロック画面・イヤホンの次へ・前へ。1 件のときは送らない。TV の画面は端で止まる）、高速連続スワイプでは最後に止まった位置だけ再生し（表示が切り替わってから 0.15 秒待って読み込む。`StationController.settleDelay`、#296）、件数は `現在 / 総数` を表示する。診断ログ（`[home]` / `[station]`）に取得元別件数（判定前後）・続き取得の有無・対象棚有無の真偽値を恒常的に残し、棚タイトル・曲名・videoId・URL・認証情報は出さない（個人化棚のタイトルには曲名・アーティスト名・表示名が入り得るため）。
  - 動画の読み込みの重なり（#296）: `VideoPlaybackBackend.stop()` は、進行中の読み込みも取り消す。後片付けで止める時は、`setVideoSource` を呼んだ直後の `loadId` を覚え、変わっていない時だけ止める（`StationController._loadVideo` / `_stopLoad`）。そうしないと、次の局の読み込みを取り消してロード中のまま残る。プレイヤーの通知を無視する範囲は、局の切り替え（`_generation`）ごとに数える。iOS・Android の本体は、不要になった準備を待たずに破棄する（`init dropped`）。
  - ステーションの履歴と記録（#295）: ステーション履歴（`station_opened_v1`、最大 30。旧 `station_history_v1` は読まずに消す）に入れるのは、`openAndPlay` で名指しに開いて再生が始まった局だけ。スワイプ・ページを開いた時の自動再生・再生ボタンの局は入れない。端末の最近再生と YouTube の再生履歴は、名指しで開いた局はすぐ、それ以外は実際に再生した時間が 30 秒（`playedAfterSeconds`）に達した時に 1 回だけ記録する。視聴の状態は `_StationVisit` が持ち、復帰と映像・音声の切り替えでは引き継ぐ。動画は前面の時間だけを数える（背面では OS が通知なしに止めることがある）。視聴の途中でアカウントが変わったら YouTube の履歴へ送らない。
  - 表示しないステーション（#295）: `stationHiddenProvider`（`station_hidden_v1`、端末で共通、最大 200）。`isSameStation` で比べるので ID が変わっても出ず、固定した局にも効く。読み込みが済むまで一覧は空にする。操作は局の「…」メニュー→`StationController.hideStation`（次の局へ移ってから外す。最後の 1 局なら止める。一時停止中と TV では次を再生しない）。戻すのは設定「再生と品質」の `HiddenStationsPage`。
  - 配信していない局（#295）: 判定は `YtmLiveAvailabilityApi.checkLiveAvailability` だけで行い、全経路が終了・録画・休止を示した時だけ `offAir` とする。429・通信エラー・未知の status は `unknown`、`LOGIN_REQUIRED` は `refused` で、どちらも一覧から外さない。例外として、再生時に匿名の経路が拒否され、ログイン経路が `ERROR`・配信中でない・HLS なしと答えた時は `YtmLiveEndedException` とし、`offAir` と同じに扱う（#104。取り直さない）。`stationAvailabilityProvider` が結果をメモリに 30 分持ち、`stationCatalogProvider` が `offAir` の局を外す（固定した局は残す。表示中・再生中の局は離れるまで `StationController` が残す。履歴は消さない）。確認はステーションページでは再生が始まった後、TV では一覧を開いた時に、最大 4 局を 1 件ずつ行い、拒否されたら 10 分休む。オフライン・省電力・発熱・TV キャスト中は行わない。再生時は 1 回目の解決失敗後に確かめ、`offAir` なら同じ向きの次の局へ最大 5 局まで飛ばす。固定した局・名指しで開いた局・再生中に終わった局は飛ばさず `stationOffAir` を表示する。
- 音源の決定（`_resolveAndStartAudio`）: 明示 URL（`overrideStreamUrl`）＞ダウンロード済み音源（`OfflineMediaStore.resolvePlaybackUrl`、`_isPlayingOfflineTrack = true`）＞ストリーミング（`resolveAudioStream`）。ダウンロード済み音源を使う時は、差し替えの前に記録から確定尺を作る。
- ストリーミング音源の再試行（#171。`PlayerController._acquireStream`、規則は `StreamRetryPolicy`）:
  - 取得は `YtmPlaybackStreamApi.resolvePlaybackStream` を使い、失敗を `rateLimited`（いずれかの player 経路が 429）／`unavailable`（全経路が `UNPLAYABLE` か `ERROR` で、通信エラー・時間切れが混ざらない）／`transient`（それ以外すべて。`LOGIN_REQUIRED`・未知の status を含む）に分ける。認証経路が理由なしで空を返した場合は、全経路が `ERROR` のときだけ `unavailable` のままにする。ダウンロードと TV への先渡しは `resolveAudioStream` のままで、条件も変えない。
  - 失敗したら 1・2・3・5・5…秒空けて取り直す。最初の失敗から 30 秒を過ぎる試行は始めない（実行中の試行は最後まで待つ）。`rateLimited` は即座に、`unavailable` は 2 回続いたら諦める。5 秒続けて再生できたら 1 件の失敗が終わったとみなし、それより早い再失敗は同じ予算を使う。
  - 粘っている間は読み込み中のままにし、エラーは諦めた後だけ出す。自動で次の曲へは進まない。
  - 取得は同時に 1 件（`_acquisition`）。曲の変更・ステーション・再生先や動画への切り替え・キューを閉じる操作では `_cancelAcquisition` を呼ぶ。`await` の後は `_isCurrentAcquisition` を確かめ、旧い取得の結果や後始末を新しい曲へ及ぼさない。
  - 取得中の再生ボタンは一時停止（直前の再生操作から 1 秒以内の押下は無視）。OS の再生要求は無視し、OS の一時停止は取得を止める。一時停止後・諦めた後は `_needsStreamReacquire` が立ち、次の再生が新しい予算で取り直す。その間はバックエンドのイベントを捨てる。
  - 取得中のシークは開始位置だけを動かし、再生エンジンには触れない。位置は `currentPlaybackPositionMs` を使う（音源が無い間、エンジンの位置は前の曲のものになるため）。
  - 途中までしか読み込めていない音源（#221）: iOS のプログレッシブ音源は、宣言された尺と読み込めた断片の合計を足した尺を報告する（正常なら約 2 倍）。バックエンドは照合前の尺を `AudioBackendState.rawDurationMs` で渡し、`audibleEndMs` が音のある範囲の終わりを求める。再生位置がその 0.5 秒手前に達したら、同じ位置から上の規則で取り直す（匿名経路だけには絞らない）。確定尺の出所がストリームの時だけ判定し、断片プレイリスト・HLS・ローカルファイル・ライブ・iOS 以外・TV ではこの尺による判定をしない（`KOTONE_IOS_HTTP_PRECISE_TIMING=false` の検証ビルドでは 2 倍尺にならないため `reportsLoadedFragments` も false になる）。諦めた時はバックエンドを一時停止し、無音で進めない。
  - 断片単位で読む音源の欠落（#221・#263）: iOS の断片プレイリストと非ライブの HLS は `MissingMediaDetector` だけで判定する。断片が取れないと AVPlayer はエラーを出さずにバッファ末尾で止まり、just_audio は位置を時計で進め続ける。ready かつ再生中のまま、位置がバッファ末尾を 1 秒以上超えた状態が 2 秒続いたら、`AudioBackendState.missingMediaFromMs` にバッファ末尾を入れて通知し、`PlayerController` がそこから取り直す。buffering・シーク・一時停止・停止・新しい読み込み・フォールバック・バッファ末尾の更新で計測をやり直し、曲末の 2 秒は判定しない。
  - 再生エンジンの失敗から始まった取得は匿名経路だけを使う。TV の再生失敗の回復は 1 曲 1 回、動画は 1 回取り直した後に音声へ切り替える（その音声取得は上の規則で粘る）。
  - 動画がバッファ末尾で止まった時（#397）: iOS は続きの断片を取れなくてもエラーを出さないので、`VideoBufferStallDetector` が 1 秒ごとに位置とバッファを見る。バッファの残りが 2 秒以内で、位置もバッファも進まないまま `playing` / `paused` で 4 秒、`loading` で 8 秒たつと、`_recoverVideoStream` で取り直して同じ位置から続ける。同じ曲の 2 回目と、取り直しが 15 秒（`MediaHandoff.loadTimeout`）で終わらない時は、曲の音声へ切り替える。回数は `_videoStallRecoveries` で数え、ほかの回復と分ける。背面でも行う。曲末 3 秒、シーク後 3 秒、割り込み中、Android の `paused`、端末が眠っていた時間は数えない。ログは `[player] video buffer stall detected`（数値と状態だけ）。
  - 曲の動画の再生と停止は、必ず `_playVideo()` / `_pauseVideo()` を通す（#397）。ここで「再生し続けたいか」（`_videoPlaybackWanted`）を覚え、上の見張りと、回復が終わった時に鳴らすかどうかに使う。`_videoBackend.play()` / `pause()` を直接呼ばない。
  - Web 版の自動再生ブロック（#420）: 音声バックエンドが `PlayerPlaybackStatus.paused` かつ `AppMessageKind.autoplayBlocked` を通知したとき、`PlayerController` は `_awaitingInitialPlayback` を解除して `_playbackStartWatchdog` を止め、`StationController` も `loading` の早期打ち切りを抜けて `paused`＋`errorMessage` 保持へ遷移する。スピナー固着や裏再試行をせず、利用者の再生ボタン押下で開始する。
- ストリーミング開始高速化・次曲 URL 先読み・段階別レイテンシ診断（#229）:
  - 匿名 `visitorData` は `YtmInnerTubeClient.warmUpPlayerVisitorData()` で起動時および Premium 試行開始時（未取得時）に先行取得し、初回匿名解決から直列 `browse` 待ちを省く（共有 Future は `finally` で必ずクリアして失敗を再利用せず、合流側は自身の `CancelToken`／期限で即離脱してウォームアップ本体や同時ダウンロードを妨げない）。iOS の追加 HLS マニフェスト GET は `hlsManifestTimeout`（1.2 秒、#263 追改善で 3 秒から短縮）で打ち切り、遅延時は取得済み直接ストリームへ即フォールバックする（この取得は解決と初回発音の間に直列で入るため、遅いマニフェストでスピナーを長引かせない）。
  - `NativeAudioBackend` は `buildNativeAudioLoadConfiguration()` を `AudioPlayer` へ渡す（Android `AndroidLoadControl`: `minBufferDuration: 10min`, `maxBufferDuration: 10min`, `bufferForPlaybackDuration: 500ms`, `bufferForPlaybackAfterRebufferDuration: 1500ms`, `prioritizeTimeOverSizeThresholds: true` / iOS `DarwinLoadControl`: `automaticallyWaitsToMinimizeStalling: true`, `preferredForwardBufferDuration: 10min`）。前方 10 分で曲末まで読むため薄いバーが満ちる。iOS の前方バッファは生成時にしか渡せず全音源に効く。iOS の自動待機は音源ごとに決め（下記）、生成時の値は必ず `true` にする。ネイティブのプレイヤーは最初の曲・停止後・エラー後に作り直されて生成時の値から始まり、just_audio は `false` を選んだ時しか設定を送り直さないため、`false` にすると断片プレイリストの待機が効かなくなる。同期フォールバックと #171 のため `setAudioSource(preload: true)` は維持する。
  - iOS の断片プレイリスト（#263、`fragmented_audio_playlist.dart`）: YouTube の直接ストリームは断片化 MP4 で、AVPlayer へそのまま渡すと末尾まで断片を読み進めてから鳴り始める。iOS・HTTP(S)・非ライブ・非マニフェストの音源だけ、先頭 16KiB を Range で取得し、`moov` の終端と `sidx` から HLS プレイリスト（`EXT-X-MAP` + `EXT-X-BYTERANGE`）を作り、`data:` URL を `HlsAudioSource` で渡す（`file:` は AVPlayer が受け付けない）。取得と解析の上限は 800ms。`206` 以外・全長なし・`sidx` が全長と合わない・階層化 `sidx`・16KiB に収まらない・プレイリスト 1MiB 超・時間切れでは、同じ URL の直接再生へ落とす。試す順は断片プレイリスト → 同じ URL の直接再生 → `fallbackUrl` で、読み込み時も再生中のエラーでも同じ。曲送り・停止では取得を中断し、一時停止では止めない。
  - iOS の自動待機（#263）: `automaticallyWaitsToMinimizeStalling` は断片プレイリストと非ライブの HLS だけ有効、ダウンロード済み・直接再生・ライブは無効。無効のままだと AVPlayer は音が無くても再生中と返し、just_audio が読み込み中を準備完了に変えてしまう。`loadTrack` が読み込みのたびに切り替えの完了を待ってから音源を渡し、待つ間に曲送り・停止があれば渡さない。
  - エンジンのエラー文（#263）: `nativePlaybackErrorMessage` を通し、URI（署名付き URL・`data:` の本文・`file:` など）を取り除いてから画面とログへ渡す。何も残らなければエラーコードだけの文言にする。断片プレイリストの失敗は理由の区分だけをログに残す。
  - 曲先行の自動再生開始（#263）: `PlayerController` の音声取得（`_attemptStream`）とオフライン／明示 URL 経路（`_resolveAndStartAudio`）は自動再生時に `setAudioSource(eagerPlay: true)` を渡し、ネイティブバックエンドはプラットフォーム読み込みが実際に発行されたことを示す再生状態遷移（loading / buffering への遷移、buffering→loading、遷移が無い場合は読み込み完了）でゲートして再生意図を発行する（`setAudioSource` の await の合間にプラットフォーム読み込みを追い越さない。buffering→loading は新規読み込みでのみ起きるため発行証明とし、stall 中の曲切替でも eager play とバッファ arm を読み込み完了まで遅らせない。loading→loading / loading→buffering は前音源と区別できないため証明にしない）。読み込み Future 自体は従来どおり完了まで待ち、フォールバック・尺報告・エラー処理と読み込み後の `play()` 再発行は変えない。動画の裏で音声を準備する入れ替え（`keepExternalPlayback: true`）・ステーション／ライブ（既定 false）では使わず、TV キャスト・Web・モックは無視する（`RoutingAudioBackend` はスマホ側へ転送し、TV 側が無視する）。発行前に届いた一時停止・曲送り・停止・イヤホン切断（becomingNoisy）・割り込みは、読み込み開始時点で写した再生意図と世代の照合で必ず勝ち、割り込み復帰の予約は eager 発行と一時停止の両方で取り消す。自動再生でない読み込み中に再生を押した場合は、従来どおり読み込み完了後に再生する（対象外として受容）。再生中の実行時フォールバックも読み込み完了後に再生するが、失敗の前か読み込み中に一時停止されていれば停止したままにする。読み込み中に playing へ達したら UI は即座に読み込み表示を終えて playing を示し、位置更新も受け付けて歌詞・シークバーが初回発音に追従する（#263 追改善。build 522 では読み込み完了までスピナーが残った）。再生履歴・終了見張り等の副作用は従来どおり抑制解除後の再生で一度だけ行い、`[perf]` の `firstAudioMs` は初回発音時刻で出す。読み込み中の一時停止・シーク・失敗再試行では位置受け付けを止め、再試行時は読み込み表示へ戻す。バッファ位置は `AudioBufferedPositionTracker` がプラットフォーム読み込み発行時点で arm し、読み込み中から発行する（発行前の前曲の値は捨て、フォールバックでは再 arm する）。読み込み中に playing に達した状態は世代付きで記録し、抑制解除後に再生して読み込み表示・履歴・先読みが止まらないようにする。自動送りで前曲の completed をまだ離れていない間の完了は前曲のものとして扱い、次曲を誤って飛ばさない。`PlayerController` は現在の取得世代／直接読み込み世代のバッファ更新だけを抑制中でも受け付ける。iOS は読み込み中の `bufferedPosition` が 0 のため、バーが動き出すのは buffering 遷移後になり得る。短い曲が読み込み完了前に終わった場合は、完了状態を記録して読み込み後に次曲へ進め、再生中と誤報告しない。フォールバック読み込み中のエラーイベントは読み込み全体が終わるまで抑制し、フォールバック成功後に二重処理しない。precise timing（#221）は維持し、前方バッファは両 OS とも 10 分（上記）。診断ログ `[audio]` の `loaded` には `eagerIssuedMs` と読み込み完了時点の `pos` を含める。オフライン／明示 URL の直接読み込み中の一時停止（ボタン・OS メディア操作・スリープタイマー）は直接読み込み世代に紐付けた意図として記録し、読み込み後の `play()` が上書きしない（完了後の一時停止では次曲へ進めない）。読み込み中の OS 再生要求はコントローラへ回して意図を取り消す。キャスト・Web は `eagerPlay` を無視するため、読み込み中に届く前曲の完了は古いものとして捨てる。ネイティブは発行済みの完了を読み込み完了時点で再発行せず、ハンドラー生成の失敗でも読み込み中・エラーの抑制フラグを残さない。
  - eager 再生の蹴り直し（#263、build 531 で playing 表示から位置が動くまで約 1.4 秒・タップから発音まで約 2.5 秒遅れた対策）: eager play 発行時に世代・初期位置・再生意図を `EagerPlaybackKickTracker` へ記録し、読み込みが終わった後の ready で 1 回だけ（読み込み中は蹴らない。見かけの ready で使い切らないため）再生速度を再主張する（`setSpeed` は同値でもネイティブへ届き `AVPlayer.rate` を再設定する。plain な `play()` 再発行は just_audio の Dart 層・Darwin プラグイン層とも playing フラグで早期 return するため空振りする）。ready から 500ms たっても位置が初期位置 +100ms を超えていなければ、世代あたり 1 回だけ pause→play で再起動する。一時停止・停止・シーク・曲送り（新世代）・イヤホン切断・割り込みは意図照合で必ず勝ち、読み込み後の `play()` は蹴り直しを取り消さない。診断ログは `[audio]` の `eagerKick kind=ready` と `eagerWatchdog`（位置・進行有無・蹴ったか・経過時間）。iOS 主音源 HLS の直接ストリーム化も #221 の無音検出と絡むため別途実機 A/B が先。
  - 次曲 URL 先読み（`StreamPrefetchManager`）は音声再生中の次の再生可能曲 1 曲のみを対象とし、再生位置の進行確認後 `3 秒`（キュー／リピート／シャッフル／自動再生変更時は `500ms` デバウンス）で開始する。LRU 上限 6 件・残寿命 5 分以上のみ再利用し、ダウンロード済み・オフライン・省電力（`effectiveLowPowerProvider`）・発熱（`thermalLevel.isHot`）・TV キャスト・ステーション所有・動画モード・1 曲リピート時はスキップ／キャンセル、HTTP 429 受信時は 10 分間抑止する。実行中先読みと同一曲へ遷移した場合は前景へ所有権を昇格（デタッチ）して合流し、昇格後は先読みキャンセルから遮断する。#171 の 2 回目以降再試行・`resuming`・`anonymousOnly` は先読みキャッシュ／合流を使わず、エンジン失敗・#221 復旧時は再試行前に該当キャッシュを破棄する。アカウント／音質変更時はキャッシュを全消去する。
  - 段階別レイテンシは `DeviceLog.write` で曲名・videoId・URL・Cookie を出さずに記録する（`[perf]` の `startup`（`source` / `resolveMs` / `decipherMs` / `setSourceMs` / `readyMs`（eager 経路で ready＋playing へ到達した時点。非 eager 経路では -1）/ `firstAudioMs`（位置が初期位置 +100ms を超えた時点。ready 表示ではなく実発音の代理）/ `firstAudioPositionMs` / `isHls`。位置が進むまでログ自体を遅らせ、読み込み完了時点で 3 秒フォールバックを張って位置が進まなくても `firstAudioPositionMs=-1` で出し、読み込み中完了時だけ即出す）・`seek`（`kind` / `offline` / `elapsedMs`）、`[audio]` の `loadMs`・`elapsedMs`、`[video-backend]` の `initMs`・`seekMs`）。`YtmStreamInfo.decipherMs` は実行時専用で永続化しない。
- 動画モード基盤（#137）:
  - `YtmTrack.musicVideoType` に生の `YtmMusicVideoType`（`atv` / `omv` / `ugc` / `officialSourceMusic` / `podcastEpisode` / `unknown`）を保持する（エピソードの扱いは上の #159。エピソードは動画のみの項目で、曲とのペアを持たない）。
  - ペアリング（`YtmPairingApi` / `YtmTrackPairing`）: Premium 時は `watchNext`（`enablePersistentPlaylistPanel: true`）の `counterpart` と `segmentMap` を使い、非 Premium・ゲスト・対象曲不在時は認証ヘッダ・ログイン `visitorData` を一切送らない専用サインアウト検索（`_postWebRemixSignedOut`）で公式 `OMV` のみ厳格照合する。ペア有り曲は常に `ATV` を正本（`PlayerQueueState.canonicalCurrentTrack`）としていいね・歌詞・履歴・ダウンロードに使い、動画再生時は歌詞へ `activeVideoLyricsOffsetMs = -videoOffsetMs` を加え、履歴 watchtime は正本曲座標へ変換して報告する。
  - 単一アクティブバックエンド不変条件: `AudioBackend` と `VideoPlaybackBackend`（`video_player` を隔離、非モバイルは `NoopVideoBackend`）を同時再生しない。動画ストリーム解決（`YtmVideoStreamApi`）は HLS マニフェストの映像 rendition 実在を検証し、音声専用 HLS は VOD のみ muxed `video/mp4` へフォールバックする。ステーション移行・TV キャスト時は動画デコードを止めて正本位置で `AudioBackend` へ引き継ぎ、論理モード `activeMediaMode` は保持する。**画面の状態（ミニプレイヤー・シート全展開・ワイド画面・背面化）ではストリームを替えない**（#193・#207。`setVideoSurfaceVisible` は表示の有無を伝えるだけで、画質の調整にしか使わない）。隠れたまま始まった曲も、動画あり曲は動画、動画なし曲は音声で再生する。動画のオフラインダウンロードは対象外（オフライン時はダウンロード済み音声へフォールバック）。
  - 歌詞シート半展開と右上アクション行（#138、モバイル縦画面）: 下部歌詞ボタンは曲モードで全展開・動画モードで半展開し、半展開キュー／おすすめからの歌詞タブタップ・横スワイプは半展開を維持する（再タップで閉じる）。全展開歌詞からの下スワイプは速いフリック（`> 240`）や半展開ライン通過（`< 0.46`）で閉じ、半展開付近での低速離脱のみ半展開に着地する。`LyricsView` は `extraBottomInset` で可視高さ基準の余白・下端フェード（stops 単調性保証）・スクロール基準（可視高さ 35%）・同期復帰ボタン・Unison クレジット到達性を補正する。半展開時は曲・動画共通でセーフエリア直下のヘッダー帯（高さ 52pt、動画モードでは 16:9 領域の上側）の端に `[ダウンロード] [いいね] [プレイリスト追加] […]` を 44pt 以上で配置し、`canonicalCurrentTrack` を対象とする（peek タイトル行の #155 いいね数とは分離）。
  - メインプレイヤーの 16:9 動画画面とフルスクリーン（#139、モバイル縦画面）: 切替可能曲（ペア有り／動画のみ）の上部ヘッダー中央にアイコンのみ（左 `headphones_rounded`＝曲、右 `smart_display_rounded`＝動画）のセグメントピル（全体 92pt 幅・見た目 34pt 高・各セグメント 44pt タップ領域、読み上げ名は `playerModeSong` / `playerModeVideo`、#258）を出し、曲のみアイテムおよびワイド画面では非表示（従来の `player_header_drag_handle` を維持）。peek・半展開の両方で幅・高さを同率制約した厳密 16:9 の `VideoSurfaceView`（未準備時は `YtmArtwork` フォールバック）を表示し、画面内にシークバーやその他操作を重ねず、動画タップは無反応（半展開でもシートを閉じない）。左右スワイプ曲送りは維持し、唯一の例外として右下（RTL 左下）に 44pt の拡大アイコンを置く。拡大で `FullscreenVideoScreen` へ遷移し、`videoFullscreenActiveProvider` を単一正本として `OrientationPolicyHost` が横画面ロック（`landscapeLeft`/`landscapeRight`）と復帰時の通常向き復元を一元制御し、システムバーは入場時 `immersiveSticky`・退出時 `SystemUiMode.manual`（`overlays: SystemUiOverlay.values`）へ復元する（song-only 確定または曲なし時は自動終了）。サーフェス可視状態は直列ドレイン＋例外時再試行付きの `videoSurfaceLeaseProvider`（`isVisible` は `'main_player'` / `'fullscreen_video'` リースだけで決まる）で `PlayerController.setVideoSurfaceVisible` を駆動し、シート全展開（`v >= 0.95`）・オーバーレイ格納時も同じ動画を続け（#207）、フルスクリーン往復時はリース重複によりストリーム再読み込みと二重サーフェスを防ぐ。入れ替えの瞬間のイベント抑止は参照カウント `_mediaSwitchSuppressCount`＋`try/finally` で管理し、停止例外や `_resolveAndStartAudio` 早期 return での抑止残留を防ぐ。
  - 曲と動画の入れ替え（#207）: `PlayerController` は `MediaHandoff`（`media_handoff.dart`）で、今の側を鳴らしたまま相手側を一時停止状態で読み込み、少し先（`handoffLead`）へシークし、そこへ届いたら入れ替える。準備は同時に 1 つだけで、読み込みエラー・非同期 `error`・15 秒の時間切れ・取り消しを 1 つの結果にまとめる。曲・再生先・所有者を替える処理は必ず `_cancelHandoff` を呼び、再生・一時停止の経路は `wantsPlay` を更新する。`activeMediaMode` はタップ直後に変え、入れ替えを待たせない。動画の裏で音声を読み込むときは `setAudioSource(keepExternalPlayback: true)` を使い、OS のメディア情報を動画のまま保つ。準備に失敗したら `_stopVideoAndStartAudio` で通常の取得へ任せる。入れ替えのリード（`handoffLead`）は 150ms と短く、シークがリードを 60ms 超えて遅れた場合はリードを広げて待ち直さず、計測したシーク所要時間から予測した合流点へ補正シークを 1 回だけ行って入れ替える（補正が速く終わって先行した場合は追いつきを待つ）。同じ曲で往復するときは、解決済みストリーム（`_activeVideoStreamInfo` / `_activeStreamInfo`）が同一曲・非ライブ・残尺＋60 秒より先まで有効で、音質・画質・認証スコープの変更で失効印が付いていなければ再利用して再解決しない。再利用した動画の読み込みに失敗したら破棄して同一切り替え内で 1 回だけ再解決し、曲側は通常取得へ落として再解決する（#264）。
  - 再生モードの引き継ぎ（#207）: `userPreferredVideoMode` は `player_prefer_video` に保存し、次の曲・新しい再生・再起動後へ引き継ぐ。動画なし曲や動画の取得失敗では変えない。
  - 小さな動画表示と画質（#207・#225）: 通常曲のミニプレイヤー・開閉中のサムネイルおよびステーション再生中の `StationMiniPlayer` は `VideoThumbnail` で動画を映す（省電力時は静止画）。動画を描くのは常に 1 か所で、通常曲は展開の進行度 0 がミニプレイヤー、途中が開閉中のサムネイル、1 がメインプレイヤー、ステーションは `StationScreen`（`isPageVisible && PlayerOverlayHost.isOnStationPageOf(context)`）と `StationMiniPlayer`（`!onStationPage`、所有権 `PlaybackOwner.station`）が同一ルート更新フレームで排他的に引き継ぐ。二段表示（#252）では曲側は `suspendForStation()` で `isUsingVideoBackend: false` のため、動画はステーション側だけに出る。メインの動画が 2 秒以上隠れたら `setReducedQuality(true)` で 360 以下へ下げる。iOS だけで行い、Android は解像度の変更で再生が途切れるため何もしない。
  - 動画の再生位置（#207）: `video_player` の位置は 100 ms ごとにしか更新されないため、`VideoPositionClock` で補間した `currentPositionMs` を使う（歌詞の滑らかさと入れ替えの位置合わせに必要）。
  - 動画の画質選択（#210、`video_quality_provider.dart` / `video_quality_sheet.dart`）: メインプレイヤーの VOD 動画再生に対して `VideoQuality`（`auto` / `low` 360p / `standard` 720p / `high` 1080p、`SharedPreferences` キー `video_quality_v1`、既定 `auto`、Web は常時 `auto`）を保存・適用する。入口はメインプレイヤーの「…」メニュー（モバイルの動画モード時、`showLiquidGlassOptionSheet`）と設定「再生・音質」ページ（`SettingsSelectionTile`）の両方（16:9 動画枠・フルスクリーン画面には重ねず、Web・動画非対応環境では非表示）。`VideoPlaybackBackend.setPreferredMaxHeight(int? maxHeight, {bool applyNow = true})` を `VideoQualityCoordinator` 経由で `video_player` の `getVideoTracks` / `selectVideoTrack` へ適用する。iOS は #207 の縮小画質と合成（`min(preferred, 360)`）し拡大時に利用者設定へ復帰する（プラグイン内部の `preferredPeakBitRate` 上限）。Android は `setReducedQuality` を無視して画面切替で再生を途切れさせず、明示変更時は非ブロッキング・世代検証付きで即時適用する（単一映像トラック／MP4 フォールバックはスキップ）。`setVideoSource` 直前（メインプレイヤー起動・リカバリ・ステーション開始 2 経路）は `applyNow: false` で旧コントローラへ触れずに保持値を更新し、ステーション再生中は `null`（自動）へリセットする。
  - 動画の背面再生とロック画面（#193）: アプリの前面・背面は `PlayerController` 自身の `AppLifecycleListener` で `setAppForeground` へ渡し（ミニプレイヤー中は全画面プレイヤーの画面が存在しないため）、OS が止めた動画だけを前面復帰時に同じ位置から再開する。利用者・リモート・割り込み・スリープタイマー・曲終了による停止は再開しない（再生を止める経路を足すときは `_blockBackgroundVideoResume` と `cancelPendingInterruptionResume` も呼ぶ）。動画再生中は `AudioBackend.syncExternalPlayback` で OS のメディア情報へ動画の状態を写し、リモート操作（再生・一時停止・シーク）と割り込みを動画へ転送する。`isUsingVideoBackend` が false に戻れば必ず `clearExternalPlayback` する。割り込み後の再開判定は `AudioInterruptionTracker` に集約し、iOS は割り込み開始を常に `unknown` で通知するため `unknown` でも再開予約を消さない。音声フォーカスは iOS では `audio_session`、Android の動画では ExoPlayer が持つ（`VideoPlaybackBackend.handlesAudioFocus`。Android の動画で `AudioSession.setActive` を呼ぶと動画自身が止まる）。iOS は `ytm_lyrics_ios/video_background` と `didEnterBackgroundNotification` で `AVPlayer` に `.continuesIfPossible` を設定する。前面復帰の `resumeAfterForeground` は、再生位置が進んでいる間は音声セッションにも `play()` にも触れず、約 1 秒進まないときだけ再開する（#289。再生中のやり直しは音の途切れの原因になりうる。Android は `play()` の重複が無害なので判定しない）。
  - ステーションライブ画面とコメント／概要パネル（#140・#214・#235・#236・#237・#269・#288、モバイル縦画面）: `StationController` と `PlayerController` は同一 `videoBackendProvider` / `audioBackendProvider` を共有し、`PlaybackOwnerNotifier.takeForSong()`（単一スロット冪等登録＋`_pendingTakeForSong` 合流）と `suspendForStation()` で双方向の非同期停止完了後に所有権を移譲する（`PlaybackOwner.station` 中は `PlayerController` が動画・音声双方を操作しない）。`AppShell` から `StationScreen(isPageVisible:)` を伝播し、タブ表示時と縦スワイプ停止後に自動再生（再生中の曲があれば切り替える。一時停止済みの同じ局へ戻った場合は維持）、画面の状態に関係なく `resolveLiveVideoStream` → `VideoPlaybackBackend` を優先する（未取得・エラー時は `resolveLiveAudioStream` → `AudioBackend` へ自動フォールバック）。`/home` 遷移・サブ画面・背面化・ワイド画面でも同じライブ動画を続け（#207・#225。`StationMiniPlayer` が `VideoThumbnail` で動画サーフェスを引き継ぎ、省電力時は静止画・ミニプレイヤーの再生／一時停止は残す）、チャットだけを止める。動画の再生中は局の情報を `syncExternalPlayback` で OS へ写し、リモートの一時停止・再生と割り込みを動画へ転送する。`StationScreen` 内（縦型・16:9・ワイドフォールバックのすべて）には再生／一時停止操作および上部バーのレイアウト切替ボタンを置かず（バッファリング時のみ非インタラクティブな読み込みスピナーを表示し、再生／一時停止は `StationMiniPlayer` に一本化）、縦型画面のインラインチャット／`station_chat_entry_pill`／操作列のタップではライブチャット、それ以外の動画のシングルタップでは配信概要を下に置いた 16:9 へ移る（#288）。チャットを開くと上部 52pt ヘッダー直下の厳密 16:9 動画（SafeArea 下端込みで短高画面でも実利用シート高 `>= 200pt` を保証）＋その下端に密着する読み取り専用ライブチャットシート（間に帯を置かない。サインアウト `WEB` `next` → `live_chat/get_live_chat`、2〜15 秒クランプポーリング、ID 重複排除・最新 200 件上限、入力欄なし、利用不可表示、ログに生例外／本文／投稿者名／videoId／トークンを出さない。シートの通常行は小アバター＋投稿者名＋バッジ＋本文の1段フロー（配信者は黄のピル、モデレーターは青、メンバーは緑の名前＋チャンネルのバッジ画像。画像 URL は `LiveChatImageUrl` で検証し、欠落・失敗時は汎用アイコン）、カスタム絵文字は `StationLiveChatRun` により `TextScaler` 連動の行内画像（本文の 1.5 倍、失敗時はショートコード文字）、有料メッセージ・メンバーシップ・有料ステッカー（`StationLiveChatMessageKind.sticker`、`station_live_chat_sticker_card`）は金額／見出し副文入りのヘッダー＋本文の色分けカード（YouTubeが返した色の対を優先し、欠けたら種別ごとの既定色。YouTube由来のカード色帯は 4 章の `context.kotoneTheme` 規約の明示例外）。ステッカー画像はシートで 72pt・縦型オーバーレイで投稿者／金額チップの下に 40pt 表示し、URL 欠落・失敗時は説明文または空へフォールバック。絵文字・ステッカー画像は `LiveChatImageCache` でメモリ＋20MB LRU ディスクキャッシュし、`LiveChatImageProvider` で先頭フレームのみデコード、歌詞キャッシュ消去ボタンとは独立）へ遷移し、16:9 動画枠のシングルタップまたはシステム「戻る」で縦型全画面へ戻る。縦型・16:9 の両動画領域でのダブルタップ（および `Semantics` カスタムアクション・上部 `…` メニュー `station_menu_like`）は再生所有権・再生状態に触れずに `PlayerController.toggleLike` で現在曲のいいねをトグルし、中央ハートを一時表示する。縦型の右端（RTL は左端）には `StationActionRail`（いいね・ライブチャット・概要・その他、各 48pt 以上、高さ 700pt 未満か文字 1.3 倍超では見た目のラベルだけ省く）を置き、`…`（`station_more_btn`）は縦型ではこの列、16:9 とワイドでは上部バーに出して同時に 2 つ出さない。チャットの追従は件数ではなく最後のメッセージ ID で判定し（上限 200 件で件数が変わらないため）、遡っている間は一覧を固定して「最新のメッセージへ」ボタンを出す。ライブチャットのヘッダーには `×` の代わりに「概要」「縦型」のボタンをこの順（縦型が外側）に置き、概要の題名行の端にも縦型ボタンを置く（`StationPanelButton`。両者の画面上の位置は `topInset` / `endInset` でそろえる。`×` はワイドのチャットモーダルだけ）。ヘッダー下スワイプは開いた元（`_chatOrigin`）へ戻す。縦型から開いたときは概要を見せず `_sheetController` で 16:9→縦型の変形を指に追従させ、概要から開いたときは 16:9 動画を維持したままチャットだけを下げる。概要へ移るとチャットポーリングを停止し、チャットの下に敷いた配信概要パネル（`StationDescriptionPanel`、題名・チャンネル行・操作ピルは読み込み状態にかかわらず常に出し、概要文だけをカード内で切り替える。サインアウト `WEB` `next` の `videoSecondaryInfoRenderer` / `engagementPanels` 優先順で抽出したスクロール可能なプレーンテキスト、初回チャット `next` 応答キャッシュ再利用＋未キャッシュ時 `fetchStreamDetails` 単独取得、読み込み／空／エラー再試行表示、44pt 以上のライブチャット再表示ボタン、Web は対象外で空フォールバック）を `_chatPanelController` で滑らせて見せる（両方を同時に置くのは動いている間だけで、離れる側は操作も読み上げも受けない。省電力・視差効果を減らす設定では即時）。同時視聴者数・チャンネルアイコンは同じ `next` 応答の `StationStreamDetails` から取り、`next` と `get_live_chat` の回数は増やさない。視聴者数は `originalViewCount`（数値）だけを使い、ポーリングでは更新せず、取得から 10 分で隠す（時計は `stationClockProvider`）。アイコンは欠落・許可外・失敗時に頭文字へ落とす。16:9 モード中も動画枠の縦スワイプで前後ステーションへ循環して切り替え、16:9 状態と開いている下部パネル（ライブチャット／概要）を維持する。枠の中は `_frameShift` で指に追従し、離すと同じ向きに滑る（OS の次へ・前へも同じ。省電力・視差効果を減らす設定では即時）。動画サーフェスは滑る間も `loadedVideoId` が一致する 1 枚だけに描く。縦型・ワイドの `PageView` は端を持たず、`_page` を常に `state.index` のページとして他のページを数える（一覧の入れ替えや向きの変更でも表示と `index` がずれない）。2 件のときの向きは `StationState.switchStep` で決める。画面下端の `max(systemGestureInsets.bottom, padding.bottom)` から始まる縦ドラッグは、16:9 以外では `_SystemGestureGuard` が受けて局を変えない（タップと横スワイプは通す）。OS が指の動きを取り上げたドラッグ（`PointerCancel`）は距離によらず元へ戻す。横スワイプ（`/home` 戻り）は `AppShell` へ透過する。
  - ステーションのミニプレイヤー（#252）: 曲（`currentTrack`）があれば曲のミニプレイヤーの 8pt 上に重ね、曲が無い・`resumeCandidate` だけのときは曲の位置に 1 段で出す（`PlayerOverlayHost`、`/station` では出さない）。タブバーの折りたたみ時、丸ボタンの分の余白は下段（または単独のステーション）だけに付け、上段は全幅のまま下がる。左右スワイプ（`shouldDismissStationSwipe`: 幅の 30% 以上、または 700px/s 以上）と閉じるボタンは `StationController.close()` で終了し、曲は一時停止のまま残す。下段から曲の全画面を開くと決まった時、または最上部へ達した時に `takeForSong()` でステーションを止める（途中で戻したドラッグでは止めない）。停止は `_releaseBackendsForSong()` で 1 回にまとめ、停止中に別の局が始まったらその局の状態・所有権・イベントに触れない。
  - スリープタイマー（#308）: 時間指定（`sleepTimerEndsAt`）は手動の曲送り・選択・ステーションへの移動でも残し、`clearSleepTimer` を呼ぶのは利用者の解除・満了・キューを閉じた時だけ（ステーションの再生中に閉じた時は残す）。「この曲の終了時」は、手動で別の曲へ移った時（`_playTrack` の `automatic: false`）とステーションが所有権を取った時に `_cancelTrackEndSleepTimerForMove` で解除し、`sleepTimerCancelNotice` を増やして `listenSleepTimerMessages`（`PlayerOverlayHost`）が 1 回知らせる。曲の終了などの自動遷移は必ず `automatic: true` で渡す。満了時は `_sleepExpirySerial` を増やし、`PlaybackOwnerNotifier.pauseStation()` と曲の一時停止を行う。曲の開始処理に待ちを足す時は、入口で控えた連番を `_resolveAndStartAudio(sleepSerial:)` まで渡し、待ちの間に満了したら途中で抜けずに自動再生なしで読み込む。ステーションは `pauseForSleepTimer` で音源を手放して `_needsRestart` を立て、次の明示的な再生まで遅れて届く通知を無視し、再生は取り直しから始める。
- 再生位置の正本と更新（#238）:
  - 再生中の位置は `PlayerQueueState.positionMs` に載せない（画面全体が組み直されるため）。表示は `playerPositionNotifierProvider`、処理は `currentPlaybackPositionMs`（取れないときの控えは `_lastKnownPositionMs`）を使う。`state.positionMs` が正しいのは、曲開始・シーク・非再生への遷移・取り直し・曲と動画の入れ替えなどの節目だけ。節目の位置は `_setDiscretePositionMs` で通知側と控えへ同時に書く。
  - 全画面プレイヤーの位置同期とアンビエント背景の定常更新は 1 本のタイマー（`_syncFrameClock`）で動かし、別の定常タイマーを足さない。例外は背景のテクスチャ・配色遷移の一回限りタイマーだけで、遷移中（約 0.6 秒）のみ 33ms で描画し完了で止まる。背景を静止させる端末（1.4）では背景のためにタイマーを速めない。再生中・前面・表示中・曲が所有しているときだけ動かし、`claimExternalClock` / `releaseExternalClock` で所有権を持つ間は再生エンジンからの通常の位置通知を抑える（1 秒以上の飛びと `setImmediate` は常に反映）。
  - 更新間隔は `PositionSyncPolicy` だけで決める（単語同期歌詞 16 ms・省電力時と Web は 33 ms、それ以外 250 ms）。
- TV へのキャスト（#105。`lib/features/cast/`、フラグ `KOTONE_TV_CAST`）:
  - 有効なビルドでは `audioBackendProvider` が `RoutingAudioBackend` になり、`playbackTargetProvider`（書くのは `CastController` だけ）に応じてスマホか TV（`CastAudioBackend`）の一方だけへ命令し、その側のイベントだけを流す。切り替えは `PlayerController.switchPlaybackTarget` を通し、位置とキューを保って音源を決め直す。
  - キャスト中（`reconnecting` を含む）は、ダウンロード済み音源・端末内のジャケットを使わず、`CastSource.of` で選んだ `https` の音声ファイルだけを渡す。終了見張りと再生指示の再送はしない。ロック画面からは操作しない。
  - キューの正本は `PlayerController`。次の曲は `castUpcoming`（曲が終わった時の進み方と同じ規則）で決め、`CastQueueSync` が最大 10 曲を歌詞と一緒に先に渡す。`_resolveNextIndex` や自動再生の規則を変えたら `castUpcoming` も直す。
  - TV が自分で次へ進んだら `_followCastItem` で追従する。`playTrack` / `skipToNext` を呼ばない。前の曲の聴いた時間は、受け取った最後の位置で閉じる。
  - 背面中の切断は異常として扱わない。前面で 15 秒つながらなければ、最後の位置でスマホを一時停止して知らせる。
  - ステーションは TV に出さない。`StationController._playIndex` が、利用者の操作の時だけ確認し、それ以外では始めない。
  - TV 側ページとの通信は `cast_receiver/README.md` の表が正本。形を変えたら `cast_receiver/test/phone_messages.json` と両側のテストを同じ変更で直す。
  - 歌詞の補正は `effectiveOffsetMs` を送り、`defaultOffsetMs` は使わない。TV ごとの補正（`cast_tv_lyrics_offset_ms::<機器 ID>`）はスマホの表示に影響させない。
- 主音源の読み込みに失敗したら `fallbackUrl` で読み直す（`_selectPlaybackUrls`、`loadNativeAudioSourceWithFallback`）。フォールバック時のログは実際に読み込んだ音源の種別で出す。
- 一時 URL（ダウンロード音源のファイル URL・オフラインのジャケット URL）をキュー・最近再生などの永続モデルへ混ぜない。
- 終了見張り（`_checkEndWatch`）: 確定尺を超えて位置が進み続けたら次へ（許容は出所で 700／1500ms、`ResolvedDuration.overrunToleranceMs`）。オフラインで位置が止まり続けたら次へ（利用者シーク後は猶予 1 秒）。内部シークには猶予を付けない。
- YouTube Music 再生履歴への記録: 音が出始めた時点で 1 再生 1 回、ログイン中かつ記録設定オンのときだけ。ダウンロード音源の流用再生は `onlineCheckerProvider`（`lib/core/network/online_status.dart`、IO は `music.youtube.com` の名前解決 3 秒、Web は `navigator.onLine`）でオンラインを確認できた時だけ記録し、オフライン分を後から送らない。失敗しても再生に影響させない。
- iOS ローカルファイル再生の `preferPreciseDurationAndTiming` は `resolvePreciseTiming`（`native_audio_backend.dart`）で決める（下記「保留・一時切替」）。

### 3.2 ダウンロード

- 音声の同時実行は 1（`DownloadController._maxConcurrent`）。歌詞は別枠で 1 件ずつ（`_pumpLyricsQueue`）。
- 優先順位は `DownloadPriority`（`rank` が小さいほど先）: `singleManual`（単曲手動）＞ `manual`（まとまり手動）＞ `smart`。同じ優先度内は投入・昇格の連番 `sequence` 順。再試行待ち同士は再開時刻順。
- 昇格・投入の遷移（`downloadTrack` 等）:
  - 待機中の低い優先度は昇格する（単曲手動の昇格では連番を取り直す）。高い優先度を下げない。
  - 実行中の同曲は再起動せず、優先度だけ上げる。
  - 失敗した曲の再投入は新しいタスク（進捗・局面・受信完了フラグを戻す）。
  - 保存済みの曲はタスクを作らず、単曲の印だけ付ける。
- 割り込み・待機への戻し（`_suspendRunningSmartAudio`、`_interruptSmartForSingleManual`）: 単曲手動の投入時またはスマートの待機開始時、実行中がスマートで音声受信完了前（`audioReceived == false`）なら待機へ戻す。進捗は 0、歌詞は破棄して世代を進め、失敗・再試行回数に数えない（`retryCount` と `sequence` は保持）。旧実行の終了を待つ間はポンプを止め（`_interruptWaiters`）、戻したスマートを先に再起動させない。スマート待機開始時にスマートがオフ（`_isSmartOff`）なら、待機へ戻した後に `_cancelWaitingSmartDownloads` と同じ条件で取り消す（単曲の印・手動まとまり所有がある曲は残す）。受信完了後（ジャケット待ち・保存中）と実行中の手動には割り込まない。
- スマートダウンロードの Wi-Fi 限定・オフライン待機（#311・#315）:
  - 通信状態は `networkStatusProvider`（`lib/core/network/network_status.dart`、EventChannel `ytm_lyrics_ios/network_status_events`）で `checking`／`unmetered`／`metered`／`offline`／`unsupported` を取得する。Android は `ConnectivityManager.registerDefaultNetworkCallback`（`TRANSPORT_CELLULAR` または `!NET_CAPABILITY_NOT_METERED` が `metered`、有線は `unmetered`）、iOS は `NWPathMonitor` を 3 種（既定・`.other` 除外の物理経路・Wi-Fi 単独）併用し、直列キュー上で初回同期（2 秒タイムアウト）と切替時 350ms デバウンス・重複抑止を行って非機密スナップショットを Dart の `classifyIosNetworkPath` へ渡す（#468。省データモードは対象外。既定経路が未接続なら `offline`、既定優先が `cellular` なら切替混在対策で `metered`、通常 Wi-Fi・VPN 経由 Wi-Fi・Wi-Fi 優先の同時経路・非従量有線は `unmetered`、セルラー・テザリング・従量有線・物理/Wi-Fi ともに確認できない VPN は安全側 `metered` とし、分類状態と非機密の `pri=`/`use=`/`exp=`/`con=` フラグを重複抑止つきで `DeviceLog` へ記録する）。Web・デスクトップおよびチャンネル未登録環境は `unsupported` とし、制限せず設定項目も出さない。
  - `SmartDownloadSettings.wifiOnly` の既定は true（`json['wifiOnly'] != false` で旧形式もオン。設定の保存先は既存キー `smart_download_settings_v1` のまま）。読み込み前の操作との合流では、利用者が `wifiOnly` を変えていなければ保存済みの値を使う。
  - 公開状態 `DownloadsState.smartHold`（`none`／`checking`／`waitingForWifi`／`offline`）は 1 か所で決める: (1) 通信状態 `offline` → `offline`、(2) `wifiOnly` オンかつ `checking` → `checking`、(3) `wifiOnly` オンかつ `metered` → `waitingForWifi`、(4) オンライン確認失敗の印 `_internetLost` → `offline`、(5) それ以外 → `none`。
  - `smartHold != none` の間はスマートの音声・ジャケット・スマートだけの歌詞（単曲所有・手動まとまり・手動タスクのどれもない曲）・スマートまとまりの画像を新規開始しない。実行中のスマート音声（`audioReceived == false`）は待機へ戻し、音声保存済みで歌詞だけ取得中のスマート専用曲は世代を進めて通信を取り消し列の先頭へ `queued` で戻す。スマートまとまりの画像は通信中の最大 4 枚だけ完了させて残りを `_deferredCollectionImageIds` へ後回しにする。手動（単曲・まとまり・手動歌詞・手動まとまり画像）とスマート更新の一覧取得は制限しない。待機が解けたら `_pumpQueue()`・`_pumpLyricsQueue()`・`_resumeDeferredCollectionImages()` を必ず呼ぶ。
- 受信完了フラグ `audioReceived` は実行開始時に必ず落とす。
- 期限（`download_controller.dart` 先頭の定数）: ストリーム解決 30 秒、音声受信の無進捗 20 秒（受信バイト数が増えない時間、開始から数える）、受信全体 15 分。期限切れは失敗として枠を解放する。保存局面には失敗期限を付けず、60 秒超で診断ログだけ残し、完了まで枠を持つ。ジャケットは猶予 1.5 秒・期限 15 秒で、間に合わなければ無しで保存する。
- とても遅い受信の中断（#310）: 直近 60 秒の平均が 16 KB/秒（`downloadSlowBytesPerSecond`）未満で、今すぐ始められる別の曲（`_canStartNow`。`_pumpQueue` と共用）がある時だけ、受信を中断して枠を空ける。無ければ全体期限まで続け、10 秒ごとに判定し直す。中断した曲はスマート・手動とも下の間隔で自動再試行する（最初から取り直し、優先順位は保つ。オンライン確認はしない）。中断が 3 回続いたら回線全体が遅いとみなして中断をやめ、下限以上の速さで受信し終えた曲が出たら戻す（`_slowStreak`。保存しない）。
- 音声ダウンロードの Range 要求（#443）: Web 以外の音声取得（`_selectDownloadTarget`）は既存のストリームヘッダーに `Range: bytes=0-` を加える（既に `range` があれば重複させない）。ジャケット・まとまり画像には付けない。`createDownloadBytesFetcher`（`download_providers.dart`）は `Range` 付き要求で `ResponseType.stream` と `Accept-Encoding: identity` を使い、`200`（非圧縮時の `Content-Length` 一致）と `206`（`Content-Range: bytes <start>-<end>/<total>` の厳格検証・分割応答時の `Range: bytes=<offset>-` 継続連結）で全量一致を確認する。EOF 不足およびストリーム `onError` の途中切断（`DioException` 以外）は `DioExceptionType.connectionError`（`response: null`）にして不完全なファイルを保存せず #315 のオフライン判定へ接続する。先頭（`offset == 0`）での拒否（`416`/`400`/`403`/`405`/`501`、`429` は対象外）または不正・総長不明・`start != 0` の `206` は `Range` なしで 1 回だけ plain GET へフォールバックし、2 チャンク目以降の不正・エラーはフォールバックせず失敗にする。`onReceiveProgress` は `dio.get` へ渡さず、自前の購読から破棄分（継続中の `200` 置き換え時）を含め単調増加する累積受信量と全体長を通知する。
- スマートの自動再試行とオフライン失敗（#315）: 最大 3 回、間隔 1／5／15 分（`downloadSmartRetryDelays`）。ただしスマートの失敗を確定する前に、HTTP 応答（429 等）が無くオフラインが原因（通信状態が `offline`、実行中に一度でも `offline`、または `onlineCheckerProvider` がオフライン）と確認できたら `retryCount` を増やさず `retryAt` なしで待機へ戻す。判定は `_runSingleDownload` の `catch` で `await` し、判定中は枠を解放せず、完了後にタスク状態・優先度・割り込み・`_isSmartOff` を読み直す。`onlineCheckerProvider` がオフラインを返した時だけ `_internetLost` を立て（オンラインを返した時だけ消す）、待機中のスマートがあり通信状態による待機中でない間だけ、通信変化時は即時・以後は 1／2／5／5… 分間隔の単一タイマーで調べ直す。再試行待ちは待機の一種で、`retryAt`・`retryCount` を永続化し、起床タイマーは最も近い再開時刻へ 1 つだけ（`_rescheduleRetryWakeTimer`、スマート待機中はスマートを対象外）。再開時刻を過ぎた分にはタイマーを張らない（枠が埋まっている間の空回り防止）ため、起動判定とタイマー設定は同じ時刻で行い（`_pumpQueue`）、タイマーを組み直す経路は必ずポンプを伴わせる。上限後は失敗として残し、永続化しない。手動の失敗は、遅さによる中断（#310）を除いて自動再試行しない。手動の再試行待ちは、単曲の再指定ですぐ対象になり、再起動すると普通の待機へ戻る。手動昇格では再開時刻と回数を戻して即時対象にする。
- スマートをオフにした時（`setSmartDownloadsEnabled(false)`）: 待機中のスマート（再試行待ち・割り込みで戻した曲を含む）を 1 回の状態更新でまとめて取り消す（`_cancelWaitingSmartDownloads`。1 曲ずつ `cancelDownload` を呼ぶと、その都度のポンプで次のスマートが始まる）。実行中の 1 曲・手動・保存済みの曲には触れない。
  - オフの間は、実行中のスマートが失敗しても再試行せず、単曲手動でも割り込まない。起動時はスマートの待機を復元しない（単曲の印か手動のまとまりがある曲と、種別の無い旧形式は復元する）。判定は `_isSmartOff` を使う（読み込み完了前は設定がオフに見えるだけなので数えない）。
  - 更新の途中でオフにしたら投入しない。オンに戻したら、その更新が終わってから 1 回更新し直す。読み込み完了前にオフにした時は、保存済みの他の設定を残してオフにする。
- 所有判定（まとまり削除・スマート整理・上限追い出し）は、単曲の印 `standaloneTrackIds` と予約 `standaloneReservationIds` の両方を見て、削除の直前に再判定する。削除実行中の曲（`_deletingIds`）は削除完了まで起動しない。
- 待機キューの永続化形式は `{track, priority, sequence, retryAt?, retryCount?}`。旧形式の `manual` は、単曲の印があれば単曲手動、無ければまとまり手動として復元する。形式を足す時は旧形式の読み込みを壊さない。
- コレクション画像の取得（並行 4、`_imageFetchParallelism`）は、手動（単曲・まとまり）が待機・実行中（再試行待ちは除く）の間は新規開始を止め、手動キューが空になったら再開する（`_resumeDeferredCollectionImages`）。単曲自身のジャケット取得は止めない。
- 旧記録の尺の補完（`_backfillRecordDurations`）は、オンラインの時だけ、1 回 20 曲・並行 2、最近再生・ピンを優先する（`durationBackfillPriorityProvider`）。
- スマートの容量目安と使用量は `DownloadsState` の共通計算だけを使う（設定とライブラリのカードで別々に計算しない）。
  - 目安（`estimateOfflineMixBytes`）は Offline Mix の上限曲数分だけで、ライブラリのまとまりは含まない。1 曲の目安は、音質別の初期値（高音質 7.5 MiB・標準 3.8 MiB）を 10 曲分の重みとして、保存済みの全曲（`audioSizeBytes > 0`）の `totalSizeBytes` と混ぜた平均。
  - 使用量（`smartUsage`）はスマートのまとまりの曲のうち保存済みの分。重複は 1 回だけ数え、手動でも保存した曲を含める。歌詞と `images/` は含まない。
  - 使用量の行（`smartDownloadsUsage`）は、設定ではオンなら 0 曲でも、オフなら保存済みの曲が残るときだけ出す。カードでは残るときだけ出す。容量は `formatStorageBytes` で整形し、ARB に単位を書かない。
- ダウンロードページのキュー表示は `DownloadsState` の公開状態（実行中を先頭、待機は実効順序）だけで組む。手動は曲ごとの行、スマートは合計 1 行。同じ優先順位の中では再試行待ちを後ろに並べる。再開時刻を過ぎて枠が空くのを待つ間だけ、起動順（再試行待ちも `sequence` 順）とずれることがある。
- 待機中と実行中の表示（#336）: 進捗の輪（`CircularProgressIndicator`）は実行中（`DownloadsState.isRunning`）だけに出し、待機中（`queued`、再試行待ち・Wi-Fi 待ちを含む）は動かない時計の印（`Icons.schedule_rounded`）にする（キュー行・プレイヤー・曲の行・まとまり・エピソードのボタン共通）。`DownloadsState.isDownloading` は取り消し・二重投入判定のため待機中を含めたままにする。

---

## 4. 再利用すべき共通部品・共通経路

| 用途 | 使うもの |
|---|---|
| タップ領域 | `lib/app/tap_target.dart`（`kMinTapTarget`、`kMinTapTargetConstraints`、`MinTapTarget`） |
| 色・面 | `context.kotoneTheme`（`lib/app/app_theme.dart` の `KotoneSurfaceTheme`）。色を直書きしない。一覧の `itemBuilder` の中だけでテーマを読むと、テーマを切り替えても項目が作り直されず前の色が残るため、外側の `build` で読んだ値を渡す（#317）。例外: ステーションのライブ画面は YouTube の暗色に合わせた固定色 `StationLivePalette`（`lib/features/station/presentation/widgets/station_live_palette.dart`）を使う（#269） |
| ガラス表現・選択ボトムシート | `AppGlass`（`lib/app/ui_glass.dart`、`AppGlass.isLiquidGlass` で分岐）、`showLiquidGlassSheet`、`showLiquidGlassOptionSheet`（単一選択ボトムシート）、`LiquidGlassSheetTitleHeader`（タイトルのみのシート見出し。選択シートと、曲・アーティスト以外でアートワークの無いメニューシート（`titleOnlyHeader: true`）で共用し、区切り線を内包する） |
| 動き | `AppMotion`（`lib/app/ui_motion.dart` の `fast`／`medium`／`page`、`standard` 曲線）、押下の縮み `TactileScaleTap`、一覧の出現 `StaggeredFadeSlide` |
| レイアウト判定 | `AppLayout`（`lib/app/app_layout.dart`、横長・中央寄せの判定） |
| 下部の余白 | `PlayerArtworkLayout.floatingBottomInset`＋安全領域 |
| タブバーの折りたたみ | `NavBarScrollTracker` |
| 曲行・曲メニュー | `YtmTrackTile`、`showYtmTrackMenu`（`ytm_track_tile.dart`） |
| 露骨な曲の非表示・E マーク | 曲の一覧を足すときは画面の `build` で `hideExplicitProvider` と `filterExplicitTracks` / `filterExplicitShelves`（`ytm_models.dart`）を適用し、取得結果やキャッシュは変えない。該当曲（`isExplicit && isPlayable`）の E マークは共通部品 `ExplicitBadge`（`explicit_badge.dart`、読み上げ名 `explicitBadgeLabel`）を使い、曲の行・棚カード・ライブラリグリッドは副題の先頭（副題が空でも表示）、クイックアクセスは曲名の後ろへ置く。アルバム・プレイリストには付けない。非表示の対象外はダウンロード一覧、再生キューの既存行（再生時スキップで対応）、プレイリスト並べ替え画面、ポッドキャストのエピソード専用行（#319） |
| エピソードの詳細・番組を開く | `showYtmEpisode`／`showYtmBrowseSheet(isPodcastShow:)`（`ytm_browse_sheet.dart`） |
| エピソードの再生・保存・ダウンロードのボタン、進捗、16:9 サムネイル | `ytm_episode_actions.dart`（`toggleEpisodePlayback`、`setEpisodeSavedForLater`、`EpisodeDownloadButton`、`EpisodeSaveButton`、`EpisodeIconButton`、`EpisodeProgressBar`、`EpisodeThumbnail`） |
| 検索タブで検索を始める | `searchRequestProvider` に検索語を入れて `/search` へ `go` |
| 再生中の…メニュー | `showPlayerMoreSheet`（`player_more_sheet.dart`） |
| キュー追加の通知 | `showQueueAddFeedback`／`queueAddFeedbackMessage`（`queue_add_feedback.dart`、`QueueAddResult` を受けて曲数・除外理由を統一通知） |
| スリープタイマー | 選択シートは `showSleepTimerSheet`、残りの文言は `sleepTimerValueLabel`（`sleep_timer_sheet.dart`）。設定中の表示は `SleepTimerIndicator.button`（上部のバー）／`.badge`（ミニプレイヤー）。未設定なら幅を取らない |
| まとまりのメニュー | `showLibraryCollectionMenu`／`showYtmItemMenu`（`library_collection_menu.dart`） |
| 履歴からの削除・「興味なし」 | `YtmHistoryScope`（`ytm_menu_origin.dart`）、`removeYtmTrackFromHistory`／`markYtmItemNotInterested`（`ytm_item_removal.dart`） |
| アーティスト・アルバムへ移動 | `goToTrackArtist`／`goToTrackAlbum`（`ytm_track_navigation.dart`） |
| プレイリストへ追加 | `showAddToPlaylistSheet`（`ytm_playlist_actions.dart`） |
| 歌詞のタイミング調整欄（曲別・全体） | `LyricsOffsetControl`、数値の書式は `formatSignedOffset`／`formatSignedOffsetMs`（`lib/features/lyrics/presentation/widgets/lyrics_offset_control.dart`） |
| 設定画面の部品 | `SheetHeaderBar`、`SheetCircleButton`、`SettingsGroup`、`SettingsTile`（`sheet_route.dart`） |
| 再生 | `playerControllerProvider` の `playTrack`／`playQueue`。音源の決定・尺の確定を画面側で個別に補わない |
| ステーション（ライブ配信） | `stationControllerProvider`（再生・縦スワイプ・閉じる）、`stationCatalogProvider`（一覧）。開くのは `playTrack` 経由（`stationOpenRequestProvider`）。ミニプレイヤーの表示判定は `miniPlayerVisibleProvider`、段数は `miniPlayerCountProvider` |
| ライブチャット絵文字・ステッカー画像 | `LiveChatImageCache`／`LiveChatImageUrl`（`lib/features/station/data/live_chat_image_cache.dart`、20MB LRU ディスクキャッシュ・HTTPS ホスト検証・1MB ストリーム上限・リダイレクト禁止・歌詞キャッシュ消去と独立）、`LiveChatImageProvider`／`liveChatMessageSpans`／`LiveChatStickerImage`／`LiveChatBadgeImage`（`lib/features/station/presentation/widgets/live_chat_image.dart`、先頭フレームのみデコード・テキスト代替・重複読み上げ防止）。チャット行は `StationLiveChatRow`／`StationLiveChatOverlayRow`（`station_chat_rows.dart`）、チャンネル行は `StationChannelRow`（`station_channel_row.dart`） |
| TV へのキャスト | 接続・切断は `castControllerProvider`、iOS の AirPlay 外部画面・出力先選択は `airPlayControllerProvider`（`TvDisplaySceneDelegate`＋`tvDisplayMain`、フラグ無効時は `UIWindow` を作らず標準ミラーリングのまま）、一覧は `showCastSheet`、ボタンは `CastButton`、出すかどうかは `castOfferedProvider`（TV モードでは抑止） |
| Google TV / Android TV 専用 UI・基盤 | `isTvModeProvider`・`TvPlatformService`（`lib/core/platform/tv_platform.dart`）。画面構成は既存 Android 本体 UI（`MaterialApp.router`＋`AppLayout.effectiveLandscape(forceLandscape: isTvMode)` による横画面固定）へ統一し、TV 専用差分は折りたたみ左サイドレール `TvNavRail`（`tv_nav_rail.dart`）、前面フォーカス枠・オーバースキャン・`NavigationMode.directional` ホスト `TvFocusSurface`／`TvInputHost`（`tv_focus_theme.dart`）、Back 一元調停 `TvBackCoordinator`／`TvBackHost`（`tv_back_coordinator.dart`）、D-pad フォーカス部品 `TvFocusable`／`TvActionButton`（`kMinTapTarget` 44×44pt 準拠）、Unison 常時帰属バー `TvUnisonAttributionBar`、SPAKE2 ペアリング `TvLoginCrypto`／`TvLoginServer`／`TvLoginClient`（`DeviceLog` へ秘密・PIN・IP を出さない）、TV 自己更新 `validateAndroidApkForSelfUpdate`／`TvApkUpdater`（`buildNumber` 増加＋`file`/`size`/`sha256` 必須検証・`getUpdateCacheDir` 単一正本）に限定する |
| 尺 | `resolveDuration`／`applyResolvedDuration`／`applyRecordDurations` |
| ダウンロード | `downloadControllerProvider` の公開メソッド（`downloadTrack`、`downloadTracks`、`saveCollection`、`cancelDownload`、`deleteDownload` 等）。ストアを画面から直接書かない |
| オンライン判定 | `onlineCheckerProvider` |
| 一時通知・確認ダイアログ・エラー表示 | `lib/app/app_messages.dart`（`showAppMessage`、`AppMessagePresenter`、`AppMessageInsets`、`AppGlassMessageSurface`、`AppGlassMessageVariant`、`closeAppMessageController`、`localizeUserError`、`showAppConfirmDialog`、`AppErrorState`、`AppInlineMessageBanner`）。画面から直接 `showSnackBar` を呼ばず、一時通知・インラインバナー・メインプレイヤーのエラー上部オーバーレイを `AppGlassMessageSurface` による半透明ガラス窓に統一（通知は下端外からのスライドアップ出現・アクション内蔵 44pt 以上・表示元テーマと省電力状態を捕捉）。メインプレイヤーのエラーはレイアウト外の上部オーバーレイ（上部バー 52pt 直下、歌詞全展開時はミニバー 72pt 直下へ追従、約 5 秒の表示時間で自動消去、上スワイプ消去・長押し診断コピー・更新アイコンなし、消去後はツリーから除去）で表示する。確認ダイアログと全画面エラー（`AppErrorState`）は対象外で現行維持し、画面層・コントローラ／サービス層とも生例外 `'$e'` を表示しない |
| エラー | `AppMessage`／`AppMessageException` |
| 診断ログ | `DeviceLog.write` |

---

## 5. 同時更新が必要なファイル群

| 変更 | 同じ変更で直すもの |
|---|---|
| 再生中画面のボタン・列の寸法 | `PlayerArtworkLayout.wideMetrics` の見積もり（`actionBarHeight`、`titleHeight`、各間隔）、タイトル行の `rightButtonsWidth`、縦画面の `_MobileQueueGeometry`（`full_screen_player_screen.dart` 先頭、高さ 700 未満は `isCompactHeight`）、`test/app/ytm_app_shell_widget_test.dart` の寸法・横長テスト |
| ボタン列の高さを 44 にした分 | 前後の間隔を同じ量だけ詰めて見た目の間隔を保つ（現行: 横長 `titleGap`／`actionGap` 通常 6・コンパクト 0、縦画面 8／4） |
| 設定ヘッダーのボタン寸法 | `SheetHeaderBar._edgeInset`、`settings_account_integration_test.dart` で位置を比べる `expect` の値 |
| 文字リンクの上に当たり判定を重ねる | テストは `tapOnText` で文字を押せなくなる。当たり判定（`Semantics(link)`）を押す形にする（例: `_tapArtistAlbumLink`） |
| 新しい下位画面（`ShellRoute` 内のルート） | `player_overlay_host.dart` の `showsSubRouteNav`（折りたたみ式の下部タブバーを出す画面の一覧） |
| `AppShell`（非 TV）配下のタブ内戻る状態 | `app_shell.dart` の `_handleNonTvBack` と対象タブの `onRegisterBackHandler`（`_KeepAliveTab` の非表示タブが誤発火しないよう `targetTabIndex` / `isPageVisible` で調停する） |
| `YtmTrack`／`YtmShelf` の項目 | `fromJson`・`toJson`・`copyWith`・`==`・`hashCode`、棚は `withItems`、旧データの読み込みテスト |
| 新しい文言 | 18 ロケールの ARB、`glossary.md`（定訳）、必要なら `arb_consistency_test.dart` の許可リスト |
| 新しいロケール | ARB、`AppLocaleOption`、`Info.plist` の `CFBundleLocalizations`、`glossary.md` の言語節、狭幅・RTL の一式テスト |
| 新しい同梱アセット | `pubspec.yaml` の `assets:`、参照定数（`download_models.dart` 等） |
| 新しいシェーダー | `pubspec.yaml` の `shaders:`、省電力時の停止 |
| ダウンロードの永続化形式 | 旧形式の読み込み（`_loadSavedRecords` 周辺）、復元テスト |
| 歌詞プロバイダの構成 | `LyricsCacheStore.currentProviderSetVersion` |
| 新しい設定キーをバックアップ対象にする | `SettingsBackupService.allowedKeys` と値の検証 |
| Android Discord Presence SDK（`discord_partner_sdk.aar`） | `.gitignore` で公開リポジトリ混入を禁止。`android/app/build.gradle.kts` の排他 `sourceSets`（`src/discordSdk/kotlin` / `src/noDiscordSdk/kotlin`）で `.aar` 未配置ビルドを no-op スタブ維持。両ソースセットの `DiscordPresenceBridge` は同じシグネチャに保つ。SDK のマニフェストが持ち込むマイク・Bluetooth 権限、OAuth 画面、マイク用サービスは `AndroidManifest.xml` の `tools:node="remove"` で必ず外す（SDK 更新時は APK の権限一覧を確認）。`discordPresenceAvailableProvider`（Android＋SDK 同梱＋有効な Application ID。既定値はコード内、`KOTONE_DISCORD_APP_ID` で上書き可）を設定 UI・プライバシー画面・送信制御で共用。`DiscordPresenceHost` は再生の変化を `listenManual` で受ける（`build` の `ref.watch` は裏で画面が描かれない間に届かない）。Discord アプリが起動していない状態（裏で終了された後を含む）で再生を始めると、SDK は成功を返すがカードが出ず、後から Discord を開いても、送信し直しても出ない（SDK 側の制限。復帰手順は `settingsDiscordPresenceFooter` で案内する） |
| iOS Discord Presence リレー（#177） | `iosDiscordAvailableProvider`（iOS＋HTTPS/ループバック `KOTONE_PRESENCE_RELAY_URL`）を設定 UI・プライバシー画面・`DiscordPresenceHost`・`IosDiscordPairLinkHost` で共用。既定オフ（`ios_discord_presence_enabled_v1`、バックアップ対象）、ペアリング資格情報（`ios_discord_pair_credentials_v1`）は Keychain（`first_unlock`）のみでバックアップ除外。`kotone://app/discord-pair?c=XXXX-XXXX` ディープリンクは `DiscordPairLinkBridge`（`AppDelegate.swift` / `SceneDelegate.swift`）経由でコード入力済みシートを開くだけで自動送信しない。暗号化（Kotone SRP-6a-3072-SHA512 + HKDF-SHA256 + ChaCha20-Poly1305）は `pc/src/ios_presence.rs` と共通固定テストベクターで整合を保つ。オフ／未ペア中は一切通信しない |
| ストアの API | IO（`offline_media_store_io.dart`）・Web（`offline_media_store_web.dart`）・インメモリの 3 系統 |
| Web リンク直接起動・プロキシ許可一覧（#420） | `tool/serve_web.mjs`（`ALLOWED_INNERTUBE_ENDPOINTS`・`isSpaHandlePath`・`normalizeAllowedResolveUrl`）、`lib/features/ytm/domain/ytm_web_link.dart`、`tool/serve_web.test.mjs`、`test/features/web/ytm_web_link_test.dart` |

### 必須検証

- `pwsh ~/Developments/.ai/scripts/ai-verify.ps1`（format → analyze → test。証跡は `docs/verifications/`、Git 管理外）
- UI 変更は、上記の狭幅・RTL・文字拡大・横長の既存テストが通ること。実機での寸法・見た目は報告書に未確認として残し、main のビルドで確認する。

---

## 現行の保留・一時切替

- Web 版の扱い（#161）: リンク限定提供（公開案内・配布サイト／README／アプリからのリンクなし、`noindex, nofollow`）。ダウンロード入口・オフライン再生・再生履歴・Premium 高音質（保存値が `high` でも強制的に標準音質）・共有・WebView ログイン・アプリアイコン切替・画面常時オン・自動省電力・更新確認は対象外（`lib/core/platform/web_runtime.dart` の `isWebRuntime` で制御）。同一オリジンプロキシは `tool/serve_web.mjs`（サーバー側セッション無効＋訪問者ごとのブラウザ内完結 Cookie 認証、`/api/ytm-proxy` 3xx 遮断、`/api/stream-proxy`・`/api/hls-proxy` 毎ホップ許可リスト検証）で保守する。Web は動画バックエンドが無いため曲モード固定（曲/動画トグル非表示、`resolveActiveMediaMode` の動画対応可否で判定）で、バッファバーは `HTMLAudioElement.buffered` の実値（動画側と同じ意味論、live は 0）。匿名ストリーム解決は Web の通常解決だけ VISIONOS → IOS_PRODUCER → IOS の順（IOS 経路 URL は中継経由で先頭 1MiB までしか Range 取得できないため。ライブ解決は従来順序）。VISIONOS の URL も匿名セッションによっては同じ制限を受けるため、返す前の確認と切り替えを全プラットフォーム共通で行う（#418、`SPEC.md` の「音声ストリーム解決（匿名）」）。stream-proxy は googlevideo `/videoplayback` の Range を 1MiB 単位に丸め、Range 無し GET には先頭チャンクを合成し、開始位置が `clen` 以上ならローカルで 416 を返す。応答ごとに署名 URL を含まないマスク済みログを 1 行出す（#272）。
- Web 版の起動経路（#276）: ビルドは `flutter build web --release --no-web-resources-cdn` を正とし、CanvasKit は外部 CDN ではなく同梱コピーを使う。`web/flutter_bootstrap.js` はカスタム bootstrap で Service Worker を登録しない（生成される自己解除スタブは配置に残し、既存登録が更新で解除できる形を保つ）。静的配信はファイル名にハッシュが無いため全て `no-store` とし、配置直後の新旧混在を防ぐ。`web/index.html` は初回フレームまで読み込み表示を出し、30 秒で再読み込み可能な失敗表示へ切り替える（初回フレームが来たら自動で消える）。
- Web 版のドメイン差し替えリンク直接起動（#420）: `tool/serve_web.mjs` はドット入り `/@<handle>`（後続サブパス高々 1 段・ドット無し）を `index.html` へフォールバックし、`navigation/resolve_url` は `music` 限定・`application/json` 固定・`?prettyPrint=false` 固定・ポート／認証情報禁止・許可パス（`/@<handle>`・`/playlist?list=OLAK5uy_...`）検証の上で `{ context, url }` を再構築して転送する。アプリ側は `appRouterProvider` でリンク起動時の初期位置を `/home` に揃え、`WebLinkLaunchHost` が 1 ページ読み込み 1 回限りで `Uri.base` を解析し、`history.replaceState(history.state, '', '/#/home')` で履歴状態を保ったまま URL を整えて対象画面／全画面プレイヤー（配信中ライブはステーション）へ開く。
- `KOTONE_IOS_LOCAL_PRECISE_TIMING`（`native_audio_backend.dart`）: iOS ローカルファイル再生の `preferPreciseDurationAndTiming` の検証用切替。既定は有効。実機 A/B の判断後に撤去する（判断基準は `docs/reports/report-precise-timing検証用切替段階A2-20261220204743.md`）。
- `KOTONE_IOS_HTTP_PRECISE_TIMING`（`native_audio_backend.dart`、#229）: iOS HTTP プログレッシブ再生の `preferPreciseDurationAndTiming` の検証用切替。既定は有効（#221 の途中無音検知 `reportsLoadedFragments` を保護）。`false` を指定した検証ビルドでは `reportsLoadedFragments` も `false` となり断片合計ベースの検知は無効になる。実機 A/B の判断後に既定切替または撤去を検討する。
- `KOTONE_FEEDBACK_FORM`（`lib/features/feedback/domain/feedback_models.dart`）: アプリ内フィードバックフォームのビルド時フラグ。既定は無効で、検証用ビルドだけ `--dart-define=KOTONE_FEEDBACK_FORM=true` で有効化する。通常配布では設定「フィードバック」のフォーム入口を早期版（dev / nightly）ビルドでのみ表示し、stable（同一バイナリの昇格後を含む）と判定不能では出さない。検証用トークン入力欄はフラグ有効ビルドだけで出す。全体へ有効化する変更では検証用トークン入力欄の撤去を同じ変更で行う。
- `KOTONE_TV_CAST`（`lib/features/cast/domain/cast_models.dart`）: TV へのキャストの機能フラグ。`true` / `false` で両 OS をまとめて切り替え、未指定なら OS ごとの既定に従う（現在は両方無効）。検証用ビルドは `ios-build.yml` の手動実行で `tv_cast` を選ぶ。
- `KOTONE_BUILD_CHANNEL`（`update_models.dart`）: タグビルドだけ `stable` を埋め込む。main・手動ビルドは不明扱い。
- `KOTONE_FORCE_TV_MODE`（`lib/core/platform/tv_platform.dart`）: 開発・検証用に非 TV 端末でも Google TV モード（折りたたみサイドレール＋横画面固定＋D-pad フォーカス適用）を有効化する切替。既定は `false`（通常ビルドではネイティブ TV 判定に従う）。
