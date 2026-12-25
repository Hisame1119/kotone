# Android 版 Discord Rich Presence 直接表示 基本計画

- Issue: #176（`Hisame1119/kotone`）
- ブランチ: `feat/176-android-discord-presence`
- 作成日: 2026-12-25
- 基準コミット: `main` `44f0093`
- 見込みの規模: 約 43 ファイル / 約 1,550 行（`docs/plans`・`docs/reports`・`docs/INDEX.md`・`docs/INDEX-archive.md` を除く。ARB 18 ロケール・Android ネイティブ・CI・テストを含む）

---

## 1. 目的

Android 版 Kotone で再生中の曲を、アカウント連携（OAuth）を使わずに端末内のサインイン済み Discord アプリへ直接通知し、Discord プロフィールに **"Listening to Kotone"** の Rich Presence カード（曲名・アーティスト・アルバム名・カバーアート・再生位置、ボタンなし）を表示できるようにする。

---

## 2. 現行コード調査と決定事項

### 2.1 現行コードの裏取り（`main` `44f0093`）

- **PC 版 Discord 実装**: `pc/src/discord.rs:1-24`、`pc/src/discord.rs:147-172`、`pc/src/discord.rs:250-431`、`pc/src/ui/mod.rs:1541`
  - 既定はオン・一時停止時非表示（`when_paused: false`）、`lines: [Title, Artist, Album]`、`status: Line1`（`StatusDisplayType::Details`）、`art: true`（URL 256 文字以下）、`progress: true`、バースト抑止 400ms、2 秒未満の時刻差は同一とみなす（`Card::same`）、テキスト長 2〜128 文字（1 文字は `\u2800` 補完）。
  - `CLIENT_ID = "1521756469433991299"`（`APP_NAME = "Youtube Music"`）は上流 `grapedjuice/ytm-rs` 由来（`82fc6fa`）。
- **モバイル版**: `lib/`・`android/`・`ios/`・`pubspec.yaml`・`.github/` に Discord 関連コードは未実装。
- **設定画面（連携）**: `lib/features/settings/presentation/sheet/account_sheet.dart:2019` の `ConnectionsSettingsPage`（`ConsumerWidget`。現在は `Unison / BetterLyrics` のみ）。
- **設定バックアップ**: `lib/features/settings/data/settings_backup_service.dart:65-95` の `allowedKeys`、`_validateValue`（299〜340 行）、`reloadFromPrefs()`（639〜670 行）。
- **プライバシー説明**: `lib/features/settings/presentation/sheet/privacy_page.dart:11-125`（`PrivacySettingsPage`、`account_sheet.dart:2631` から `ProviderScope` 配下で遷移）、`README.md:88-96`、`README.ja.md:76-84`。
- **再生状態・所有権・ルートホスト**:
  - `lib/app/app.dart:48-57`（`OrientationPolicyHost` → `KeepScreenOnHost` → `UpdateCheckHost`）
  - `lib/features/player/domain/player_models.dart:145-169`（`PlayerQueueState.canonicalCurrentTrack`、`isPlaying`、`status`、`durationMs`、`isUsingVideoBackend`、`currentPairing`）
  - `lib/features/player/presentation/controllers/player_controller.dart:198-216`（`currentPlaybackPositionMs`、`_currentHistoryPositionMs` によるペア有り動画モードの正本曲座標変換）
  - `lib/features/player/presentation/providers/player_providers.dart:62-103`（`playerPositionNotifierProvider` は `ValueNotifier<int>` である `PlayerPositionNotifier` を返す `Provider`、`playerControllerProvider`）
  - `lib/features/player/presentation/providers/playback_owner_provider.dart:11-17`（`PlaybackOwner.song` / `PlaybackOwner.station`）
  - `lib/features/ytm/domain/ytm_models.dart:226-260`（`YtmTrack.title` / `artist` / `album` / `artworkUrl` / `durationSeconds`）
- **Android 構成・CI**:
  - `android/app/build.gradle.kts`（`compileSdk = 37`、Kotlin JVM 17）
  - `android/app/src/main/AndroidManifest.xml:128-149`（`AudioService` の `foregroundServiceType="mediaPlayback"` と `<queries>`）
  - `android/app/src/main/kotlin/io/github/hisame1119/ytm_lyrics/MainActivity.kt`（既存 `MethodChannel` 群）
  - `.github/workflows/ios-build.yml:220-420`（`build-android-apk`。現行は単一経路でリリース APK をビルド）

### 2.2 主要方針の決定事項

