import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/app_message.dart';
import '../../../core/diagnostics/device_log.dart';
import '../../ytm/domain/ytm_models.dart';
import '../domain/missing_media_detector.dart';
import '../domain/native_audio_source_kind.dart';
import '../domain/playback_error_text.dart';
import '../domain/player_models.dart';
import 'audio_backend.dart';
import 'audio_interruption_tracker.dart';
import 'fragmented_audio_playlist.dart';

/// iOS のローカルファイル再生だけに効く検証用切り替え（段階A2）。
///
/// 既定値は現行どおり有効。実機で有無を比べる検証用ビルドだけ
/// `--dart-define=KOTONE_IOS_LOCAL_PRECISE_TIMING=false` で無効化する。
/// 利用者向け設定にはせず、実機判断の後にこの切り替え自体を撤去する。
const bool iosLocalPreciseTimingEnabled = bool.fromEnvironment(
  'KOTONE_IOS_LOCAL_PRECISE_TIMING',
  defaultValue: true,
);

/// Build-time A/B switch for iOS HTTP progressive `preferPreciseDurationAndTiming` (#229).
///
/// Defaults to `true` to keep #221 mid-track silence detection (`audibleEndMs`)
/// active in production until real-device A/B confirms startup speedup without
/// seek precision or silent-playback regressions.
const bool iosHttpPreciseTimingEnabled = bool.fromEnvironment(
  'KOTONE_IOS_HTTP_PRECISE_TIMING',
  defaultValue: true,
);

/// [DarwinAssetOptions.preferPreciseDurationAndTiming] の値を決める。
@visibleForTesting
bool resolvePreciseTiming({
  required bool isLocalFile,
  required TargetPlatform platform,
  bool iosLocalPreciseTiming = iosLocalPreciseTimingEnabled,
  bool iosHttpPreciseTiming = iosHttpPreciseTimingEnabled,
}) {
  if (platform == TargetPlatform.iOS) {
    return isLocalFile ? iosLocalPreciseTiming : iosHttpPreciseTiming;
  }
  return true;
}

/// Native player load/buffer configuration for faster streaming startup and
/// seek resume without compromising steady-state stall recovery (#229).
///
/// Both platforms use a 10-minute forward buffer so a normal-length track
/// buffers to the end and the buffered bar fills (#263). It does not delay
/// the first audio: ExoPlayer starts after the 500ms
/// `bufferForPlaybackDuration`, and AVPlayer after the first segments of a
/// packaged stream (see [FragmentedAudioPackager]). just_audio 0.10.6 only
/// accepts the Darwin value at player creation, so it applies to every source.
///
/// [waitsToMinimizeStalling] decides `automaticallyWaitsToMinimizeStalling`
/// for each source. The value here must stay true: the native player starts
/// from it whenever it is created (the first song, or after an error), and
/// just_audio then passes on only a chosen false, taking true for the default.
@visibleForTesting
AudioLoadConfiguration buildNativeAudioLoadConfiguration() {
  return const AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(minutes: 10),
      maxBufferDuration: Duration(minutes: 10),
      bufferForPlaybackDuration: Duration(milliseconds: 500),
      bufferForPlaybackAfterRebufferDuration: Duration(milliseconds: 1500),
      prioritizeTimeOverSizeThresholds: true,
    ),
    darwinLoadControl: DarwinLoadControl(
      automaticallyWaitsToMinimizeStalling: true,
      preferredForwardBufferDuration: Duration(minutes: 10),
    ),
  );
}

/// Android media notification small icon resource referenced by `audio_service`.
///
/// Kept in sync with `android/app/src/main/res/drawable/ic_stat_kotone.xml`
/// and `android/app/src/main/res/raw/keep.xml` (#329).
const String kotoneAndroidNotificationIcon = 'drawable/ic_stat_kotone';

/// Builds the [AudioServiceConfig] for Android/iOS media notifications.
@visibleForTesting
AudioServiceConfig buildNativeAudioServiceConfig() {
  return const AudioServiceConfig(
    androidNotificationChannelId: 'io.github.hisame1119.ytm_lyrics.audio',
    androidNotificationChannelName: 'Kotone',
    androidNotificationOngoing: true,
    androidNotificationIcon: kotoneAndroidNotificationIcon,
  );
}

bool _isManifestUri(Uri uri) {
  final lowerPath = uri.path.toLowerCase();
  final lowerFrag = uri.fragment.toLowerCase();
  return lowerPath.endsWith('.m3u8') ||
      lowerFrag.endsWith('.m3u8') ||
      lowerPath.endsWith('.mpd') ||
      lowerFrag.endsWith('.mpd');
}

/// The kind of [url] when it is handed to the engine as is.
@visibleForTesting
NativeAudioSourceKind classifyNativeAudioSource(String url) {
  final uri = Uri.parse(url);
  if (_isManifestUri(uri)) return NativeAudioSourceKind.manifest;
  return switch (uri.scheme) {
    'http' || 'https' => NativeAudioSourceKind.http,
    'file' => NativeAudioSourceKind.local,
    _ => NativeAudioSourceKind.other,
  };
}

/// A source as handed to the engine. [engineUrl] differs from [url] only for
/// [NativeAudioSourceKind.packaged], where it is the playlist's `data:` URL.
class NativePlaybackSource {
  NativePlaybackSource.direct(this.url)
    : engineUrl = url,
      kind = classifyNativeAudioSource(url);

  const NativePlaybackSource.packaged(this.url, {required this.engineUrl})
    : kind = NativeAudioSourceKind.packaged;

  final String url;
  final String engineUrl;
  final NativeAudioSourceKind kind;
}

/// Whether [url] should be wrapped in a playlist first (#263): only iOS needs
/// it, and only for progressive HTTP streams.
@visibleForTesting
bool shouldPackageNativeAudioSource(
  String url, {
  required bool isLive,
  TargetPlatform? platform,
}) =>
    (platform ?? defaultTargetPlatform) == TargetPlatform.iOS &&
    !isLive &&
    classifyNativeAudioSource(url) == NativeAudioSourceKind.http;

/// `automaticallyWaitsToMinimizeStalling` for a source, or null where the
/// setting does not exist (#263).
///
/// Off, AVPlayer claims to play before it has any audio, and a source that is
/// still loading looks ready. Segmented sources start quickly with it on, so
/// they get the honest state; the others keep it off, because AVPlayer would
/// hold their start back until it judged the buffer full enough.
@visibleForTesting
bool? waitsToMinimizeStalling(
  NativeAudioSourceKind kind, {
  required bool isLive,
  TargetPlatform? platform,
}) => (platform ?? defaultTargetPlatform) == TargetPlatform.iOS
    ? kind.isSegmented(isLive: isLive)
    : null;

/// 診断ログ用の音源種別と precise timing の有無（URL 自体は出さない）。
///
/// 例: `kind=local precise=false` / `kind=http precise=true` /
/// `kind=manifest precise=na` / `kind=packaged precise=na`。実機 A/B で、どちらの側のビルドで
/// 報告尺・照合結果が出たかをログから判別するために使う。
@visibleForTesting
String describeNativeAudioSourceForLog(
  String url, {
  NativeAudioSourceKind? kind,
  TargetPlatform? platform,
  bool iosLocalPreciseTiming = iosLocalPreciseTimingEnabled,
  bool iosHttpPreciseTiming = iosHttpPreciseTimingEnabled,
}) {
  final effectiveKind = kind ?? classifyNativeAudioSource(url);
  final isLocalFile = effectiveKind == NativeAudioSourceKind.local;
  if (!isLocalFile && effectiveKind != NativeAudioSourceKind.http) {
    return 'kind=${effectiveKind.name} precise=na';
  }
  final precise = resolvePreciseTiming(
    isLocalFile: isLocalFile,
    platform: platform ?? defaultTargetPlatform,
    iosLocalPreciseTiming: iosLocalPreciseTiming,
    iosHttpPreciseTiming: iosHttpPreciseTiming,
  );
  return 'kind=${effectiveKind.name} precise=$precise';
}

/// Whether the engine's reported length of [url] tells how much of the stream
/// was loaded (see [audibleEndMs]): progressive HTTP on iOS only, and only
/// while HTTP precise timing is enabled.
@visibleForTesting
bool reportsLoadedFragments(
  String url, {
  TargetPlatform? platform,
  bool iosHttpPreciseTiming = iosHttpPreciseTimingEnabled,
}) {
  final effectivePlatform = platform ?? defaultTargetPlatform;
  final uri = Uri.parse(url);
  return effectivePlatform == TargetPlatform.iOS &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      !_isManifestUri(uri) &&
      resolvePreciseTiming(
        isLocalFile: false,
        platform: effectivePlatform,
        iosHttpPreciseTiming: iosHttpPreciseTiming,
      );
}

/// ネイティブプレイヤー用の [UriAudioSource] を組み立てる。
///
/// Direct HTTP(S) MP4/AAC ストリームとダウンロード済みローカルファイルは、
/// iOS AVPlayer でシーク精度と総再生時間を安定させるため
/// [DarwinAssetOptions.preferPreciseDurationAndTiming] 付き [ProgressiveAudioSource] を使用する。
/// ローカルファイル（断片化 MP4 をそのまま保存したもの）でこれが無いと、
/// コンテナの長さ情報が実音声より長く報告され、シークバーが曲の長さと
/// 同期しないまま実音声だけ先に終わって止まることがある。一方で有効な
/// 場合に無音後半まで位置が進む形も観測されているため、iOS ローカル
/// ファイルだけ検証用切り替え（[iosLocalPreciseTimingEnabled]）で
/// 有無を比べられるようにしている。既定は現行どおり有効。
@visibleForTesting
UriAudioSource buildNativeAudioSource(
  String url, {
  Map<String, String> headers = const {},
  TargetPlatform? platform,
  bool iosLocalPreciseTiming = iosLocalPreciseTimingEnabled,
  bool iosHttpPreciseTiming = iosHttpPreciseTimingEnabled,
}) {
  final uri = Uri.parse(url);
  final effectiveHeaders = headers.isEmpty ? null : headers;
  final isHttp = uri.scheme == 'http' || uri.scheme == 'https';
  final isLocalFile = uri.scheme == 'file';
  if ((isHttp || isLocalFile) && !_isManifestUri(uri)) {
    return ProgressiveAudioSource(
      uri,
      headers: effectiveHeaders,
      options: ProgressiveAudioSourceOptions(
        darwinAssetOptions: DarwinAssetOptions(
          preferPreciseDurationAndTiming: resolvePreciseTiming(
            isLocalFile: isLocalFile,
            platform: platform ?? defaultTargetPlatform,
            iosLocalPreciseTiming: iosLocalPreciseTiming,
            iosHttpPreciseTiming: iosHttpPreciseTiming,
          ),
        ),
      ),
    );
  }
  return AudioSource.uri(uri, headers: effectiveHeaders);
}

