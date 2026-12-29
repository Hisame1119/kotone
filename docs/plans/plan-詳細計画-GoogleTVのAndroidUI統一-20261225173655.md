# Google TV 版 UI の Android 本体 UI 統一（折りたたみサイドレール＋Android 本体 UI 全寄せ）詳細計画

- **対象 Issue**: #162（`Hisame1119/kotone`、PR #184 の続編 PR・`Refs #162`）
- **ブランチ / worktree**: `feat/162-google-tv-unified-ui`（`~/Developments/.worktrees/kotone/162-google-tv-unified-ui`）
- **ベースライン**: `origin/main` = `20df9da`
- **作成日**: 2026-12-25
- **改訂履歴**:
  - 2026-12-25 改訂（Round 1 監査＋利用者要望反映）: 折りたたみサイドレール（`64dp`⇔`216dp`）、Android 準拠の歌詞ドロワー、`ExcludeFocus`、D-pad シーク、Back 一元調停、`NavigationMode.directional`、検索/スライダー離脱、`IndexedStack`、`unfocus` 抑止、画像前面フォーカス枠、横画面強制、未使用 ARB 整理を反映。
  - 2026-12-25 改訂（Round 2 監査反映）: ミニプレイヤーへの D-pad 到達経路（サイドレール「再生中」ショートカット＋下端からの明示フォーカス移動＆上キー復帰、H-1）、`BackButtonListener` の `ShellRoute.builder` 内配置（H-2）、`shellNav.canPop()` によるワイドコメントシート等モーダルの一元 pop（H-3）、`TvInputHost` 独自自動スクロール廃止と `PageView` 保護（H-4）、レール展開時の下部グラデーション非表示（H-5）、ステーション前後ボタンの `PageView` 外固定（M-1）、Android 16+ 予測型「戻る」対策の `PopScope(canPop: false)` 連携（M-2）、ミニプレイヤー矩形計算の `TextDirection` 対応＆TV 時 `navCollapsed = false` 固定（M-3）、オーバースキャン安全余白（L-1）を反映。
  - 2026-12-25 改訂（Round 3 監査反映）: オーバースキャン余白を `ShellRoute.builder` 外側 `Padding` から `TvInputHost` の `MediaQuery.padding`/`viewPadding` 加算＋各画面の端コンテンツ配慮へ変更して全面背景の額縁化を防止（M-A）、TV 時の `hasNav = false` 固定（`isMainTabRoute` と分離）およびミニプレイヤー下端空白なし検証を明記（M-B）、`forceLandscape: isTvMode` を渡す全呼び出し箇所と不要箇所を網羅明記（L-A）。
  - 2026-12-25 改訂（Round 4 監査反映）: ミニプレイヤー下端の期待値を現行 `computeMiniBottom` 定数どおり `safeBottom + floatingNavBottomMargin（10dp）` へ統一（M-1）、`overlay_mini_player` 本体にも `left: leftInset, right: rightInset` を適用して `[leftInset, width - rightInset]` 内中央寄せの矩形計算と厳密一致（M-2）、サブ画面 5 画面（`ytm_collection_screen`, `ytm_artist_screen`, `ytm_episode_screen`, `ytm_podcast_show_screen`, `library_screen.dart` 内 `LibraryHistoryScreen`）の本文左右 `SafeArea`/`SliverSafeArea` 適用と `TvPhoneLoginView` 誤記修正（M-3）、TV 時のスナックバー余白（タブバー分除外＋開始側レール回避）を明記（L-1）。
  - 2026-12-25 改訂（Round 5 監査反映）: 下部グラデーションの端段差を解消（終了側 `0`・開始側はメインタブのみ `startOverscan + kTvCollapsedRailWidth`、サブ画面は `0`、M-1）、TV スナックバー下端から二重加算となる `safeBottom` を除去（L-1）、存在しない `library_history_screen.dart` 記載を削除して `library_screen.dart` 内と明記（L-2）。
- **対象**: Flutter モバイル／Android TV 共通アプリ（`lib/`、`test/`、`docs/`）。`android/`・`ios/`・`pc/`・`cast_receiver/`・`pubspec.yaml` は触らない（PR #184 で整備済みのネイティブ基盤・SPAKE2 LAN ログイン・TV アプリ内 APK 自己更新はそのまま維持）。

---

## 1. 背景・実機確認で判明した課題と合意済み方針

PR #184（build 399）を Google TV 実機（TCL 55V6C、Android 12、`1920×1080` / `density 320`＝論理 `960×540 dp`）へ導入して全画面スクリーンショット比較を行った結果、以下が判明した。

1. **実機で動作成功した機能**:
   - Leanback 起動、スマホ連携 LAN ログイン（SPAKE2）、曲再生、単語同期歌詞、ステーション一覧取得（8 件）。
2. **実機で判明した課題**:
   - **Android 本体との見た目乖離**: PR #184 で別作りした TV 専用 5 画面が Android 本体（ブランドワードマーク・ムードチップ・クイックピック・検索・ライブラリ・全面アンビエント＋横長全画面プレイヤー・グループ化 8 カテゴリ設定）と別物だった。
   - **実機 `960×540 dp` でのレイアウト崩れ**: TV 再生画面の右ペイン幅が約 `630 dp` で `>= 700 dp` を下回り縦 1 列に崩れ、左レール幅 `190 dp` でも「ステーション」が「ステーシ…」と省略された。
   - **設定画面の重複表示**: ログイン済みでも「スマホでログイン」と「ログアウト」が並んでいた。
