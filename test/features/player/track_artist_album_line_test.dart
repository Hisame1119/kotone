import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/track_artist_album_line.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

const _track = YtmTrack(
  videoId: 'v1',
  title: 'Song',
  artist: 'Alpha, Beta',
  artists: [
    YtmArtistRef(name: 'Alpha', browseId: 'UCa'),
    YtmArtistRef(name: 'Beta', browseId: 'UCb'),
  ],
  album: 'Gamma Album',
);

const _lineStyle = TextStyle(fontSize: 15);

/// 全画面プレイヤーのタイトル列と同じ形（曲名＋間隔 5＋アーティスト行、
/// 当たり判定を列に重ねる）を組む。
Widget _buildTitleColumn({
  required double width,
  required bool centered,
  TextDirection direction = TextDirection.ltr,
  double textScale = 1.0,
}) {
  return ProviderScope(
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: Stack(
                  children: [
                    Column(
                      key: const Key('title_column'),
                      crossAxisAlignment: centered
                          ? CrossAxisAlignment.center
                          : CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Song',
                          key: Key('title'),
                          style: TextStyle(fontSize: 22, height: 1.22),
                        ),
                        const SizedBox(height: 5),
                        TrackArtistAlbumLine(
                          track: _track,
                          textAlign: centered
                              ? TextAlign.center
                              : TextAlign.start,
                          style: _lineStyle,
                        ),
                      ],
                    ),
                    Positioned.fill(
                      child: TrackArtistAlbumHitLayer(
                        track: _track,
                        centered: centered,
                        style: _lineStyle,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _linkBox(String label) => find.byWidgetPredicate(
  (w) =>
      w is Semantics &&
      w.properties.link == true &&
      w.properties.label == label,
);

/// 描画された行（RenderParagraph）上の、[text] の文字範囲（全体座標）。
Rect _renderedRange(WidgetTester tester, String text) {
  final finder = find.byKey(const Key('player_artist_album_line'));
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: finder, matching: find.byType(RichText)),
  );
  final full = paragraph.text.toPlainText();
  final start = full.indexOf(text);
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: start, extentOffset: start + text.length),
  );
  final origin = paragraph.localToGlobal(Offset.zero);
  var rect = boxes.first.toRect();
  for (final b in boxes.skip(1)) {
    rect = rect.expandToInclude(b.toRect());
  }
  return rect.shift(origin);
}

void main() {
  for (final scenario in const [
    (centered: false, direction: TextDirection.ltr, scale: 1.0),
    (centered: true, direction: TextDirection.ltr, scale: 1.0),
    (centered: false, direction: TextDirection.rtl, scale: 1.0),
    (centered: false, direction: TextDirection.ltr, scale: 1.3),
  ]) {
    testWidgets('各リンクの当たり判定は高さ44で行の下端にそろい、描画された名前の範囲と'
        '一致する（centered: ${scenario.centered}, ${scenario.direction.name}, '
        'x${scenario.scale}）', (tester) async {
      await tester.pumpWidget(
        _buildTitleColumn(
          width: 320,
          centered: scenario.centered,
          direction: scenario.direction,
          textScale: scenario.scale,
        ),
      );
      final line = tester.getRect(
        find.byKey(const Key('player_artist_album_line')),
      );
      final title = tester.getRect(find.byKey(const Key('title')));
      // レイアウトは変えない: 行は曲名の 5 下にあり、列の最後
      expect(line.top - title.bottom, closeTo(5, 0.5));
      final column = tester.getRect(find.byKey(const Key('title_column')));
      expect(line.bottom, closeTo(column.bottom, 0.5));

      for (final name in const ['Alpha', 'Beta', 'Gamma Album']) {
        final box = tester.getRect(_linkBox(name));
        expect(box.height, closeTo(kMinTapTarget, 0.5), reason: name);
        expect(box.bottom, closeTo(line.bottom, 0.5), reason: name);
        final rendered = _renderedRange(tester, name);
        expect(box.left, closeTo(rendered.left, 0.5), reason: name);
        expect(box.right, closeTo(rendered.right, 0.5), reason: name);
      }
      // 区切り文字（、・ • ）の範囲には当たり判定を置かない
      expect(_linkBox('、'), findsNothing);
      expect(_linkBox(' • '), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('省略で見えない名前には当たり判定を作らない', (tester) async {
    await tester.pumpWidget(_buildTitleColumn(width: 70, centered: false));
    expect(_linkBox('Alpha'), findsOneWidget);
    expect(_linkBox('Gamma Album'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('名前が無い曲は行自体が読み上げを持ち、当たり判定は作らない', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 60,
              child: Stack(
                children: [
                  TrackArtistAlbumLine(
                    track: YtmTrack(videoId: 'v2', title: 'x', artist: ''),
                  ),
                  Positioned.fill(
                    child: TrackArtistAlbumHitLayer(
                      track: YtmTrack(videoId: 'v2', title: 'x', artist: ''),
                      centered: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('YouTube Music'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.link == true,
      ),
      findsNothing,
    );
  });

  testWidgets('アルバムが無い曲はアーティストのみ表示しアルバムリンクを作らない', (tester) async {
    const albumless = YtmTrack(
      videoId: 'v3',
      title: 'Cover Song',
      artist: 'Solo Artist',
      artists: [YtmArtistRef(name: 'Solo Artist', browseId: 'UCsolo')],
      subtitle: 'Solo Artist • 50万回視聴 • 高評価 2.1万 件',
    );
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 60,
              child: Stack(
                children: [
                  TrackArtistAlbumLine(track: albumless, style: _lineStyle),
                  Positioned.fill(
                    child: TrackArtistAlbumHitLayer(
                      track: albumless,
                      centered: false,
                      style: _lineStyle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(_linkBox('Solo Artist'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.link == true,
      ),
      findsOneWidget,
    );
    final richText = tester.widget<RichText>(
      find.descendant(
        of: find.byKey(const Key('player_artist_album_line')),
        matching: find.byType(RichText),
      ),
    );
    expect(richText.text.toPlainText(), 'Solo Artist');
    expect(richText.text.toPlainText(), isNot(contains('高評価')));
  });
}