/// Loads [url], falling back when a source fails: the playlist made by
/// [package] (null when there is none), then [url] itself, then [fallbackUrl].
///
/// Returns the source that was actually loaded, so that logs and per-source
/// decisions never describe one that failed. When [canFallback] is false (a
/// newer load, or disposed) or nothing is left, the failure is passed on.
/// [onFallback] runs right before each further attempt.
@visibleForTesting
Future<NativePlaybackSource> loadNativeAudioSourceWithFallback({
  required String url,
  required String? fallbackUrl,
  required Future<void> Function(NativePlaybackSource source) load,
  Future<NativePlaybackSource?> Function()? package,
  bool Function()? canFallback,
  void Function()? onFallback,
}) async {
  final packaged = await package?.call();
  final attempts = [
    ?packaged,
    NativePlaybackSource.direct(url),
    if (fallbackUrl != null && fallbackUrl.isNotEmpty && fallbackUrl != url)
      NativePlaybackSource.direct(fallbackUrl),
  ];
  for (var i = 0; ; i++) {
    try {
      await load(attempts[i]);
      return attempts[i];
    } catch (_) {
      if (i == attempts.length - 1 || !(canFallback?.call() ?? true)) rethrow;
      onFallback?.call();
    }
  }
}

/// What is still left to try when [loaded] fails during playback.
@visibleForTesting
List<NativePlaybackSource> remainingNativeFallbacks({
  required NativePlaybackSource loaded,
  required String url,
  required String? fallbackUrl,
}) => [
  if (loaded.kind == NativeAudioSourceKind.packaged)
    NativePlaybackSource.direct(url),
  if (fallbackUrl != null && loaded.url != fallbackUrl)
    NativePlaybackSource.direct(fallbackUrl),
];

/// Runs [load], issuing the eager play intent the moment the source has
/// been handed to the engine (signalled through the callback passed to
/// [load]) instead of after the load future completes (#263).
///
/// [load] may signal issuance more than once (the fallback source after
/// the primary one fails); each issuance is checked against
/// [canEagerPlay] again, so a pause, skip or stop that landed meanwhile
/// wins and no play is issued for the fallback either. [onSourceIssued]
/// runs on every issuance regardless of [eagerPlay] (it arms the buffered
/// position tracker). The load future is still awaited by the caller, so
/// fallback, duration reporting and error handling are unchanged.
@visibleForTesting
Future<T> loadWithEagerPlay<T>({
  required Future<T> Function(void Function() onSourceIssued) load,
  required bool eagerPlay,
  required bool Function() canEagerPlay,
  required void Function() issueEagerPlay,
  void Function()? onSourceIssued,
}) {
  return load(() {
    onSourceIssued?.call();
    if (eagerPlay && canEagerPlay()) {
      issueEagerPlay();
    }
  });
}

/// Whether a completion reported during a load belongs to the previous
/// source (#263): until the eager play for the new source has been
/// issued AND the player has left the previous track's
/// [ProcessingState.completed], a completed state is still the old
/// source finishing. Auto-advance starts the next load from completed,
/// so the completed state can be re-emitted for the new generation
/// before the platform load moves the player out of it; attributing
/// that to the new track would skip it.
@visibleForTesting
bool isStaleCompletionDuringLoad({
  required bool loadInFlight,
  required bool eagerPlayIssued,
  required bool leftPreviousCompleted,
}) => loadInFlight && !(eagerPlayIssued && leftPreviousCompleted);

/// Whether a player-state transition proves the platform load for a new
/// source has actually been dispatched (#263).
///
/// `AudioPlayer.setAudioSource` suspends across several awaits before
/// the platform `load` call, so signalling issuance synchronously after
/// calling it lets the eager play and the buffered-tracker arm overtake
/// the platform load and briefly resume the previous track. The first
/// transition into loading/buffering (or ready, when the previous state
/// was already loading) can only come from the platform handling the
/// new source, so issuance is gated on it. Buffering -> loading also
/// proves dispatch (#263 follow-up): a single source never returns from
/// buffering to loading, only a new platform load resets it, so skipping
/// away from a stalled track no longer delays the eager play and the
/// buffered-tracker arm until the load settles (which made the buffered
/// bar jump straight to full). Loading -> loading stays unproven: it is
/// indistinguishable from the previous load still running. A completed
/// state only proves dispatch when the previous state was
/// loading/buffering: from completed itself it is indistinguishable
/// from the previous track.
@visibleForTesting
bool isSourceIssuedTransition({
  required ProcessingState before,
  required ProcessingState current,
}) {
  bool isLoadingLike(ProcessingState state) =>
      state == ProcessingState.loading || state == ProcessingState.buffering;
  if (current == ProcessingState.loading) {
    return before != ProcessingState.loading;
  }
  if (current == ProcessingState.buffering) {
    return !isLoadingLike(before);
  }
  if (current == ProcessingState.ready) {
    return before != ProcessingState.ready;
  }
  if (current == ProcessingState.completed) return isLoadingLike(before);
  return false;
}

/// Signals [onSourceIssued] once the platform load behind [loadFuture]
/// has actually been dispatched (#263): on the first player-state
/// transition that proves dispatch (see [isSourceIssuedTransition]),
/// or when the load settles successfully without such a transition
/// (a very fast load). A failed load never signals, so no eager play
/// is issued for a source that did not load; the fallback load signals
/// at its own dispatch. Completes when the signal has fired or the
/// load has settled, whichever comes first; the caller still awaits
/// [loadFuture] itself for duration, fallback and error handling.
@visibleForTesting
Future<void> signalSourceIssued({
  required Stream<PlayerState> playerStateStream,
  required ProcessingState before,
  required Future<void> loadFuture,
  required void Function() onSourceIssued,
}) async {
  var issued = false;
  final done = Completer<void>();
  void issue() {
    if (issued) return;
    issued = true;
    onSourceIssued();
    if (!done.isCompleted) done.complete();
  }

  final sub = playerStateStream.listen((state) {
    if (isSourceIssuedTransition(
      before: before,
      current: state.processingState,
    )) {
      issue();
    }
  });
  unawaited(
    loadFuture.then(
      (_) => issue(),
      onError: (Object _) {
        if (!done.isCompleted) done.complete();
      },
    ),
  );
  try {
    await done.future;
  } finally {
    await sub.cancel();
  }
}

/// Whether the player finishing inside a load/play window belongs to
/// the track being loaded (#263): only when play was issued for this
/// generation and the player had left the previous track's completed
/// state. Used by both the main load and the runtime fallback, whose
/// play window runs while the load is still marked in flight.
@visibleForTesting
bool isCompletedDuringLoad({
  required ProcessingState processing,
  required bool playIssuedForGeneration,
  required bool leftPreviousCompleted,
}) =>
    processing == ProcessingState.completed &&
    playIssuedForGeneration &&
    leftPreviousCompleted;

/// Whether a completion-during-load should be emitted on the completed
/// stream (#263): not when the state stream already emitted it for this
/// track.
@visibleForTesting
bool shouldEmitCompletionDuringLoad({
  required bool completedDuringLoad,
  required bool alreadyEmittedForTrack,
}) => completedDuringLoad && !alreadyEmittedForTrack;

/// Decides the eager-playback kicks for one load generation (#263).
///
/// The eager play is issued while the source is still loading, when the
/// engine may have no buffered audio yet. On iOS with
/// `automaticallyWaitsToMinimizeStalling: false` the play intent can
/// then sit at ready + playing with the position stuck at the start
/// for over a second (build 531 recording: playing UI about 1.4s
/// before the position moved). Simply calling `play()` again cannot
/// help: just_audio's Dart `play()` returns early while `playing` is
/// true, and the Darwin plugin likewise ignores a play request while
/// its internal playing flag is set. The backend therefore kicks in
/// two stages, both scoped to the load generation and to an unchanged
/// play intent:
///
/// 1. Ready kick: the first transition to
///    [ProcessingState.ready] after the eager play re-asserts the
///    playback rate (`setSpeed` reaches the native player and sets
///    `AVPlayer.rate` again even at the same speed).
/// 2. Watchdog kick: if the position still has not advanced
///    [positionAdvanceThresholdMs] past the initial position
///    [watchdogDelay] after ready, one pause -> play restart forces
///    the rate through a real transition. Bounded to
///    [maxWatchdogKicks] per generation.
///
/// A pause, stop, seek, skip (new generation) or interruption cancels
/// or blocks the kicks through the intent checks in the backend.
@visibleForTesting
class EagerPlaybackKickTracker {
  static const Duration watchdogDelay = Duration(milliseconds: 500);
  static const int maxWatchdogKicks = 1;
  static const int positionAdvanceThresholdMs = 100;

  int _generation = -1;
  int _initialPositionMs = 0;
  bool _readyKickDone = false;
  int _watchdogKicks = 0;
  bool _positionAdvanced = false;
  bool _cancelled = false;

  int get generation => _generation;
  bool get positionAdvanced => _positionAdvanced;
  int get watchdogKicks => _watchdogKicks;
  bool get cancelled => _cancelled;

  /// Arms the tracker for the eager play of load [generation],
  /// resetting any state from a previous source (including a fallback
  /// re-issuance within the same generation).
  void arm({required int generation, required int initialPositionMs}) {
    _generation = generation;
    _initialPositionMs = initialPositionMs;
    _readyKickDone = false;
    _watchdogKicks = 0;
    _positionAdvanced = false;
    _cancelled = false;
  }

  /// Cancels pending kicks (pause, stop, seek, dispose).
  void cancel() {
    _cancelled = true;
  }

  bool _isCurrent(int generation) =>
      !_cancelled && generation == _generation && generation >= 0;

  /// Whether the ready kick should fire now. Fires at most once per
  /// arming, only while the play intent still stands and the engine
  /// reports playing.
  bool onReady({
    required int generation,
    required bool intentIsPlay,
    required bool playing,
  }) {
    if (!_isCurrent(generation) || _readyKickDone) return false;
    if (!intentIsPlay || !playing) return false;
    _readyKickDone = true;
    return true;
  }

