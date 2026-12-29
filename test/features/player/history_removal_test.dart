import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/history_removals.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/history_removed_ids_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_feedback_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';

YtmTrack _t(String id) =>
    YtmTrack(videoId: id, title: 'Song $id', artist: 'Artist');

class _Api implements YtmApiClient, YtmFeedbackApi {
  List<YtmTrack>? history = const [];
  Completer<List<YtmTrack>?>? historyGate;
  final List<String> removals = [];
  final Map<String, Completer<bool?>> removalGates = {};
  bool? removalResult = true;
  Object? removalError;

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => historyGate?.future ?? history;

  @override
  Future<bool?> removeFromPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    removals.add(videoId);
    final gate = removalGates[videoId];
    if (gate != null) return gate.future;
    final error = removalError;
    if (error != null) throw error;
    return removalResult;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Auth extends AuthController {
  _Auth(this.initial);
  final YtmAuthState initial;

  @override
  YtmAuthState build() => initial;

  void set(YtmAuthState next) => state = next;
}

YtmAuthState _signedIn(String sapisid) => YtmAuthState(
  credentials: YtmAuthCredentials(
    rawCookie: 'SAPISID=$sapisid',
    sapisid: sapisid,
    savedAt: DateTime.utc(2026),
  ),
);

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  final base = DateTime.utc(2026, 12, 29, 12);
  late _Api api;
  late _Auth auth;
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    api = _Api();
    now = base;
  });

  ProviderContainer start(YtmAuthState initial) {
    auth = _Auth(initial);
    final c = ProviderContainer(
      overrides: [
        onlineCheckerProvider.overrideWithValue(() async => true),
        ytmInnerTubeClientProvider.overrideWithValue(api),
        audioBackendProvider.overrideWithValue(MockAudioBackend()),
        authControllerProvider.overrideWith(() => auth),
      ],
    );
    addTearDown(c.dispose);
    c.read(playerControllerProvider.notifier).clock = () => now;
    return c;
  }

  PlayerController player(ProviderContainer c) =>
      c.read(playerControllerProvider.notifier);
  List<String> shown(ProviderContainer c) => [
    for (final t in c.read(playerControllerProvider).recentTracks) t.videoId,
  ];

  /// Plays songs on this device, oldest first.
  void play(ProviderContainer c, List<String> ids) {
    for (final id in ids) {
      player(c).recordExternalRecent(_t(id));
      now = now.add(const Duration(seconds: 1));
    }
  }

  group('signed out', () {
    test('removes without a request and stays gone after a restart', () async {
      final c = start(const YtmAuthState());
      await _flush();
      play(c, ['a', 'b', 'c']);
      expect(await player(c).removeFromHistory('b'), isTrue);
      expect(shown(c), ['c', 'a']);
      expect(api.removals, isEmpty);
      expect(c.read(historyRemovedIdsProvider), {'b'});
      await _flush();

      final again = start(const YtmAuthState());
      await _flush();
      again.read(playerControllerProvider);
      await _flush();
      expect(shown(again), ['c', 'a']);
    });
  });

  group('signed in', () {
    test('removes from both sources and hides old answers', () async {
      api.history = [_t('a'), _t('b'), _t('c')];
      final c = start(_signedIn('s1'));
      await _flush();
      expect(shown(c), ['a', 'b', 'c']);
      expect(await player(c).removeFromHistory('b'), isTrue);
      expect(api.removals, ['b']);
      expect(shown(c), ['a', 'c']);

      // The account keeps answering with the entry for some seconds.
      now = now.add(const Duration(seconds: 5));
      await player(c).refreshPlaybackHistory();
      expect(shown(c), ['a', 'c']);
      expect(api.removals, ['b'], reason: 'not played here: no second removal');
    });

    test('a later play on another device stays and is shown', () async {
      api.history = [_t('a'), _t('b')];
      final c = start(_signedIn('s1'));
      await _flush();
      await player(c).removeFromHistory('b');

      now = now.add(const Duration(minutes: 2));
      api.history = [_t('b'), _t('a')];
      await player(c).refreshPlaybackHistory();
      expect(shown(c), ['b', 'a']);
      expect(api.removals, ['b']);
    });

    test('a play from just before that arrives late is removed again, '
        'also after a restart', () async {
      api.history = [_t('a')];
      final c = start(_signedIn('s1'));
      await _flush();
      play(c, ['b']);
      expect(shown(c), ['b', 'a']);
      expect(await player(c).removeFromHistory('b'), isTrue);
      expect(shown(c), ['a']);

      now = now.add(const Duration(minutes: 5));
      api.history = [_t('b'), _t('a')];
      await player(c).refreshPlaybackHistory();
      await _flush();
      expect(shown(c), ['a']);
      expect(api.removals, ['b', 'b']);

      now = now.add(const Duration(minutes: 5));
      final later = now;
      final again = start(_signedIn('s1'));
      now = later;
      await _flush();
      expect(shown(again), ['a']);
      expect(api.removals, ['b', 'b', 'b']);

      // 15 minutes after the play it can only be a new one.
      now = base.add(const Duration(minutes: 16));
      await player(again).refreshPlaybackHistory();
      expect(shown(again), ['b', 'a']);
      expect(api.removals, hasLength(3));
    });

    test(
      'a song played more than 15 minutes ago is not removed twice',
      () async {
        api.history = [_t('a')];
        final c = start(_signedIn('s1'));
        await _flush();
        play(c, ['b']);
        now = now.add(const Duration(minutes: 16));
        await player(c).removeFromHistory('b');
        now = now.add(const Duration(minutes: 2));
        api.history = [_t('b'), _t('a')];
        await player(c).refreshPlaybackHistory();
        expect(shown(c), ['b', 'a']);
        expect(api.removals, ['b']);
      },
    );

    test('playing it again on this device brings it back', () async {
      api.history = [_t('a'), _t('b')];
      final c = start(_signedIn('s1'));
      await _flush();
      await player(c).removeFromHistory('b');
      play(c, ['b']);
      expect(shown(c), ['b', 'a']);
      expect(c.read(historyRemovedIdsProvider), isEmpty);
      api.history = [_t('b'), _t('a')];
      await player(c).refreshPlaybackHistory();
      expect(shown(c), ['b', 'a']);
    });

    test('another account keeps its own entry', () async {
      api.history = [_t('a'), _t('b')];
      final c = start(_signedIn('s1'));
      await _flush();
      await player(c).removeFromHistory('b');
      auth.set(_signedIn('s2'));
      await _flush();
      expect(shown(c), ['a', 'b']);
      expect(api.removals, ['b']);
    });
  });

  group('failure', () {
    test(
      'puts the song back in place, and it survives the next fetch',
      () async {
        api.history = [_t('a'), _t('b'), _t('c')];
        final c = start(_signedIn('s1'));
        await _flush();
        for (final fail in [
          () => api.removalResult = false,
          () => api.removalResult = null,
          () => api.removalError = StateError('offline'),
        ]) {
          fail();
          expect(await player(c).removeFromHistory('b'), isFalse);
          expect(shown(c), ['a', 'b', 'c']);
        }
        await player(c).refreshPlaybackHistory();
        expect(shown(c), ['a', 'b', 'c']);
        expect(c.read(historyRemovedIdsProvider), isEmpty);
      },
    );

    test('a pending local play is shown again', () async {
      api.history = [_t('a')];
      final c = start(_signedIn('s1'));
      await _flush();
      play(c, ['b', 'c']);
      api.removalResult = false;
      await player(c).removeFromHistory('b');
      expect(shown(c), ['c', 'b', 'a']);
    });

    test('one of two removals failing leaves the other one gone', () async {
      api.history = [_t('a'), _t('b'), _t('c')];
      final c = start(_signedIn('s1'));
      await _flush();
      final gateA = api.removalGates['a'] = Completer();
      final gateB = api.removalGates['b'] = Completer();
      final a = player(c).removeFromHistory('a');
      final b = player(c).removeFromHistory('b');
      await _flush();
      expect(shown(c), ['c']);
      gateB.complete(true);
      await b;
      gateA.complete(false);
      expect(await a, isFalse);
      expect(shown(c), ['a', 'c']);
    });

    test('a fetch during the removal does not bring it back', () async {
      api.history = [_t('a'), _t('b')];
      final c = start(_signedIn('s1'));
      await _flush();
      final gate = api.removalGates['b'] = Completer();
      final fetch = api.historyGate = Completer();
      final removal = player(c).removeFromHistory('b');
      final refresh = player(c).refreshPlaybackHistory();
      await _flush();
      now = now.add(const Duration(seconds: 1));
      gate.complete(true);
      expect(await removal, isTrue);
      fetch.complete([_t('a'), _t('b')]);
      await refresh;
      expect(shown(c), ['a']);
    });

    test('a play during the removal wins over the failure', () async {
      api.history = [_t('a'), _t('b')];
      final c = start(_signedIn('s1'));
      await _flush();
      final gate = api.removalGates['b'] = Completer();
      final removal = player(c).removeFromHistory('b');
      await _flush();
      play(c, ['b']);
      gate.complete(false);
      await removal;
      expect(shown(c), ['b', 'a']);
    });

    test('an account change drops the old account entry', () async {
      api.history = [_t('a'), _t('b')];
      final c = start(_signedIn('s1'));
      await _flush();
      final gate = api.removalGates['b'] = Completer();
      final removal = player(c).removeFromHistory('b');
      await _flush();
      api.history = [_t('x')];
      auth.set(_signedIn('s2'));
      await _flush();
      gate.complete(false);
      await removal;
      expect(shown(c), ['x']);
    });
  });

  test('saved removals ignore broken data', () {
    final removals = HistoryRemovals()
      ..restore([
        1,
        {'videoId': 'a'},
        {'videoId': 'b', 'scope': 's', 'completedAt': 10, 'lateUntil': 'x'},
      ]);
    expect(removals.toJson(), [
      {'videoId': 'b', 'scope': 's', 'completedAt': 10, 'lateUntil': 0},
    ]);
    removals.prune(10 + HistoryRemovals.settleTime.inMilliseconds);
    expect(removals.toJson(), isEmpty);
  });
}
