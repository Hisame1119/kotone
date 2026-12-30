import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:xml/xml.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/native_audio_source_kind.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';

void main() {
  test('buildNativeAudioSource uses HlsAudioSource with headers for HLS playlists', () {
    const hlsUrl =
        'https://manifest.googlevideo.com/api/manifest/hls_playlist/itag/234/playlist/index.m3u8';
    final source = buildNativeAudioSource(
      hlsUrl,
      headers: const {'User-Agent': YtmInnerTubeClient.visionOsUserAgent},
    );

    expect(source, isA<HlsAudioSource>());
    expect(source.uri.toString(), hlsUrl);
    expect(source.headers?['User-Agent'], YtmInnerTubeClient.visionOsUserAgent);
  });

  test('buildNativeAudioSource enables Darwin precise timing for HTTP progressive MP4 fallback', () {
    const mp4Url =
        'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140&mime=audio%2Fmp4';
    final source = buildNativeAudioSource(
      mp4Url,
      headers: const {'User-Agent': YtmInnerTubeClient.visionOsUserAgent},
    );

    expect(source, isA<ProgressiveAudioSource>());
    final progressive = source as ProgressiveAudioSource;
    expect(
      progressive.options?.darwinAssetOptions?.preferPreciseDurationAndTiming,
      isTrue,
    );
    expect(
      progressive.headers?['User-Agent'],
      YtmInnerTubeClient.visionOsUserAgent,
    );
  });

  test(
    'buildNativeAudioSource preserves local asset URIs without remote headers',
    () {
      final assetSource = buildNativeAudioSource(
        'asset:///assets/audio/demo.mp3',
      );
      expect(assetSource, isA<UriAudioSource>());
      expect(assetSource.headers, isNull);
      if (assetSource is ProgressiveAudioSource) {
        expect(assetSource.options, isNull);
      }
    },
  );

  test('buildNativeAudioSource enables Darwin precise timing for downloaded local files', () {
    // ダウンロード済み曲（断片化 MP4 を保存した .m4a）でも、シークバーが
    // 実音声の長さと同期するようストリーミングと同じ precise timing を付ける。
    final fileSource = buildNativeAudioSource('file:///tmp/demo.m4a');
    expect(fileSource, isA<ProgressiveAudioSource>());
    expect(fileSource.headers, isNull);
    final progressive = fileSource as ProgressiveAudioSource;
    expect(
      progressive.options?.darwinAssetOptions?.preferPreciseDurationAndTiming,
      isTrue,
    );
  });

  group('precise timing 検証用切り替え（段階A2）', () {
    bool? preciseOf(UriAudioSource source) => (source as ProgressiveAudioSource)
        .options
        ?.darwinAssetOptions
        ?.preferPreciseDurationAndTiming;

    test('既定値は現行どおり有効', () {
      // ビルド時定義を渡さない通常ビルド・テストでは現行維持になる。
      expect(iosLocalPreciseTimingEnabled, isTrue);
      expect(
        preciseOf(
          buildNativeAudioSource(
            'file:///tmp/demo.m4a',
            platform: TargetPlatform.iOS,
          ),
        ),
        isTrue,
      );
    });

    test('切り替えは iOS のローカルファイル再生だけに効く', () {
      expect(
        preciseOf(
          buildNativeAudioSource(
            'file:///tmp/demo.m4a',
            platform: TargetPlatform.iOS,
            iosLocalPreciseTiming: false,
          ),
        ),
        isFalse,
      );
      expect(
        preciseOf(
          buildNativeAudioSource(
            'file:///tmp/demo.m4a',
            platform: TargetPlatform.iOS,
            iosLocalPreciseTiming: true,
          ),
        ),
        isTrue,
      );
    });

    test('HTTP ストリーミングは切り替えの影響を受けない', () {
      for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
        expect(
          preciseOf(
            buildNativeAudioSource(
              'https://example.com/videoplayback?itag=140',
              platform: platform,
              iosLocalPreciseTiming: false,
            ),
          ),
          isTrue,
        );
      }
    });

    test('Android のローカルファイルは切り替えの影響を受けない', () {
      expect(
        preciseOf(
          buildNativeAudioSource(
            'file:///tmp/demo.m4a',
            platform: TargetPlatform.android,
            iosLocalPreciseTiming: false,
          ),
        ),
        isTrue,
      );
    });

    test('マニフェストは切り替えにかかわらず従来経路のまま', () {
      final source = buildNativeAudioSource(
        'https://example.com/playlist/index.m3u8',
        platform: TargetPlatform.iOS,
        iosLocalPreciseTiming: false,
      );
      expect(source, isA<HlsAudioSource>());
    });

    test('診断ログ用の種別表示は URL を含まず種別と有無だけを出す', () {
      expect(
        describeNativeAudioSourceForLog(
          'file:///tmp/private-name.m4a',
          platform: TargetPlatform.iOS,
          iosLocalPreciseTiming: false,
        ),
        'kind=local precise=false',
      );
      expect(
        describeNativeAudioSourceForLog(
          'https://example.com/videoplayback?token=dummy',
          platform: TargetPlatform.iOS,
          iosLocalPreciseTiming: false,
        ),
        'kind=http precise=true',
      );
      expect(
        describeNativeAudioSourceForLog(
          'file:///tmp/demo.m4a',
          platform: TargetPlatform.android,
          iosLocalPreciseTiming: false,
        ),
        'kind=local precise=true',
      );
      expect(
        describeNativeAudioSourceForLog(
          'https://example.com/playlist/index.m3u8',
          platform: TargetPlatform.iOS,
          iosLocalPreciseTiming: false,
        ),
        'kind=manifest precise=na',
      );
    });

    test('DASH マニフェストも切り替えにかかわらず従来経路のまま', () {
      final source = buildNativeAudioSource(
        'https://example.com/manifest.mpd',
        platform: TargetPlatform.iOS,
        iosLocalPreciseTiming: false,
      );
      expect(source, isA<DashAudioSource>());
      expect(
        describeNativeAudioSourceForLog(
          'https://example.com/manifest.mpd',
          platform: TargetPlatform.iOS,
          iosLocalPreciseTiming: false,
        ),
        'kind=manifest precise=na',
      );
    });

    test('主音源の読み込み失敗時は実際に読み込んだフォールバック音源を返す', () async {
      // オフライン再生では主音源がローカル、フォールバックがストリーム
      // URL になり得る。読み込み完了ログの種別が主音源側のまま残ると、
      // 実際は HTTP 再生なのに kind=local と記録されて A/B 記録が汚れる。
      final attempts = <String>[];
      var fallbackNotified = false;
      final loaded = await loadNativeAudioSourceWithFallback(
        url: 'file:///tmp/demo.m4a',
        fallbackUrl: 'https://example.com/videoplayback?itag=140',
        load: (source) async {
          attempts.add(source.url);
          if (source.kind == NativeAudioSourceKind.local) {
            throw StateError('local load failed');
          }
        },
        onFallback: () => fallbackNotified = true,
      );

      expect(attempts, [
        'file:///tmp/demo.m4a',
        'https://example.com/videoplayback?itag=140',
      ]);
      expect(fallbackNotified, isTrue);
      expect(loaded.url, 'https://example.com/videoplayback?itag=140');
      expect(
        describeNativeAudioSourceForLog(
          loaded.url,
          kind: loaded.kind,
          platform: TargetPlatform.iOS,
          iosLocalPreciseTiming: false,
        ),
        'kind=http precise=true',
      );
    });

    test('主音源が読めた場合とフォールバック不可の場合は読み直さない', () async {
      final attempts = <String>[];
      final loaded = await loadNativeAudioSourceWithFallback(
        url: 'file:///tmp/demo.m4a',
        fallbackUrl: 'https://example.com/videoplayback?itag=140',
        load: (source) async => attempts.add(source.url),
      );
      expect(attempts, ['file:///tmp/demo.m4a']);
      expect(loaded.url, 'file:///tmp/demo.m4a');

      attempts.clear();
      await expectLater(
        loadNativeAudioSourceWithFallback(
          url: 'file:///tmp/demo.m4a',
          fallbackUrl: 'https://example.com/videoplayback?itag=140',
          canFallback: () => false,
          load: (source) async {
            attempts.add(source.url);
            throw StateError('local load failed');
          },
        ),
        throwsStateError,
      );
      expect(attempts, ['file:///tmp/demo.m4a']);
    });
  });

  test('only progressive HTTP on iOS reports loaded fragments', () {
    bool reports(
      String url, {
      TargetPlatform platform = TargetPlatform.iOS,
      bool iosHttpPreciseTiming = true,
    }) => reportsLoadedFragments(
      url,
      platform: platform,
      iosHttpPreciseTiming: iosHttpPreciseTiming,
    );
    expect(reports('https://example.com/videoplayback?id=x'), isTrue);
    expect(
      reports(
        'https://example.com/videoplayback?id=x',
        iosHttpPreciseTiming: false,
      ),
      isFalse,
    );
    expect(reports('https://example.com/index.m3u8'), isFalse);
    expect(reports('file:///tmp/a.m4a'), isFalse);
    expect(
      reports(
        'https://example.com/videoplayback',
        platform: TargetPlatform.android,
      ),
      isFalse,
    );
  });

  group('iOS HTTP precise timing A/B switch and native load config (#229)', () {
    bool? preciseOf(UriAudioSource source) => (source as ProgressiveAudioSource)
        .options
        ?.darwinAssetOptions
        ?.preferPreciseDurationAndTiming;

    test('iosHttpPreciseTimingEnabled defaults to true to protect #221', () {
      expect(iosHttpPreciseTimingEnabled, isTrue);
      expect(
        preciseOf(
          buildNativeAudioSource(
            'https://example.com/videoplayback?itag=141',
            platform: TargetPlatform.iOS,
          ),
        ),
        isTrue,
      );
    });

    test(
      'disabling iosHttpPreciseTiming affects only iOS progressive HTTP',
      () {
        expect(
          preciseOf(
            buildNativeAudioSource(
              'https://example.com/videoplayback?itag=141',
              platform: TargetPlatform.iOS,
              iosHttpPreciseTiming: false,
            ),
          ),
          isFalse,
        );
        expect(
          describeNativeAudioSourceForLog(
            'https://example.com/videoplayback?itag=141',
            platform: TargetPlatform.iOS,
            iosHttpPreciseTiming: false,
          ),
          'kind=http precise=false',
        );
        // Local files and Android remain unaffected.
        expect(
          preciseOf(
            buildNativeAudioSource(
              'file:///tmp/demo.m4a',
              platform: TargetPlatform.iOS,
              iosHttpPreciseTiming: false,
            ),
          ),
          isTrue,
        );
        expect(
          preciseOf(
            buildNativeAudioSource(
              'https://example.com/videoplayback?itag=141',
              platform: TargetPlatform.android,
              iosHttpPreciseTiming: false,
            ),
          ),
          isTrue,
        );
      },
    );

    test('buildNativeAudioLoadConfiguration configures Android and Darwin', () {
      final config = buildNativeAudioLoadConfiguration();
      final android = config.androidLoadControl!;
      expect(android.minBufferDuration, const Duration(minutes: 10));
      expect(android.maxBufferDuration, const Duration(minutes: 10));
      expect(
        android.bufferForPlaybackDuration,
        const Duration(milliseconds: 500),
      );
      expect(
        android.bufferForPlaybackAfterRebufferDuration,
        const Duration(milliseconds: 1500),
      );
      expect(android.prioritizeTimeOverSizeThresholds, isTrue);

      final darwin = config.darwinLoadControl!;
      // Each source sets its own (#263). just_audio does not pass on a chosen
      // true to a new native player, so it has to start with it.
      expect(darwin.automaticallyWaitsToMinimizeStalling, isTrue);
      // Long enough to load a whole song, so the buffered bar fills.
      expect(
        darwin.preferredForwardBufferDuration,
        const Duration(minutes: 10),
      );
    });
  });

  group('playlist packaging and stall waiting (#263)', () {
    const http = 'https://example.com/videoplayback?itag=141';

    test('packages only progressive HTTP songs on iOS', () {
      bool packages(
        String url, {
        bool isLive = false,
        TargetPlatform platform = TargetPlatform.iOS,
      }) => shouldPackageNativeAudioSource(
        url,
        isLive: isLive,
        platform: platform,
      );
      expect(packages(http), isTrue);
      expect(packages(http, isLive: true), isFalse);
      expect(packages(http, platform: TargetPlatform.android), isFalse);
      expect(packages('https://example.com/index.m3u8'), isFalse);
      expect(packages('file:///tmp/a.m4a'), isFalse);
    });

    test('waits for stalls only with segmented songs on iOS', () {
      bool? waits(
        NativeAudioSourceKind kind, {
        bool isLive = false,
        TargetPlatform platform = TargetPlatform.iOS,
      }) => waitsToMinimizeStalling(kind, isLive: isLive, platform: platform);
      for (final kind in NativeAudioSourceKind.values) {
        final segmented =
            kind == NativeAudioSourceKind.packaged ||
            kind == NativeAudioSourceKind.manifest;
        expect(waits(kind), segmented, reason: kind.name);
        expect(waits(kind, isLive: true), isFalse, reason: kind.name);
        expect(waits(kind, platform: TargetPlatform.android), isNull);
      }
    });

    test('tries the playlist, the same URL, then the fallback', () async {
      const packaged = NativePlaybackSource.packaged(
        http,
        engineUrl: 'data:playlist',
      );
      const fallback = 'https://example.com/fallback';
      for (final failures in [0, 1, 2]) {
        final attempts = <String>[];
        final loaded = await loadNativeAudioSourceWithFallback(
          url: http,
          fallbackUrl: fallback,
          package: () async => packaged,
          load: (source) async {
            attempts.add('${source.kind.name} ${source.url}');
            if (attempts.length <= failures) throw StateError('failed');
          },
        );
        final all = ['packaged $http', 'http $http', 'http $fallback'];
        expect(attempts, all.sublist(0, failures + 1));
        expect(
          remainingNativeFallbacks(
            loaded: loaded,
            url: http,
            fallbackUrl: fallback,
          ).map((s) => 'http ${s.url}'),
          all.sublist(failures + 1),
        );
      }
    });

    test('the completion log names the packaged source', () {
      expect(
        describeNativeAudioSourceForLog(
          http,
          kind: NativeAudioSourceKind.packaged,
          platform: TargetPlatform.iOS,
        ),
        'kind=packaged precise=na',
      );
    });

    test('engine messages lose every URI but keep the rest', () {
      String? shown(String message) =>
          nativePlaybackErrorMessage(PlayerException(7, message, 0)).detail;
      expect(
        shown('Cannot open https://r1.example.com/v?sig=SECRET (403)'),
        'Cannot open (403)',
      );
      final onlyUri = nativePlaybackErrorMessage(
        PlayerException(7, 'data:application/x;base64,U0VDUkVU', 0),
      );
      expect(onlyUri.kind, AppMessageKind.nativePlaybackErrorCode);
      expect(onlyUri.code, 7);
    });
  });

  group('loadWithEagerPlay (#263)', () {
    test('issues play at source issuance, before the load completes', () async {
      final events = <String>[];
      final gate = Completer<void>();
      final load = loadWithEagerPlay<String>(
        eagerPlay: true,
        canEagerPlay: () => true,
        issueEagerPlay: () => events.add('play'),
        onSourceIssued: () => events.add('issued'),
        load: (onSourceIssued) async {
          events.add('load-start');
          onSourceIssued();
          await gate.future;
          events.add('load-done');
          return 'url';
        },
      );
      // Play was issued while the load future is still pending.
      expect(events, ['load-start', 'issued', 'play']);
      gate.complete();
      expect(await load, 'url');
      expect(events, ['load-start', 'issued', 'play', 'load-done']);
    });

    test('a pause before issuance wins and no play is issued', () async {
      var intent = 0;
      final snapshot = intent;
      var plays = 0;
      final gate = Completer<void>();
      final load = loadWithEagerPlay<void>(
        eagerPlay: true,
        canEagerPlay: () => intent == snapshot,
        issueEagerPlay: () => plays++,
        load: (onSourceIssued) async {
          // Pause lands while the source is still being prepared.
          intent++;
          onSourceIssued();
          await gate.future;
        },
      );
      expect(plays, 0);
      gate.complete();
      await load;
      expect(plays, 0);
    });

    test('fallback issuance re-checks intent and re-issues play', () async {
      var intent = 0;
      var snapshot = intent;
      final plays = <int>[];
      var armed = 0;
      await loadWithEagerPlay<void>(
        eagerPlay: true,
        canEagerPlay: () => intent == snapshot,
        issueEagerPlay: () {
          plays.add(intent);
          // Issuing play bumps the intent; the snapshot follows it so a
          // fallback issuance is not blocked by its own first play.
          snapshot = ++intent;
        },
        onSourceIssued: () => armed++,
        load: (onSourceIssued) async {
          onSourceIssued(); // primary source
          onSourceIssued(); // fallback source after primary failed
        },
      );
      expect(armed, 2);
      expect(plays, [0, 1]);

      // A pause between the primary failure and the fallback issuance
      // blocks the fallback play too.
      plays.clear();
      await loadWithEagerPlay<void>(
        eagerPlay: true,
        canEagerPlay: () => intent == snapshot,
        issueEagerPlay: () {
          plays.add(intent);
          snapshot = ++intent;
        },
        load: (onSourceIssued) async {
          onSourceIssued();
          intent++; // user pause during fallback load
          onSourceIssued();
        },
      );
      expect(plays, [2]);
    });

    test('stale completion during load is held back until eager play', () {
      // Previous source finishing before the new source is issued.
      expect(
        isStaleCompletionDuringLoad(
          loadInFlight: true,
          eagerPlayIssued: false,
          leftPreviousCompleted: true,
        ),
        isTrue,
      );
      // Auto-advance: eager play issued but the player has not left
      // the previous track's completed state yet, so a completed
      // state is still the previous track, not the new one.
      expect(
        isStaleCompletionDuringLoad(
          loadInFlight: true,
          eagerPlayIssued: true,
          leftPreviousCompleted: false,
        ),
        isTrue,
      );
      // New source finishing after eager play and after leaving the
      // previous completed state: genuine, even mid-load.
      expect(
        isStaleCompletionDuringLoad(
          loadInFlight: true,
          eagerPlayIssued: true,
          leftPreviousCompleted: true,
        ),
        isFalse,
      );
      expect(
        isStaleCompletionDuringLoad(
          loadInFlight: false,
          eagerPlayIssued: false,
          leftPreviousCompleted: false,
        ),
        isFalse,
      );
      expect(
        isStaleCompletionDuringLoad(
          loadInFlight: false,
          eagerPlayIssued: true,
          leftPreviousCompleted: false,
        ),
        isFalse,
      );
    });

    test('source issuance waits for platform load dispatch, not the '
        'setAudioSource call (#263)', () async {
      // Realistic async lifecycle: setAudioSource suspends across
      // awaits before the platform load is dispatched, so no
      // player-state transition happens at call time. Issuance
      // (eager play + buffered arm) must not fire until the
      // platform reports loading for the new source.
      final states = StreamController<PlayerState>.broadcast();
      final loadGate = Completer<void>();
      var issued = 0;
      final signalling = signalSourceIssued(
        playerStateStream: states.stream,
        before: ProcessingState.completed,
        loadFuture: loadGate.future,
        onSourceIssued: () => issued++,
      );
      await Future<void>.delayed(Duration.zero);
      expect(issued, 0);

      // The previous track's completed state re-emitted for the new
      // load generation does not prove dispatch.
      states.add(PlayerState(true, ProcessingState.completed));
      await Future<void>.delayed(Duration.zero);
      expect(issued, 0);

      // The platform load moves the player out of completed into
      // loading: dispatch is proven and issuance fires once.
      states.add(PlayerState(false, ProcessingState.loading));
      await signalling;
      expect(issued, 1);
      states.add(PlayerState(true, ProcessingState.ready));
      await Future<void>.delayed(Duration.zero);
      expect(issued, 1);
      loadGate.complete();
      await states.close();
    });

    test('source issuance fires on load settle without a transition, '
        'and never on load failure (#263)', () async {
      final states = StreamController<PlayerState>.broadcast();
      var issued = 0;

      // Previous state already buffering and no distinct transition:
      // a successful load settle still signals issuance.
      await signalSourceIssued(
        playerStateStream: states.stream,
        before: ProcessingState.buffering,
        loadFuture: Future<void>.value(),
        onSourceIssued: () => issued++,
      );
      expect(issued, 1);

      // A failed load never signals, so no eager play is issued for
      // a source that did not load (the fallback signals itself).
      final failed = Completer<void>();
      final signalling = signalSourceIssued(
        playerStateStream: states.stream,
        before: ProcessingState.ready,
        loadFuture: failed.future,
        onSourceIssued: () => issued++,
      );
      failed.completeError(StateError('load failed'));
      await signalling;
      expect(issued, 1);
      await states.close();
    });

    test('issuance transition table (#263)', () {
      bool issued(ProcessingState before, ProcessingState current) =>
          isSourceIssuedTransition(before: before, current: current);
      // Same state never proves dispatch (BehaviorSubject replay).
      for (final state in ProcessingState.values) {
        expect(issued(state, state), isFalse, reason: '$state');
      }
      expect(
        issued(ProcessingState.completed, ProcessingState.loading),
        isTrue,
      );
      expect(issued(ProcessingState.ready, ProcessingState.buffering), isTrue);
      expect(issued(ProcessingState.buffering, ProcessingState.ready), isTrue);
      // Buffering -> loading only happens when a new platform load
      // resets the player, so skipping away from a stalled track
      // proves dispatch (#263 follow-up).
      expect(
        issued(ProcessingState.buffering, ProcessingState.loading),
        isTrue,
      );
      // Loading -> buffering can still be the previous source
      // reaching ready with an empty buffer; it does not prove the
      // new load was dispatched.
      expect(
        issued(ProcessingState.loading, ProcessingState.buffering),
        isFalse,
      );
      expect(
        issued(ProcessingState.loading, ProcessingState.completed),
        isTrue,
      );
      // Completed from completed/ready is the previous track.
      expect(issued(ProcessingState.ready, ProcessingState.completed), isFalse);
      expect(issued(ProcessingState.ready, ProcessingState.idle), isFalse);
    });

    test('completion in the runtime-fallback play window belongs to the '
        'resumed track (#263)', () {
      // Runtime fallback marks play issued for the generation before
      // handler.play(); a completion inside that window (load still
      // in flight) is genuine and must be emitted once.
      expect(
        isCompletedDuringLoad(
          processing: ProcessingState.completed,
          playIssuedForGeneration: true,
          leftPreviousCompleted: true,
        ),
        isTrue,
      );
      expect(
        shouldEmitCompletionDuringLoad(
          completedDuringLoad: true,
          alreadyEmittedForTrack: false,
        ),
        isTrue,
      );
      // Before play is issued, or before leaving the previous
      // completed state, it is still the previous track.
      expect(
        isCompletedDuringLoad(
          processing: ProcessingState.completed,
          playIssuedForGeneration: false,
          leftPreviousCompleted: true,
        ),
        isFalse,
      );
      expect(
        isCompletedDuringLoad(
          processing: ProcessingState.completed,
          playIssuedForGeneration: true,
          leftPreviousCompleted: false,
        ),
        isFalse,
      );
      expect(
        isCompletedDuringLoad(
          processing: ProcessingState.ready,
          playIssuedForGeneration: true,
          leftPreviousCompleted: true,
        ),
        isFalse,
      );
    });

    test('completion during load is not emitted twice for one track', () {
      expect(
        shouldEmitCompletionDuringLoad(
          completedDuringLoad: true,
          alreadyEmittedForTrack: false,
        ),
        isTrue,
      );
      expect(
        shouldEmitCompletionDuringLoad(
          completedDuringLoad: true,
          alreadyEmittedForTrack: true,
        ),
        isFalse,
      );
      expect(
        shouldEmitCompletionDuringLoad(
          completedDuringLoad: false,
          alreadyEmittedForTrack: false,
        ),
        isFalse,
      );
    });

    test('eagerPlay false never issues play but still arms', () async {
      var plays = 0;
      var armed = 0;
      await loadWithEagerPlay<void>(
        eagerPlay: false,
        canEagerPlay: () => true,
        issueEagerPlay: () => plays++,
        onSourceIssued: () => armed++,
        load: (onSourceIssued) async => onSourceIssued(),
      );
      expect(plays, 0);
      expect(armed, 1);
    });
  });

  group('EagerPlaybackKickTracker (#263)', () {
    EagerPlaybackKickTracker armedTracker({
      int generation = 3,
      int initialPositionMs = 0,
    }) {
      final tracker = EagerPlaybackKickTracker()
        ..arm(generation: generation, initialPositionMs: initialPositionMs);
      return tracker;
    }

    test('ready kick fires once for the armed generation', () {
      final tracker = armedTracker();
      expect(
        tracker.onReady(generation: 3, intentIsPlay: true, playing: true),
        isTrue,
      );
      expect(
        tracker.onReady(generation: 3, intentIsPlay: true, playing: true),
        isFalse,
      );
    });

    test('ready kick is blocked by a pause intent or a stale generation', () {
      final tracker = armedTracker();
      expect(
        tracker.onReady(generation: 3, intentIsPlay: false, playing: true),
        isFalse,
      );
      expect(
        tracker.onReady(generation: 4, intentIsPlay: true, playing: true),
        isFalse,
      );
      expect(
        tracker.onReady(generation: 3, intentIsPlay: true, playing: false),
        isFalse,
      );
      // A later play intent can still take the kick for this load.
      expect(
        tracker.onReady(generation: 3, intentIsPlay: true, playing: true),
        isTrue,
      );
    });

    test('watchdog restarts once when the position stays at the start', () {
      final tracker = armedTracker();
      expect(
        tracker.onWatchdog(
          generation: 3,
          intentIsPlay: true,
          playing: true,
          ready: true,
          positionMs: 0,
        ),
        isFalse,
        reason: 'no watchdog before the ready kick',
      );
      tracker.onReady(generation: 3, intentIsPlay: true, playing: true);
      expect(
        tracker.onWatchdog(
          generation: 3,
          intentIsPlay: true,
          playing: true,
          ready: true,
          positionMs: 0,
        ),
        isTrue,
      );
      expect(tracker.watchdogKicks, 1);
      expect(
        tracker.onWatchdog(
          generation: 3,
          intentIsPlay: true,
          playing: true,
          ready: true,
          positionMs: 0,
        ),
        isFalse,
        reason: 'bounded to one restart per generation',
      );
    });

    test('watchdog does not fire once the position has advanced', () {
      final tracker = armedTracker(initialPositionMs: 60000);
      tracker.onReady(generation: 3, intentIsPlay: true, playing: true);
      tracker.onPosition(60250);
      expect(tracker.positionAdvanced, isTrue);
      expect(
        tracker.onWatchdog(
          generation: 3,
          intentIsPlay: true,
          playing: true,
          ready: true,
          positionMs: 60250,
        ),
        isFalse,
      );
    });

    test('position before ready does not disable the watchdog', () {
      final tracker = armedTracker();
      // Previous track position leaking around the load.
      tracker.onPosition(90000);
      expect(tracker.positionAdvanced, isFalse);
      tracker.onReady(generation: 3, intentIsPlay: true, playing: true);
      expect(
        tracker.onWatchdog(
          generation: 3,
          intentIsPlay: true,
          playing: true,
          ready: true,
          positionMs: 0,
        ),
        isTrue,
      );
    });

    test('cancel blocks ready and watchdog kicks', () {
      final tracker = armedTracker();
      tracker.cancel();
      expect(
        tracker.onReady(generation: 3, intentIsPlay: true, playing: true),
        isFalse,
      );

      final tracker2 = armedTracker();
      tracker2.onReady(generation: 3, intentIsPlay: true, playing: true);
      tracker2.cancel();
      expect(
        tracker2.onWatchdog(
          generation: 3,
          intentIsPlay: true,
          playing: true,
          ready: true,
          positionMs: 0,
        ),
        isFalse,
      );
    });

    test('watchdog is blocked by pause intent, buffering, or not playing', () {
      final tracker = armedTracker();
      tracker.onReady(generation: 3, intentIsPlay: true, playing: true);
      for (final args in [
        (intentIsPlay: false, playing: true, ready: true),
        (intentIsPlay: true, playing: false, ready: true),
        (intentIsPlay: true, playing: true, ready: false),
      ]) {
        expect(
          tracker.onWatchdog(
            generation: 3,
            intentIsPlay: args.intentIsPlay,
            playing: args.playing,
            ready: args.ready,
            positionMs: 0,
          ),
          isFalse,
        );
      }
      expect(tracker.watchdogKicks, 0);
    });

    test('watchdog restart continues from ready or buffering, not after '
        'cancel, completion or idle', () {
      final tracker = armedTracker();
      tracker.onReady(generation: 3, intentIsPlay: true, playing: true);
      expect(tracker.cancelled, isFalse);
      expect(
        shouldContinueEagerRestart(
          trackerCancelled: tracker.cancelled,
          intentIsPlay: true,
          processingState: ProcessingState.ready,
        ),
        isTrue,
      );
      // Seek/pause during the restart pause cancels the tracker.
      tracker.cancel();
      expect(tracker.cancelled, isTrue);
      expect(
        shouldContinueEagerRestart(
          trackerCancelled: tracker.cancelled,
          intentIsPlay: true,
          processingState: ProcessingState.ready,
        ),
        isFalse,
      );
      // Buffering during the pause must still restart: the pause
      // itself can push a ready source back into buffering, and
      // standing down would leave it paused for good (#263 audit).
      expect(
        shouldContinueEagerRestart(
          trackerCancelled: false,
          intentIsPlay: true,
          processingState: ProcessingState.buffering,
        ),
        isTrue,
      );
      // Terminal/idle states block it, and loading is a new source
      // (fallback or next track) that issues its own play.
      for (final state in [
        ProcessingState.completed,
        ProcessingState.loading,
        ProcessingState.idle,
      ]) {
        expect(
          shouldContinueEagerRestart(
            trackerCancelled: false,
            intentIsPlay: true,
            processingState: state,
          ),
          isFalse,
        );
      }
      // A flipped intent blocks it from ready and buffering alike.
      for (final state in [ProcessingState.ready, ProcessingState.buffering]) {
        expect(
          shouldContinueEagerRestart(
            trackerCancelled: false,
            intentIsPlay: false,
            processingState: state,
          ),
          isFalse,
        );
      }
    });

    test('re-arming for a fallback resets the kick budget', () {
      final tracker = armedTracker();
      tracker.onReady(generation: 3, intentIsPlay: true, playing: true);
      tracker.onWatchdog(
        generation: 3,
        intentIsPlay: true,
        playing: true,
        ready: true,
        positionMs: 0,
      );
      tracker.arm(generation: 3, initialPositionMs: 0);
      expect(
        tracker.onReady(generation: 3, intentIsPlay: true, playing: true),
        isTrue,
      );
      expect(
        tracker.onWatchdog(
          generation: 3,
          intentIsPlay: true,
          playing: true,
          ready: true,
          positionMs: 0,
        ),
        isTrue,
      );
    });
  });

  group('Android media notification icon (#329)', () {
    test('AudioServiceConfig sets monochrome Kotone notification icon', () {
      final config = buildNativeAudioServiceConfig();
      expect(config.androidNotificationIcon, 'drawable/ic_stat_kotone');
      expect(
        config.androidNotificationChannelId,
        'io.github.hisame1119.ytm_lyrics.audio',
      );
      expect(config.androidNotificationChannelName, 'Kotone');
      expect(config.androidNotificationOngoing, isTrue);
    });

    test('referenced Android vector drawable exists, is monochrome, and is protected by keep.xml', () {
      final iconRef = buildNativeAudioServiceConfig().androidNotificationIcon;
      final parts = iconRef.split('/');
      expect(parts, hasLength(2));
      final resType = parts[0];
      final resName = parts[1];
      expect(resType, 'drawable');

      final drawableFile = File(
        'android/app/src/main/res/$resType/$resName.xml',
      );
      expect(
        drawableFile.existsSync(),
        isTrue,
        reason: 'Missing Android notification icon at ${drawableFile.path}',
      );

      final doc = XmlDocument.parse(drawableFile.readAsStringSync());
      final vector = doc.rootElement;
      const androidNs = 'http://schemas.android.com/apk/res/android';
      const toolsNs = 'http://schemas.android.com/tools';
      expect(vector.localName, 'vector');
      expect(vector.getAttribute('width', namespaceUri: androidNs), '24dp');
      expect(vector.getAttribute('height', namespaceUri: androidNs), '24dp');
      expect(
        vector.getAttribute('viewportWidth', namespaceUri: androidNs),
        '24',
      );
      expect(
        vector.getAttribute('viewportHeight', namespaceUri: androidNs),
        '24',
      );
      expect(
        vector.findAllElements('rect'),
        isEmpty,
        reason: 'Notification small icon must not include an opaque background',
      );

      final paths = vector.findAllElements('path').toList();
      expect(paths, isNotEmpty);
      for (final path in paths) {
        final fill = path.getAttribute('fillColor', namespaceUri: androidNs);
        expect(
          fill?.toUpperCase(),
          anyOf('#FFFFFF', '#FFFFFFFF'),
          reason: 'Notification small icon must use white monochrome fill',
        );
        final pathData =
            path.getAttribute('pathData', namespaceUri: androidNs) ?? '';
        expect(pathData, isNotEmpty);
        expect(
          pathData,
          isNot(contains('M0,0')),
          reason: 'Notification small icon must not fill the full viewport',
        );
      }

      final keepFile = File('android/app/src/main/res/raw/keep.xml');
      expect(
        keepFile.existsSync(),
        isTrue,
        reason: 'Missing Android resource shrinker keep.xml',
      );
      final keepDoc = XmlDocument.parse(keepFile.readAsStringSync());
      final keepAttr = keepDoc.rootElement.getAttribute(
        'keep',
        namespaceUri: toolsNs,
      );
      expect(keepAttr, isNotNull);
      final keptEntries = keepAttr!
          .split(',')
          .map((entry) => entry.trim())
          .toSet();
      expect(keptEntries, contains('@$resType/$resName'));
    });
  });
}
