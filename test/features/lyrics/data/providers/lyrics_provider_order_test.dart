import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lrchub_lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_models.dart';
import 'package:ytm_lyrics_ios/features/lyrics/domain/lyrics_provider.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/screens/full_screen_player_screen.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/translation/data/lyrics_translation_service.dart';
import 'package:ytm_lyrics_ios/features/translation/domain/translation_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);
  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);

  @override
  void close({bool force = false}) {}
}

class _StaticLyricsProvider implements LyricsProvider {
  _StaticLyricsProvider({
    required this.type,
    required this.displayName,
    required this.text,
  });

  @override
  final LyricsProviderType type;

  @override
  final String displayName;

  final String text;
  int calls = 0;

  @override
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  }) async {
    calls++;
    return LyricsDocument(
      videoId: query.videoId,
      title: query.title,
      artist: query.artist,
      syncLevel: LyricsSyncLevel.line,
      source: type,
      attribution: LyricsAttribution(
        providerName: displayName,
        providerUrl: 'https://example.com/${type.name}',
      ),
      lines: [
        LyricsLine(
          index: 0,
          startMs: 0,
          endMs: 5000,
          spans: const [],
          text: text,
        ),
      ],
    );
  }
}

class _NoOpTranslationService extends LyricsTranslationService {
  _NoOpTranslationService() : super(dio: Dio());

  @override
  Future<LyricsDocument> enhanceDocument(
    LyricsDocument doc, {
    required TranslationTargetLanguage targetLanguage,
    bool generateTranslation = true,
    bool generateTransliteration = true,
    CancelToken? cancelToken,
  }) async => doc;
}

