import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/cast/domain/cast_models.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_providers.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/cast_queue_sync.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

YtmStreamInfo _stream(
  String url, {
  String? fallback,
  bool isHls = false,
  DateTime? expiresAt,
}) => YtmStreamInfo(
  videoId: 'v',
  url: url,
  mimeType: 'audio/mp4',
  bitrate: 1,
  durationMs: 123456,
  isHls: isHls,
  fallbackUrl: fallback,
  expiresAt: expiresAt,
);

void main() {
  const plain = 'https://r1.googlevideo.com/videoplayback?mime=audio%2Fmp4';
  const webm = 'https://r2.googlevideo.com/videoplayback?mime=audio%2Fwebm';
  const playlist =
      'https://manifest.googlevideo.com/api/manifest/hls_playlist/x.m3u8';

  test('the TV gets plain audio files only', () {
    expect(CastSource.of(_stream(plain))!.url, plain);
    expect(CastSource.of(_stream(plain))!.fallback, isNull);
    final both = CastSource.of(_stream(plain, fallback: webm))!;
    expect((both.mimeType, both.fallback), ('audio/mp4', webm));
    final hls = CastSource.of(_stream(playlist, fallback: webm, isHls: true))!;
    expect((hls.url, hls.mimeType, hls.fallback), (webm, 'audio/webm', null));
    expect(CastSource.of(_stream(playlist, isHls: true)), isNull);
    for (final bad in [
      'http://r1.googlevideo.com/videoplayback',
      'https://example.com/videoplayback?mime=audio%2Fmp4',
      'https://googlevideo.com.example.com/x',
      'https://r1.googlevideo.com/videoplayback?mime=video%2Fmp4',
      'file:///data/song.m4a',
    ]) {
      expect(CastSource.fromUrl(bad), isNull, reason: bad);
    }
  });

  test('an unknown or near expiry is not fresh', () {
    final now = DateTime(2026);
    final cache = CastStreamCache(now: () => now);
    expect(cache.isFresh(_stream(plain)), isFalse);
    final soon = now.add(const Duration(minutes: 29));
    expect(cache.isFresh(_stream(plain, expiresAt: soon)), isFalse);
    final later = _stream(
      plain,
      expiresAt: now.add(const Duration(minutes: 31)),
    );
    cache.put('v', later);
    expect(cache.fresh('v'), same(later));
  });

  // cast_receiver/test/protocol.test.mjs reads the same file, so that both
  // sides are checked against one example.
  test('messages match the example the receiver is tested with', () {
    final item = CastItem(
      key: 'k-1',
      track: const YtmTrack(
        videoId: 'v',
        title: 'Title',
        artist: 'Artist',
        artworkUrl: 'https://example.com/a.jpg',
      ),
      source: const CastSource(
        url: plain,
        mimeType: 'audio/mp4',
        fallback: webm,
      ),
      stream: _stream(plain),
    );
    const document = LyricsDocument(
      videoId: 'v',
      title: 'Title',
      artist: 'Artist',
      syncLevel: LyricsSyncLevel.syllable,
      source: LyricsProviderType.unison,
      defaultOffsetMs: 999,
      attribution: LyricsAttribution(
        providerName: 'Unison',
        providerUrl: 'https://unison.betterlyrics.org/',
        submitterDisplayName: 'Submitter',
      ),
      lines: [
        LyricsLine(
          index: 0,
          startMs: 1000,
          endMs: 3000,
          text: 'Hello world',
          spans: [
            LyricsSpan(text: 'Hello ', startMs: 1000, endMs: 2000),
            LyricsSpan(text: 'world', startMs: 2000, endMs: 3000),
          ],
        ),
      ],
    );
    final messages = {
      'item': item.toMessage(),
      'lyrics': castLyricsPayload(document, videoId: 'v', offsetMs: 150),
    };
    final example = File('cast_receiver/test/phone_messages.json');
    expect(
      jsonDecode(jsonEncode(messages)),
      jsonDecode(example.readAsStringSync()),
    );
  });
}