要件・UX・セキュリティ・配布方針の主要項目はすべて合意済み。非公開バイナリ `.aar` に依存するネイティブ実装細部（Prefab ターゲット名・同梱 ABI・`discordpp.h` API／タイムスタンプ単位・`DiscordSocialSdkInit` シグネチャ）は未確定範囲として §2.3 の Step 0 スパイクへ切り出し、確定後にネイティブ本実装へ進む。

1. **SDK 経路**: Discord Social SDK 1.10+ の Android 未認証 RPC（OAuth／アカウント連携なし）を採用する。Discord Social SDK Terms 確認・Developer Portal 設定はオーナー側で実施する。
2. **Discord Application ID と利用可能判定の統一**:
   - オーナー管理下でアプリ名 **「Kotone」** の新規 Discord Application を登録し、その Application ID を使用する。アプリは `--dart-define=KOTONE_DISCORD_APP_ID=<id>`（CI は GitHub Secret `DISCORD_APP_ID` から注入）で受け取り、公開固定 ID 確定後は既定値へ反映可能とする。
   - ID 検証は `DiscordPresenceConfig.isValidAppId(String)`（非空かつ符号なし 64 bit 整数範囲内の 10 進 Snowflake、`> 0`）で行う。
   - **単一の有効性判定 `discordPresenceAvailableProvider`** を定義する：
     `!kIsWeb && defaultTargetPlatform == TargetPlatform.android && sdkBundled && DiscordPresenceConfig.isValidAppId(appId)`。
     この単一判定を **設定 UI 表示・プライバシー画面表示・ネイティブ初期化／送信のすべて** で共用し、`sdkBundled == true` かつ App ID 不正／空のビルドで壊れたトグルや誤ったプライバシー説明が出る矛盾を防ぐ。
3. **`discord_partner_sdk.aar` の配置・CI・フォールバック**:
   - Discord Social SDK Terms で SDK 本体の公開再配布が禁止されているため、`android/app/libs/discord_partner_sdk.aar` は `.gitignore` へ追加し、公開リポジトリにはコミットしない。
   - ローカル開発では `android/app/libs/discord_partner_sdk.aar` へ手動配置して有効化する。
   - CI（`.github/workflows/ios-build.yml` の `build-android-apk`）では GitHub Secrets の 48KB 上限を超える `.aar` を直接格納できないため、GitHub Secrets のダウンロード URL（`DISCORD_SOCIAL_SDK_AAR_URL`、必要に応じ `DISCORD_SOCIAL_SDK_AAR_TOKEN` および検証用 `DISCORD_SOCIAL_SDK_AAR_SHA256`）からビルド時に取得・SHA-256 検証のうえ配置する。
   - タグリリースビルド（`IS_RELEASE_TAG == 'true'`）では、(1) `discord_partner_sdk.aar` の配置、(2) `DISCORD_SOCIAL_SDK_AAR_SHA256` 必須設定＋`sha256sum` 一致検証、(3) 実効 Discord Application ID（`secrets.DISCORD_APP_ID` が非空ならその値、空なら `DiscordPresenceConfig` の確定済み既定 ID のいずれかが有効な符号なし 64 bit 10 進数であること）、(4) `$GITHUB_ENV` 経由での `KOTONE_REQUIRE_DISCORD_SDK=true` 設定（Gradle 側でも欠落時即失敗）を必須とする。非タグ／ローカルの `.aar` 未配置ビルドでは no-op スタブソースセットでコンパイルを通す。
4. **カード表示仕様とエッジケース**:
   - `ActivityTypes::Listening`、アプリ表示名 `"Kotone"`、ボタンなし。
   - フィールド: `details = 曲名`、`state = アーティスト`、`large_text = アルバム名`（空なら省略）、`large_image = カバーアート URL`（HTTPS のみ、256 文字以下）、`timestamps = start・end`、`status_display_type = Details`（PC 既定と統一。`details` が空になる場合は `Name` へフォールバック）。
   - 動画モード（ペア有り曲）再生中は `canonicalCurrentTrack`（ATV 正本曲）のメタデータと正本曲座標の位置・尺を使う。
   - ステーション（`PlaybackOwner.station`）再生中は対象外として Presence をクリアする。
   - オフライン再生時は元トラックのオンライン HTTPS `artworkUrl`（256 文字以下）があれば送り、無ければカバーアートなしで送る（端末内 `file://` パスは送らない）。
   - 実機検証で Android 未認証 RPC が `ActivityTypes::Listening` を拒否・`Playing` 強制する場合は、勝手に `Playing` へ切り替えず、制約を Issue に報告して判断を仰ぐ。