3. **利用者との合意済み方針**:
   - **スマホ版を横画面にしたときの表示（`AppLayoutClass.wide`）を TV のデフォルト＆常時 ON** にし、別作り TV 5 画面を廃止して Android 本体 UI へ全寄せする。
   - **左サイドレールの折りたたみ（YouTube TV 風）**: メイン画面操作中は幅 `64 dp` のアイコン列に細くしまい（右コンテンツは幅固定でガタつかない）、左移動または Back キーでレールへフォーカスが移ると幅 `216 dp` のオーバーレイ（ブランドロゴ＋アイコン＋文字ラベル＋再生中ショートカット＋設定）へ展開する。
   - **全画面プレイヤー＆歌詞の見せ方**: **Android と完全に同じ構造**（全面アート＋操作画面から歌詞ボタンを押したときだけ歌詞ドロワーを開く）。歌詞表示中は TV 向け文字倍率拡大＋Unison 常時帰属バーを歌詞ページ下部に表示する。
   - **スマホ・タブレット側の挙動は一切変えない**（`isTvModeProvider == false` では既存レイアウト・タブ・テストが不変）。

---

## 2. 現行コードの調査結果（`20df9da` 実測）

1. **起動分岐（`lib/app/app.dart:34-94`）**: 現在 `if (isTvMode)` で `MaterialApp(home: TvAppShell())` へ分岐している。これを廃止し、`MaterialApp.router(routerConfig: router)` に一本化する。
2. **横画面レイアウト判定（`lib/app/app_layout.dart:23-98` ほか 6 箇所）**:
   - `AppLayout.deviceDefaultLandscape()` は短辺 `>= 600 dp` で `true` のため実機 TV（`960×540 dp`）では `false`、かつ `effectiveLandscape`（`:95-97`）は `settings.landscapeLayout ?? default` のため保存値で上書きされ得る。
   - 関連箇所: `lib/app/orientation_policy_host.dart:134`（TV スキップ済み）、`lib/app/router.dart:288`、`lib/features/player/presentation/widgets/player_overlay_host.dart:241`、`lib/features/player/presentation/screens/full_screen_player_screen.dart:1662`、`lib/features/station/presentation/screens/station_screen.dart:346`、`lib/features/settings/presentation/sheet/account_sheet.dart:1311,1453`。
3. **ワイド全画面プレイヤーと歌詞ドロワー（`full_screen_player_screen.dart:1700-1760, 1892-2000, 4608, 4723, 5600-5660`, `player_overlay_provider.dart:116-123`）**:
   - `_buildWidePlayerBody` は全幅構成で右側ペインを持たず、歌詞・次の曲・関連はドロワー内ページ。
   - 展開中の下層画面（`player_overlay_host.dart:319-345`）とドロワー裏本体（`full_screen_player_screen.dart:1710-1735`）に `ExcludeFocus` がなく、`PlayerCapsuleScrubBar`（`:5600-5660`）は `GestureDetector` のみ。
4. **ナビゲーション・FocusScope・Back・自動スクロール（実測確認済み）**:
   - `router.dart:43-60`: shell Navigator のルート内 `FocusScope` は端で `TraversalEdgeBehavior.stop` のため、外側の `PlayerOverlayHost` にある `MiniPlayer` へ通常の下キーでは移れない。
   - `BackButtonListener` は `Router.of(context)` を要求するため `MaterialApp.router` の `builder` ではなく `ShellRoute.builder` 内に置く必要がある。
   - ワイドのステーションコメント（`station_screen.dart:275-296`）は `showModalBottomSheet`（`useRootNavigator: false`）で shell Navigator に積まれる。
   - Flutter の方向キー移動は標準で祖先の `Scrollable` をスクロールするため、独自の `FocusManager` 自動スクロールは重複かつ `station_page_view`（`:474-488`）やドロワーの `PageView` をずらす原因になる。
   - `player_overlay_host.dart:390-422`: `hasNav = false` にすると下部グラデーションが常に描かれ、展開時レール（`216 dp`）の下端に重なる。また `computeMiniContainerRect` / `computeMiniArtworkRect`（`player_overlay_provider.dart:68-89`）は左基準で RTL 未対応、`navCollapsed` は `hasNav` と独立計算。
   - `SearchScreen`（`search_screen.dart:361`）の `TextField` と `Slider`（`account_sheet.dart:756,825,1896`, `lyrics_offset_control.dart:129`）にフォーカストラップがある。
   - `HomeScreen`（`home_screen.dart:868-875`）等の `Material > InkWell > 画像` カードは背景描画の `focusColor` が画像に隠れる。
   - `router.dart:275-300` の `_KeyboardDismissNavigatorObserver` と `AppShell._selectTab` / `didUpdateWidget` の `unfocus()` が TV でフォーカス復元を妨げる。

---

## 3. 変更設計（1 PR・`Refs #162`）

### 3.1 レイアウト強制・TV フォーカステーマ・入力ホスト・Back 一元調停

