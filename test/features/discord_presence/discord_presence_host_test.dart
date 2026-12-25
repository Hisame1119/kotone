import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/data/discord_presence_bridge.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/domain/discord_presence_models.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/discord_presence_provider.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/widgets/discord_presence_host.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

class _RecordingDirtyStore implements DiscordPresenceDirtyStore {
  _RecordingDirtyStore({bool initialDirty = false}) : value = initialDirty;

  bool value;
  Completer<void>? writeGate;
  final List<String> events = <String>[];

  @override
  Future<bool> readDirty() async => value;

  @override
  Future<void> writeDirty(bool dirty) async {
    await writeGate?.future;
    value = dirty;
    events.add('dirty:$dirty');
  }
}

class _FakeDiscordBridge implements DiscordPresenceBridge {
  _FakeDiscordBridge({this.sharedLog});

  bool clearResult = true;
  final List<String>? sharedLog;
  final List<DiscordPresenceActivity> published = <DiscordPresenceActivity>[];
  int clearCalls = 0;
  Completer<void>? updateGate;

  @override
  Future<bool> isSdkBundled() async => true;

  @override
  Future<bool> updatePresence({
    required String appId,
    required DiscordPresenceActivity activity,
  }) async {
    sharedLog?.add('update:${activity.details}@${activity.startTimestampMs}');
    published.add(activity);
    await updateGate?.future;
    return true;
  }

  @override
  Future<bool> clearPresence() async {
    sharedLog?.add('clear');
    clearCalls++;
    return clearResult;
  }
}

class _FakePlayerController extends PlayerController {
  _FakePlayerController(this._initial, {int initialPosMs = 0})
    : _canonicalPosMs = initialPosMs;

  final PlayerQueueState _initial;
  int _canonicalPosMs;

  @override
  PlayerQueueState build() => _initial;

  @override
  int get canonicalPlaybackPositionMs => _canonicalPosMs;

  void setTestState(PlayerQueueState next, {int? canonicalPosMs}) {
    if (canonicalPosMs != null) {
      _canonicalPosMs = canonicalPosMs;
    }
    state = next;
  }

  void setTestPosition(int posMs) {
    _canonicalPosMs = posMs;
  }
}

