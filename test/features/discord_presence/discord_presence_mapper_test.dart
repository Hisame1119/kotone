import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/domain/discord_presence_models.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

YtmTrack _track({
  String videoId = 'v1',
  String title = 'Believer',
  String artist = 'Imagine Dragons',
  String? album = 'Evolve',
  int? durationSeconds = 204,
  String? artworkUrl = 'https://lh3.googleusercontent.com/cover.jpg',
}) {
  return YtmTrack(
    videoId: videoId,
    title: title,
    artist: artist,
    album: album,
    durationSeconds: durationSeconds,
    artworkUrl: artworkUrl,
  );
}

void main() {
  group('DiscordPresenceConfig.isValidAppId', () {
    test('accepts valid unsigned 64-bit decimal Snowflakes', () {
      expect(DiscordPresenceConfig.isValidAppId('1521756469433991299'), isTrue);
      expect(
        DiscordPresenceConfig.isValidAppId('18446744073709551615'),
        isTrue,
      );
      expect(DiscordPresenceConfig.isValidAppId(' 12345678901234567 '), isTrue);
    });

    test('rejects empty, zero, non-numeric, negative, and overflow IDs', () {
      expect(DiscordPresenceConfig.isValidAppId(null), isFalse);
      expect(DiscordPresenceConfig.isValidAppId(''), isFalse);
      expect(DiscordPresenceConfig.isValidAppId('   '), isFalse);
      expect(DiscordPresenceConfig.isValidAppId('0'), isFalse);
      expect(DiscordPresenceConfig.isValidAppId('012345'), isFalse);
      expect(DiscordPresenceConfig.isValidAppId('-12345'), isFalse);
      expect(DiscordPresenceConfig.isValidAppId('abc123'), isFalse);
      expect(
        DiscordPresenceConfig.isValidAppId('18446744073709551616'),
        isFalse,
      );
    });
  });

  group('DiscordPresenceActivity normalization & equality', () {
    test('pads 1-char fields with Braille blank and trims over 128 chars', () {
      expect(DiscordPresenceActivity.normalizeField('A'), 'A\u2800');
      expect(DiscordPresenceActivity.normalizeField('   '), isNull);
      final longTitle = 'あ' * 150;
      final normalized = DiscordPresenceActivity.normalizeField(longTitle);
      expect(normalized, isNotNull);
      expect(normalized!.runes.length, 128);
    });

    test('accepts only HTTPS artwork URLs up to 256 chars', () {
      expect(
        DiscordPresenceActivity.sanitizeArtworkUrl(
          'https://example.com/art.jpg',
        ),
        'https://example.com/art.jpg',
      );
      expect(
        DiscordPresenceActivity.sanitizeArtworkUrl(
          'file:///data/user/0/app/art.jpg',
        ),
        isNull,
      );
      expect(
        DiscordPresenceActivity.sanitizeArtworkUrl(
          'http://example.com/art.jpg',
        ),
        isNull,
      );
      final url256 = 'https://a.co/${'x' * (256 - 13)}';
      expect(url256.length, 256);
      expect(DiscordPresenceActivity.sanitizeArtworkUrl(url256), url256);
      expect(DiscordPresenceActivity.sanitizeArtworkUrl('${url256}y'), isNull);
    });

    test('sameAs ignores < 2000ms drift and detects >= 2000ms seek', () {
      const base = DiscordPresenceActivity(
        name: 'Kotone',
        details: 'Believer',
        state: 'Imagine Dragons',
        largeText: 'Evolve',
        largeImageUrl: 'https://example.com/art.jpg',
        startTimestampMs: 1_700_000_000_000,
        endTimestampMs: 1_700_000_204_000,
      );
      const smallDrift = DiscordPresenceActivity(
        name: 'Kotone',
        details: 'Believer',
        state: 'Imagine Dragons',
        largeText: 'Evolve',
        largeImageUrl: 'https://example.com/art.jpg',
        startTimestampMs: 1_700_000_001_999,
        endTimestampMs: 1_700_000_205_999,
      );
      const seeked = DiscordPresenceActivity(
        name: 'Kotone',
        details: 'Believer',
        state: 'Imagine Dragons',
        largeText: 'Evolve',
        largeImageUrl: 'https://example.com/art.jpg',
        startTimestampMs: 1_700_000_002_000,
        endTimestampMs: 1_700_000_206_000,
      );
      expect(base.sameAs(smallDrift), isTrue);
      expect(base.sameAs(seeked), isFalse);
    });
  });

  group('DiscordPresenceMapper.fromPlayback', () {
    test('returns null when unavailable, off, paused, idle, or station', () {
      final track = _track();
      final playing = PlayerQueueState(
        queue: [track],
        currentIndex: 0,
        status: PlayerPlaybackStatus.playing,
        durationMs: 204_000,
      );

      expect(
        DiscordPresenceMapper.fromPlayback(
          available: false,
          enabled: true,
          playbackOwner: PlaybackOwner.song,
          playerState: playing,
          canonicalPositionMs: 10_000,
          nowEpochMs: 1_700_000_010_000,
        ),
        isNull,
      );
      expect(
        DiscordPresenceMapper.fromPlayback(
          available: true,
          enabled: false,
          playbackOwner: PlaybackOwner.song,
          playerState: playing,
          canonicalPositionMs: 10_000,
          nowEpochMs: 1_700_000_010_000,
        ),
        isNull,
      );
      expect(
        DiscordPresenceMapper.fromPlayback(
          available: true,
          enabled: true,
          playbackOwner: PlaybackOwner.station,
          playerState: playing,
          canonicalPositionMs: 10_000,
          nowEpochMs: 1_700_000_010_000,
        ),
        isNull,
      );
      for (final status in [
        PlayerPlaybackStatus.idle,
        PlayerPlaybackStatus.loading,
        PlayerPlaybackStatus.paused,
        PlayerPlaybackStatus.completed,
        PlayerPlaybackStatus.error,
      ]) {
        expect(
          DiscordPresenceMapper.fromPlayback(
            available: true,
            enabled: true,
            playbackOwner: PlaybackOwner.song,
            playerState: playing.copyWith(status: status),
            canonicalPositionMs: 10_000,
            nowEpochMs: 1_700_000_010_000,
          ),
          isNull,
        );
      }
    });

    test(
      'maps playing track to Listening to Kotone with PC-aligned fields',
      () {
        final track = _track();
        final state = PlayerQueueState(
          queue: [track],
          currentIndex: 0,
          status: PlayerPlaybackStatus.playing,
          durationMs: 204_000,
        );
        final activity = DiscordPresenceMapper.fromPlayback(
          available: true,
          enabled: true,
          playbackOwner: PlaybackOwner.song,
          playerState: state,
          canonicalPositionMs: 30_000,
          nowEpochMs: 1_700_000_100_000,
        );

        expect(activity, isNotNull);
        expect(activity!.name, 'Kotone');
        expect(activity.details, 'Believer');
        expect(activity.state, 'Imagine Dragons');
        expect(activity.largeText, 'Evolve');
        expect(
          activity.largeImageUrl,
          'https://lh3.googleusercontent.com/cover.jpg',
        );
        expect(activity.startTimestampMs, 1_700_000_070_000);
        expect(activity.endTimestampMs, 1_700_000_274_000);
        expect(activity.statusDisplayType, DiscordStatusDisplayType.details);
      },
    );

    test(
      'omits artwork and largeText when offline track has local file URL',
      () {
        final track = _track(
          artworkUrl: 'file:///storage/emulated/0/cover.jpg',
        );
        final state = PlayerQueueState(
          queue: [track],
          currentIndex: 0,
          status: PlayerPlaybackStatus.playing,
          durationMs: 180_000,
        );
        final activity = DiscordPresenceMapper.fromPlayback(
          available: true,
          enabled: true,
          playbackOwner: PlaybackOwner.song,
          playerState: state,
          canonicalPositionMs: 0,
          nowEpochMs: 1_700_000_000_000,
        );
        expect(activity, isNotNull);
        expect(activity!.largeImageUrl, isNull);
        expect(activity.largeText, isNull);
      },
    );

    test(
      'uses canonical ATV metadata and song duration in paired video mode',
      () {
        final mv = _track(
          videoId: 'mv1',
          title: 'Song (Official Music Video)',
          artist: 'Artist Channel',
          album: null,
          durationSeconds: 260,
          artworkUrl: 'https://example.com/mv.jpg',
        );
        final atv = _track(
          videoId: 'atv1',
          title: 'Canonical Song',
          artist: 'Canonical Artist',
          album: 'Canonical Album',
          durationSeconds: 200,
          artworkUrl: 'https://example.com/atv.jpg',
        );
        final pairing = YtmTrackPairing.paired(
          songTrack: atv,
          videoTrack: mv,
          fromOfficialCounterpart: true,
        );
        final state = PlayerQueueState(
          queue: [mv],
          currentIndex: 0,
          status: PlayerPlaybackStatus.playing,
          durationMs: 260_000,
          isUsingVideoBackend: true,
          currentPairing: pairing,
        );

        final activity = DiscordPresenceMapper.fromPlayback(
          available: true,
          enabled: true,
          playbackOwner: PlaybackOwner.song,
          playerState: state,
          canonicalPositionMs: 40_000,
          nowEpochMs: 1_700_000_100_000,
        );
        expect(activity, isNotNull);
        expect(activity!.details, 'Canonical Song');
        expect(activity.state, 'Canonical Artist');
        expect(activity.largeText, 'Canonical Album');
        expect(activity.largeImageUrl, 'https://example.com/atv.jpg');
        expect(activity.startTimestampMs, 1_700_000_060_000);
        expect(activity.endTimestampMs, 1_700_000_260_000);
      },
    );
  });
}