1. **`lib/app/app_layout.dart` と全呼び出し箇所（L-A）**
   - `effectiveLandscape(..., {bool forceLandscape = false})`、`AppLayoutClass.resolve(..., {bool forceLandscape = false})`、`shouldCenterPortrait(..., {bool forceLandscape = false})` を追加し、`forceLandscape == true` のときは保存値に関わらず常に横画面（`true`）にする。
   - `forceLandscape: isTvMode` を渡す呼び出し箇所（全件）:
     - `lib/app/router.dart:291`（`AppLayout.shouldCenterPortrait`）
     - `lib/features/player/presentation/widgets/player_overlay_host.dart:239`（`AppLayoutClass.resolve`）
     - `lib/features/player/presentation/providers/player_overlay_provider.dart:248`（`computeExpandedArtworkRect` に `bool forceLandscape = false` を追加し、`layoutClass == null` 時の `AppLayoutClass.resolve` へ伝達）
     - `lib/features/station/presentation/screens/station_screen.dart:347`（`AppLayoutClass.resolve`）
     - `lib/features/player/presentation/screens/full_screen_player_screen.dart:1662`（`AppLayoutClass.resolve`）
   - 渡さない箇所（理由明記）:
     - `lib/app/orientation_policy_host.dart:134,167`: TV 時は `:134` で早期 return するため `:167` に到達しない。
     - `lib/features/settings/presentation/sheet/account_sheet.dart:1311,1453`: `DisplaySettingsPage` は TV 時 `if (!isTvMode)` で横画面スイッチ自体を非表示にするため描画されない（M1）。
2. **`lib/features/tv/presentation/widgets/tv_focus_theme.dart`（新規）**
   - `applyTvFocusTheme(ThemeData base, KotoneSurfaceTheme surface)`: `isTvMode == true` のときだけ `focusColor` と標準ボタン・チップ・リストタイルの 2.5〜3dp アクセントフォーカス枠線を適用。
   - **`TvFocusSurface`（前面フォーカス枠ラッパー）**: `isTvMode == false` なら `child` をそのまま返す。`isTvMode == true` なら `Container(foregroundDecoration: ...)` で画像や独自ボタンの **前面に 3dp アクセント枠線** を重ねる（H6）。適用対象: `HomeScreen`（クイックピック・ムードチップ）、`YtmShelfSection` カード、`YtmTrackTile`、`LibraryScreen` カード、`MiniPlayer`、`StationMiniPlayer`、`PlayerCapsuleScrubBar`。
   - **`TvInputHost`（TV 向け `NavigationMode.directional`＋オーバースキャン `MediaQuery` ホスト、H3・M-A）**:
     - `isTvMode == true` のときのみ `MaterialApp.router` の `builder` 配下で適用し、`MediaQuery.of(context)` へ以下を上書きする（ルートナビゲータ上の `AccountSheet`・`TvPhoneLoginView`・ダイアログにも一貫して効く）:
       - `navigationMode: NavigationMode.directional`（`Slider` が上下キーを奪わず左右キーでのみ調整・上下キーで離脱できるようにする、H3）。
       - `padding` と `viewPadding` の各辺を `math.max(existing, overscan)` で下限保証する（`kTvOverscanHorizontal = 24.0`、`kTvOverscanVertical = 14.0`）。背景（全画面プレイヤーの全面アート／アンビエント・ステーション全面背景・レール背景）は画面端まで全面描画しつつ、操作部品と文字だけを安全領域内へ収める（M-A）。
     - **独自のグローバル `FocusManager` 自動スクロールは実装しない**（Flutter 標準の方向キー移動のスクロールに任せる。`TvFocusable` 側の既存 `ensureVisible` も `autoScrollOnFocus: false` を既定にし、`PageView` のずれを構造的に防ぐ。H-4）。
3. **Back キー一元調停（`lib/features/tv/presentation/widgets/tv_back_coordinator.dart` 新規）**
   - `TvBackCoordinator`（Riverpod プロバイダ）と `BackButtonListener` を **`ShellRoute.builder` 内（`lib/app/router.dart:50`、`Router` の子孫・`PlayerOverlayHost` を包む位置）** に 1 箇所だけ配置する（H-2）。あわせて `LogicalKeyboardKey.escape` / `goBack` の `CallbackShortcuts` も同じ調停メソッドへ委譲する。
   - **Android 16+ 予測型「戻る」対策（M-2）**: TV 時の `AppShell` に `PopScope(canPop: false, onPopInvokedWithResult: ...)` を残し、システムへルートでのアプリ直終了を抑止する（`BackButtonListener` が処理しなかった場合のみ `TvBackCoordinator.handleBack` へフォールバックし、二重発火防止の同一フレームガードを持つ）。
   - **厳密な Back 優先順位**:
     1. ルートナビゲータに pop 可能なモーダル・ダイアログ・`AccountSheet` がある（`rootNav.canPop()`）→ `rootNav.maybePop()`
     2. `FullScreenPlayerScreen` のドロワーが開いている → ドロワーを閉じて元のボタンへフォーカス復元
     3. `FullScreenPlayerScreen` が展開中（`progress > 0.05`）→ `overlay.collapse()` で最小化し元の画面へフォーカス復元
     4. シェルナビゲータに pop 可能なものがある（ワイドのステーションコメント `showModalBottomSheet`・`useRootNavigator: false` ダイアログ・サブ画面 `/browse`, `/artist`, `/episode`, `/podcast`, `/history` をすべて含む、`shellNav.canPop()`）→ `shellNav.maybePop()`（縦コメントシート用ガードも念のため残す、H-3）
     5. 右コンテンツ領域にフォーカスがある（レール収納中）→ 左サイドレールを展開して現在タブ項目へフォーカス移動
     6. 左サイドレールにフォーカスがある → 共通部品 `showAppConfirmDialog`（`lib/app/app_messages.dart`）で終了確認ダイアログ表示→OK で `SystemNavigator.pop()`
   - ※`isTvMode == false` では登録せず既存スマホの `PopScope` 動作を 100% 維持。