ResponseBody _jsonResponse(Object body) {
  return ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

void main() {
  group('LRCHub 曲ページ URL', () {
    test(
      'record_id があれば曲詳細ページ (/lyrics?record_id=...) を songPageUrl に設定する',
      () async {
        final dio = Dio()
          ..httpClientAdapter = _StubAdapter((_) {
            return _jsonResponse({
              'record_id': 'lemon\n米津玄師',
              'track': 'Lemon',
              'artist': '米津玄師',
              'synced_lyrics': '[00:01.00]夢ならばどれほど\n',
            });
          });

        final provider = LrchubLyricsProvider(
          dio: dio,
          baseUrl: 'https://lrchub.test',
        );
        final doc = await provider.fetchLyrics(
          const LyricsQuery(
            videoId: 'SX_ViT4Ra7k',
            title: 'Lemon',
            artist: '米津玄師',
          ),
        );

        expect(doc, isNotNull);
        expect(
          doc!.attribution?.songPageUrl,
          'https://lrchub.coreone.work/lyrics?record_id=lemon%0A%E7%B1%B3%E6%B4%A5%E7%8E%84%E5%B8%AB',
        );
      },
    );

    test('record_id がなく id だけある場合は id を record_id として使う', () async {
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((_) {
          return _jsonResponse({
            'id': 'track_abc',
            'track': 'Test',
            'artist': 'Artist',
            'synced_lyrics': '[00:01.00]Hello\n',
          });
        });

      final provider = LrchubLyricsProvider(
        dio: dio,
        baseUrl: 'https://lrchub.test',
      );
      final doc = await provider.fetchLyrics(
        const LyricsQuery(videoId: 'v1', title: 'Test', artist: 'Artist'),
      );

      expect(
        doc?.attribution?.songPageUrl,
        'https://lrchub.coreone.work/lyrics?record_id=track_abc',
      );
    });
  });

  group('LyricsRepository 順序・オンオフ・個別指定', () {
    test('設定した優先順とオン/オフに従って取得し、無効化時はキャッシュも更新する', () async {
      final unison = _StaticLyricsProvider(
        type: LyricsProviderType.unison,
        displayName: 'Unison',
        text: 'from unison',
      );
      final lrchub = _StaticLyricsProvider(
        type: LyricsProviderType.lrchub,
        displayName: 'LRCHub',
        text: 'from lrchub',
      );
      var activeOrder = [LyricsProviderType.lrchub, LyricsProviderType.unison];

      final repo = LyricsRepository(
        providers: [unison, lrchub],
        activeProviderOrder: () => activeOrder,
      );
      const query = LyricsQuery(videoId: 'v_ord', title: 'Song', artist: 'Art');

      final first = await repo.getLyrics(query);
      expect(first.document.source, LyricsProviderType.lrchub);
      expect(first.attemptedProviders, ['LRCHub', 'Unison']);

      // LRCHub をオフにするとキャッシュは無効扱いになり Unison が採用される
      activeOrder = [LyricsProviderType.unison];
      final second = await repo.getLyrics(query);
      expect(second.document.source, LyricsProviderType.unison);
      expect(second.attemptedProviders, ['Unison']);

      // オフのプロバイダでも preferredProvider 明示指定なら直接取得できる
      final manual = await repo.getLyrics(
        query,
        preferredProvider: LyricsProviderType.lrchub,
        forceRefresh: true,
      );
      expect(manual.document.source, LyricsProviderType.lrchub);
      expect(manual.attemptedProviders, ['LRCHub']);
    });
  });

  group('LyricsSettingsNotifier 永続化', () {
    test('順序変更・オンオフ・リセットが SharedPreferences へ保存・復元される', () async {
      SharedPreferences.setMockInitialValues({});
      final container1 = ProviderContainer();
      addTearDown(container1.dispose);

      final notifier1 = container1.read(lyricsSettingsProvider.notifier);
      final lrchubIndex = container1
          .read(lyricsSettingsProvider)
          .providerOrder
          .indexOf(LyricsProviderType.lrchub);
      await notifier1.reorderProviders(lrchubIndex, 0); // LRCHub を先頭へ
      await notifier1.toggleProviderEnabled(LyricsProviderType.kugou, false);

      final savedState = container1.read(lyricsSettingsProvider);
      expect(savedState.providerOrder.first, LyricsProviderType.lrchub);
      expect(savedState.isProviderEnabled(LyricsProviderType.kugou), isFalse);

      // 新規コンテナで復元されることを確認
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      container2.read(lyricsSettingsProvider);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final restored = container2.read(lyricsSettingsProvider);
      expect(restored.providerOrder.first, LyricsProviderType.lrchub);
      expect(restored.isProviderEnabled(LyricsProviderType.kugou), isFalse);

      await container2
          .read(lyricsSettingsProvider.notifier)
          .resetProviderPreferences();
      expect(
        container2.read(lyricsSettingsProvider).isDefaultProviderConfig,
        isTrue,
      );
    });
  });

  group('UI: 設定画面の歌詞順序と歌詞…シート', () {
    testWidgets('LyricsProviderOrderPage でオン/オフと初期順序リセットができる', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(
        overrides: [audioBackendProvider.overrideWithValue(MockAudioBackend())],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const Scaffold(body: LyricsProviderOrderPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Unison'), findsOneWidget);
      expect(find.text('LRCHub'), findsOneWidget);

      await tester.tap(find.byKey(const Key('lyrics_provider_switch_lrchub')));
      await tester.pumpAndSettle();
      expect(
        container
            .read(lyricsSettingsProvider)
            .isProviderEnabled(LyricsProviderType.lrchub),
        isFalse,
      );

      await tester.scrollUntilVisible(
        find.byKey(const Key('settings_lyrics_order_reset_btn')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(
        find.byKey(const Key('settings_lyrics_order_reset_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        container.read(lyricsSettingsProvider).isDefaultProviderConfig,
        isTrue,
      );
    });

    testWidgets('歌詞ページの…シートから別プロバイダへ切り替えられる', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final unison = _StaticLyricsProvider(
        type: LyricsProviderType.unison,
        displayName: 'Unison',
        text: 'Unison lyric line',
      );
      final lrchub = _StaticLyricsProvider(
        type: LyricsProviderType.lrchub,
        displayName: 'LRCHub',
        text: 'LRCHub lyric line',
      );
      final repo = LyricsRepository(providers: [unison, lrchub]);
      final backend = MockAudioBackend();

      final container = ProviderContainer(
        overrides: [
          audioBackendProvider.overrideWithValue(backend),
          lyricsRepositoryProvider.overrideWithValue(repo),
          lyricsTranslationServiceProvider.overrideWithValue(
            _NoOpTranslationService(),
          ),
        ],
      );
      addTearDown(container.dispose);

      const track = YtmTrack(
        videoId: 'vid_switch',
        title: 'Switch Song',
        artist: 'Switch Artist',
        durationSeconds: 180,
      );
      await tester.runAsync(
        () => container
            .read(playerControllerProvider.notifier)
            .playTrack(
              track,
              overrideStreamUrl: 'https://example.com/audio.m4a',
              fetchWatchNextContext: false,
            ),
      );

      container.read(playerOverlayControllerProvider).expand(showLyrics: true);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const FullScreenPlayerScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));

      // 歌詞ページのヘッダー右にサーバー・投票・…ボタンが出る
      expect(find.byKey(const Key('lyrics_provider_btn')), findsOneWidget);
      expect(find.byKey(const Key('lyrics_vote_up_btn')), findsOneWidget);
      expect(find.byKey(const Key('lyrics_vote_down_btn')), findsOneWidget);
      expect(find.byKey(const Key('lyrics_more_btn')), findsOneWidget);
      expect(
        container.read(playerControllerProvider).lyricsOutcome?.document.source,
        LyricsProviderType.unison,
      );

      // …シート（統一メニュー）には提供元選択は無く、歌詞設定の中にある
      // （ヘッダーのサーバーアイコンからも開ける）
      await tester.tap(find.byKey(const Key('lyrics_more_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const Key('lyrics_settings_provider_auto')),
        findsNothing,
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('player_more_lyrics_settings')),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('player_more_sheet')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byKey(const Key('player_more_lyrics_settings')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.scrollUntilVisible(
        find.byKey(const Key('lyrics_settings_provider_selection')),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(
        find.byKey(const Key('lyrics_settings_provider_selection')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        find.byKey(const Key('lyrics_settings_provider_auto')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('lyrics_settings_provider_lrchub')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('lyrics_settings_provider_order')),
        findsOneWidget,
      );

      // LRCHub を選んで切り替え（選択ページは開いたまま）
      await tester.scrollUntilVisible(
        find.byKey(const Key('lyrics_settings_provider_lrchub')),
        120,
        scrollable: find.descendant(
          of: find.byKey(const Key('lyrics_provider_selection_page')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(
        find.byKey(const Key('lyrics_settings_provider_lrchub')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        container.read(playerControllerProvider).lyricsOutcome?.document.source,
        LyricsProviderType.lrchub,
      );
    });
  });
}