YtmTrack _song(String id, String title) => YtmTrack(
  videoId: id,
  title: title,
  artist: 'Artist $id',
  album: 'Album $id',
  durationSeconds: 200,
  artworkUrl: 'https://example.com/$id.jpg',
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('does not call bridge when off and clean (A1)', (tester) async {
    final dirtyStore = _RecordingDirtyStore();
    final bridge = _FakeDiscordBridge(sharedLog: dirtyStore.events);
    final player = _FakePlayerController(
      PlayerQueueState(
        queue: [_song('1', 'Track One')],
        currentIndex: 0,
        status: PlayerPlaybackStatus.playing,
        durationMs: 200_000,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(true),
          discordPresenceAppIdProvider.overrideWithValue('1521756469433991299'),
          discordPresenceBridgeProvider.overrideWithValue(bridge),
          discordPresenceDirtyStoreProvider.overrideWithValue(dirtyStore),
          playerControllerProvider.overrideWith(() => player),
        ],
        child: const MaterialApp(
          home: DiscordPresenceHost(
            debounceDuration: Duration.zero,
            child: SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(bridge.published, isEmpty);
    expect(bridge.clearCalls, 0);
    expect(dirtyStore.value, isFalse);
  });

  testWidgets(
    'writes dirty before update, reacts to ValueNotifier seek, clears on pause/station/off, and retries failed clear on resume (A4/A5)',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        DiscordPresenceSettingNotifier.prefKey: true,
      });
      var nowMs = 1_700_000_100_000;
      final dirtyStore = _RecordingDirtyStore();
      final bridge = _FakeDiscordBridge(sharedLog: dirtyStore.events);
      final track1 = _song('1', 'Track One');
      final track2 = _song('2', 'Track Two');
      final player = _FakePlayerController(
        PlayerQueueState(
          queue: [track1, track2],
          currentIndex: 0,
          status: PlayerPlaybackStatus.playing,
          durationMs: 200_000,
        ),
        initialPosMs: 10_000,
      );

      final container = ProviderContainer(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(true),
          discordPresenceAppIdProvider.overrideWithValue('1521756469433991299'),
          discordPresenceBridgeProvider.overrideWithValue(bridge),
          discordPresenceDirtyStoreProvider.overrideWithValue(dirtyStore),
          playerControllerProvider.overrideWith(() => player),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: DiscordPresenceHost(
              debounceDuration: const Duration(milliseconds: 50),
              nowEpochMs: () => nowMs,
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      // Write-ahead dirty happened strictly BEFORE bridge.updatePresence.
      expect(bridge.published.length, 1);
      expect(dirtyStore.events.first, 'dirty:true');
      expect(dirtyStore.events[1], startsWith('update:Track One@'));
      expect(dirtyStore.value, isTrue);

      // Small position progression (< 2000ms drift) does not spam updates.
      nowMs += 1_000;
      player.setTestPosition(11_000);
      container.read(playerPositionNotifierProvider).setImmediate(11_000);
      await tester.pump(const Duration(milliseconds: 80));
      expect(bridge.published.length, 1);

      // Seek jump (>= 2000ms drift) via ValueNotifier triggers debounced update.
      player.setTestPosition(60_000);
      container.read(playerPositionNotifierProvider).setImmediate(60_000);
      await tester.pump(const Duration(milliseconds: 80));
      expect(bridge.published.length, 2);
      expect(bridge.published.last.startTimestampMs, nowMs - 60_000);

      // Track change updates card.
      player.setTestState(
        player.state.copyWith(currentIndex: 1),
        canonicalPosMs: 0,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(bridge.published.length, 3);
      expect(bridge.published.last.details, 'Track Two');

      // Pause triggers clear; if clear fails, dirty stays true until retry.
      bridge.clearResult = false;
      player.setTestState(
        player.state.copyWith(status: PlayerPlaybackStatus.paused),
      );
      await tester.pump();
      await tester.pump();
      expect(bridge.clearCalls, 1);
      expect(dirtyStore.value, isTrue);

      // Resume app lifecycle retries clear and drops dirty only on success.
      bridge.clearResult = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(bridge.clearCalls, 2);
      expect(dirtyStore.value, isFalse);

      // Resume playback then switch to station -> clears presence.
      player.setTestState(
        player.state.copyWith(status: PlayerPlaybackStatus.playing),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(bridge.published.length, 4);
      expect(dirtyStore.value, isTrue);

      container.read(playbackOwnerProvider.notifier).set(PlaybackOwner.station);
      await tester.pump();
      await tester.pump();
      expect(bridge.clearCalls, 3);
      expect(dirtyStore.value, isFalse);

      // Return to song, publish, then toggle setting off -> clears presence.
      container.read(playbackOwnerProvider.notifier).set(PlaybackOwner.song);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(bridge.published.length, 5);

      await container
          .read(discordPresenceSettingProvider.notifier)
          .setEnabled(false);
      await tester.pump();
      await tester.pump();
      expect(bridge.clearCalls, 4);
      expect(dirtyStore.value, isFalse);
    },
  );

  testWidgets('follows playback while the app is in the background (A3/A4)', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      DiscordPresenceSettingNotifier.prefKey: true,
    });
    final dirtyStore = _RecordingDirtyStore();
    final bridge = _FakeDiscordBridge(sharedLog: dirtyStore.events);
    final player = _FakePlayerController(
      PlayerQueueState(
        queue: [_song('1', 'Track One'), _song('2', 'Track Two')],
        currentIndex: 0,
        status: PlayerPlaybackStatus.playing,
        durationMs: 200_000,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(true),
          discordPresenceAppIdProvider.overrideWithValue('1521756469433991299'),
          discordPresenceBridgeProvider.overrideWithValue(bridge),
          discordPresenceDirtyStoreProvider.overrideWithValue(dirtyStore),
          playerControllerProvider.overrideWith(() => player),
        ],
        child: MaterialApp(
          home: DiscordPresenceHost(
            debounceDuration: const Duration(milliseconds: 50),
            nowEpochMs: () => 1_700_000_100_000,
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(bridge.published.single.details, 'Track One');

    // No frames are drawn from here on, as when another app is in front.
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(tester.binding.framesEnabled, isFalse);

    player.setTestState(player.state.copyWith(currentIndex: 1));
    await tester.pump(const Duration(milliseconds: 80));
    expect(bridge.published.last.details, 'Track Two');

    player.setTestState(
      player.state.copyWith(status: PlayerPlaybackStatus.paused),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(bridge.clearCalls, 1);
    expect(dirtyStore.value, isFalse);

    player.setTestState(
      player.state.copyWith(status: PlayerPlaybackStatus.playing),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(bridge.published, hasLength(3));
  });

  testWidgets('republishes when the track reverts during an update (A4)', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      DiscordPresenceSettingNotifier.prefKey: true,
    });
    final dirtyStore = _RecordingDirtyStore();
    final bridge = _FakeDiscordBridge();
    final player = _FakePlayerController(
      PlayerQueueState(
        queue: [_song('1', 'Track One'), _song('2', 'Track Two')],
        currentIndex: 0,
        status: PlayerPlaybackStatus.playing,
        durationMs: 200_000,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(true),
          discordPresenceAppIdProvider.overrideWithValue('1521756469433991299'),
          discordPresenceBridgeProvider.overrideWithValue(bridge),
          discordPresenceDirtyStoreProvider.overrideWithValue(dirtyStore),
          playerControllerProvider.overrideWith(() => player),
        ],
        child: MaterialApp(
          home: DiscordPresenceHost(
            debounceDuration: Duration.zero,
            nowEpochMs: () => 1_700_000_100_000,
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(bridge.published.last.details, 'Track One');

    final gate = Completer<void>();
    bridge.updateGate = gate;
    player.setTestState(player.state.copyWith(currentIndex: 1));
    await tester.pumpAndSettle();
    expect(bridge.published.last.details, 'Track Two');

    player.setTestState(player.state.copyWith(currentIndex: 0));
    await tester.pumpAndSettle();
    bridge.updateGate = null;
    gate.complete();
    await tester.pumpAndSettle();
    expect(bridge.published.last.details, 'Track One');
  });

  testWidgets('sends nothing when turned off during the dirty write (A1)', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      DiscordPresenceSettingNotifier.prefKey: true,
    });
    final gate = Completer<void>();
    final dirtyStore = _RecordingDirtyStore()..writeGate = gate;
    final bridge = _FakeDiscordBridge();
    final player = _FakePlayerController(
      PlayerQueueState(
        queue: [_song('1', 'Track One')],
        currentIndex: 0,
        status: PlayerPlaybackStatus.playing,
        durationMs: 200_000,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        discordPresenceAvailableProvider.overrideWithValue(true),
        discordPresenceAppIdProvider.overrideWithValue('1521756469433991299'),
        discordPresenceBridgeProvider.overrideWithValue(bridge),
        discordPresenceDirtyStoreProvider.overrideWithValue(dirtyStore),
        playerControllerProvider.overrideWith(() => player),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: DiscordPresenceHost(
            debounceDuration: Duration.zero,
            child: SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await container
        .read(discordPresenceSettingProvider.notifier)
        .setEnabled(false);
    await tester.pumpAndSettle();
    dirtyStore.writeGate = null;
    gate.complete();
    await tester.pumpAndSettle();

    expect(bridge.published, isEmpty);
    expect(bridge.clearCalls, 1);
    expect(dirtyStore.value, isFalse);
  });

  testWidgets('clears stale presence on launch when dirty was persisted (A5)', (
    tester,
  ) async {
    final dirtyStore = _RecordingDirtyStore(initialDirty: true);
    final bridge = _FakeDiscordBridge(sharedLog: dirtyStore.events);
    final player = _FakePlayerController(const PlayerQueueState());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(true),
          discordPresenceAppIdProvider.overrideWithValue('1521756469433991299'),
          discordPresenceBridgeProvider.overrideWithValue(bridge),
          discordPresenceDirtyStoreProvider.overrideWithValue(dirtyStore),
          playerControllerProvider.overrideWith(() => player),
        ],
        child: const MaterialApp(
          home: DiscordPresenceHost(
            debounceDuration: Duration.zero,
            child: SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(bridge.published, isEmpty);
    expect(bridge.clearCalls, 1);
    expect(dirtyStore.value, isFalse);
  });

  testWidgets('unavailable build never initializes or calls bridge (A1/A3)', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      DiscordPresenceSettingNotifier.prefKey: true,
    });
    final dirtyStore = _RecordingDirtyStore(initialDirty: true);
    final bridge = _FakeDiscordBridge(sharedLog: dirtyStore.events);
    final player = _FakePlayerController(
      PlayerQueueState(
        queue: [_song('1', 'Track One')],
        currentIndex: 0,
        status: PlayerPlaybackStatus.playing,
        durationMs: 200_000,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          discordPresenceAvailableProvider.overrideWithValue(false),
          discordPresenceBridgeProvider.overrideWithValue(bridge),
          discordPresenceDirtyStoreProvider.overrideWithValue(dirtyStore),
          playerControllerProvider.overrideWith(() => player),
        ],
        child: const MaterialApp(
          home: DiscordPresenceHost(
            debounceDuration: Duration.zero,
            child: SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(bridge.published, isEmpty);
    expect(bridge.clearCalls, 0);
  });
}