4. **`lib/app/app.dart`・`lib/app/router.dart`**
   - `YtmLyricsApp`: `if (isTvMode)` の別 `MaterialApp` 分岐を削除し、`MaterialApp.router(routerConfig: router)` に一本化。TV 時のみ `applyTvFocusTheme` と `TvInputHost` を適用。
   - `appRouterProvider`: `initialLocation = isTvMode ? '/station' : ref.read(initialStartupTabProvider).routePath`。
   - `_KeyboardDismissNavigatorObserver`（`router.dart:275-300`）: `isTvMode == true` のときは `didPush` / `didPop` / `didReplace` で `unfocus()` しない（H5）。

### 3.2 折りたたみ式 TV 左サイドレール（`TvNavRail`）と `AppShell` / `PlayerOverlayHost`

1. **オーバースキャン安全領域の各画面適用（M-A・M-3）**:
   - `ShellRoute.builder` の外側 `Padding` は**置かない**（全画面プレイヤーやステーションの全面背景が額縁状になるのを防ぐ）。
   - `TvInputHost` が `MediaQuery.padding` / `viewPadding` に下限設定した `kTvOverscanHorizontal = 24.0`・`kTvOverscanVertical = 14.0` を各コンポーネントが参照する:
     - `TvNavRail`: 背景は画面端（`start: 0, top: 0, bottom: 0`）まで全面描画し、内部のアイコン／ラベル／ロゴのみ `EdgeInsetsDirectional.only(start: startOverscan, top: topOverscan, bottom: bottomOverscan)` の内側余白を持つ（収納時の実幅＝`startOverscan + 64.0`、展開時の実幅＝`startOverscan + 216.0`）。
     - メインタブ画面（`HomeScreen` / `SearchScreen` / `LibraryScreen`）およびサブ画面 5 画面（`YtmCollectionScreen` / `YtmArtistScreen` / `YtmEpisodeScreen` / `YtmPodcastShowScreen` / `LibraryHistoryScreen`〔`library_screen.dart` 内〕）の本文・リスト領域など `MediaQuery.padding` の左右を参照していない箇所は、TV 時のみ `SafeArea(top: false, bottom: false, left: true, right: true)` または `SliverSafeArea(top: false, bottom: false)` で安全余白を適用する（全面背景・ヘッダー画像は端まで描画し、二重適用しない。M-3）。
     - `FullScreenPlayerScreen`・`StationScreen`・`AccountSheet` は既に `MediaQuery.padding` / `SafeArea` を参照しており、背景は全面のまま操作部品と文字のみ内側へ収まる（`TvPhoneLoginView` は §3.3-5 の `Scaffold`＋`SafeArea` ラッパーで安全余白を付与する）。
2. **`TvNavRail`（新規、`lib/features/tv/presentation/widgets/tv_nav_rail.dart`）**
   - 定数: `kTvCollapsedRailWidth = 64.0`、`kTvExpandedRailWidth = 216.0`（各アイコン・ラベル領域の純幅。画面端側には `MediaQuery.padding` の開始側オーバースキャン余白 `startOverscan` を内包）。
   - 展開状態を `tvNavRailExpandedProvider`（Riverpod `NotifierProvider<bool>`）で公開し、`PlayerOverlayHost` と協調する（H-5）。
   - **収納状態（`startOverscan + 64 dp`、右コンテンツ操作中）**: アイコン列のみ（上部 `AppIconBadge`、4 タブアイコン〔ステーション・ホーム・検索・ライブラリ〕、曲/ステーション再生中のみ「再生中」ショートカットアイコン、下部に設定アイコン）。
   - **展開状態（`startOverscan + 216 dp`、レールにフォーカス中）**: `Stack` 上で右コンテンツの上にオーバーレイ展開（背後に薄い暗幕、右コンテンツ幅は固定でガタつかない）。上部は `AppIconBadge` + `wordmark.png`、中央に 4 タブ＋（再生中のみ）「再生中」ショートカット（曲再生中なら `playerOverlayControllerProvider.expand()`、ステーション再生中なら `/station` へ移動）、下部に「設定」ボタン＋アカウント名／バージョン要約。全項目 44×44pt 以上（`kMinTapTarget`）、`216 dp` 幅で「ステーション」非省略。
   - タブ項目決定または右キー（RTL では左キー）で右コンテンツへフォーカスを移し、レールを自動的に収納する。