  /// Records a position update. Only counts after the ready kick, so
  /// a previous track's position emitted around the load cannot mark
  /// the new source as advanced and disable the watchdog.
  void onPosition(int positionMs) {
    if (_cancelled || !_readyKickDone || _positionAdvanced) return;
    if (positionMs > _initialPositionMs + positionAdvanceThresholdMs) {
      _positionAdvanced = true;
    }
  }

  /// Whether the watchdog restart should fire now: ready was reached,
  /// the position never advanced, the play intent still stands, the
  /// engine still reports ready + playing, and the bounded budget
  /// for this generation is not spent.
  bool onWatchdog({
    required int generation,
    required bool intentIsPlay,
    required bool playing,
    required bool ready,
    required int positionMs,
  }) {
    if (!_isCurrent(generation) || !_readyKickDone) return false;
    if (_watchdogKicks >= maxWatchdogKicks) return false;
    if (!intentIsPlay || !playing || !ready) return false;
    onPosition(positionMs);
    if (_positionAdvanced) return false;
    _watchdogKicks++;
    return true;
  }
}

/// Whether a watchdog pause -> play restart may still proceed after
/// the pause has landed (#263 audit): a seek, pause or stop during
/// the pause cancels the tracker or flips the intent, and a track
/// that reached a terminal state (completed) or idle in between must
/// not be restarted. Buffering must restart: the pause itself can
/// push a ready source back into buffering, and not playing then
/// would leave it paused for good. Loading is a new source being
/// handed over (a fallback or the next track), which issues its own
/// play, so the restart stands down for it.
@visibleForTesting
bool shouldContinueEagerRestart({
  required bool trackerCancelled,
  required bool intentIsPlay,
  required ProcessingState processingState,
}) =>
    !trackerCancelled &&
    intentIsPlay &&
    (processingState == ProcessingState.ready ||
        processingState == ProcessingState.buffering);

/// Tracks buffered position for [NativeAudioBackend], clamping live and
/// negative values to 0.
///
/// A load goes through three phases (#263): [beginLoad] resets progress to
/// 0 and ignores engine events, which may still belong to the previous
/// track; [armLoad] is called when the new source has actually been handed
/// to the engine, and from then on buffered updates are emitted while the
/// load is still in flight so the buffered bar moves during loading
/// instead of filling all at once at the end; [markLoaded] syncs the
/// engine's value once loading settles. A fallback load calls [beginLoad]
/// again and re-arms at its own issuance, so values from the failed source
/// never leak into the fallback's progress.
@visibleForTesting
class AudioBufferedPositionTracker {
  final _controller = StreamController<int>.broadcast();
  StreamSubscription<Duration>? _sub;
  bool _isLive = false;
  bool _armed = false;
  bool _ready = false;
  int _bufferedPositionMs = 0;
  bool _disposed = false;

  Stream<int> get stream => _controller.stream;

  /// The latest buffered position of the current source. 0 before the
  /// source is handed to the engine ([armLoad]) and for live streams, so
  /// callers never observe a previous track's buffered position; during
  /// the load itself it already reports the in-flight progress.
  int get currentMs => _isLive ? 0 : _bufferedPositionMs;

  /// Subscribes to [bufferedPositionStream], cancelling any prior subscription.
  void bind(Stream<Duration> bufferedPositionStream) {
    _sub?.cancel();
    if (_disposed) return;
    _sub = bufferedPositionStream.listen((pos) {
      if (_disposed || (!_armed && !_ready)) return;
      _emit(_sanitize(pos));
    });
  }

  /// Marks a new source load as in-flight, resetting buffered progress to
  /// 0. Engine events are ignored until [armLoad], because until the new
  /// source is issued they can still describe the previous track.
  void beginLoad({required bool isLive}) {
    if (_disposed) return;
    _armed = false;
    _ready = false;
    _isLive = isLive;
    _emit(0);
  }

  /// The source has been handed to the engine: buffered updates from here
  /// on belong to it and are emitted even while the load is in flight.
  void armLoad() {
    if (_disposed) return;
    _armed = true;
  }

  /// Marks the current source load as complete and syncs [initialBuffered].
  void markLoaded(Duration initialBuffered) {
    if (_disposed) return;
    _armed = true;
    _ready = true;
    _emit(_sanitize(initialBuffered));
  }

  /// Resets state on playback stop.
  void reset() {
    if (_disposed) return;
    _armed = false;
    _ready = false;
    _isLive = false;
    _emit(0);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _armed = false;
    _ready = false;
    _bufferedPositionMs = 0;
    await _sub?.cancel();
    _sub = null;
    await _controller.close();
  }

  int _sanitize(Duration pos) {
    if (_isLive) return 0;
    final ms = pos.inMilliseconds;
    return ms < 0 ? 0 : ms;
  }

  void _emit(int nextMs) {
    if (nextMs == _bufferedPositionMs) return;
    _bufferedPositionMs = nextMs;
    if (!_controller.isClosed) {
      _controller.add(nextMs);
    }
  }
}

/// The message shown for an engine failure, without any URI (see
/// [playbackErrorTextWithoutUris]).
@visibleForTesting
AppMessage nativePlaybackErrorMessage(Object error) {
  final text = playbackErrorTextWithoutUris(
    error is PlayerException ? error.message : error.toString(),
  );
  if (text != null) return AppMessage.server(text);
  return error is PlayerException
      ? AppMessage(AppMessageKind.nativePlaybackErrorCode, code: error.code)
      : const AppMessage(AppMessageKind.audioLoadOrPlaybackFailed);
}

/// iOS / Android ネイティブ再生用の [AudioBackend]。
///
/// `just_audio` (`AVPlayer` / `ExoPlayer`)、`audio_service`（ロック画面・コントロールセンター）、
/// `audio_session`（割り込み・イヤホン切断ハンドリング）を統合する。
class NativeAudioBackend implements AudioBackend {
  NativeAudioBackend({FragmentedAudioPackager? packager})
    : _packager = packager ?? FragmentedAudioPackager();

  final FragmentedAudioPackager _packager;

  /// Cancels the playlist request of the current load.
  CancelToken? _packagingToken;

  final _missingMedia = MissingMediaDetector();
  final _missingMediaClock = Stopwatch()..start();

  static Future<_YtmAudioServiceHandler>? _sharedHandlerFuture;

  final _stateController = StreamController<AudioBackendState>.broadcast();
  final _positionController = StreamController<int>.broadcast();
  final _bufferedTracker = AudioBufferedPositionTracker();
  final _completedController = StreamController<void>.broadcast();
  final _skipNextController = StreamController<void>.broadcast();
  final _skipPrevController = StreamController<void>.broadcast();
  final _pauseRequestedController = StreamController<void>.broadcast();
  final _playRequestedController = StreamController<void>.broadcast();
  final _seekRequestedController = StreamController<int>.broadcast();
  final _audioDuckingController = StreamController<bool>.broadcast();

  _YtmAudioServiceHandler? _handler;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerException>? _errorSub;
  StreamSubscription<void>? _skipNextSub;
  StreamSubscription<void>? _skipPrevSub;
  StreamSubscription<void>? _pauseRequestedSub;
  StreamSubscription<void>? _playRequestedSub;
  StreamSubscription<int>? _seekRequestedSub;
  StreamSubscription<bool>? _audioDuckingSub;

  /// ハンドラー生成前に設定された外部処理の切り替え（生成時に反映する）。
  bool _remotePlayHandledExternally = false;
  int _externalSyncGeneration = 0;

  int _expectedDurationMs = 0;
  int _durationMs = 0;

  /// See [AudioBackendState.rawDurationMs]. Stays 0 until a source that can be
  /// judged has finished loading.
  int _rawDurationMs = 0;
  bool _tracksRawDuration = false;
  int _positionMs = 0;
  double _playbackSpeed = 1.0;
  int _loadGeneration = 0;

  /// Sources to try in turn when the loaded one fails during playback.
  List<NativePlaybackSource> _runtimeFallbacks = [];
  YtmTrack? _fallbackTrack;
  Map<String, String> _fallbackHeaders = const {};
  bool _loadIsLive = false;
  bool _suppressingErrorsForFallback = false;
  bool _disposed = false;
  bool _completedEmittedForTrack = false;

  /// Bumped by [play], [pause] and [stop] through this backend, so an
  /// eager play prepared by [setAudioSource] can tell that a newer intent
  /// arrived while the handler was still being created (when the handler's
  /// own intent counter does not exist yet).
  int _playIntentCounter = 0;

  /// Load generation currently handing a source to the engine, or -1.
  int _loadInFlightGeneration = -1;

  /// Load generation whose eager play was actually issued, or -1. A
  /// completion reported during a load before this point belongs to the
  /// previous source and is held back; after it, the new source is the
  /// one playing and its completion is genuine even if the load future
  /// has not settled yet (a very short track).
  int _eagerPlayIssuedGeneration = -1;

  /// Load generation for which the player has left the previous
  /// track's [ProcessingState.completed], or -1. Auto-advance loads
  /// the next track from completed; until the platform load moves the
  /// player out of it, a completed state still belongs to the
  /// previous track and must not be attributed to the new one (#263).
  int _leftCompletedGeneration = -1;

  /// Eager-playback kick state for the current load (#263): ready
  /// rate re-assertion plus one bounded watchdog restart when the
  /// position stays at the start after ready. Intent snapshots let a
  /// later pause, stop or OS-side interruption win over the kicks,
  /// while a later play (the controller's post-load `play()`) does
  /// not cancel them.
  final _eagerKickTracker = EagerPlaybackKickTracker();
  Timer? _eagerWatchdogTimer;
  int _eagerKickBackendIntent = -1;
  int _eagerKickHandlerIntent = -1;
  Stopwatch? _eagerKickStopwatch;

  /// Whether the newest intent issued through this backend is play.
  bool _playIntentIsPlay = false;

  bool get _completedIsStaleDuringLoad => isStaleCompletionDuringLoad(
    loadInFlight: _loadInFlightGeneration == _loadGeneration,
    eagerPlayIssued: _eagerPlayIssuedGeneration == _loadGeneration,
    leftPreviousCompleted: _leftCompletedGeneration == _loadGeneration,
  );

