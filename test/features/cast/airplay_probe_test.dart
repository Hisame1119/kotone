import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/cast/presentation/airplay_probe.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/widgets/lyrics_view.dart';

void main() {
  testWidgets('the TV screen shows lyrics sent from the phone', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const TvDisplayApp());
    Future<void> send(String method, Object arguments) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'ytm_lyrics_ios/tv_display_screen',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) {},
        );
    const document = LyricsDocument(
      videoId: 'a',
      title: 't',
      artist: 'a',
      syncLevel: LyricsSyncLevel.line,
      source: LyricsProviderType.unison,
      lines: [
        LyricsLine(index: 0, startMs: 0, endMs: 4000, spans: [], text: 'one'),
        LyricsLine(
          index: 1,
          startMs: 4000,
          endMs: 8000,
          spans: [],
          text: 'two',
        ),
      ],
    );
    await send(
      'song',
      jsonEncode({'title': 't', 'artist': 'a', 'lyrics': document.toJson()}),
    );
    await send('position', {'ms': 4500, 'playing': true, 'offset': 0});
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LyricsView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