3. **`AppShell`（`lib/app/app_shell.dart`）**
   - `isTvMode == false`: 変更なし。
   - `isTvMode == true`:
     - 下部 `FloatingGlassNavBar` と下部グラデーションを非表示。
     - 4 タブ（`StationScreen`, `HomeScreen`, `SearchScreen`, `LibraryScreen`）は `PageView` ではなく **`IndexedStack`** に置き換え、非選択タブを `ExcludeFocus(excluding: index != activeIndex)` で包む（H4）。
     - 構成: `Stack(children: [Padding(padding: EdgeInsetsDirectional.only(start: startOverscan + kTvCollapsedRailWidth), child: MediaQuery.removePadding(context: context, removeLeft: !isRtl, removeRight: isRtl, child: indexedStack)), PositionedDirectional(start: 0, top: 0, bottom: 0, child: TvNavRail(...))])`（レール側で開始側オーバースキャンを消費済みのため、右コンテンツ側で開始側の二重適用を防ぐ）。
     - **TV 向けスナックバー余白（L-1）**: `_onThermalAutoLowPowerChanged`（`:160-166`）と各タブの `AppMessageInsets`（`:242-262`）では、TV 時に `appMainTabMessageMargin`（下部タブバー前提）を使わず、タブバー分を除いた TV 用余白（開始側 `startOverscan + kTvCollapsedRailWidth + 16.0`、終了側 `endOverscan + 16.0`、下端は `Scaffold` 側で `viewPadding.bottom` が自動加算されるため `safeBottom` を含めずミニプレイヤーなし時 `16.0`・あり時 `floatingNavBottomMargin + miniPlayerHeight + 16.0` を `Directionality` で `EdgeInsets` 解決）を渡す。
     - `_selectTab` / `didUpdateWidget`: TV 時は `unfocus()` を呼ばない（H5）。
4. **`PlayerOverlayHost`（`lib/features/player/presentation/widgets/player_overlay_host.dart`）とミニプレイヤー D-pad 往復（H-1・H-5・M-3・M-B・M-1・M-2）**
   - `isTvMode == true`:
     - **`hasNav = false`（`showsSubNav = false`）および `navCollapsed = false` をメインタブ・サブ画面を問わず明示固定**し、`computeMiniBottom`・`computeMiniContainerRect`・`computeMiniArtworkRect`・下部グラデーションのすべてに同じ `hasNav = false` を渡す（M-3・M-B）。これにより、TV には存在しない下部タブバー分の空白（`58 + 8 dp`）が生じず、ミニプレイヤー下端は `safeBottom + PlayerArtworkLayout.floatingNavBottomMargin`（`safeBottom + 10.0`）に揃う（M-1）。
     - `isMainTabRoute` は `hasNav` とは分離して保持し、水平帯の余白 `startInset` / `endInset` の計算にのみ使う: `startInset = isMainTabRoute ? (startOverscan + kTvCollapsedRailWidth) : startOverscan`、`endInset = endOverscan`（`Directionality` により LTR は `leftInset = startInset, rightInset = endInset`、RTL は `leftInset = endInset, rightInset = startInset`）。
     - **実ウィジェットと矩形計算の完全一致（M-2）・下部グラデーション端段差防止（R5 M-1）**:
       - `overlay_mini_player`（`player_overlay_host.dart:424-442`）の `AnimatedPositioned` を `left: leftInset, right: rightInset` に配置する（`isTvMode == false` では `0.0` / `0.0` でスマホ挙動不変）。
       - 下部グラデーション（`player_overlay_host.dart:390-421`）は画面端の段差を防ぐためミニプレイヤー帯に揃え**ず**、終了側を `0.0`、開始側をメインタブのみ `startOverscan + kTvCollapsedRailWidth`（サブ画面は `0.0`）とし、`Directionality` で左右解決する（`isTvMode == false` では `0.0` / `0.0`）。
       - `computeMiniContainerRect` / `computeMiniArtworkRect` にも `startInset` / `endInset` / `textDirection` を渡し、同じ帯 `[leftInset, viewportSize.width - rightInset]` の幅 `bandWidth = max(0, width - leftInset - rightInset)` 内で `pillWidth = min(max(0, bandWidth - floatingHorizontalMargin * 2), floatingMaxWidth)` を中央寄せ（`baseLeft = leftInset + (bandWidth - pillWidth) / 2`）して、実ウィジェットと飛行アートワーク矩形を LTR・RTL（`ar`）ともにピクセル一致させる。
     - **レール展開時の重なり解消（H-5）**: `hasNav == false` のもとで下部グラデーションは `!hasNav && !railExpanded ? miniAlpha : 0.0` とし、`tvNavRailExpandedProvider == true` の間はメインタブ・サブ画面を問わず非表示（`opacity: 0.0`）かつミニプレイヤーを `ExcludeFocus`＋薄い半透明にして展開中レール（設定・アカウント・バージョン）へ一切被らないようにする。
     - **本文⇔ミニプレイヤー D-pad 往復（H-1）**:
       - `tvMiniPlayerFocusNodeProvider` でミニプレイヤーの `FocusNode` を共有する。
       - `ShellRoute` 配下のコンテンツ領域をラップする `Focus(onKeyEvent: ...)` が、ミニプレイヤー表示中（`hasMini && !railExpanded && progress <= 0.05`）に下キー（`LogicalKeyboardKey.arrowDown`）でコンテンツ内の次要素へ移動できなかった場合（`focusInDirection(TraversalDirection.down) == false`）に、直前のフォーカス元を記憶した上で `miniPlayerFocusNode.requestFocus()` へ移す。
       - ミニプレイヤー上で上キー（`LogicalKeyboardKey.arrowUp`）を押すと記憶したコンテンツ要素へ戻す（無効なら現在ルート先頭へ戻す）。
       - さらにレール展開中も「再生中」ショートカット項目から即座に全画面プレイヤーを開けるため、2 経路で確実に到達できる。
     - **展開中裏画面遮断とフォーカス復元（C2・H5）**:
       - 全画面プレイヤー展開中（`progress > 0.05`）は下層画面を `ExcludeFocus(excluding: isTvMode && progress > 0.05)` でロック。展開完了時にプレイヤー内再生ボタンへ初期フォーカス、最小化完了時に記憶していた元のフォーカス（無効ならサイドレール現在タブ）へ復元する。
   - `MiniPlayer`（`mini_player.dart:94`）・`StationMiniPlayer`（`station_mini_player.dart:38`）: TV 時のみ `TvFocusSurface`＋`FocusNode(tvMiniPlayerFocusNodeProvider)`＋`ActivateIntent`＋上キー復帰を付与（スマホ表示不変）。