5. **設定 UI・バックアップ・プライバシー**:
   - 設定「連携」（`ConnectionsSettingsPage`）に `discordPresenceAvailableProvider == true` の場合のみ Discord グループを表示し、既定オフのスイッチとフッター説明（Discord アプリのインストールとサインインが必要、アカウント連携不要）を置く。
   - `SettingsBackupService.allowedKeys` に含める（未設定時は既定オフ）。
   - アプリ内プライバシーページ（`PrivacySettingsPage` を `ConsumerWidget` 化）に `discordPresenceAvailableProvider == true` の場合のみ Discord の章（共有項目：曲名・アーティスト・アルバム名・ジャケット URL・再生位置、既定オフ、アカウント連携なし）と Discord Privacy Policy（`https://discord.com/privacy`）リンクを追加する。`README.md` / `README.ja.md` のプライバシー節も追記する（公式サイト `kotone.hisameria.com/privacy` は別リポジトリのため残件メモ）。
6. **実機確認（A2〜A5）の進め方**:
   - 実装・自動テスト・APK ビルド完了後に PR を開き、開発ビルド APK で Android 実機確認（A2〜A5）を実施・確認したうえで `main` へマージする。

### 2.3 実装着手前ゲート（Step 0: AAR ヘッダ・Prefab 確認スパイク）

非公開バイナリ `discord_partner_sdk.aar`（v1.10+）の内部仕様（Prefab パッケージ／ターゲット名、同梱 ABI 一覧、`discordpp.h` における `ActivityTimestamps::SetStart/SetEnd` の単位（秒／ミリ秒）、`Activity::SetType/SetName/SetStatusDisplayType` のシグネチャ、`DiscordSocialSdkInit` の初期化 API とマニフェスト統合内容）は、実 `.aar` の展開確認によってのみ確定できる。

- **ゲート条件**: 本実装（特に Android ネイティブ層・CMake/JNI）に着手する前に、オーナーから受領した `discord_partner_sdk.aar` を展開して `prefab/modules/*/module.json`・`libs/`（対応 ABI）・`include/`（`discordpp.h`）・`AndroidManifest.xml` を確認し、上記 5 項目を確定する。
- **ゲート未達時の扱い**: `.aar` が未入手または Step 0 スパイクで必要 API／Prefab 構成が確認できない場合、**ネイティブ連携の本実装を開始せず**、確認結果とブロッカーをスレッド／Issue に報告して停止する。

### 2.4 対象範囲外

- iOS Presence および PC 側の表示名 `"Kotone"` 変更（#177 の対象）。
- Discord アカウント連携（OAuth / `AuthenticationActivity` / `discord-<appId>` ディープリンク）。
- PC 版の細かなカード表示カスタマイズ（行内容切替・ボタン・バッジ・一時停止中維持）。
- 公式サイト（`kotone.hisameria.com/privacy`）の文言更新（別リポジトリ）。

---

## 3. 変更内容

### 3.1 Dart 層（`lib/features/discord_presence/` 新設＋既存統合）