  /// Snapshots whether the player is already out of completed at the
  /// start of load [generation]; the state listener marks it later
  /// when the platform load moves the player out of completed.
  void _snapshotLeftCompleted(int generation) {
    final processing = _handler?.player.processingState;
    if (processing != null && processing != ProcessingState.completed) {
      _leftCompletedGeneration = generation;
    } else if (_leftCompletedGeneration != generation) {
      // Completed (or no handler): no proof yet for this generation.
      // Never erase proof the state listener already recorded for it:
      // a track resumed near its end can complete during the fallback
      // load itself, before play is issued (#263).
      _leftCompletedGeneration = -1;
    }
  }

  Future<_YtmAudioServiceHandler> _ensureHandler() async {
    final existing = _handler;
    if (existing != null) {
      return existing;
    }

    _sharedHandlerFuture ??= _initSharedHandler();
    final handler = await _sharedHandlerFuture!;
    if (_disposed) {
      return handler;
    }
    _handler = handler;
    handler.remotePlayHandledExternally = _remotePlayHandledExternally;
    _bindHandlerStreams(handler);
    return handler;
  }

  static Future<_YtmAudioServiceHandler> _initSharedHandler() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());
    } catch (_) {
      // シミュレータ等でセッション構成が省略された場合も再生継続を試みる
    }

    return AudioService.init(
      builder: () => _YtmAudioServiceHandler(),
      config: buildNativeAudioServiceConfig(),
    );
  }

  void _bindHandlerStreams(_YtmAudioServiceHandler handler) {
    handler.onExternalSeek = _cancelEagerKick;
    _playerStateSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _errorSub?.cancel();
    _skipNextSub?.cancel();
    _skipPrevSub?.cancel();

    _playerStateSub = handler.player.playerStateStream.listen((state) {
      if (_disposed) return;
      final processing = state.processingState;
      if (processing == ProcessingState.ready && state.playing) {
        _maybeEagerReadyKick(handler);
      } else {
        _missingMedia.resetMeasurement();
      }
      if (processing != ProcessingState.completed &&
          _loadInFlightGeneration == _loadGeneration) {
        _leftCompletedGeneration = _loadGeneration;
      }
      // A completion during a load whose eager play has not been issued
      // yet is the previous source finishing, not the new one (#263).
      final staleCompleted =
          processing == ProcessingState.completed &&
          _completedIsStaleDuringLoad;
      final status = switch (processing) {
        ProcessingState.idle => PlayerPlaybackStatus.idle,
        ProcessingState.loading ||
        ProcessingState.buffering => PlayerPlaybackStatus.loading,
        ProcessingState.completed =>
          staleCompleted
              ? PlayerPlaybackStatus.loading
              : PlayerPlaybackStatus.completed,
        ProcessingState.ready =>
          state.playing
              ? PlayerPlaybackStatus.playing
              : PlayerPlaybackStatus.paused,
      };
      if (!_stateController.isClosed) {
        _stateController.add(
          AudioBackendState(
            status: status,
            durationMs: _durationMs,
            rawDurationMs: _rawDurationMs,
          ),
        );
      }
      if (processing == ProcessingState.completed && !staleCompleted) {
        if (!_completedEmittedForTrack && !_completedController.isClosed) {
          _completedEmittedForTrack = true;
          _completedController.add(null);
        }
      } else if (processing != ProcessingState.completed) {
        // Only leaving completed re-arms completion reporting. A stale
        // completed re-emitted for the next load generation must not
        // reset it, or the previous track's completion would be
        // emitted again as the new track's (#263).
        _completedEmittedForTrack = false;
      }
    });

    _positionSub = handler.player.positionStream.listen((pos) {
      if (_disposed) return;
      _positionMs = pos.inMilliseconds;
      _eagerKickTracker.onPosition(_positionMs);
      if (_reportMissingMedia(handler)) return;
      if (!_positionController.isClosed) {
        _positionController.add(_positionMs);
      }
    });

    _bufferedTracker.bind(handler.player.bufferedPositionStream);

    _durationSub = handler.player.durationStream.listen((dur) {
      if (_disposed || dur == null) return;
      _durationMs = reconcileDurationMs(
        expectedMs: _expectedDurationMs,
        reportedMs: dur.inMilliseconds,
      );
      if (_tracksRawDuration) _rawDurationMs = dur.inMilliseconds;
      final processing = handler.player.processingState;
      // 再生終了・停止中に曲の長さが通知し直されても、状態を「読み込み中」に
      // 書き換えない（終了後の自動再生の判定を狂わせないため）。
      final status = switch (processing) {
        ProcessingState.ready =>
          handler.player.playing
              ? PlayerPlaybackStatus.playing
              : PlayerPlaybackStatus.paused,
        ProcessingState.completed =>
          _completedIsStaleDuringLoad
              ? PlayerPlaybackStatus.loading
              : PlayerPlaybackStatus.completed,
        ProcessingState.idle => PlayerPlaybackStatus.idle,
        ProcessingState.loading ||
        ProcessingState.buffering => PlayerPlaybackStatus.loading,
      };
      if (!_stateController.isClosed) {
        _stateController.add(
          AudioBackendState(
            status: status,
            durationMs: _durationMs,
            rawDurationMs: _rawDurationMs,
          ),
        );
      }
    });

    _errorSub = handler.player.errorStream.listen((err) {
      if (_disposed || _stateController.isClosed) return;
      if (_suppressingErrorsForFallback) return;
      final fallbackTrack = _fallbackTrack;
      // The fallback starts playing by itself, so a source that is only being
      // prepared behind the video reports its error instead.
      if (_runtimeFallbacks.isNotEmpty &&
          fallbackTrack != null &&
          !handler.externalPlaybackActive) {
        unawaited(
          _attemptRuntimeFallback(
            handler,
            generation: _loadGeneration,
            track: fallbackTrack,
            headers: _fallbackHeaders,
            originalError: err,
          ),
        );
        return;
      }
      _stateController.add(
        AudioBackendState(
          status: PlayerPlaybackStatus.error,
          durationMs: _durationMs,
          errorMessage: nativePlaybackErrorMessage(err),
        ),
      );
    });

    _skipNextSub = handler.skipNextStream.listen((_) {
      if (!_disposed && !_skipNextController.isClosed) {
        _skipNextController.add(null);
      }
    });

    _skipPrevSub = handler.skipPrevStream.listen((_) {
      if (!_disposed && !_skipPrevController.isClosed) {
        _skipPrevController.add(null);
      }
    });

    _pauseRequestedSub?.cancel();
    _pauseRequestedSub = handler.pauseRequestedStream.listen((_) {
      if (!_disposed && !_pauseRequestedController.isClosed) {
        _pauseRequestedController.add(null);
      }
    });

    _playRequestedSub?.cancel();
    _playRequestedSub = handler.playRequestedStream.listen((_) {
      if (!_disposed && !_playRequestedController.isClosed) {
        _playRequestedController.add(null);
      }
    });

    _seekRequestedSub?.cancel();
    _seekRequestedSub = handler.seekRequestedStream.listen((posMs) {
      if (!_disposed && !_seekRequestedController.isClosed) {
        _seekRequestedController.add(posMs);
      }
    });

    _audioDuckingSub?.cancel();
    _audioDuckingSub = handler.audioDuckingStream.listen((ducked) {
      if (!_disposed && !_audioDuckingController.isClosed) {
        _audioDuckingController.add(ducked);
      }
    });
  }

  /// Whether the play intent behind the armed eager kick still
  /// stands (#263): neither this backend nor the handler (OS media
  /// controls, becoming-noisy, interruptions) has seen a newer
  /// pause or stop since the eager play was issued. A newer play
  /// keeps the kick alive.
  bool _eagerKickIntentIsPlay(_YtmAudioServiceHandler handler) {
    final backendOk =
        _playIntentCounter == _eagerKickBackendIntent || _playIntentIsPlay;
    final handlerOk =
        handler.playIntent == _eagerKickHandlerIntent ||
        handler.playIntentIsPlay;
    return backendOk && handlerOk && !handler.externalPlaybackActive;
  }

  /// Fires the ready kick for the armed eager load, if due (#263),
  /// and schedules the position watchdog. Called on the ready
  /// transition and right after arming when the engine is already
  /// ready (a load that settled before the eager issuance signal).
  void _maybeEagerReadyKick(_YtmAudioServiceHandler handler) {
    if (_disposed) return;
    final generation = _eagerKickTracker.generation;
    if (generation != _loadGeneration) return;
    // A source that is still loading must not be kicked (#263): the engine
    // can look ready before it has any audio. The load itself calls this
    // again once it has settled.
    if (_loadInFlightGeneration == generation) return;
    final due = _eagerKickTracker.onReady(
      generation: generation,
      intentIsPlay: _eagerKickIntentIsPlay(handler),
      playing: handler.player.playing,
    );
    if (!due) return;
    DeviceLog.write(
      'audio',
      'eagerKick kind=ready pos=${handler.player.position.inMilliseconds} '
          'elapsedMs=${_eagerKickStopwatch?.elapsedMilliseconds ?? -1}',
    );
    handler.kickEagerRate(_playbackSpeed);
    _eagerWatchdogTimer?.cancel();
    _eagerWatchdogTimer = Timer(
      EagerPlaybackKickTracker.watchdogDelay,
      () => _runEagerWatchdog(handler, generation),
    );
  }

  /// Watchdog for a stuck eager start (#263): ready + playing for
  /// [EagerPlaybackKickTracker.watchdogDelay] without the position
  /// advancing gets one pause -> play restart, because a plain
  /// `play()` re-issue is a no-op in both just_audio layers while
  /// the playing flag is set.
  void _runEagerWatchdog(_YtmAudioServiceHandler handler, int generation) {
    if (_disposed || generation != _loadGeneration) return;
    final positionMs = handler.player.position.inMilliseconds;
    final due = _eagerKickTracker.onWatchdog(
      generation: generation,
      intentIsPlay: _eagerKickIntentIsPlay(handler),
      playing: handler.player.playing,
      ready: handler.player.processingState == ProcessingState.ready,
      positionMs: positionMs,
    );
    DeviceLog.write(
      'audio',
      'eagerWatchdog pos=$positionMs '
          'advanced=${_eagerKickTracker.positionAdvanced} kicked=$due '
          'elapsedMs=${_eagerKickStopwatch?.elapsedMilliseconds ?? -1}',
    );
    if (!due) return;
    unawaited(
      handler.kickEagerRestart(
        canContinue: () =>
            !_disposed &&
            generation == _loadGeneration &&
            shouldContinueEagerRestart(
              trackerCancelled: _eagerKickTracker.cancelled,
              intentIsPlay: _eagerKickIntentIsPlay(handler),
              processingState: handler.player.processingState,
            ),
      ),
    );
  }

  /// Cancels any pending eager kick (pause, stop, seek, dispose).
  void _cancelEagerKick() {
    _eagerWatchdogTimer?.cancel();
    _eagerWatchdogTimer = null;
    _eagerKickTracker.cancel();
    _missingMedia.resetMeasurement();
  }

  /// Watches the source that has just been loaded for missing segments. Only
  /// iOS goes on without them; ExoPlayer reports an error.
  void _watchMissingMedia(
    _YtmAudioServiceHandler handler,
    NativePlaybackSource loaded,
  ) {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    _missingMedia.start(
      generation: _loadGeneration,
      kind: loaded.kind,
      isLive: _loadIsLive,
      bufferedEndMs: handler.player.bufferedPosition.inMilliseconds,
    );
  }

  /// Reports media found missing at the current position (#221). The owner
  /// acquires the stream again from where the media ends.
  bool _reportMissingMedia(_YtmAudioServiceHandler handler) {
    _missingMedia.onBuffered(handler.player.bufferedPosition.inMilliseconds);
    final endMs = _missingMedia.onPosition(
      generation: _loadGeneration,
      positionMs: _positionMs,
      durationMs: _durationMs,
      readyAndPlaying:
          handler.player.playing &&
          handler.player.processingState == ProcessingState.ready,
      now: _missingMediaClock.elapsed,
    );
    if (endMs == null || _stateController.isClosed) return false;
    _stateController.add(
      AudioBackendState(
        status: PlayerPlaybackStatus.playing,
        durationMs: _durationMs,
        rawDurationMs: _rawDurationMs,
        missingMediaFromMs: endMs,
      ),
    );
    return true;
  }

  /// Wraps [url] in a playlist, or returns null to play it directly.
  Future<NativePlaybackSource?> _package(
    String url, {
    required Map<String, String> headers,
    required CancelToken cancelToken,
  }) async {
    final stopwatch = Stopwatch()..start();
    try {
      final playlist = await _packager.package(
        url,
        headers: headers,
        cancelToken: cancelToken,
      );
      DeviceLog.write(
        'audio',
        'packaged elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return NativePlaybackSource.packaged(url, engineUrl: playlist);
    } on FragmentedPlaylistException catch (err) {
      DeviceLog.write(
        'audio',
        'packaging skipped reason=${err.reason.name} '
            'elapsedMs=${stopwatch.elapsedMilliseconds}',
      );
      return null;
    }
  }

  void _cancelPackaging() {
    _packagingToken?.cancel();
    _packagingToken = null;
  }

  void _resetRawDuration() {
    _tracksRawDuration = false;
    _rawDurationMs = 0;
  }

  void _trackRawDuration(NativePlaybackSource loaded, int? reportedMs) {
    _tracksRawDuration =
        loaded.kind == NativeAudioSourceKind.http &&
        reportsLoadedFragments(loaded.url);
    _rawDurationMs = _tracksRawDuration ? reportedMs ?? 0 : 0;
  }

  @override
  Stream<AudioBackendState> get stateStream => _stateController.stream;

  @override
  Stream<int> get positionMsStream => _positionController.stream;

  @override
  Stream<int> get bufferedPositionMsStream => _bufferedTracker.stream;

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  Stream<void> get skipToNextRequestedStream => _skipNextController.stream;

  @override
  Stream<void> get skipToPreviousRequestedStream => _skipPrevController.stream;

  @override
  Stream<void> get pauseRequestedStream => _pauseRequestedController.stream;

  @override
  Stream<void> get playRequestedStream => _playRequestedController.stream;

  @override
  Stream<int> get seekRequestedStream => _seekRequestedController.stream;

  @override
  Stream<bool> get audioDuckingStream => _audioDuckingController.stream;

  @override
  bool get isAudioInterruptionActive => _handler?.inSystemInterruption ?? false;

  @override
  void setRemotePlayHandledExternally(bool value) {
    _remotePlayHandledExternally = value;
    _handler?.remotePlayHandledExternally = value;
  }

  @override
  Future<void> syncExternalPlayback({
    required YtmTrack track,
    required PlayerPlaybackStatus status,
    required int positionMs,
    required int durationMs,
    required double speed,
    bool isLive = false,
  }) async {
    if (_disposed) return;
    final syncGen = ++_externalSyncGeneration;
    final handler = await _ensureHandler();
    if (_disposed || syncGen != _externalSyncGeneration) return;
    handler.syncExternalPlayback(
      track: track,
      status: status,
      positionMs: positionMs,
      durationMs: durationMs,
      speed: speed,
      isLive: isLive,
    );
  }

  @override
  void clearExternalPlayback() {
    _externalSyncGeneration++;
    _handler?.clearExternalPlayback();
  }

  @override
  void cancelPendingInterruptionResume() {
    _handler?.cancelPendingInterruptionResume();
  }

  @override
  int get currentPositionMs =>
      _handler?.player.position.inMilliseconds ?? _positionMs;

  @override
  int get currentBufferedPositionMs => _bufferedTracker.currentMs;

  @override
  Future<void> setAudioSource({
    required String url,
    required YtmTrack track,
    Map<String, String> headers = const {},
    int initialPositionMs = 0,
    String? fallbackUrl,
    bool isLive = false,
    bool keepExternalPlayback = false,
    bool eagerPlay = false,
  }) async {
    if (_disposed) return;
    final generation = ++_loadGeneration;
    _loadInFlightGeneration = generation;
    _eagerWatchdogTimer?.cancel();
    _eagerWatchdogTimer = null;
    _missingMedia.stop();
    _cancelPackaging();
    _eagerPlayIssuedGeneration = -1;
    _snapshotLeftCompleted(generation);
    // Snapshot the play intent at entry (#263): a pause, skip, stop or
    // becoming-noisy that lands before the eager play is issued must win
    // over it. The backend counter covers intents issued before the
    // handler exists; the handler counter covers OS-side pauses and
    // interruption handling that bypass this backend.
    final eagerBackendIntent = _playIntentCounter;
    var eagerHandlerIntent = _handler?.playIntent;
    if (!keepExternalPlayback) _externalSyncGeneration++;
    // 完了発行済みフラグはここでは戻さない。音源が実際に差し替わり
    // 処理状態が completed を離れた時点で戻す（差し替え前の pause で
    // 前曲の完了が再発行されても二重に流さないため）。
    final effectiveFallbackUrl =
        fallbackUrl != null && fallbackUrl.isNotEmpty && fallbackUrl != url
        ? fallbackUrl
        : null;
    final shouldPackage = shouldPackageNativeAudioSource(url, isLive: isLive);
    final packagingToken = shouldPackage ? CancelToken() : null;
    _packagingToken = packagingToken;
    // Filled in once it is known which source was loaded.
    _runtimeFallbacks = [];
    _fallbackTrack = track;
    _fallbackHeaders = Map<String, String>.unmodifiable(headers);
    _loadIsLive = isLive;
    // Errors stay suppressed until the whole load settles (#263): an
    // error event raised while the fallback source is loading must not
    // be processed a second time when the fallback then succeeds.
    _suppressingErrorsForFallback =
        shouldPackage || effectiveFallbackUrl != null;

    _expectedDurationMs = (track.durationSeconds ?? 0) * 1000;
    _durationMs = _expectedDurationMs;
    _resetRawDuration();
    _bufferedTracker.beginLoad(isLive: isLive);
    _positionMs = initialPositionMs;
    if (!_stateController.isClosed) {
      _stateController.add(
        AudioBackendState(
          status: PlayerPlaybackStatus.loading,
          durationMs: _durationMs,
        ),
      );
    }

    final loadStopwatch = Stopwatch()..start();
    int? eagerIssuedMs;
    try {
      // Inside the try so a handler-creation failure still clears the
      // in-flight and error-suppression flags in the finally below.
      final handler = await _ensureHandler();
      if (_disposed || generation != _loadGeneration) return;
      eagerHandlerIntent ??= handler.playIntent;
      // The previous track may have completed while the handler was
      // being created; re-snapshot before the load starts (#263).
      _snapshotLeftCompleted(generation);
      bool canContinue() => !_disposed && generation == _loadGeneration;
      final loaded = await loadWithEagerPlay<NativePlaybackSource>(
        eagerPlay: eagerPlay && !keepExternalPlayback && !isLive,
        canEagerPlay: () =>
            !_disposed &&
            generation == _loadGeneration &&
            _playIntentCounter == eagerBackendIntent &&
            handler.playIntent == eagerHandlerIntent,
        issueEagerPlay: () {
          // Apply the chosen speed before the first audio, not only
          // after the load settles.
          if ((handler.player.speed - _playbackSpeed).abs() > 0.001) {
            unawaited(
              handler.player.setSpeed(_playbackSpeed).catchError((Object _) {}),
            );
          }
          eagerHandlerIntent = handler.issueEagerPlay(
            expectedIntent: eagerHandlerIntent,
          );
          _eagerPlayIssuedGeneration = generation;
          eagerIssuedMs = loadStopwatch.elapsedMilliseconds;
          // Arm the ready/watchdog kicks for this generation (#263).
          // A fallback re-issuance re-arms and resets the budget.
          _eagerWatchdogTimer?.cancel();
          _eagerKickTracker.arm(
            generation: generation,
            initialPositionMs: initialPositionMs,
          );
          _eagerKickBackendIntent = _playIntentCounter;
          _eagerKickHandlerIntent = handler.playIntent;
          _eagerKickStopwatch = loadStopwatch;
          if (handler.player.processingState == ProcessingState.ready &&
              handler.player.playing) {
            _maybeEagerReadyKick(handler);
          }
        },
        onSourceIssued: () {
          if (generation == _loadGeneration) {
            _bufferedTracker.armLoad();
          }
        },
        load: (onSourceIssued) => loadNativeAudioSourceWithFallback(
          url: url,
          fallbackUrl: effectiveFallbackUrl,
          package: packagingToken == null
              ? null
              : () => _package(
                  url,
                  headers: headers,
                  cancelToken: packagingToken,
                ),
          canFallback: canContinue,
          onFallback: () {
            // The failed source may already be playing eagerly; the
            // fallback load pauses it, resets buffered progress and
            // re-arms (and re-issues eager play) at its own issuance.
            // Error suppression deliberately stays on until this whole
            // setAudioSource settles.
            if (generation == _loadGeneration) {
              // The failed source's eager kicks must not fire against
              // the fallback load; its own issuance re-arms them
              // (#263 audit).
              _cancelEagerKick();
              _bufferedTracker.beginLoad(isLive: isLive);
              // Until the fallback issuance re-issues eager play, a
              // completion belongs to the failed source, not the new one.
              _eagerPlayIssuedGeneration = -1;
              _snapshotLeftCompleted(generation);
            }
          },
          load: (source) => handler.loadTrack(
            source: source,
            canContinue: canContinue,
            track: track,
            headers: headers,
            initialPositionMs: initialPositionMs,
            isLive: isLive,
            keepExternalPlayback: keepExternalPlayback,
            onSourceIssued: onSourceIssued,
          ),
        ),
      );
      if (_disposed || generation != _loadGeneration) return;
      _runtimeFallbacks = remainingNativeFallbacks(
        loaded: loaded,
        url: url,
        fallbackUrl: effectiveFallbackUrl,
      );
      await _applySpeedIfNeeded(handler);
      if (_disposed || generation != _loadGeneration) return;
      _bufferedTracker.markLoaded(handler.player.bufferedPosition);
      _watchMissingMedia(handler, loaded);
      final reportedDurMs = handler.player.duration?.inMilliseconds;
      _durationMs = reconcileDurationMs(
        expectedMs: _expectedDurationMs,
        reportedMs: reportedDurMs ?? 0,
      );
      if (!isLive) _trackRawDuration(loaded, reportedDurMs);
      final processing = handler.player.processingState;
      final completedDuringLoad = isCompletedDuringLoad(
        processing: processing,
        playIssuedForGeneration: _eagerPlayIssuedGeneration == generation,
        leftPreviousCompleted: _leftCompletedGeneration == generation,
      );
      DeviceLog.write(
        'audio',
        'loaded expected=$_expectedDurationMs reported=$reportedDurMs '
            'reconciled=$_durationMs '
            '${describeNativeAudioSourceForLog(loaded.url, kind: loaded.kind)} '
            'loadMs=${loadStopwatch.elapsedMilliseconds} '
            'eagerIssuedMs=${eagerIssuedMs ?? -1} '
            'pos=${handler.player.position.inMilliseconds} '
            'playing=${handler.player.playing} '
            'proc=${processing.name}',
      );
      if (shouldEmitCompletionDuringLoad(
        completedDuringLoad: completedDuringLoad,
        alreadyEmittedForTrack: _completedEmittedForTrack,
      )) {
        // A very short track finished before the load settled (#263).
        // Report completion, not playing: player.playing stays true
        // after completion and would otherwise misreport the state and
        // swallow the auto-advance. Skipped when the state stream
        // already emitted this track's completion during the load.
        _completedEmittedForTrack = true;
        if (!_completedController.isClosed) {
          _completedController.add(null);
        }
      }
      if (!_stateController.isClosed) {
        _stateController.add(
          AudioBackendState(
            status: completedDuringLoad
                ? PlayerPlaybackStatus.completed
                : handler.player.playing
                ? PlayerPlaybackStatus.playing
                : PlayerPlaybackStatus.paused,
            durationMs: _durationMs,
            rawDurationMs: _rawDurationMs,
          ),
        );
      }
    } catch (err) {
      if (_disposed || generation != _loadGeneration) return;
      if (!_stateController.isClosed) {
        _stateController.add(
          AudioBackendState(
            status: PlayerPlaybackStatus.error,
            durationMs: _durationMs,
            errorMessage: nativePlaybackErrorMessage(err),
          ),
        );
      }
    } finally {
      if (generation == _loadGeneration) {
        _suppressingErrorsForFallback = false;
        if (_loadInFlightGeneration == generation) {
          _loadInFlightGeneration = -1;
        }
      }
    }
    // Held back while the load was in flight.
    final handler = _handler;
    if (handler != null &&
        handler.player.playing &&
        handler.player.processingState == ProcessingState.ready) {
      _maybeEagerReadyKick(handler);
    }
  }

  Future<void> _attemptRuntimeFallback(
    _YtmAudioServiceHandler handler, {
    required int generation,
    required YtmTrack track,
    required Map<String, String> headers,
    required PlayerException originalError,
  }) async {
    if (_disposed || generation != _loadGeneration) return;
    // The failed source's eager kick tracker and watchdog must not
    // fire against the fallback load or its play() below; the
    // fallback issues play itself and arms no kicks (#263 audit).
    _cancelEagerKick();
    _missingMedia.stop();
    final resumeMs = _positionMs;
    _resetRawDuration();
    _loadInFlightGeneration = generation;
    _eagerPlayIssuedGeneration = -1;
    _snapshotLeftCompleted(generation);
    _suppressingErrorsForFallback = true;
    _bufferedTracker.beginLoad(isLive: _loadIsLive);
    try {
      if (!_stateController.isClosed) {
        _stateController.add(
          AudioBackendState(
            status: PlayerPlaybackStatus.loading,
            durationMs: _durationMs,
          ),
        );
      }
      final loadStopwatch = Stopwatch()..start();
      bool canContinue() => !_disposed && generation == _loadGeneration;
      late NativePlaybackSource loaded;
      while (true) {
        loaded = _runtimeFallbacks.removeAt(0);
        try {
          await handler.loadTrack(
            source: loaded,
            canContinue: canContinue,
            track: track,
            headers: headers,
            initialPositionMs: resumeMs,
            isLive: _loadIsLive,
            onSourceIssued: () {
              if (generation == _loadGeneration) {
                _bufferedTracker.armLoad();
              }
            },
          );
          break;
        } catch (_) {
          if (!canContinue() || _runtimeFallbacks.isEmpty) rethrow;
          _bufferedTracker.beginLoad(isLive: _loadIsLive);
        }
      }
      if (_disposed || generation != _loadGeneration) return;
      // Play is about to be issued for this generation (#263): from
      // here a completion is the resumed track finishing, not a stale
      // one. Without this mark every completion in the play window
      // below was treated as stale and swallowed, and the end state
      // misreported playing because player.playing stays true after
      // completion.
      //
      // A pause before or during the fallback load wins: the source then
      // stays loaded and paused.
      if (handler.playIntentIsPlay) {
        _eagerPlayIssuedGeneration = generation;
        _snapshotLeftCompleted(generation);
        await handler.play();
      }
      if (_disposed || generation != _loadGeneration) return;
      await _applySpeedIfNeeded(handler);
      if (_disposed || generation != _loadGeneration) return;
      _bufferedTracker.markLoaded(handler.player.bufferedPosition);
      _watchMissingMedia(handler, loaded);
      final reportedDurMs = handler.player.duration?.inMilliseconds;
      _durationMs = reconcileDurationMs(
        expectedMs: _expectedDurationMs,
        reportedMs: reportedDurMs ?? 0,
      );
      if (!_loadIsLive) _trackRawDuration(loaded, reportedDurMs);
      DeviceLog.write(
        'audio',
        'loaded expected=$_expectedDurationMs reported=$reportedDurMs '
            'reconciled=$_durationMs '
            '${describeNativeAudioSourceForLog(loaded.url, kind: loaded.kind)} '
            'loadMs=${loadStopwatch.elapsedMilliseconds} '
            'playing=${handler.player.playing} '
            'proc=${handler.player.processingState.name}',
      );
      final completedDuringLoad = isCompletedDuringLoad(
        processing: handler.player.processingState,
        playIssuedForGeneration: _eagerPlayIssuedGeneration == generation,
        leftPreviousCompleted: _leftCompletedGeneration == generation,
      );
      if (shouldEmitCompletionDuringLoad(
        completedDuringLoad: completedDuringLoad,
        alreadyEmittedForTrack: _completedEmittedForTrack,
      )) {
        // The resumed track finished inside the fallback play window
        // (#263): report completion once, not playing.
        _completedEmittedForTrack = true;
        if (!_completedController.isClosed) {
          _completedController.add(null);
        }
      }
      if (!_stateController.isClosed) {
        _stateController.add(
          AudioBackendState(
            status: completedDuringLoad
                ? PlayerPlaybackStatus.completed
                : handler.player.playing
                ? PlayerPlaybackStatus.playing
                : PlayerPlaybackStatus.paused,
            durationMs: _durationMs,
            rawDurationMs: _rawDurationMs,
          ),
        );
      }
    } catch (_) {
      if (_disposed ||
          generation != _loadGeneration ||
          _stateController.isClosed) {
        return;
      }
      _stateController.add(
        AudioBackendState(
          status: PlayerPlaybackStatus.error,
          durationMs: _durationMs,
          errorMessage: nativePlaybackErrorMessage(originalError),
        ),
      );
    } finally {
      if (generation == _loadGeneration) {
        _suppressingErrorsForFallback = false;
        if (_loadInFlightGeneration == generation) {
          _loadInFlightGeneration = -1;
        }
      }
    }
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    _playIntentCounter++;
    _playIntentIsPlay = true;
    final handler = await _ensureHandler();
    // アプリ内からの再生。OS からの再生要求の外部処理には影響されない。
    await handler.playFromBackend();
    if (_disposed) return;
    await _applySpeedIfNeeded(handler);
    // An eager play may already be playing while the caller was still
    // suppressing backend events during the load, so the playing state
    // was dropped and this play() is a no-op in the engine that emits
    // nothing (#263). Re-emit the current state so the caller can
    // reconcile loading -> playing instead of staying stuck.
    if (!_disposed &&
        handler.player.playing &&
        handler.player.processingState == ProcessingState.ready &&
        !_stateController.isClosed) {
      _stateController.add(
        AudioBackendState(
          status: PlayerPlaybackStatus.playing,
          durationMs: _durationMs,
          rawDurationMs: _rawDurationMs,
        ),
      );
    }
  }

  @override
  Future<void> pause() async {
    if (_disposed) return;
    // Recorded even without a handler, so it wins over a pending eager
    // play whose load is still creating the handler (#263).
    _playIntentCounter++;
    _playIntentIsPlay = false;
    _cancelEagerKick();
    final handler = _handler;
    if (handler != null) {
      await handler.pauseFromBackend();
    }
  }

  @override
  Future<void> seek(int positionMs) async {
    if (_disposed) return;
    // A seek changes the expected position; the stuck-start
    // watchdog must not restart playback against it (#263).
    _cancelEagerKick();
    final handler = _handler;
    if (handler != null) {
      await handler.seekFromBackend(
        Duration(milliseconds: positionMs < 0 ? 0 : positionMs),
      );
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    final handler = _handler;
    if (handler != null) {
      await handler.setUserVolume(volume);
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (_disposed || speed.isNaN || speed.isInfinite) return;
    _playbackSpeed = speed.clamp(0.5, 2.0).toDouble();
    final handler = _handler;
    if (handler != null) {
      await handler.player.setSpeed(_playbackSpeed);
    }
  }

  Future<void> _applySpeedIfNeeded(_YtmAudioServiceHandler handler) async {
    if ((handler.player.speed - _playbackSpeed).abs() > 0.001) {
      await handler.player.setSpeed(_playbackSpeed);
    }
  }

  @override
  Future<void> stop() async {
    if (_disposed) return;
    _playIntentCounter++;
    _playIntentIsPlay = false;
    _cancelEagerKick();
    _loadGeneration++;
    _loadInFlightGeneration = -1;
    _eagerPlayIssuedGeneration = -1;
    _externalSyncGeneration++;
    _missingMedia.stop();
    _cancelPackaging();
    _runtimeFallbacks = [];
    _fallbackTrack = null;
    _fallbackHeaders = const {};
    _suppressingErrorsForFallback = false;
    _resetRawDuration();
    _bufferedTracker.reset();
    final handler = _handler;
    if (handler != null) {
      await handler.stop();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _playIntentCounter++;
    _playIntentIsPlay = false;
    _cancelEagerKick();
    _loadGeneration++;
    _loadInFlightGeneration = -1;
    _eagerPlayIssuedGeneration = -1;
    _missingMedia.stop();
    _cancelPackaging();
    _runtimeFallbacks = [];
    _fallbackTrack = null;
    _fallbackHeaders = const {};
    _suppressingErrorsForFallback = false;
    // The handler is shared: drop our external-seek hook so a seek
    // after dispose cannot call into this backend, unless a newer
    // backend has already replaced it.
    final handler = _handler;
    if (handler != null && handler.onExternalSeek == _cancelEagerKick) {
      handler.onExternalSeek = null;
    }
    await _playerStateSub?.cancel();
    await _positionSub?.cancel();
    await _durationSub?.cancel();
    await _errorSub?.cancel();
    await _skipNextSub?.cancel();
    await _skipPrevSub?.cancel();
    await _pauseRequestedSub?.cancel();
    await _playRequestedSub?.cancel();
    await _seekRequestedSub?.cancel();
    await _audioDuckingSub?.cancel();
    await _bufferedTracker.dispose();
    await _stateController.close();
    await _positionController.close();
    await _completedController.close();
    await _skipNextController.close();
    await _skipPrevController.close();
    await _pauseRequestedController.close();
    await _playRequestedController.close();
    await _seekRequestedController.close();
    await _audioDuckingController.close();
  }
}

class _YtmAudioServiceHandler extends BaseAudioHandler with SeekHandler {
  _YtmAudioServiceHandler() {
    player.playbackEventStream.listen((event) {
      if (!_externalPlaybackActive) {
        playbackState.add(_transformEvent(event));
      }
    });
    player.durationStream.listen((duration) {
      if (_externalPlaybackActive) return;
      final current = mediaItem.value;
      // ライブ配信は長さを持たない（ロック画面に長さを出さない）。
      if (current != null && duration != null && !_isLive) {
        final reconciledMs = reconcileDurationMs(
          expectedMs: _expectedDurationMs,
          reportedMs: duration.inMilliseconds,
        );
        if (reconciledMs > 0) {
          final reconciledDur = Duration(milliseconds: reconciledMs);
          if (current.duration != reconciledDur) {
            mediaItem.add(current.copyWith(duration: reconciledDur));
          }
        }
      }
    });
    _bindAudioSessionEvents();
  }

  // Darwin (iOS 16+) passes User-Agent natively via AVURLAssetHTTPUserAgentKey,
  // avoiding just_audio's loopback proxy bug where gzipped .m3u8 responses keep
  // `Content-Encoding: gzip` after HttpClient decompression and trigger -1015.
  final AudioPlayer player = AudioPlayer(
    useProxyForRequestHeaders: false,
    audioLoadConfiguration: buildNativeAudioLoadConfiguration(),
  );
  final _skipNextController = StreamController<void>.broadcast();
  final _skipPrevController = StreamController<void>.broadcast();
  final _pauseRequestedController = StreamController<void>.broadcast();
  final _playRequestedController = StreamController<void>.broadcast();
  final _seekRequestedController = StreamController<int>.broadcast();
  final _audioDuckingController = StreamController<bool>.broadcast();
  int _expectedDurationMs = 0;

  /// 読み込み中の音源がライブ配信か（長さなし・シーク不可）。
  bool _isLive = false;

  /// OS からの再生要求を自分で再生せず [playRequestedStream] へ流すか。
  bool remotePlayHandledExternally = false;
  bool _externalPlaybackActive = false;
  bool _externalPlaying = false;
  final _interruption = AudioInterruptionTracker();
  String? _lastExternalMediaKey;

  /// Media item of a source prepared behind the video, shown once the video
  /// gives up the media session.
  MediaItem? _deferredMediaItem;

  bool get externalPlaybackActive => _externalPlaybackActive;
  double _userVolume = 0.85;

  /// Bumped by play and pause, so a late play never overrides a newer pause.
  int _playIntent = 0;

  /// Current play intent, snapshotted by an eager load (#263).
  int get playIntent => _playIntent;

  /// Whether the newest intent seen by this handler is play (#263).
  /// OS pauses, becoming-noisy and interruptions clear it, so an
  /// eager kick armed before them cannot restart playback.
  bool _playIntentIsPlay = false;
  bool get playIntentIsPlay => _playIntentIsPlay;

  /// ExoPlayer requests and handles audio focus for video by itself. Its
  /// request makes `audio_session` report a focus loss, which must not be
  /// mistaken for an interruption of the video that caused it.
  bool get _videoHandlesAudioFocus =>
      _externalPlaybackActive &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  bool get inSystemInterruption => _interruption.isActive;
  Stream<void> get skipNextStream => _skipNextController.stream;
  Stream<void> get skipPrevStream => _skipPrevController.stream;
  Stream<void> get pauseRequestedStream => _pauseRequestedController.stream;
  Stream<void> get playRequestedStream => _playRequestedController.stream;
  Stream<int> get seekRequestedStream => _seekRequestedController.stream;
  Stream<bool> get audioDuckingStream => _audioDuckingController.stream;

  void syncExternalPlayback({
    required YtmTrack track,
    required PlayerPlaybackStatus status,
    required int positionMs,
    required int durationMs,
    required double speed,
    bool isLive = false,
  }) {
    // Buffering keeps the previous play/pause state, as just_audio does, so
    // Android does not drop its foreground service on every rebuffer.
    _externalPlaying = status == PlayerPlaybackStatus.loading
        ? (!_externalPlaybackActive || _externalPlaying)
        : status == PlayerPlaybackStatus.playing;
    _externalPlaybackActive = true;
    _interruption.updateExternal(playing: _externalPlaying);
    _isLive = isLive;

    final safePosMs = positionMs < 0 ? 0 : positionMs;
    final safeDurMs = isLive ? 0 : (durationMs > 0 ? durationMs : 0);
    final mediaKey =
        '${track.videoId}|${track.title}|${track.artist}|${track.album}|'
        '${track.artworkUrl}|$safeDurMs|$isLive';
    if (_lastExternalMediaKey != mediaKey) {
      _lastExternalMediaKey = mediaKey;
      mediaItem.add(
        MediaItem(
          id: track.videoId.isEmpty ? track.title : track.videoId,
          title: track.title,
          artist: track.artist,
          album: track.album,
          duration: !isLive && safeDurMs > 0
              ? Duration(milliseconds: safeDurMs)
              : null,
          artUri: track.artworkUrl != null
              ? Uri.tryParse(track.artworkUrl!)
              : null,
        ),
      );
    }

    final processingState = switch (status) {
      PlayerPlaybackStatus.idle => AudioProcessingState.idle,
      PlayerPlaybackStatus.loading => AudioProcessingState.buffering,
      PlayerPlaybackStatus.playing ||
      PlayerPlaybackStatus.paused => AudioProcessingState.ready,
      PlayerPlaybackStatus.completed => AudioProcessingState.completed,
      PlayerPlaybackStatus.error => AudioProcessingState.error,
    };
    final pos = Duration(milliseconds: safePosMs);
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (_externalPlaying) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: isLive
            ? const <MediaAction>{}
            : const {
                MediaAction.seek,
                MediaAction.seekForward,
                MediaAction.seekBackward,
              },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: _externalPlaying,
        updatePosition: pos,
        bufferedPosition: pos,
        speed: speed.isFinite && speed > 0 ? speed : 1.0,
      ),
    );
  }

  void clearExternalPlayback() {
    if (_externalPlaybackActive) _interruption.reset();
    _externalPlaybackActive = false;
    _externalPlaying = false;
    _lastExternalMediaKey = null;
    final deferred = _deferredMediaItem;
    _deferredMediaItem = null;
    if (deferred != null) mediaItem.add(deferred);
  }

  void cancelPendingInterruptionResume() => _interruption.cancelResume();

  Future<void> _bindAudioSessionEvents() async {
    try {
      final session = await AudioSession.instance;
      session.interruptionEventStream.listen((event) async {
        if (_videoHandlesAudioFocus) return;
        if (event.begin) {
          switch (event.type) {
            case AudioInterruptionType.duck:
              if (_externalPlaybackActive) {
                if (!_audioDuckingController.isClosed) {
                  _audioDuckingController.add(true);
                }
              } else {
                await player.setVolume((_userVolume * 0.35).clamp(0.0, 1.0));
              }
            // iOS reports every interruption as unknown when it begins.
            case AudioInterruptionType.pause:
            case AudioInterruptionType.unknown:
              _interruption.begin(
                wasPlaying: _externalPlaybackActive
                    ? _interruption.wasExternalPlaying
                    : player.playing,
              );
              await _pauseAndNotify();
          }
        } else {
          switch (event.type) {
            case AudioInterruptionType.duck:
              if (_externalPlaybackActive) {
                if (!_audioDuckingController.isClosed) {
                  _audioDuckingController.add(false);
                }
              } else {
                await player.setVolume(_userVolume);
              }
            case AudioInterruptionType.pause:
              if (_interruption.end(mayResume: true)) {
                await play();
              }
            case AudioInterruptionType.unknown:
              _interruption.end(mayResume: false);
          }
        }
      });

      session.becomingNoisyEventStream.listen((_) async {
        await pause();
      });
    } catch (_) {
      // 無視
    }
  }

  /// Hands [source] to the engine. Skipping, stopping or disposing makes
  /// [canContinue] false, and nothing is handed over any more; a pause does
  /// not, so the source is then loaded paused.
  Future<void> loadTrack({
    required NativePlaybackSource source,
    required bool Function() canContinue,
    required YtmTrack track,
    required Map<String, String> headers,
    required int initialPositionMs,
    bool isLive = false,
    bool keepExternalPlayback = false,
    void Function()? onSourceIssued,
  }) async {
    if (!canContinue()) return;
    _deferredMediaItem = null;
    if (!keepExternalPlayback) clearExternalPlayback();
    _isLive = isLive;
    _expectedDurationMs = isLive ? 0 : (track.durationSeconds ?? 0) * 1000;
    final item = MediaItem(
      id: track.videoId.isEmpty ? source.url : track.videoId,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: !isLive && track.durationSeconds != null
          ? Duration(seconds: track.durationSeconds!)
          : null,
      artUri: track.artworkUrl != null ? Uri.tryParse(track.artworkUrl!) : null,
    );
    if (_externalPlaybackActive) {
      _deferredMediaItem = item;
    } else {
      mediaItem.add(item);
    }

    // 曲終了（ProcessingState.completed）後も just_audio の player.playing は
    // true のまま残る。playing == true のまま setAudioSource を呼ぶと iOS の
    // AVPlayer が再生開始せず、直後の player.play() も空振りするため必ず先に
    // 一時停止しておく。
    if (player.playing) {
      await player.pause();
      if (!canContinue()) return;
    }

    // Decided for every source, so that no load inherits the previous one's
    // setting, and in effect before the engine gets the source (#263).
    final waits = waitsToMinimizeStalling(source.kind, isLive: isLive);
    if (waits != null) {
      try {
        await player.setAutomaticallyWaitsToMinimizeStalling(waits);
      } catch (_) {
        // The source still plays, only not with the best start.
      }
      if (!canContinue()) return;
    }

    final audioSource = source.kind == NativeAudioSourceKind.packaged
        ? HlsAudioSource(
            Uri.parse(source.engineUrl),
            headers: headers.isEmpty ? null : headers,
          )
        : buildNativeAudioSource(source.engineUrl, headers: headers);
    // Signal issuance only once the platform load has actually been
    // dispatched (#263): setAudioSource suspends across several awaits
    // before the platform load call, so signalling synchronously here
    // would let the eager play (and its speed change) and the buffered
    // tracker arm overtake the load, briefly resuming the previous
    // track or passing its buffered values. The gate fires on the
    // first player-state transition that proves dispatch, or when the
    // load settles. The load future itself is still awaited here,
    // keeping preload completion, fallback and error handling as
    // before.
    final before = player.processingState;
    final loadFuture = player.setAudioSource(
      audioSource,
      initialPosition: initialPositionMs > 0
          ? Duration(milliseconds: initialPositionMs)
          : null,
    );
    if (onSourceIssued != null) {
      await signalSourceIssued(
        playerStateStream: player.playerStateStream,
        before: before,
        loadFuture: loadFuture.then((_) {}),
        onSourceIssued: onSourceIssued,
      );
    }
    await loadFuture;
    await player.setVolume(_userVolume);
  }

  Future<void> setUserVolume(double volume) async {
    _userVolume = volume.clamp(0.0, 1.0);
    await player.setVolume(_userVolume);
  }

  /// Called when an OS media-control seek reaches this handler, so
  /// the backend can cancel pending eager kicks exactly like an
  /// in-app seek (#263 audit). Backend-initiated seeks go through
  /// [seekFromBackend] and cancel in the backend itself.
  void Function()? onExternalSeek;

  /// 自分では再生せず、要求を流すだけにする（所有者が再生し直す）。
  @override
  Future<void> play() async {
    if (remotePlayHandledExternally) {
      if (!_playRequestedController.isClosed) {
        _playRequestedController.add(null);
      }
      return;
    }
    await playFromBackend();
  }

  /// Issues the eager play intent for a source that has just been handed
  /// to the engine (#263), without waiting for its load to settle.
  ///
  /// Goes through the same intent mechanism as [playFromBackend]: it
  /// cancels any pending interruption resume and bumps the intent, so a
  /// pause issued afterwards wins. If [expectedIntent] no longer matches,
  /// a newer play or pause already superseded this load and nothing is
  /// issued. Callers gate this on the platform load actually being
  /// dispatched (see [signalSourceIssued]), so the play request can
  /// never overtake the load and resume the previous track;
  /// audio-session activation runs alongside and the caller's regular
  /// [playFromBackend] after the load re-asserts both. Returns the intent
  /// to snapshot for a possible fallback issuance.
  int issueEagerPlay({required int? expectedIntent}) {
    if (expectedIntent != null && expectedIntent != _playIntent) {
      return _playIntent;
    }
    final intent = ++_playIntent;
    _playIntentIsPlay = true;
    _interruption.cancelResume();
    unawaited(() async {
      try {
        final session = await AudioSession.instance;
        await session.setActive(true);
      } catch (_) {}
    }());
    if (intent != _playIntent) return _playIntent;
    unawaited(
      player.play().catchError((Object _) {
        // Playback errors are reported through errorStream.
      }),
    );
    return intent;
  }

  /// アプリ内からの再生。OS のメディア操作ではないため外部処理の判定を通さない。
  Future<void> playFromBackend() async {
    final intent = ++_playIntent;
    _playIntentIsPlay = true;
    _interruption.cancelResume();
    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (_) {}
    // A pause meanwhile wins.
    if (intent != _playIntent) return;
    // just_audio の player.play() は再生終了・一時停止まで Future が完了しないため、
    // 呼び出し元（playTrack / skipToNext / togglePlayPause）を曲中ブロックしない。
    unawaited(
      player.play().catchError((Object _) {
        // 再生エラーは errorStream 経由で通知される
      }),
    );
  }

  @override
  Future<void> pause() async {
    _interruption.end(mayResume: false);
    _interruption.cancelResume();
    await _pauseAndNotify();
  }

  Future<void> _pauseAndNotify() async {
    if (!_pauseRequestedController.isClosed) {
      _pauseRequestedController.add(null);
    }
    if (!_externalPlaybackActive) {
      _playIntent++;
      _playIntentIsPlay = false;
      await player.pause();
    }
  }

  /// バックエンド内部からの一時停止。OS のメディア操作ではないため通知しない。
  Future<void> pauseFromBackend() {
    _playIntent++;
    _playIntentIsPlay = false;
    _interruption.cancelResume();
    return player.pause();
  }

  /// Re-asserts the playback rate for an eager start that reached
  /// ready (#263). A plain `player.play()` re-issue is a no-op while
  /// just_audio's playing flag is set (both the Dart layer and the
  /// Darwin plugin return early), but `setSpeed` always reaches the
  /// native player and sets `AVPlayer.rate` again. If the playing
  /// flag was lost (for example an interruption), play is issued
  /// for real instead.
  void kickEagerRate(double speed) {
    unawaited(player.setSpeed(speed).catchError((Object _) {}));
    if (!player.playing) {
      unawaited(
        player.play().catchError((Object _) {
          // Playback errors are reported through errorStream.
        }),
      );
    }
  }

  /// One pause -> play restart for an eager start whose position
  /// stayed at the beginning after ready (#263). Bypasses the
  /// intent counters on purpose: the backend has already checked
  /// that the play intent still stands, and [canContinue] re-checks
  /// it after the pause so a pause or skip landing in between wins
  /// and playback is not restarted against it.
  Future<void> kickEagerRestart({required bool Function() canContinue}) async {
    try {
      await player.pause();
    } catch (_) {
      // A failed pause must not strand the restart (or surface as an
      // unhandled error): fall through to the same checks and still
      // re-issue play while the intent stands (#263 audit).
    }
    // The track may have completed, gone idle, or been paused or
    // skipped while the pause landed; canContinue re-checks the
    // generation, the intent and the processing state (ready or
    // buffering restart, terminal/idle/loading do not).
    if (!canContinue()) return;
    unawaited(
      player.play().catchError((Object _) {
        // Playback errors are reported through errorStream.
      }),
    );
  }

  @override
  Future<void> seek(Duration position) async {
    if (_externalPlaybackActive) {
      if (!_seekRequestedController.isClosed) {
        _seekRequestedController.add(position.inMilliseconds);
      }
      return;
    }
    // An OS seek changes the expected position like an in-app seek:
    // pending eager kicks must not restart playback against it
    // (#263 audit).
    onExternalSeek?.call();
    await seekFromBackend(position);
  }

  /// Seek from inside the app. Never forwarded to the external (video) owner.
  Future<void> seekFromBackend(Duration position) async {
    final stopwatch = Stopwatch()..start();
    await player.seek(position);
    // 実機 A/B で 50% / 90% シークの着地点誤差を記録できるよう、
    // 着地後の位置を目標との差と合わせて 1 行残す。
    final landedMs = player.position.inMilliseconds;
    DeviceLog.write(
      'audio',
      'seek landed target=${position.inMilliseconds} '
          'position=$landedMs diff=${landedMs - position.inMilliseconds} '
          'elapsedMs=${stopwatch.elapsedMilliseconds}',
    );
  }

  @override
  Future<void> stop() async {
    _playIntent++;
    _playIntentIsPlay = false;
    _interruption.cancelResume();
    final wasExternal = _externalPlaybackActive;
    clearExternalPlayback();
    _interruption.reset();
    if (wasExternal) playbackState.add(_transformEvent(player.playbackEvent));
    await player.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() async {
    _skipNextController.add(null);
  }

  @override
  Future<void> skipToPrevious() async {
    _skipPrevController.add(null);
  }

  PlaybackState _transformEvent(PlaybackEvent event) {
    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        if (player.playing) MediaControl.pause else MediaControl.play,
        MediaControl.skipToNext,
      ],
      // ライブ配信ではシーク操作を出さない。
      systemActions: _isLive
          ? const <MediaAction>{}
          : const {
              MediaAction.seek,
              MediaAction.seekForward,
              MediaAction.seekBackward,
            },
      androidCompactActionIndices: const [0, 1, 2],
      processingState: const {
        ProcessingState.idle: AudioProcessingState.idle,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[player.processingState]!,
      playing: player.playing,
      updatePosition: player.position,
      bufferedPosition: player.bufferedPosition,
      speed: player.speed,
      queueIndex: event.currentIndex,
    );
  }
}