### 3.3 既存 Android 画面への TV 専用最小代替（`isTvMode == true` のみ）

1. **`StationScreen`（`lib/features/station/presentation/screens/station_screen.dart`）**:
   - `_buildTopBar`: TV 時のみ「更新」`IconButton`（`commonRefresh`）を追加。
   - **前後ステーションボタンの `PageView` 外固定（M-1）**: TV 時のワイド表示では、前後ステーション切替の 44×44pt 円形 `IconButton`（`tvStationPrevious` / `tvStationNext`）を `_buildWidePager` の **`PageView` の外側オーバーレイ（画面下部左右／中央コントロールと干渉しない位置、または再生ボタン行と揃えた固定バー）** に配置する。これにより `skip(1)` / `skip(-1)` でページが切り替わってもフォーカスが失われず連続切替できる（先頭／末尾に到達して無効化された場合は反対側ボタンまたは再生ボタンへフォーカス移行）。空画面 `_StationEmpty` にも TV 時のみ「再試行」（`commonRetry`）ボタンを追加。
2. **`HomeScreen`（`home_screen.dart`）・`LibraryScreen`（`library_screen.dart`）**:
   - `HomeScreen` の AppBar タイトルは Android 現行維持とし、`actions` に TV 時のみ「更新」`IconButton`（`commonRefresh`）を追加。`LibraryScreen` にも TV 時のみ「更新」`IconButton` を追加。
   - `HomeScreen` クイックピック・ムードチップ、`YtmShelfSection` カード、`YtmTrackTile`、`LibraryScreen` カードに `TvFocusSurface`（前面 3dp アクセントフォーカス枠）を適用（H6）。
3. **`SearchScreen`（`search_screen.dart:361`）**:
   - TV モード時、検索 `TextField` の `Focus(onKeyEvent: ...)` で `arrowDown` キーおよび `onSubmitted` 後に結果／ジャンル／履歴領域へフォーカスを移し、`selection.baseOffset == 0` での `arrowLeft` で左サイドレールへ戻れるようにする（H3）。
4. **`FullScreenPlayerScreen`（`full_screen_player_screen.dart`）**:
   - **Android と完全に同じ構造を維持**（全面アート＋操作画面。歌詞は歌詞ボタン押下でドロワーを開く）。
   - `AppLayoutClass.resolve`（`:1662`）へ `forceLandscape: isTvMode` を渡す。
   - TV 時: 展開完了時にワイド本体の再生/一時停止ボタンへ初期フォーカス。ドロワー展開中（`drawerProgress > 0.05`）は本体側を `ExcludeFocus(excluding: isTvMode && drawerProgress > 0.05)` でロックし、ドロワー内へフォーカスを移す。ドロワーを閉じたら開く直前のボタン（例: 歌詞ボタン）へフォーカス復元する（C2・H5）。ドロワー開閉を `TvBackCoordinator` へ登録する（H2）。
   - `PlayerCapsuleScrubBar`（`:5600-5660`）: TV 時は `Focus`＋前面フォーカス枠を付与し、`arrowLeft` で `-10 秒`、`arrowRight` で `+10 秒` シーク（RTL でも左＝戻る、右＝進むで時間方向固定、H1）。
   - 歌詞ドロワー内の歌詞ページ（`:4608` 周辺）: TV 時は `LyricsView` の `fontScale` を `(settings.fontScale * 1.25).clamp(1.0, 1.85)` とし、Unison 歌詞では `Column` 内の `Expanded(child: LyricsView(...))` 直下に `TvUnisonAttributionBar` を常時表示（`controlsBottomInset` / `extraBottomInset` を調整して重なり防止、C1）。