| ファイル | 変更内容 |
| :--- | :--- |
| `lib/features/discord_presence/domain/discord_presence_models.dart`（新規） | `DiscordPresenceActivity`（不変モデル、`sameAs` 2000ms 許容比較、Discord テキスト正規化 2〜128 文字・1 文字 `\u2800` 補完、HTTPS・256 文字以下のアートワーク URL 検証）、`DiscordPresenceConfig`（`KOTONE_DISCORD_APP_ID` 環境定数と `isValidAppId` 64 bit 符号なし整数検証）、純粋関数 `DiscordPresenceMapper.fromPlayback(...)`（`available`・トグル・`PlaybackOwner`・再生状態・`canonicalCurrentTrack`・正本位置・尺・現在時刻から `DiscordPresenceActivity?` を生成） |
| `lib/features/discord_presence/data/discord_presence_bridge.dart`（新規） | `DiscordPresenceBridge` 抽象と `MethodChannelDiscordPresenceBridge`（チャンネル名 `ytm_lyrics_ios/discord_presence`）。`Future<bool> isSdkBundled()`、`Future<bool> updatePresence({required String appId, required DiscordPresenceActivity activity})`、`Future<bool> clearPresence()` を提供。Android のみネイティブ呼び出しを行い、iOS/Windows/Web では no-op（`isSdkBundled` は `false`、`clearPresence` は `true`）。`PlatformException` / `MissingPluginException` は捕捉して `false` を返し再生に影響させず、`DeviceLog.write('discord_presence', ...)` に非 PII の状態・種別のみ記録する（曲名・videoId・URL は出力禁止） |
| `lib/features/discord_presence/presentation/providers/discord_presence_provider.dart`（新規） | `DiscordPresenceSettingNotifier`（`prefKey = 'discord_presence_enabled_v1'`、既定 `false`、`_userChanged` 保護、`reloadFromPrefs()`、`isEnabledAfterLoad()`）、`discordPresenceBridgeProvider`、`discordPresenceSdkBundledProvider`、`discordPresenceAppIdProvider`、単一有効性判定 `discordPresenceAvailableProvider`（`isAndroid && sdkBundled && isValidAppId(appId)`）、stale 状態永続ストア（`DiscordPresenceDirtyStore`、キー `discord_presence_dirty_v1`、write-ahead 保存・clear 成功後のみ解除） |
| `lib/features/discord_presence/presentation/widgets/discord_presence_host.dart`（新規） | `ConsumerStatefulWidget` のルート常駐ホスト。以下を厳密に実装する：<br>1. **購読方法**: `discordPresenceAvailableProvider`・`discordPresenceSettingProvider`・`playbackOwnerProvider`・`playerControllerProvider`（`status` / `canonicalCurrentTrack` / `durationMs` / `isUsingVideoBackend` / `currentPairing`）は Riverpod で購読する。一方 `playerPositionNotifierProvider` は `ValueNotifier<int>` を返す `Provider`（`player_providers.dart:62-103`）のため、`initState` で `ref.read(playerPositionNotifierProvider)` を取得して `addListener(_onPositionTick)` を登録し、`dispose` で必ず `removeListener(_onPositionTick)` を解除する（`didChangeDependencies` ではなく `initState`/`dispose` で単一登録）。`_onPositionTick` では `ref.read(playerControllerProvider.notifier).canonicalPlaybackPositionMs` を読み取り、最後に送信した `_lastPublished` の経過予測位置（`nowMs - _lastPublished.startTimestampMs`）との差が `>= 2000ms` のときのみ 400ms デバウンス付き更新を予約する。<br>2. **非利用可能・オフ時の無送信（A1）**: `available == false` の間はネイティブ初期化・送信を一切行わない。`available == true` かつ `enabled == false` かつ `dirty == false` のまま起動した場合もブリッジを一切呼ばない。<br>3. **Write-Ahead Dirty と直列送信（A4 / A5）**: すべてのブリッジ呼び出しを単一の直列キュー（`Future<void>` チェーン）で実行し、古い `updatePresence` が後から `clearPresence` を追い越さないようにする。`updatePresence` を呼ぶ**直前**に `discord_presence_dirty_v1 = true` を永続化してから送信し、クラッシュ直後でも次回起動時に stale 検出可能にする。一時停止・停止・キュー終了・ステーション切替・トグルオフ時はデバウンスを即キャンセルして `clearPresence()` を実行し、**`clearPresence()` が `true` を返したことを確認できた場合のみ** `discord_presence_dirty_v1 = false` に戻す（失敗時は `dirty = true` を維持して次回復帰／起動時に再試行）。<br>4. **復帰・次回起動時の stale 解消（A5）**: `WidgetsBindingObserver.didChangeAppLifecycleState` の `AppLifecycleState.resumed` および初回マウント時の `dirty` 読み込み完了時に、`dirty == true` かつ非再生（またはオフ）なら直ちに `clearPresence()`、再生中かつオンなら現在トラック・正本位置で強制再同期する。 |
| `lib/features/player/presentation/controllers/player_controller.dart` | ペア有り動画モード時の正本曲座標位置を外部参照できる読み取り専用ゲッター `canonicalPlaybackPositionMs`（既存 `_currentHistoryPositionMs()` と同一規則）を公開 |
| `lib/app/app.dart` | `YtmLyricsApp.builder` に `DiscordPresenceHost` を `KeepScreenOnHost` と並べて組み込む |
| `lib/features/settings/presentation/sheet/account_sheet.dart` | `ConnectionsSettingsPage` で `ref.watch(discordPresenceAvailableProvider)` が `true` の場合のみ Discord `SettingsGroup`（`Key('settings_discord_presence_switch')`、44pt 以上タップ領域、フッター説明文）を表示 |
| `lib/features/settings/data/settings_backup_service.dart` | `DiscordPresenceSettingNotifier.prefKey` を `allowedKeys`・`exportToJson`（既定 `false`）・`_validateValue`（bool）・`applyBackup`・`reloadFromPrefs()`（`ref` / `container` 両方）へ追加 |
| `lib/features/settings/presentation/sheet/privacy_page.dart` | `PrivacySettingsPage` を `ConsumerWidget` 化し、`privacyDiscordPolicyUrl = 'https://discord.com/privacy'` を定義。`ref.watch(discordPresenceAvailableProvider)` が `true` の場合のみ `sections` に `(l10n.privacyDiscordTitle, l10n.privacyDiscordBody)`、`links` に `('settings_privacy_link_discord', l10n.privacyLinkDiscord, privacyDiscordPolicyUrl)` を追加 |

