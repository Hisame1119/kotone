import 'dart:ui' show SemanticsAction;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/queue_mini_bar.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/scrub_seek.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _track = YtmTrack(
  videoId: 'v1',
  title: 'Midnight Velocity',
  artist: 'TestWave',
  durationSeconds: 200,
);

Widget _app({
  required ValueNotifier<int> position,
  required List<int> seeks,
  required List<String> events,
}) {
  return MaterialApp(
    localizationsDelegates: kAppLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: QueueMiniBar(
          track: _track,
          isPlaying: true,
          durationMs: 200000,
          positionNotifier: position,
          likeButton: IconButton(
            key: const Key('test_like_btn'),
            icon: const Icon(Icons.favorite_border_rounded),
            onPressed: () => events.add('like'),
          ),
          swipeKey: const Key('test_mini_swipe'),
          swipeOffset: ValueNotifier<double>(0),
          onSwipe: (_) {},
          willChangeTrack: (_) => false,
          onTap: () => events.add('tap'),
          onTogglePlayPause: () => events.add('play'),
          onSeekToMs: seeks.add,
          onVerticalDragStart: (_) => events.add('vdrag_start'),
          onVerticalDragUpdate: (_) => events.add('vdrag_update'),
          onVerticalDragEnd: (_) => events.add('vdrag_end'),
        ),
      ),
    ),
  );
}

void main() {
  group('scrub_seek', () {
    test('位置と比率の換算は端で張り付き、長さ不明なら0', () {
      expect(
        scrubRatioForPosition(positionMs: 50000, durationMs: 200000),
        0.25,
      );
      expect(
        scrubRatioForPosition(positionMs: 300000, durationMs: 200000),
        1.0,
      );
      expect(scrubRatioForPosition(positionMs: 50000, durationMs: 0), 0.0);
      expect(scrubSeekMsForRatio(0.25, 200000), 50000);
      expect(scrubSeekMsForRatio(1.5, 200000), 200000);
      expect(scrubSeekMsForRatio(0.5, 0), 0);
      expect(scrubRatioForLocalX(localX: 14, width: 390, inset: 14), 0.0);
      expect(scrubRatioForLocalX(localX: 390, width: 390, inset: 14), 1.0);
      expect(
        scrubRatioForLocalX(localX: 195, width: 390, inset: 14),
        closeTo(0.5, 0.001),
      );
    });
  });

  testWidgets('右側は高評価→再生／一時停止で、次へは無い', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    await tester.pumpWidget(_app(position: position, seeks: [], events: []));

    final like = tester.getRect(find.byKey(const Key('test_like_btn')));
    final play = tester.getRect(find.byKey(const Key('queue_mini_play_btn')));
    expect(like.right, lessThanOrEqualTo(play.left + 1));
    expect(find.byIcon(Icons.skip_next_rounded), findsNothing);
    expect(
      tester.getSize(find.byType(QueueMiniBar)).height,
      QueueMiniBar.height,
    );
    expect(
      tester.getSize(find.byKey(const Key('queue_mini_scrub_bar'))).height,
      QueueMiniBar.scrubHeight,
    );
  });

  testWidgets('下端スクラブはタップと横ドラッグでシークし、閉じる・縦ドラッグに渡さない', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final position = ValueNotifier<int>(0);
    addTearDown(position.dispose);
    final seeks = <int>[];
    final events = <String>[];
    await tester.pumpWidget(
      _app(position: position, seeks: seeks, events: events),
    );

    final scrub = tester.getRect(find.byKey(const Key('queue_mini_scrub_bar')));
    // 中央タップで半分の位置へシーク。閉じるタップにはならない
    await tester.tapAt(Offset(195, scrub.center.dy));
    await tester.pump();
    expect(seeks, hasLength(1));
    expect(seeks.single, closeTo(100000, 2000));
    expect(events, isNot(contains('tap')));

    // 横ドラッグでもシークする
    seeks.clear();
    await tester.dragFrom(Offset(60, scrub.center.dy), const Offset(200, 0));
    await tester.pump();
    expect(seeks, isNotEmpty);
    expect(seeks.last, greaterThan(100000));
    expect(events, isNot(contains('tap')));

    // 下端領域の縦ドラッグはシート縦ドラッグへ渡らない
    events.clear();
    await tester.dragFrom(Offset(195, scrub.center.dy), const Offset(0, 120));
    await tester.pump();
    expect(events.where((e) => e.startsWith('vdrag')), isEmpty);
    expect(events, isNot(contains('tap')));
  });

  testWidgets('スクラブの semantics 増減で10秒ずつシークする', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final position = ValueNotifier<int>(50000);
    addTearDown(position.dispose);
    final seeks = <int>[];
    await tester.pumpWidget(_app(position: position, seeks: seeks, events: []));

    final handle = tester.ensureSemantics();
    final node = tester.getSemantics(
      find.byKey(const Key('queue_mini_scrub_bar')),
    );
    expect(node.value, contains('25'));
    node.owner!.performAction(node.id, SemanticsAction.increase);
    await tester.pump();
    expect(seeks.last, 60000);
    node.owner!.performAction(node.id, SemanticsAction.decrease);
    await tester.pump();
    expect(seeks.last, 40000);
    handle.dispose();
  });
}