5. **`AccountSheet`（`account_sheet.dart`）**:
   - `AccountPage`（`_AccountActions`）: TV 時かつ未ログイン時は「スマホでログイン」（`tvAccountSignInWithPhone`）ボタンのみ表示し、`Scaffold`＋`AppBar`＋安全余白でラップした `TvPhoneLoginView`（`onCancel`/`onCompleted` で `pop`）をルートナビゲータ上へ開く。ログイン済み時は再表示しない（ログアウトは既存の `SettingsTopPage` 最下部のみ）。
   - `DisplaySettingsPage`（`:1453`）: TV 時は横画面レイアウト切替スイッチを非表示（M1）。
   - `AboutSettingsPage`（`:2580-2660`）: TV 時のみ `_UpdateChannelSettings` の下に「アップデートを確認」（`tvSettingsCheckUpdate`）`SettingsTile` を追加し、`UpdateChecker` → `showTvUpdateDialog` へ接続する。

### 3.4 不要コード整理・l10n 18 ロケール整理・仕様更新

1. **削除する旧 TV 独自画面（5 ファイル）**: `tv_app_shell.dart`, `tv_stations_view.dart`, `tv_home_view.dart`, `tv_now_playing_view.dart`, `tv_settings_view.dart`。
2. **l10n 18 ロケール整理（M3）**: 削除する 5 画面専用で未参照となる旧 TV ARB キーを全 18 ロケールから除去し、`arb_consistency_test.dart` の許可リストも同期して `flutter gen-l10n` を再生成する。
3. **`docs/COMMON_SPEC.md` 同期更新**: `docs/COMMON_SPEC.md:210` と `:252` を新構成（Android 本体 UI 統一＋折りたたみ `TvNavRail`・`TvInputHost`・`TvFocusSurface`・`TvBackCoordinator`）へ更新する。

---

## 4. 変更ファイル一覧（予定）

### 新規作成
- `lib/features/tv/presentation/widgets/tv_nav_rail.dart`
- `lib/features/tv/presentation/widgets/tv_focus_theme.dart`
- `lib/features/tv/presentation/widgets/tv_back_coordinator.dart`

### 削除
- `lib/features/tv/presentation/screens/tv_app_shell.dart`
- `lib/features/tv/presentation/screens/tv_stations_view.dart`
- `lib/features/tv/presentation/screens/tv_home_view.dart`
- `lib/features/tv/presentation/screens/tv_now_playing_view.dart`
- `lib/features/tv/presentation/screens/tv_settings_view.dart`

### 既存変更
- `lib/app/app.dart`
- `lib/app/app_layout.dart`
- `lib/app/app_shell.dart`
- `lib/app/router.dart`
- `lib/features/player/presentation/providers/player_overlay_provider.dart`
- `lib/features/player/presentation/widgets/player_overlay_host.dart`
- `lib/features/player/presentation/widgets/mini_player.dart`
- `lib/features/station/presentation/widgets/station_mini_player.dart`
- `lib/features/station/presentation/screens/station_screen.dart`
- `lib/features/ytm/presentation/screens/home_screen.dart`
- `lib/features/ytm/presentation/screens/search_screen.dart`
- `lib/features/ytm/presentation/screens/library_screen.dart`
- `lib/features/ytm/presentation/screens/ytm_collection_screen.dart`
- `lib/features/ytm/presentation/screens/ytm_artist_screen.dart`
- `lib/features/ytm/presentation/screens/ytm_episode_screen.dart`
- `lib/features/ytm/presentation/screens/ytm_podcast_show_screen.dart`
- `lib/features/ytm/presentation/widgets/ytm_shelf_section.dart`
- `lib/features/ytm/presentation/widgets/ytm_track_tile.dart`
- `lib/features/player/presentation/screens/full_screen_player_screen.dart`
- `lib/features/settings/presentation/sheet/account_sheet.dart`
- `lib/features/tv/presentation/widgets/tv_focusable.dart`
- `lib/l10n/app_*.arb`（全 18 ロケール・未使用旧 TV キー整理）および `lib/l10n/generated/*`
- `test/l10n/arb_consistency_test.dart`（必要時のみ許可リスト同期）
- `test/features/tv/tv_platform_test.dart`
- `test/features/tv/tv_shell_widget_test.dart`
- `docs/COMMON_SPEC.md`、`docs/INDEX.md`、`docs/INDEX-archive.md`、実施報告 `docs/reports/`

---

## 5. 受け入れ基準と検証計画