### 3.2 Android ネイティブ層（`android/`）

| ファイル | 変更内容 |
| :--- | :--- |
| `.gitignore` | `android/app/libs/discord_partner_sdk.aar` を追加（公開リポジトリへの誤コミット防止） |
| `android/app/build.gradle.kts` | 1. `val discordSdkAar = file("libs/discord_partner_sdk.aar")`、`val hasDiscordSdk = discordSdkAar.exists()`、`val requireDiscordSdk = System.getenv("KOTONE_REQUIRE_DISCORD_SDK") == "true" || project.findProperty("requireDiscordSdk")?.toString() == "true"`。<br>2. `requireDiscordSdk && !hasDiscordSdk` なら `GradleException` で即失敗させる。<br>3. **排他的ソースセット切替**: 標準ソースセット外の 2 ディレクトリ `src/discordSdk/kotlin` と `src/noDiscordSdk/kotlin` に対し、`android { sourceSets { getByName("main") { java.srcDir(if (hasDiscordSdk) "src/discordSdk/kotlin" else "src/noDiscordSdk/kotlin") } } }` で**どちらか一方のみ**を `main` に追加する（`debug` / `profile` / `release` の全バリアントで排他性が保証され、同名クラス `DiscordPresenceBridge` の衝突は起きない）。<br>4. `hasDiscordSdk == true` のときのみ `implementation(files("libs/discord_partner_sdk.aar"))`、`buildFeatures { prefab = true; buildConfig = true }`、`externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt") } }`、`defaultConfig { externalNativeBuild { cmake { arguments("-DANDROID_STL=c++_shared") } }; ndk { abiFilters += <Step 0 で確認した AAR 同梱 ABI のみ> } }` を有効化する。 |
| `android/app/src/main/cpp/CMakeLists.txt`（新規） | Step 0 スパイクで確定した Prefab パッケージ／ターゲット名（想定: `find_package(discord_partner_sdk REQUIRED CONFIG)`、`discord_partner_sdk::discord_partner_sdk`）と `log` をリンクする共有ライブラリ `kotone_discord_presence` を定義 |
| `android/app/src/main/cpp/discord_presence_jni.cpp`（新規） | `discordpp::Client` の遅延初期化（初回送信時まで生成しない）・`SetApplicationId`・`UpdateRichPresence`（`ActivityTypes::Listening`・`SetName("Kotone")`・`StatusDisplayTypes`・`ActivityAssets`・`ActivityTimestamps`（単位は Step 0 で確定）・ボタンなし）・`ClearRichPresence`・専用コールバックポンプスレッド（アクティブ時のみ 200ms 間隔で `discordpp::RunCallbacks()` を回し、クリア・破棄時は停止）。ネイティブ側 `clearPresence` は SDK 呼び出し完了（またはクライアント未生成＝クリア不要）で `true`、失敗時 `false` を返す |
| `android/app/src/discordSdk/kotlin/io/github/hisame1119/ytm_lyrics/DiscordPresenceBridge.kt`（新規） | `onActivityCreated` で `DiscordSocialSdkInit.setEngineActivity(activity)`（Step 0 で確定した API）を呼び、`isSdkBundled`（`true`）・`updatePresence`・`clearPresence` を JNI へ橋渡し。Discord 未インストール・未サインインやネイティブ例外は安全に捕捉し、結果を非 PII ログ＋`Boolean` 戻り値で返す |
| `android/app/src/noDiscordSdk/kotlin/io/github/hisame1119/ytm_lyrics/DiscordPresenceBridge.kt`（新規） | `.aar` 未配置時の同シグネチャ no-op 実装（`isSdkBundled = false`、`updatePresence = false`、`clearPresence = true`） |
| `android/app/src/main/kotlin/io/github/hisame1119/ytm_lyrics/MainActivity.kt` | `onCreate` で `DiscordPresenceBridge.onActivityCreated(this)`、`configureFlutterEngine` で `ytm_lyrics_ios/discord_presence` `MethodChannel` を登録、`onDestroy` で後始末 |
| `android/app/src/main/AndroidManifest.xml` | `<queries>` に `<package android:name="com.discord" />` を追加（Android 11+ のパッケージ可視性確保）。OAuth 用 `AuthenticationActivity` / `discord-*` インテントフィルタは一切追加しない |

### 3.3 多言語・ドキュメント・CI

| ファイル | 変更内容 |
| :--- | :--- |
| `lib/l10n/app_ja.arb` ほか全 18 ロケール ARB | 新規 5 キーを追加（`settingsDiscordPresenceTitle`、`settingsDiscordPresenceFooter`、`privacyDiscordTitle`、`privacyDiscordBody`、`privacyLinkDiscord`）。`app_ja.arb` には `@キー` メタデータを必須記載。`privacyDiscordBody` には共有項目（曲名・アーティスト・アルバム名・ジャケット URL・再生位置）・既定オフ・アカウント連携なしを全 18 ロケールで漏れなく記載する |
| `lib/l10n/glossary.md` | 訳さない固有名詞へ `Discord` を追記し、Discord Presence 関連の定訳方針を追記 |
| `test/l10n/arb_consistency_test.dart` | 英語同一値が正当に発生する場合のみ理由付きで許可リストへ追加（原則は全 18 言語で自然訳） |
| `.github/workflows/ios-build.yml` | `build-android-apk` ジョブ（220〜420 行）に以下を追加：<br>1. **AAR 取得・SHA-256 検証ステップ**: `secrets.DISCORD_SOCIAL_SDK_AAR_URL` が非空なら `android/app/libs/discord_partner_sdk.aar` へダウンロード（`secrets.DISCORD_SOCIAL_SDK_AAR_TOKEN` があれば `Authorization: Bearer ...` ヘッダ付与）。`IS_RELEASE_TAG == 'true'` のときは `secrets.DISCORD_SOCIAL_SDK_AAR_SHA256` の設定を**必須**とし、未設定または `sha256sum` 不一致で即失敗させる（非タグ時は `DISCORD_SOCIAL_SDK_AAR_SHA256` が設定されていれば検証し不一致で失敗）。<br>2. **タグビルド必須ゲート**: `IS_RELEASE_TAG == 'true'` のとき、(a) `android/app/libs/discord_partner_sdk.aar` の存在（非空）、(b) 実効 Discord Application ID（`secrets.DISCORD_APP_ID` が非空ならその値、空なら `DiscordPresenceConfig` の確定済み既定 ID を読み取った値）が有効な符号なし 64 bit 10 進数であることを検証し、いずれか欠落・不正なら失敗させる。通過時に `echo "KOTONE_REQUIRE_DISCORD_SDK=true" >> "$GITHUB_ENV"` で後続ステップへ環境変数を確実に継承する。<br>3. **APK ビルド引数**: `Build release Android APK` ステップでは `$GITHUB_ENV` で引き継いだ `KOTONE_REQUIRE_DISCORD_SDK`（タグ時 `true`）がそのまま `flutter build apk` → Gradle へ渡される。`secrets.DISCORD_APP_ID` が非空のとき `--dart-define=KOTONE_DISCORD_APP_ID="${DISCORD_APP_ID}"` を付与して `flutter build apk` を実行する（空かつ確定済み既定 ID がある場合は Dart 側既定値を使用）。非タグかつ Secrets 未設定時は `.aar` 未配置のまま no-op スタブでビルドが完走する。<br>4. **PR 向け `.aar` なし Android コンパイル検証**: 既存の `analyze-and-test` とは独立に、`.aar` 未配置経路のビルド回帰確認手順をローカル検証コマンド（`flutter build apk --debug`）およびリリース前確認手順に明記する（現行 `build-android-apk` は非 PR のみ実行のため、`main` マージ前ローカルで `.aar` あり／なし両方の APK ビルドを必ず通す）。 |
| `README.md` / `README.ja.md` | プライバシー節に「Android 版の Discord Presence は既定オフで設定から有効化可能」である旨を追記 |
| `docs/COMMON_SPEC.md` | §2.1・§5 に `discord_presence_enabled_v1`・`discord_presence_dirty_v1`・`SettingsBackupService.allowedKeys`・`android/app/libs/discord_partner_sdk.aar` ビルド規約を反映 |

### 3.4 テスト追加・更新