| # | 要件 | 受け入れ条件（期待結果） | 確認手段 |
| :--- | :--- | :--- | :--- |
| A1 | Android 本体 UI 一本化・旧 5 画面削除 | `YtmLyricsApp` が TV でも `MaterialApp.router` を使用し、旧 TV 独自 5 画面を削除したうえで、ステーション・ホーム・検索・ライブラリ・全画面プレイヤー・設定すべてに既存 Android 画面が表示される | ウィジェットテスト `tv_shell_widget_test.dart` |
| A2 | 実機 `960×540` ワイド固定と保存値耐性 | `AppLayout.effectiveLandscape(..., forceLandscape: true)` により保存値 `landscapeLayout: false` でも TV 時は常に `AppLayoutClass.wide` になり、`DisplaySettingsPage` に横画面スイッチが出ない。`FullScreenPlayerScreen` と `StationScreen` が `960×540` でワイド表示される | 単体・ウィジェットテスト `tv_platform_test.dart`, `tv_shell_widget_test.dart` |
| A3 | 折りたたみ左サイドレール（`64dp`⇔`216dp`）とミニプレイヤー／グラデーション／オーバースキャン整合 | 起動時は `/station` が初期表示・左レール展開（216dp で「ステーション」非省略）に初期フォーカス。右コンテンツ操作中は `64dp` アイコン列（＋開始側オーバースキャン内包）へ収納され、`hasNav = false`・`navCollapsed = false` 固定によりミニプレイヤー下端は下部タブバー分の空白なし（`safeBottom + floatingNavBottomMargin = safeBottom + 10dp`）。`overlay_mini_player` 実ウィジェットと `computeMiniContainerRect` / `computeMiniArtworkRect` がともに帯 `[leftInset, width - rightInset]` 内（メインタブは開始側 `startOverscan + 64dp`・終了側 `endOverscan`、サブ画面は開始側 `startOverscan`・終了側 `endOverscan`）で最大 `520dp` 中央寄せされ LTR/RTL（`ar`）ともピクセル一致する。全画面プレイヤー背景は全面描画（額縁なし）のまま操作部品のみオーバースキャン内側に収まり、サブ画面の本文リストも左右オーバースキャン余白内に収まる。再生中にレールを展開しても下部グラデーションがレールに重ならず、非選択タブは `ExcludeFocus` でフォーカス漏れしない | ウィジェットテスト `tv_shell_widget_test.dart`（`sendKeyEvent`） |
| A4 | D-pad フォーカス視認性・ミニプレイヤー往復・裏画面遮断・フォーカストラップ解消 | `sendKeyEvent` のみで、画像カード（クイックピック／棚／ミニプレイヤー）に `foregroundDecoration` フォーカス枠が表示され、本文からミニプレイヤーへの下移動・上復帰およびレール「再生中」からの展開ができる。全画面プレイヤー展開中は下層が `ExcludeFocus`、ドロワー展開中は本体が `ExcludeFocus` される。検索欄（下キー／確定で結果へ離脱）・スライダー（`NavigationMode.directional` で上下離脱）・`PlayerCapsuleScrubBar`（左右 ±10 秒シーク、RTL でも左＝戻る）が操作でき、設定シート／サブ画面／ドロワーを閉じても元の位置へフォーカス復元される | ウィジェットテスト `tv_shell_widget_test.dart`（`sendKeyEvent`） |
| A5 | ステーション連続切替・スワイプ代替・Back 一元調停 | TV 時のみ `PageView` 外固定のステーション前後ボタン・更新ボタン・ホーム／ライブラリ更新ボタンが表示され、連続して「次のステーション」を OK 押下してもフォーカスが維持され `PageView` がずれない。`ShellRoute.builder` 内 `BackButtonListener` と `AppShell` `PopScope(canPop: false)` により、Back キーが「ルートモーダル／設定シート閉じ → 歌詞ドロワー閉じ → 全画面プレイヤー最小化 → シェルモーダル（ワイドのステーションコメント含む）／サブ画面 pop → 左レール展開＆フォーカス復帰 → `showAppConfirmDialog` 終了確認」の順に動作する | ウィジェットテスト `tv_shell_widget_test.dart`（`sendKeyEvent`） |
| A6 | Android 準拠の歌詞ドロワーと Unison 常時帰属 | TV の `FullScreenPlayerScreen` は Android と同じ構造で、歌詞ボタン押下で歌詞ドロワーが開く。歌詞表示時は遠距離向け倍率（1.25x、上限 1.85x）が適用され、Unison 歌詞では `TvUnisonAttributionBar` がスクロール不要で表示され、長文・RTL（`ar`）・文字拡大 `1.3x` でオーバーフローしない | ウィジェットテスト `tv_shell_widget_test.dart` |
| A7 | スマホ連携ログインと TV 自己更新の既存設定統合 | TV の `AccountPage` は未ログイン時に「スマホでログイン」（`Scaffold` ラップ付き `TvPhoneLoginView`）のみ出し、ログイン済み時は再表示しない。`AboutSettingsPage` に TV 時のみ「アップデートを確認」があり、新版検出時に `showTvUpdateDialog` を開く | ウィジェットテスト `tv_shell_widget_test.dart`・単体テスト `tv_login_*`, `tv_apk_updater_test.dart` |
| A8 | 既存スマホ UI・多言語 18 ロケール・全テスト回帰なし | `isTvModeProvider == false` で既存スマホ UI・タブ・横画面設定・l10n 18 ロケールテスト（未使用キー整理後）を含む `ai-verify.ps1` が全通過する | `pwsh ~/Developments/.ai/scripts/ai-verify.ps1` |
| A9 | Google TV 実機確認（残件） | main マージ後の dev ビルド（または実機インストール）で TCL 55V6C にて全画面スクショ取得・オーバースキャン端切れなし・折りたたみサイドレール・D-pad 操作・ステーション再生・同期歌詞・スマホ連携ログイン・自己更新を確認する | 実機確認（PR は `Refs #162`、報告書は `要確認`） |

---

## 6. ロールバック方針

- 本 PR を revert すれば PR #184 の構成へそのまま戻せる。永続データ形式・ネイティブ Android/iOS コード・暗号プロトコル・APK 検証ロジックは変更しない。