- `test/features/discord_presence/discord_presence_mapper_test.dart`（新規）: 利用不可・既定オフ・再生中・一時停止・停止・ステーション再生中・ペア有り動画モード正本座標・オフライン曲（`file://` 除外・HTTPS 256 文字境界）・1 文字/128 文字超の正規化・`sameAs` の 2000ms 境界・`isValidAppId` 境界（空・非数値・0・uint64 上限超過・有効 Snowflake）を検証。
- `test/features/discord_presence/discord_presence_host_test.dart`（新規）:
  - `available == false` または既定オフ起動でブリッジ未呼び出し（A1）。
  - `playerPositionNotifierProvider` の `ValueNotifier` 更新（`< 2000ms` はスキップ、`>= 2000ms` シークは 400ms デバウンス後に送信）を検証（A4）。
  - オン→再生→一時停止→再開→曲変更→ステーション切替→トグルオフの直列送信順と、`updatePresence` 送信**前**に `dirty = true` が保存され、`clearPresence` が `true` を返した場合のみ `dirty = false` に戻ること（`clearPresence` 失敗時は `dirty = true` 維持で次回 `resumed` / 起動時に再試行すること）を検証（A4 / A5）。
  - バックグラウンド状態変化後の `resumed` 再同期・次回起動時 `dirty` クリア（A5）、ブリッジ例外／`false` 返却時も再生状態が壊れないこと（A3）を検証。
- `test/features/settings/settings_account_integration_test.dart`: `discordPresenceAvailableProvider == true` での Discord トグル表示・既定オフ・永続化・フッター表示、`false`（非 Android / SDK 未同梱 / App ID 不正）での非表示、狭幅 360pt・RTL・文字倍率 1.3・横画面でのオーバーフローなしを検証。
- `test/features/settings/settings_backup_service_test.dart`: `discord_presence_enabled_v1` のエクスポート・インポート・型検証・未指定時既定オフを検証。
- `test/features/settings/privacy_settings_widget_test.dart`: `discordPresenceAvailableProvider == true` で Discord 章（曲名・アーティスト・アルバム名・ジャケット URL・再生位置・既定オフ・アカウント連携なしの記載を含む）および Discord Privacy Policy リンク（`https://discord.com/privacy`）が表示され、`false`（非 Android／SDK 未同梱／App ID 不正）では非表示であることを検証。

---

## 4. 受け入れ基準と検証方法

| # | 受け入れ基準 | 検証方法 |
| :--- | :--- | :--- |
| A1 | Android（SDK 同梱＋有効 App ID）の設定 > 連携に Discord Presence トグルがあり、既定オフ・再起動後も永続化され、オフの間は一切送信されない。設定バックアップにも含まれ、非 Android／SDK 未同梱／App ID 不正時は表示も送信もしない | 単体／ウィジェットテスト（`settings_account_integration_test.dart`、`discord_presence_host_test.dart`、`settings_backup_service_test.dart`） |
| A2 | トグルオン＋Discord アプリ導入・サインイン済みの Android 実機で曲再生中、別端末／別アカウントから Discord プロフィールに `"Listening to Kotone"` と曲名・アーティスト・アルバム（hover）・カバーアート・進捗が表示され、ボタンは出ない | 開発ビルド APK による Android 実機目視確認（マージ前必須） |
| A3 | アカウント連携フローが存在せず、Discord アプリ未導入または未サインイン時でも再生が継続しエラーで中断されない。設定フッターに必要条件が明記されている | ウィジェットテスト・マニフェスト確認（OAuth Activity なし）・ブリッジ例外テスト・Android 実機確認 |
| A4 | 一時停止でカード非表示、再開・シーク（`ValueNotifier` 経由 `>= 2000ms` ジャンプ）・曲変更で更新、停止またはトグルオフでクリアされる | `discord_presence_mapper_test.dart`・`discord_presence_host_test.dart`・Android 実機確認 |
| A5 | バックグラウンド再生中の曲変更でもカードが更新され、システム制約やクラッシュで更新が止まった場合も write-ahead `dirty` と `resumed` 再同期により次回復帰／起動時に古いカードがクリアまたは現在曲へ補正される | `discord_presence_host_test.dart`（write-ahead `dirty`・`clear` 失敗時リトライ・`resumed` 再同期・起動時クリア）・Android 実機でのバックグラウンド再生確認 |
| A6 | アプリ内プライバシー説明（`PrivacySettingsPage`）および全 18 ロケール ARB に、Discord 有効時に共有される具体的項目（曲名・アーティスト・アルバム名・ジャケット URL・再生位置）・既定オフ・アカウント連携なし・Discord Privacy Policy リンクが漏れなく記載され、`README.md` / `README.ja.md` のプライバシー節にも Android 既定オフが追記されている | `privacy_settings_widget_test.dart`（章見出し・本文の共有項目キーワードと既定オフ・リンク表示・利用不可時非表示をアサート）・`test/l10n/` 一式（`arb_consistency_test.dart` 全 18 ロケール整合、`hardcoded_japanese_test.dart`、`locale_final_acceptance_test.dart`、`rtl_layout_test.dart`）・README 差分確認 |
| A7 | 既存テスト・新規テスト・静的解析・整形チェック・Android APK ビルド（`.aar` あり＋`KOTONE_REQUIRE_DISCORD_SDK=true`、および `.aar` なし no-op スタブの両方）がすべて通過する | `pwsh ~/Developments/.ai/scripts/ai-verify.ps1`、ローカル `flutter build apk`（`.aar` なし／あり両方）、CI 通過 |
| R1 | 狭幅 360pt・RTL（ar）・文字倍率 1.3・横画面（915×412）で設定・プライバシー画面がオーバーフローせず、タップ領域 44pt 以上を満たす | 既存レイアウトテスト一式＋新規ウィジェットテスト |
| R2 | iOS / Windows 向け設定画面・プライバシー画面・再生（動画モード・ステーション・TV キャスト含む）に回帰がない | `flutter test` 全件通過 |

---

## 5. 展開手順（ロールアウト）

1. **Step 0（着手前前提・AAR スパイク）**:
   - オーナーが Discord Developer Portal でアプリ名「Kotone」の Application を作成し、Discord Social SDK を有効化（Social SDK Terms 承諾）。
   - `discord_partner_sdk.aar`（v1.10 以上）を受領し、ローカルワークツリーの `android/app/libs/discord_partner_sdk.aar` へ配置、および発行された Application ID を共有いただく。
   - `.aar` を展開して `prefab/`（ターゲット名・同梱 ABI）・`discordpp.h`（タイムスタンプ単位・Activity/Client API）・`DiscordSocialSdkInit` シグネチャを確認する（ここで確認できない場合は本実装へ進まず報告する）。
   - CI リリース用として GitHub Secrets に `DISCORD_SOCIAL_SDK_AAR_URL`（必要に応じ `DISCORD_SOCIAL_SDK_AAR_TOKEN` / `DISCORD_SOCIAL_SDK_AAR_SHA256`）と `DISCORD_APP_ID` を登録する。
2. **実装と自動検証**:
   - Dart 層・Android ネイティブ層（排他ソースセット＋Prefab/CMake/JNI＋Kotlin）・18 ロケール ARB・テスト・CI を実装し、`ai-verify.ps1` と `.aar` なし（no-op スタブ）／`.aar` あり（`KOTONE_REQUIRE_DISCORD_SDK=true`）双方の Android APK ビルドを通過させる。
3. **PR 作成・監査・実機確認**:
   - PR を開き、規定のコード監査を通過させる。
   - 開発ビルド APK で Android 実機確認（A2〜A5）を実施する。
   - A2〜A5 合格＋CI グリーン＋監査 APPROVE 確認後に `main` へマージする（タグ作成・リリース公開は別途確認）。
4. **別リポジトリ残件**:
   - 公式サイト（`kotone.hisameria.com/privacy`）への Android Discord Presence 記載追加は別リポジトリのタスクとして実施報告に記録する。

---

## 6. リスクと対策

| リスク | 影響 | 対策 |
| :--- | :--- | :--- |
| Android 未認証 RPC で `ActivityTypes::Listening` または `SetName("Kotone")` が拒否・無視される | A2（「"Listening to Kotone"」）を満たせない | 実装後の実機確認で最優先に検証する。拒否・`Playing` 強制となった場合は勝手に `Playing` へ切り替えず、実測結果を Issue へ報告して方針を再相談する |
| `discord_partner_sdk.aar` の公開リポジトリ誤コミット | Discord Social SDK Terms 違反 | `.gitignore` でブロックし、PR 差分確認・監査でバイナリ混入ゼロを確認する |
| `discord_partner_sdk.aar` 内の API・ABI 構成とドキュメントの差異 | ネイティブビルド失敗 | Step 0 スパイクで `.aar` 実物の `prefab/`・`discordpp.h`・同梱 ABI を確定してからネイティブ本実装に着手する |
| Android Doze／メーカー独自省電力・プロセスキルによるバックグラウンド更新停止 | 古い曲のカードが Discord に残留する | `AudioService` のフォアグラウンドサービス（`mediaPlayback`）上で追従させつつ、送信前 write-ahead `dirty` 永続化・`clear` 成功時のみ解除・`resumed` 再同期・次回起動時クリアで残留を防ぐ |
| 急速な曲送り・シークによる Discord RPC レート制限 | 更新が抜ける／遅延する | 400ms デバウンスと 2000ms 未満の時刻差スキップ（`sameAs`）、直列送信キューでバーストを吸収する |
| Android ビルドサイズ増加（WebRTC 等を含む Social SDK `.aar` の取り込み） | APK 容量増大 | ABI フィルタを `.aar` 同梱 ABI に揃え、実施報告に APK サイズ前後差を記録する |
