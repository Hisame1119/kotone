import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/router.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/core/network/online_status.dart';
import 'package:ytm_lyrics_ios/features/downloads/data/offline_media_store.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/lyrics/data/providers/lyrics_repository.dart';
import 'package:ytm_lyrics_ios/features/lyrics/presentation/providers/lyrics_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/data/native_video_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/playback_owner_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/video_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/station/data/station_live_chat_parser.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_live_chat_models.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_live_chat_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/screens/station_screen.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_comments_sheet.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_mini_player.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_chat_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_stream_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_video_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/video_pairing_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _songA = YtmTrack(
  videoId: 'song_a',
  title: 'Song A',
  artist: 'Artist A',
  durationSeconds: 180,
  itemType: YtmItemType.song,
  musicVideoType: YtmMusicVideoType.atv,
);
const _station1 = YtmTrack(
  videoId: 'st_live_1',
  title: 'Lofi Beats Radio',
  artist: 'Station Channel One',
  liveKind: YtmLiveKind.station,
);
const _station2 = YtmTrack(
  videoId: 'st_live_2',
  title: 'Chill Jazz Live',
  artist: 'Station Channel Two',
  liveKind: YtmLiveKind.station,
);

class _FakeStationLiveApi
    implements
        YtmApiClient,
        YtmLiveStreamApi,
        YtmVideoStreamApi,
        YtmPairingApi,
        YtmLiveChatApi {
  bool returnLiveVideo = true;
  Duration liveVideoDelay = Duration.zero;
  Duration liveAudioDelay = Duration.zero;
  final List<String> liveVideoCalls = [];
  final List<String> liveAudioCalls = [];
  final List<String> chatInitialCalls = [];
  final List<String> chatContinuationCalls = [];

  Future<StationLiveChatPage> Function(String videoId)? onInitialChat;
  Future<StationLiveChatPage> Function(String continuation)? onContinuationChat;

  @override
  Future<YtmStreamInfo?> resolveLiveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    liveVideoCalls.add(videoId);
    if (liveVideoDelay > Duration.zero) {
      await Future<void>.delayed(liveVideoDelay);
    }
    if (cancelToken?.isCancelled ?? false) {
      throw DioException(
        requestOptions: RequestOptions(path: '/player'),
        type: DioExceptionType.cancel,
      );
    }
    if (!returnLiveVideo) return null;
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://video.invalid/$videoId.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 1500000,
      isHls: true,
      isLive: true,
      hasVideo: true,
      videoWidth: 1280,
      videoHeight: 720,
    );
  }

  @override
  Future<YtmStreamInfo?> resolveVideoStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://vod.invalid/$videoId.m3u8',
    mimeType: 'application/vnd.apple.mpegurl',
    bitrate: 1500000,
    durationSeconds: 180,
    durationMs: 180000,
    isHls: true,
    hasVideo: true,
    videoWidth: 1280,
    videoHeight: 720,
  );

  @override
  Future<YtmStreamInfo?> resolveLiveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    liveAudioCalls.add(videoId);
    if (liveAudioDelay > Duration.zero) {
      await Future<void>.delayed(liveAudioDelay);
    }
    if (cancelToken?.isCancelled ?? false) {
      throw DioException(
        requestOptions: RequestOptions(path: '/player'),
        type: DioExceptionType.cancel,
      );
    }
    return YtmStreamInfo(
      videoId: videoId,
      url: 'https://live-audio.invalid/$videoId.m3u8',
      mimeType: 'application/vnd.apple.mpegurl',
      bitrate: 128000,
      isHls: true,
      isLive: true,
    );
  }

  @override
  Future<YtmStreamInfo?> resolveAudioStream(
    String videoId, {
    CancelToken? cancelToken,
    YtmTrack? track,
    bool allowPremium = true,
  }) async => YtmStreamInfo(
    videoId: videoId,
    url: 'https://audio.invalid/$videoId.m4a',
    mimeType: 'audio/mp4',
    bitrate: 128000,
    durationSeconds: 180,
    durationMs: 180000,
  );

  @override
  Future<YtmTrackPairing> resolveTrackPairing(
    YtmTrack track, {
    YtmWatchNextResult? watchNext,
    bool hideExplicit = false,
    CancelToken? cancelToken,
  }) async => YtmTrackPairing.paired(
    songTrack: track,
    videoTrack: track.copyWith(
      videoId: 'mv_${track.videoId}',
      itemType: YtmItemType.video,
      musicVideoType: YtmMusicVideoType.omv,
    ),
    videoOffsetMs: 0,
    fromOfficialCounterpart: true,
  );

  @override
  void clearPairingCache() {}

  @override
  Future<StationLiveChatPage> fetchInitialLiveChat(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    chatInitialCalls.add(videoId);
    if (onInitialChat != null) return onInitialChat!(videoId);
    return StationLiveChatPage(
      messages: [
        StationLiveChatMessage(
          id: 'm_${videoId}_1',
          authorName: 'ListenerOne',
          text: 'Hello from $videoId',
          badges: const [StationLiveChatAuthorBadge.verified],
        ),
        StationLiveChatMessage(
          id: 'm_${videoId}_2',
          authorName: 'HostChannel',
          text: 'Welcome to the live stream',
          badges: const [StationLiveChatAuthorBadge.owner],
        ),
      ],
      nextContinuation: 'cont_${videoId}_1',
      pollIntervalMs: 5000,
    );
  }

  @override
  Future<StationLiveChatPage> fetchLiveChatContinuation(
    String continuation, {
    CancelToken? cancelToken,
  }) async {
    chatContinuationCalls.add(continuation);
    if (onContinuationChat != null) return onContinuationChat!(continuation);
    return const StationLiveChatPage(
      messages: [],
      nextContinuation: null,
      pollIntervalMs: 5000,
    );
  }

  @override
  Future<YtmWatchNextResult> fetchWatchNext(
    String videoId, {
    String? playlistId,
    String? params,
    CancelToken? cancelToken,
  }) async => const YtmWatchNextResult(queue: []);

  @override
  Future<List<YtmShelf>> fetchHome({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmShelf>> fetchExplore({CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<List<YtmShelf>> fetchRelated(
    String browseId, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) async* {
    yield const YtmCollectionPage(
      header: YtmCollectionHeader(title: 'Test Album'),
      items: [_songA],
    );
  }

  @override
  Future<YtmOfficialLyricsData?> fetchOfficialLyrics(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<YtmPlaybackHistorySession?> startPlaybackHistory(
    String videoId, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<bool> reportPlaybackWatchTime(
    YtmPlaybackHistorySession session, {
    required double startSeconds,
    required double endSeconds,
  }) async => true;

  @override
  Future<List<YtmTrack>?> fetchPlaybackHistory({
    CancelToken? cancelToken,
  }) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

Future<void> _pumpFrames(WidgetTester tester, {int count = 16}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 24));
  }
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

class _WidgetHarness {
  _WidgetHarness({
    required this.container,
    required this.audio,
    required this.video,
    required this.api,
  });

  final ProviderContainer container;
  final MockAudioBackend audio;
  final MockVideoBackend video;
  final _FakeStationLiveApi api;
}

Future<_WidgetHarness> _pumpStationScreen(
  WidgetTester tester, {
  required Size size,
  List<YtmTrack> catalog = const [_station1, _station2],
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  EdgeInsets viewPadding = EdgeInsets.zero,
  bool isPageVisible = true,
  _FakeStationLiveApi? customApi,
}) async {
  _setViewport(tester, size);
  final audio = MockAudioBackend();
  final video = MockVideoBackend();
  final api = customApi ?? _FakeStationLiveApi();
  addTearDown(() async {
    await audio.dispose();
    await video.dispose();
  });

  final container = ProviderContainer(
    overrides: [
      onlineCheckerProvider.overrideWithValue(() async => true),
      ytmInnerTubeClientProvider.overrideWithValue(api),
      audioBackendProvider.overrideWithValue(audio),
      videoBackendProvider.overrideWithValue(video),
      offlineMediaStoreProvider.overrideWithValue(InMemoryOfflineMediaStore()),
      lyricsRepositoryProvider.overrideWithValue(
        LyricsRepository(providers: const []),
      ),
      stationCatalogProvider.overrideWith((ref) => catalog),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      key: UniqueKey(),
      container: container,
      child: MaterialApp(
        locale: locale,
        theme: buildYtmDarkTheme(),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            padding: viewPadding,
            viewPadding: viewPadding,
            textScaler: TextScaler.linear(textScale),
          ),
          child: StationScreen(isPageVisible: isPageVisible),
        ),
      ),
    ),
  );
  await _pumpFrames(tester, count: 16);
  return _WidgetHarness(
    container: container,
    audio: audio,
    video: video,
    api: api,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StationController.resolveRetryDelay = Duration.zero;
    DeviceLog.clearForTest();
  });

  group(
    'A2: Live chat parser, API contract, controller lifecycle, and privacy',
    () {
      test('extracts initial continuation and handles disabled chat', () {
        final enabledNext = {
          'contents': {
            'twoColumnWatchNextResults': {
              'conversationBar': {
                'liveChatRenderer': {
                  'continuations': [
                    {
                      'reloadContinuationData': {
                        'continuation': 'init_tok_123',
                      },
                    },
                  ],
                },
              },
            },
          },
        };
        expect(
          StationLiveChatParser.extractInitialContinuation(enabledNext),
          'init_tok_123',
        );
        expect(
          StationLiveChatParser.extractInitialContinuation(const {
            'contents': {},
          }),
          isNull,
        );
      });

      test('parses text, paid, membership items, emojis, badges, and clamps timeoutMs', () {
        final response = {
          'continuationContents': {
            'liveChatContinuation': {
              'continuations': [
                {
                  'invalidationContinuationData': {
                    'continuation': 'next_tok_456',
                    'timeoutMs': 45000,
                  },
                },
              ],
              'actions': [
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatTextMessageRenderer': {
                        'id': 'msg_1',
                        'authorName': {'simpleText': 'Alice'},
                        'authorPhoto': {
                          'thumbnails': [
                            {'url': 'https://img.invalid/small.jpg'},
                            {'url': 'https://img.invalid/large.jpg'},
                          ],
                        },
                        'message': {
                          'runs': [
                            {'text': 'Nice track '},
                            {
                              'emoji': {
                                'isCustomEmoji': true,
                                'shortcuts': [':wave:'],
                              },
                            },
                          ],
                        },
                        'timestampUsec': '1735000000000000',
                        'authorBadges': [
                          {
                            'liveChatAuthorBadgeRenderer': {
                              'icon': {'iconType': 'MODERATOR'},
                            },
                          },
                        ],
                      },
                    },
                  },
                },
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatPaidMessageRenderer': {
                        'id': 'msg_2',
                        'authorName': {'simpleText': 'Supporter'},
                        'purchaseAmountText': {'simpleText': r'$5.00'},
                        'headerBackgroundColor': 0xFF1565C0,
                        'headerTextColor': 0xFFFFFFFF,
                        'bodyBackgroundColor': 0xFFBBDEFB,
                        'bodyTextColor': 0xFF000000,
                        'message': {
                          'runs': [
                            {'text': 'Great vibes'},
                          ],
                        },
                      },
                    },
                  },
                },
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatPaidMessageRenderer': {
                        'id': 'msg_4',
                        'authorName': {'simpleText': 'QuietSupporter'},
                        'purchaseAmountText': {'simpleText': '¥500'},
                        'bodyBackgroundColor': 0x00000000,
                      },
                    },
                  },
                },
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatMembershipItemRenderer': {
                        'id': 'msg_3',
                        'authorName': {'simpleText': 'MemberOne'},
                        'headerSubtext': {
                          'runs': [
                            {'text': 'Welcome to channel'},
                          ],
                        },
                      },
                    },
                  },
                },
              ],
            },
          },
        };

        final page = StationLiveChatParser.parseLiveChatResponse(response);
        expect(page.unavailable, isFalse);
        expect(page.nextContinuation, 'next_tok_456');
        expect(page.pollIntervalMs, StationLiveChatPage.maxPollIntervalMs);
        expect(page.messages.length, 4);
        expect(page.messages[0].authorName, 'Alice');
        expect(page.messages[0].text, 'Nice track :wave:');
        expect(
          page.messages[0].authorPhotoUrl,
          'https://img.invalid/large.jpg',
        );
        expect(page.messages[0].badges, [StationLiveChatAuthorBadge.moderator]);
        expect(page.messages[0].kind, StationLiveChatMessageKind.normal);
        expect(page.messages[1].kind, StationLiveChatMessageKind.paid);
        expect(page.messages[1].isHighlighted, isTrue);
        expect(page.messages[1].purchaseAmountText, r'$5.00');
        expect(
          [
            page.messages[1].headerBackgroundColorValue,
            page.messages[1].headerTextColorValue,
            page.messages[1].bodyBackgroundColorValue,
            page.messages[1].bodyTextColorValue,
          ],
          [0xFF1565C0, 0xFFFFFFFF, 0xFFBBDEFB, 0xFF000000],
        );
        // Amount-only paid items are kept; transparent colors read as missing.
        expect(page.messages[2].kind, StationLiveChatMessageKind.paid);
        expect(page.messages[2].text, '');
        expect(page.messages[2].purchaseAmountText, '¥500');
        expect(page.messages[2].bodyBackgroundColorValue, isNull);
        expect(page.messages[3].kind, StationLiveChatMessageKind.membership);
        expect(page.messages[3].isHighlighted, isTrue);
        expect(page.messages[3].text, '');
        expect(page.messages[3].headerSubtext, 'Welcome to channel');

        final missing = StationLiveChatParser.parseLiveChatResponse(const {});
        expect(missing.unavailable, isTrue);
      });

      test('caps messages at 200, deduplicates IDs, recovers on retry, and emits no PII or raw exceptions in DeviceLog', () async {
        final api = _FakeStationLiveApi();
        var attempt = 0;
        api.onInitialChat = (videoId) async {
          attempt++;
          if (attempt == 1) {
            throw StateError('SECRET_RAW_EXCEPTION_TOKEN_999');
          }
          return StationLiveChatPage(
            messages: [
              for (var i = 0; i < 210; i++)
                StationLiveChatMessage(
                  id: 'id_$i',
                  authorName: 'SecretAuthor_$i',
                  text: 'SecretBody_$i',
                ),
              const StationLiveChatMessage(
                id: 'id_209',
                authorName: 'SecretAuthor_dup',
                text: 'Duplicate',
              ),
            ],
            nextContinuation: 'SECRET_CONT_TOKEN_ABC',
            pollIntervalMs: 5000,
          );
        };

        final container = ProviderContainer(
          overrides: [ytmInnerTubeClientProvider.overrideWithValue(api)],
        );
        addTearDown(container.dispose);

        final chat = container.read(stationLiveChatControllerProvider.notifier);
        await chat.activate('SECRET_VID_12345');
        expect(
          container.read(stationLiveChatControllerProvider).status,
          StationLiveChatStatus.error,
        );

        await chat.retry();
        final ready = container.read(stationLiveChatControllerProvider);
        expect(ready.status, StationLiveChatStatus.ready);
        expect(ready.messages.length, 200);
        expect(ready.messages.first.id, 'id_10');
        expect(ready.messages.last.id, 'id_209');

        chat.deactivate();
        expect(
          container.read(stationLiveChatControllerProvider).isActive,
          isFalse,
        );

        // Verify DeviceLog contains zero PII, videoIds, tokens, or raw exceptions.
        final logDump = DeviceLog.dump();
        expect(logDump, isNot(contains('SECRET_RAW_EXCEPTION_TOKEN_999')));
        expect(logDump, isNot(contains('SECRET_VID_12345')));
        expect(logDump, isNot(contains('SECRET_CONT_TOKEN_ABC')));
        expect(logDump, isNot(contains('SecretAuthor_')));
        expect(logDump, isNot(contains('SecretBody_')));
      });
    },
  );

  group('Issue #236: YouTube-style live chat sheet rows and cards', () {
    const author = 'VeryLongAuthorNameWithoutBreaks123';
    const body = 'inlinebodymarker-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const amount = r'$1,234,567.89 USD (long amount)';
    const welcome = 'Welcome to the channel, thanks for joining us today';
    StationLiveChatMessage msg(
      String id, {
      String text = body,
      List<StationLiveChatAuthorBadge> badges = const [],
      StationLiveChatMessageKind kind = StationLiveChatMessageKind.normal,
      String? purchase,
      String? subtext,
      bool colors = false,
    }) => StationLiveChatMessage(
      id: id,
      authorName: author,
      text: text,
      badges: badges,
      kind: kind,
      purchaseAmountText: purchase,
      headerSubtext: subtext,
      headerBackgroundColorValue: colors ? 0xFF1565C0 : null,
      headerTextColorValue: colors ? 0xFFFFFFFF : null,
      bodyBackgroundColorValue: colors ? 0xFFBBDEFB : null,
      bodyTextColorValue: colors ? 0xFF000000 : null,
    );
    final messages = [
      msg(
        'p1',
        kind: StationLiveChatMessageKind.paid,
        purchase: amount,
        colors: true,
      ),
      msg(
        'm1',
        text: '',
        kind: StationLiveChatMessageKind.membership,
        subtext: welcome,
      ),
      msg('n1', badges: StationLiveChatAuthorBadge.values),
      msg(
        'n2',
        text: 'member row',
        badges: const [StationLiveChatAuthorBadge.member],
      ),
    ];

    Future<void> pumpSheet(
      WidgetTester tester,
      Size size, {
      Locale locale = const Locale('en'),
      double scale = 1.0,
    }) async {
      _setViewport(tester, size);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stationLiveChatControllerProvider.overrideWithBuild(
              (ref, notifier) => StationLiveChatState(
                status: StationLiveChatStatus.ready,
                messages: messages,
                isActive: true,
              ),
            ),
          ],
          child: MaterialApp(
            locale: locale,
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: StationCommentsSheet(onClose: () {}),
          ),
        ),
      );
      await _pumpFrames(tester, count: 8);
    }

    testWidgets('inline rows, paid/member cards, no overflow at 360pt, RTL, '
        'text scale 1.3, and landscape 915x412', (tester) async {
      for (final (size, locale, scale) in <(Size, Locale, double)>[
        (const Size(360, 640), const Locale('en'), 1.0),
        (const Size(360, 640), const Locale('ar'), 1.0),
        (const Size(360, 640), const Locale('en'), 1.3),
        (const Size(915, 412), const Locale('en'), 1.0),
      ]) {
        await pumpSheet(tester, size, locale: locale, scale: scale);
        expect(tester.takeException(), isNull, reason: '$size $locale $scale');
        expect(
          find.byKey(const Key('station_live_chat_paid_card')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('station_live_chat_member_card')),
          findsOneWidget,
        );
        expect(find.textContaining(amount), findsOneWidget);
        expect(find.textContaining(welcome), findsOneWidget);
        expect(find.byIcon(Icons.card_membership_rounded), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }

      // Normal messages are one inline flow (author and body share a span)
      // and supplied YouTube colors are used for the paid card bands.
      await pumpSheet(tester, const Size(360, 640));
      final spans = tester
          .widgetList<Text>(find.textContaining('inlinebodymarker'))
          .map((t) => t.textSpan?.toPlainText() ?? '');
      expect(spans.any((t) => t.contains(author) && t.contains(body)), isTrue);
      for (final color in [const Color(0xFF1565C0), const Color(0xFFBBDEFB)]) {
        expect(
          find.byWidgetPredicate((w) => w is ColoredBox && w.color == color),
          findsOneWidget,
        );
      }
    });
  });

  group('A3: Station live video playback, fallback, and bidirectional async handoff', () {
    test('plays live video when visible, falls back to audio when unavailable, and keeps the video while off screen (#207)', () async {
      final api = _FakeStationLiveApi();
      final audio = MockAudioBackend();
      final video = MockVideoBackend();
      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(audio),
          videoBackendProvider.overrideWithValue(video),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
          stationCatalogProvider.overrideWith(
            (ref) => const [_station1, _station2],
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await audio.dispose();
        await video.dispose();
      });

      final station = container.read(stationControllerProvider.notifier);
      station.setVideoSurfaceVisible(true);
      await station.openAndPlay(_station1);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      var st = container.read(stationControllerProvider);
      expect(st.isUsingVideoBackend, isTrue);
      expect(st.isPlaying, isTrue);
      expect(video.lastIsLive, isTrue);
      expect(audio.playCallCount, 0);

      // Hiding and showing the station page keeps the same stream.
      final loads = video.setSourceCallCount;
      final stops = video.stopCallCount;
      station.setVideoSurfaceVisible(false);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      st = container.read(stationControllerProvider);
      expect(st.isUsingVideoBackend, isTrue);
      expect(st.isPlaying, isTrue);
      station.setVideoSurfaceVisible(true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(video.setSourceCallCount, loads);
      expect(video.stopCallCount, stops);
      expect(audio.playCallCount, 0);

      // The lock screen shows the station and controls the video.
      expect(audio.externalPlaybackActive, isTrue);
      expect(audio.lastExternalSync?.track.videoId, _station1.videoId);
      expect(audio.lastExternalSync?.isLive, isTrue);
      audio.simulatePauseRequest();
      await Future<void>.delayed(Duration.zero);
      expect(video.status, PlayerPlaybackStatus.paused);
      expect(audio.lastExternalSync?.status, PlayerPlaybackStatus.paused);
      // A pause made in the background is not undone on return.
      station.setAppForeground(false);
      station.setAppForeground(true);
      await Future<void>.delayed(Duration.zero);
      expect(video.status, PlayerPlaybackStatus.paused);
      audio.simulateRemotePlayRequest();
      await Future<void>.delayed(Duration.zero);
      expect(video.status, PlayerPlaybackStatus.playing);
      expect(audio.playCallCount, 0);
      audio.simulateAudioDucking(true);
      await Future<void>.delayed(Duration.zero);
      expect(video.volume, closeTo(0.85 * 0.35, 0.001));
      audio.simulateAudioDucking(false);
      await Future<void>.delayed(Duration.zero);
      expect(video.volume, closeTo(0.85, 0.001));

      // A stop by the OS in the background is.
      station.setAppForeground(false);
      video.simulateStateOnly(PlayerPlaybackStatus.paused);
      await Future<void>.delayed(Duration.zero);
      station.setAppForeground(true);
      await Future<void>.delayed(Duration.zero);
      expect(video.status, PlayerPlaybackStatus.playing);

      // When live video stream is unavailable, automatically falls back to live audio without error.
      api.returnLiveVideo = false;
      await station.skip(1);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      st = container.read(stationControllerProvider);
      expect(st.loadedVideoId, _station2.videoId);
      expect(st.isUsingVideoBackend, isFalse);
      expect(st.isPlaying, isTrue);
      expect(st.errorMessage, isNull);
      expect(audio.externalPlaybackActive, isFalse);
    });

    test('serializes bidirectional song <-> station handoff for both video and audio fallback, coalescing concurrent takeForSong()', () async {
      final api = _FakeStationLiveApi();
      final audio = MockAudioBackend();
      final video = MockVideoBackend();
      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(audio),
          videoBackendProvider.overrideWithValue(video),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
          stationCatalogProvider.overrideWith(
            (ref) => const [_station1, _station2],
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await audio.dispose();
        await video.dispose();
      });

      final player = container.read(playerControllerProvider.notifier);
      final station = container.read(stationControllerProvider.notifier);

      // 1. Song video -> Station video: song stops video before station claims video backend.
      await player.setVideoSurfaceVisible(true);
      await player.playTrack(_songA, queue: const [_songA]);
      await player.setMediaMode(PlayerMediaMode.video);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      station.setVideoSurfaceVisible(true);
      await station.openAndPlay(_station1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(playbackOwnerProvider), PlaybackOwner.station);
      expect(
        container.read(playerControllerProvider).isUsingVideoBackend,
        isFalse,
      );
      expect(
        container.read(stationControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      // While station owns backend, PlayerController.setVideoSurfaceVisible does not touch _videoBackend.
      final stopsBefore = video.stopCallCount;
      await player.setVideoSurfaceVisible(false);
      await player.setVideoSurfaceVisible(true);
      expect(video.stopCallCount, stopsBefore);
      expect(
        container.read(stationControllerProvider).isUsingVideoBackend,
        isTrue,
      );

      // 2. Station video -> Song audio via playTrack: station stops video BEFORE song starts.
      final videoStopsBeforeSong = video.stopCallCount;
      await player.playTrack(_songA, queue: const [_songA]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(playbackOwnerProvider), PlaybackOwner.song);
      expect(container.read(stationControllerProvider).isActive, isFalse);
      expect(video.stopCallCount, greaterThan(videoStopsBeforeSong));

      // 3. Station audio fallback -> Song: station stops audio backend cleanly.
      api.returnLiveVideo = false;
      await station.openAndPlay(_station1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        container.read(stationControllerProvider).isUsingVideoBackend,
        isFalse,
      );
      expect(container.read(stationControllerProvider).isPlaying, isTrue);

      // Concurrent takeForSong() calls coalesce onto the same release Future.
      final ownerNotifier = container.read(playbackOwnerProvider.notifier);
      await Future.wait([
        ownerNotifier.takeForSong(),
        ownerNotifier.takeForSong(),
      ]);
      expect(container.read(playbackOwnerProvider), PlaybackOwner.song);
      expect(container.read(stationControllerProvider).isActive, isFalse);
    });

    test('interleaved slow live video resolve cancelled by song selection never restarts inactive backend', () async {
      final api = _FakeStationLiveApi()
        ..liveVideoDelay = const Duration(milliseconds: 80);
      final audio = MockAudioBackend();
      final video = MockVideoBackend();
      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(audio),
          videoBackendProvider.overrideWithValue(video),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
          stationCatalogProvider.overrideWith(
            (ref) => const [_station1, _station2],
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await audio.dispose();
        await video.dispose();
      });

      final station = container.read(stationControllerProvider.notifier);
      final player = container.read(playerControllerProvider.notifier);

      station.setVideoSurfaceVisible(true);
      final slowOpen = station.openAndPlay(_station1);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      // Switch to a song while station video resolve is still in flight.
      await player.playTrack(_songA, queue: const [_songA]);
      await slowOpen;
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(container.read(playbackOwnerProvider), PlaybackOwner.song);
      expect(container.read(stationControllerProvider).isActive, isFalse);
      expect(
        container.read(stationControllerProvider).isUsingVideoBackend,
        isFalse,
      );
      expect(video.playCallCount, 0);
    });

    test('switchPlaybackTarget completes station release before stopping shared backends or invoking select', () async {
      final api = _FakeStationLiveApi();
      final audio = MockAudioBackend();
      final video = MockVideoBackend();
      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(audio),
          videoBackendProvider.overrideWithValue(video),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
          stationCatalogProvider.overrideWith((ref) => const [_station1]),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await audio.dispose();
        await video.dispose();
      });

      final ownerNotifier = container.read(playbackOwnerProvider.notifier);
      final player = container.read(playerControllerProvider.notifier);

      // Register a delayed station release hook to assert exact ordering.
      final events = <String>[];
      var releaseFinished = false;
      ownerNotifier.set(PlaybackOwner.station);
      ownerNotifier.registerStationRelease(() async {
        events.add('release_start');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        releaseFinished = true;
        events.add('release_done');
      });

      final videoStopsBefore = video.stopCallCount;
      final future = player.switchPlaybackTarget(
        select: () {
          expect(releaseFinished, isTrue);
          expect(container.read(playbackOwnerProvider), PlaybackOwner.song);
          events.add('select');
        },
        resume: false,
      );

      // While station release is still in flight, PlayerController must not
      // touch shared backends or flip ownership.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(video.stopCallCount, videoStopsBefore);
      expect(container.read(playbackOwnerProvider), PlaybackOwner.station);

      await future;
      expect(events, ['release_start', 'release_done', 'select']);
      expect(container.read(playbackOwnerProvider), PlaybackOwner.song);
    });

    test('takeForSong fails closed on release exception, keeping station ownership and blocking song backend calls until retry succeeds', () async {
      final api = _FakeStationLiveApi();
      final audio = MockAudioBackend();
      final video = MockVideoBackend();
      final container = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          ytmInnerTubeClientProvider.overrideWithValue(api),
          audioBackendProvider.overrideWithValue(audio),
          videoBackendProvider.overrideWithValue(video),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
          stationCatalogProvider.overrideWith((ref) => const [_station1]),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await audio.dispose();
        await video.dispose();
      });

      final ownerNotifier = container.read(playbackOwnerProvider.notifier);
      final player = container.read(playerControllerProvider.notifier);

      var shouldThrow = true;
      ownerNotifier.set(PlaybackOwner.station);
      ownerNotifier.registerStationRelease(() async {
        if (shouldThrow) {
          throw StateError('SECRET_RELEASE_ERROR_999');
        }
      });

      // Concurrent takeForSong() calls fail closed together.
      final results = await Future.wait([
        ownerNotifier.takeForSong(),
        ownerNotifier.takeForSong(),
      ]);
      expect(results, [false, false]);
      expect(container.read(playbackOwnerProvider), PlaybackOwner.station);

      // switchPlaybackTarget and playTrack must not touch backends or call select.
      final videoStopsBefore = video.stopCallCount;
      var selectCalled = false;
      await player.switchPlaybackTarget(
        select: () => selectCalled = true,
        resume: false,
      );
      await player.playTrack(_songA, queue: const [_songA]);
      expect(selectCalled, isFalse);
      expect(video.stopCallCount, videoStopsBefore);
      expect(container.read(playbackOwnerProvider), PlaybackOwner.station);
      expect(DeviceLog.dump(), isNot(contains('SECRET_RELEASE_ERROR_999')));

      // Once station release recovers, subsequent takeForSong succeeds cleanly.
      shouldThrow = false;
      expect(await ownerNotifier.takeForSong(), isTrue);
      expect(container.read(playbackOwnerProvider), PlaybackOwner.song);
    });
  });

  group('A4-A7: StationScreen vertical live layout, 16:9 comments sheet, and responsive layouts', () {
    testWidgets(
      'A4 & A5: auto-plays without permanent play buttons, shows inline faded chat overlay, toggles play/pause on video tap, and opens strict 16:9 + read-only comments sheet on chat tap',
      (tester) async {
        final harness = await _pumpStationScreen(
          tester,
          size: const Size(390, 844),
          viewPadding: const EdgeInsets.only(top: 44, bottom: 20),
        );

        // No permanent play/pause button or Shorts trailing action column.
        expect(
          find.byKey(const Key('station_play_pause_st_live_1')),
          findsNothing,
        );
        expect(find.byKey(const Key('station_chat_btn')), findsNothing);
        expect(find.byKey(const Key('station_video_tap_area')), findsOneWidget);

        // Entering the visible station tab auto-plays live video and shows
        // the inline top-faded live chat overlay.
        expect(
          harness.container.read(stationControllerProvider).isUsingVideoBackend,
          isTrue,
        );
        expect(
          harness.container.read(stationControllerProvider).isPlaying,
          isTrue,
        );
        expect(find.byKey(const Key('mock_video_surface')), findsOneWidget);
        final chatOverlay = find.byKey(const Key('station_live_chat_overlay'));
        expect(chatOverlay, findsOneWidget);
        expect(find.textContaining('Hello from st_live_1'), findsOneWidget);
        expect(
          tester.getRect(chatOverlay).height,
          greaterThanOrEqualTo(kMinTapTarget),
        );

        // Transient center indicator auto-hides while playing.
        await tester.pump(StationScreen.indicatorHideDelay);
        await _pumpFrames(tester, count: 4);
        expect(
          find.byKey(const Key('station_center_playback_indicator')),
          findsNothing,
        );

        // Single-tapping the video pauses and keeps the indicator visible.
        final semanticsHandle = tester.ensureSemantics();
        try {
          final stageSemantics = tester.getSemantics(
            find.byKey(const Key('station_video_tap_area')),
          );
          expect(stageSemantics.label, 'Pause');
          expect(
            stageSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
        } finally {
          semanticsHandle.dispose();
        }
        await tester.tapAt(const Offset(195, 360));
        await _pumpFrames(tester, count: 8);
        expect(
          harness.container.read(stationControllerProvider).isPlaying,
          isFalse,
        );
        expect(
          find.byKey(const Key('station_center_playback_indicator')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('station_comments_sheet')), findsNothing);

        // Tapping again resumes playback and auto-hides the indicator.
        await tester.tapAt(const Offset(195, 360));
        await _pumpFrames(tester, count: 8);
        expect(
          harness.container.read(stationControllerProvider).isPlaying,
          isTrue,
        );
        await tester.pump(StationScreen.indicatorHideDelay);
        await _pumpFrames(tester, count: 4);
        expect(
          find.byKey(const Key('station_center_playback_indicator')),
          findsNothing,
        );

        // Top-bar layout toggle button (>= 44pt) switches cleanly between
        // full-bleed vertical live and 16:9 + half-height comments sheet.
        final layoutToggleBtn = find.byKey(
          const Key('station_layout_toggle_btn'),
        );
        expect(layoutToggleBtn, findsOneWidget);
        expect(
          tester.getRect(layoutToggleBtn).width,
          greaterThanOrEqualTo(kMinTapTarget),
        );
        expect(
          tester.getRect(layoutToggleBtn).height,
          greaterThanOrEqualTo(kMinTapTarget),
        );
        await tester.tap(layoutToggleBtn);
        await _pumpFrames(tester, count: 20);
        expect(find.byKey(const Key('station_comments_sheet')), findsOneWidget);
        expect(
          find.byKey(const Key('station_expanded_video_frame')),
          findsOneWidget,
        );
        await tester.tap(layoutToggleBtn);
        await _pumpFrames(tester, count: 20);
        expect(find.byKey(const Key('station_comments_sheet')), findsNothing);

        // Tapping the inline chat overlay opens strict 16:9 video + metadata
        // band (no play button) + read-only comments sheet.
        await tester.tap(chatOverlay);
        await _pumpFrames(tester, count: 20);

        final videoFrame = find.byKey(
          const Key('station_expanded_video_frame'),
        );
        final controlsBand = find.byKey(
          const Key('station_sheet_controls_band'),
        );
        final commentsSheet = find.byKey(const Key('station_comments_sheet'));
        expect(videoFrame, findsOneWidget);
        expect(controlsBand, findsOneWidget);
        expect(commentsSheet, findsOneWidget);
        expect(
          find.byKey(const Key('station_sheet_play_pause_btn')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('station_expanded_video_tap_area')),
          findsOneWidget,
        );
        // Read-only: no text composer.
        expect(find.byType(TextField), findsNothing);
        // Single active video surface (no duplicate VideoPlayer surface).
        expect(find.byKey(const Key('mock_video_surface')), findsOneWidget);

        final videoRect = tester.getRect(videoFrame);
        final controlsRect = tester.getRect(controlsBand);
        final sheetRect = tester.getRect(commentsSheet);
        expect(videoRect.width / videoRect.height, closeTo(16 / 9, 0.02));
        expect(videoRect.top, closeTo(44.0 + 52.0, 0.5));
        expect(controlsRect.top, greaterThanOrEqualTo(videoRect.bottom - 0.5));
        expect(sheetRect.top, greaterThanOrEqualTo(controlsRect.bottom - 0.5));

        // Live chat messages loaded.
        expect(find.textContaining('Hello from st_live_1'), findsOneWidget);
        expect(
          harness.container.read(stationLiveChatControllerProvider).isActive,
          isTrue,
        );

        // Tapping the expanded 16:9 video toggles pause/play (and exposes
        // button semantics for screen readers).
        final expandedSemanticsHandle = tester.ensureSemantics();
        try {
          final expandedSemantics = tester.getSemantics(
            find.byKey(const Key('station_expanded_video_tap_area')),
          );
          expect(expandedSemantics.label, 'Pause');
          expect(
            expandedSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
        } finally {
          expandedSemanticsHandle.dispose();
        }
        await tester.tap(
          find.byKey(const Key('station_expanded_video_tap_area')),
        );
        await _pumpFrames(tester, count: 8);
        expect(
          harness.container.read(stationControllerProvider).isPlaying,
          isFalse,
        );
        await tester.tap(
          find.byKey(const Key('station_expanded_video_tap_area')),
        );
        await _pumpFrames(tester, count: 8);
        expect(
          harness.container.read(stationControllerProvider).isPlaying,
          isTrue,
        );

        // Vertical swipe on PageView is locked while comments sheet is open.
        await tester.drag(videoFrame, const Offset(0, -250));
        await _pumpFrames(tester, count: 12);
        expect(harness.container.read(stationControllerProvider).index, 0);

        // Station switch while open refreshes chat for the new station.
        await harness.container
            .read(stationControllerProvider.notifier)
            .skip(1);
        await _pumpFrames(tester, count: 16);
        expect(find.textContaining('Hello from st_live_2'), findsOneWidget);

        // Drag down on sheet header closes the sheet while keeping inline chat
        // polling active on the visible station screen.
        await tester.fling(
          find.byKey(const Key('station_comments_drag_header')),
          const Offset(0, 260),
          900,
        );
        await _pumpFrames(tester, count: 20);
        expect(find.byKey(const Key('station_comments_sheet')), findsNothing);
        expect(
          harness.container.read(stationLiveChatControllerProvider).isActive,
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A6: comments sheet renders unavailable, empty, and error + retry states',
      (tester) async {
        final api = _FakeStationLiveApi();
        var mode = 'unavailable';
        api.onInitialChat = (videoId) async {
          if (mode == 'unavailable') {
            return const StationLiveChatPage.unavailable();
          }
          if (mode == 'empty') {
            return const StationLiveChatPage(
              messages: [],
              nextContinuation: null,
            );
          }
          if (mode == 'error') {
            throw StateError('network failed');
          }
          return const StationLiveChatPage(
            messages: [
              StationLiveChatMessage(
                id: 'recovered_1',
                authorName: 'UserA',
                text: 'Recovered chat message',
              ),
            ],
            nextContinuation: null,
          );
        };

        await _pumpStationScreen(
          tester,
          size: const Size(390, 844),
          customApi: api,
        );

        // Unavailable state opens via fallback entry pill.
        await tester.tap(find.byKey(const Key('station_chat_entry_pill')));
        await _pumpFrames(tester, count: 16);
        expect(
          find.byKey(const Key('station_comments_unavailable')),
          findsOneWidget,
        );

        // Close, switch to empty state, reopen via retry + pill.
        await tester.tap(find.byKey(const Key('station_comments_close_btn')));
        await _pumpFrames(tester, count: 16);
        mode = 'empty';
        final container = ProviderScope.containerOf(
          tester.element(find.byKey(const Key('station_screen'))),
        );
        await container
            .read(stationLiveChatControllerProvider.notifier)
            .retry();
        await _pumpFrames(tester, count: 12);
        await tester.tap(find.byKey(const Key('station_chat_entry_pill')));
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('station_comments_empty')), findsOneWidget);

        // Close, switch to error state, retry, reopen, then tap Retry to recover.
        await tester.tap(find.byKey(const Key('station_comments_close_btn')));
        await _pumpFrames(tester, count: 16);
        mode = 'error';
        await container
            .read(stationLiveChatControllerProvider.notifier)
            .retry();
        await _pumpFrames(tester, count: 12);
        await tester.tap(find.byKey(const Key('station_chat_entry_pill')));
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('station_comments_error')), findsOneWidget);

        mode = 'recovered';
        await tester.tap(find.byKey(const Key('station_comments_retry_btn')));
        await _pumpFrames(tester, count: 16);
        expect(find.textContaining('Recovered chat message'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A3 & A7: AppShell isPageVisible false stops chat and keeps the video playing (#207); layout holds at 360x500 tight-height, 360x640 RTL textScale 1.3, and 915x412 landscape',
      (tester) async {
        // 1. Tight-height 360x500 with SafeArea(top: 44, bottom: 20): strict 16:9 AND usable sheet height >= 200pt.
        await _pumpStationScreen(
          tester,
          size: const Size(360, 500),
          viewPadding: const EdgeInsets.only(top: 44, bottom: 20),
        );
        await tester.tap(find.byKey(const Key('station_live_chat_overlay')));
        await _pumpFrames(tester, count: 20);
        final tightVideoRect = tester.getRect(
          find.byKey(const Key('station_expanded_video_frame')),
        );
        final tightSheetRect = tester.getRect(
          find.byKey(const Key('station_comments_sheet')),
        );
        expect(
          tightVideoRect.width / tightVideoRect.height,
          closeTo(16 / 9, 0.02),
        );
        expect(tightSheetRect.height - 20.0, greaterThanOrEqualTo(199.5));
        expect(tester.takeException(), isNull);

        // 2. 360x640 + RTL (ar) + textScale 1.3 (both collapsed and expanded).
        await _pumpStationScreen(
          tester,
          size: const Size(360, 640),
          locale: const Locale('ar'),
          textScale: 1.3,
        );
        await tester.tap(find.byKey(const Key('station_live_chat_overlay')));
        await _pumpFrames(tester, count: 20);
        expect(find.byKey(const Key('station_comments_sheet')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 3. 915x412 wide/landscape safe fallback (audio-only, zero overflow,
        // no permanent play button).
        final wideHarness = await _pumpStationScreen(
          tester,
          size: const Size(915, 412),
        );
        expect(
          wideHarness.container
              .read(stationControllerProvider)
              .isVideoSurfaceVisible,
          isFalse,
        );
        expect(
          find.byKey(const Key('station_play_pause_st_live_1')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        // 4. AppShell keep-alive visibility toggle: isPageVisible true -> false
        // stops chat and keeps the same video stream; entering visible tab
        // switches over from a playing song.
        final toggleApi = _FakeStationLiveApi();
        final toggleAudio = MockAudioBackend();
        final toggleVideo = MockVideoBackend();
        addTearDown(() async {
          await toggleAudio.dispose();
          await toggleVideo.dispose();
        });
        final toggleContainer = ProviderContainer(
          overrides: [
            onlineCheckerProvider.overrideWithValue(() async => true),
            ytmInnerTubeClientProvider.overrideWithValue(toggleApi),
            audioBackendProvider.overrideWithValue(toggleAudio),
            videoBackendProvider.overrideWithValue(toggleVideo),
            offlineMediaStoreProvider.overrideWithValue(
              InMemoryOfflineMediaStore(),
            ),
            lyricsRepositoryProvider.overrideWithValue(
              LyricsRepository(providers: const []),
            ),
            stationCatalogProvider.overrideWith((ref) => const [_station1]),
          ],
        );
        addTearDown(toggleContainer.dispose);
        _setViewport(tester, const Size(390, 844));

        Widget buildApp({required bool visible}) => UncontrolledProviderScope(
          container: toggleContainer,
          child: MaterialApp(
            theme: buildYtmDarkTheme(),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: StationScreen(isPageVisible: visible),
          ),
        );

        // Start a song while the station tab is hidden.
        await toggleContainer
            .read(playerControllerProvider.notifier)
            .playTrack(_songA, queue: const [_songA]);
        await tester.pumpWidget(buildApp(visible: false));
        await _pumpFrames(tester, count: 12);
        expect(toggleContainer.read(playbackOwnerProvider), PlaybackOwner.song);
        expect(
          toggleContainer.read(stationLiveChatControllerProvider).isActive,
          isFalse,
        );

        // Switching to the station tab auto-plays the station and starts chat.
        await tester.pumpWidget(buildApp(visible: true));
        await _pumpFrames(tester, count: 16);
        expect(
          toggleContainer.read(playbackOwnerProvider),
          PlaybackOwner.station,
        );
        expect(
          toggleContainer.read(stationControllerProvider).isUsingVideoBackend,
          isTrue,
        );
        expect(
          toggleContainer.read(stationLiveChatControllerProvider).isActive,
          isTrue,
        );

        // Simulate AppShell switching from /station to /home without disposing
        // StationScreen.
        final loads = toggleVideo.setSourceCallCount;
        await tester.pumpWidget(buildApp(visible: false));
        await _pumpFrames(tester, count: 20);
        expect(
          toggleContainer.read(stationControllerProvider).isUsingVideoBackend,
          isTrue,
        );
        expect(toggleVideo.setSourceCallCount, loads);
        expect(
          toggleContainer.read(stationControllerProvider).isPlaying,
          isTrue,
        );
        expect(
          toggleContainer.read(stationLiveChatControllerProvider).isActive,
          isFalse,
        );
        expect(tester.takeException(), isNull);
      },
    );

    test('station live video resets preferredMaxHeight to auto (applyNow: false) and ignores main-player quality changes (#210)', () async {
      SharedPreferences.setMockInitialValues({
        VideoQualityNotifier.prefKey: VideoQuality.low.name,
      });
      final stApi = _FakeStationLiveApi();
      final stAudio = MockAudioBackend();
      final stVideo = MockVideoBackend();
      final stContainer = ProviderContainer(
        overrides: [
          onlineCheckerProvider.overrideWithValue(() async => true),
          ytmInnerTubeClientProvider.overrideWithValue(stApi),
          audioBackendProvider.overrideWithValue(stAudio),
          videoBackendProvider.overrideWithValue(stVideo),
          offlineMediaStoreProvider.overrideWithValue(
            InMemoryOfflineMediaStore(),
          ),
          lyricsRepositoryProvider.overrideWithValue(
            LyricsRepository(providers: const []),
          ),
          stationCatalogProvider.overrideWith((ref) => const [_station1]),
        ],
      );
      addTearDown(() async {
        stContainer.dispose();
        await stAudio.dispose();
        await stVideo.dispose();
      });

      await stContainer.read(videoQualityProvider.notifier).whenLoaded;
      expect(stContainer.read(videoQualityProvider), VideoQuality.low);

      // Pre-seed backend with main player's 360p cap.
      await stVideo.setPreferredMaxHeight(360);
      expect(stVideo.preferredMaxHeight, 360);

      // Initialize PlayerController so its videoQualityProvider listener is active.
      stContainer.read(playerControllerProvider);
      final station = stContainer.read(stationControllerProvider.notifier);
      station.setVideoSurfaceVisible(true);
      await station.openAndPlay(_station1);
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(Duration.zero);
      }

      expect(
        stContainer.read(stationControllerProvider).isUsingVideoBackend,
        isTrue,
      );
      expect(stVideo.preferredMaxHeight, isNull);
      expect(stVideo.lastPreferredApplyNow, isFalse);

      // Changing main-player video quality while station owns backend must not affect station.
      final callsBefore = stVideo.setPreferredMaxHeightCallCount;
      await stContainer
          .read(videoQualityProvider.notifier)
          .setQuality(VideoQuality.high);
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(stVideo.preferredMaxHeight, isNull);
      expect(stVideo.setPreferredMaxHeightCallCount, callsBefore);
    });
  });

  group('Issue #225: StationMiniPlayer live video surface continuity', () {
    final videoSurface = find.byKey(const Key('mock_video_surface'));
    final stationMini = find.byKey(const Key('station_mini_player'));
    void expectMiniVideo() {
      expect(stationMini, findsOneWidget);
      expect(videoSurface, findsOneWidget);
      expect(
        find.descendant(of: stationMini, matching: videoSurface),
        findsOneWidget,
      );
    }

    ProviderContainer makeContainer({
      required MockAudioBackend audio,
      required MockVideoBackend video,
      bool returnLiveVideo = true,
      bool lowPowerMode = false,
      List<YtmTrack> catalog = const [_station1, _station2],
    }) => ProviderContainer(
      overrides: [
        onlineCheckerProvider.overrideWithValue(() async => true),
        ytmInnerTubeClientProvider.overrideWithValue(
          _FakeStationLiveApi()..returnLiveVideo = returnLiveVideo,
        ),
        audioBackendProvider.overrideWithValue(audio),
        videoBackendProvider.overrideWithValue(video),
        offlineMediaStoreProvider.overrideWithValue(
          InMemoryOfflineMediaStore(),
        ),
        lyricsRepositoryProvider.overrideWithValue(
          LyricsRepository(providers: const []),
        ),
        stationCatalogProvider.overrideWith((ref) => catalog),
        if (lowPowerMode) effectiveLowPowerProvider.overrideWithValue(true),
      ],
    );

    Future<({ProviderContainer c, MockVideoBackend video, GoRouter router})>
    pumpFullApp(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      bool returnLiveVideo = true,
      bool lowPowerMode = false,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      SharedPreferences.setMockInitialValues({
        AppLocaleNotifier.prefKey: AppLocaleOption.en.storageKey,
      });
      final audio = MockAudioBackend();
      final video = MockVideoBackend();
      final c = makeContainer(
        audio: audio,
        video: video,
        returnLiveVideo: returnLiveVideo,
        lowPowerMode: lowPowerMode,
      );
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        c.dispose();
        await audio.dispose();
        await video.dispose();
      });
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      await tester.pumpWidget(
        UncontrolledProviderScope(container: c, child: const YtmLyricsApp()),
      );
      await _pumpFrames(tester, count: 14);
      return (c: c, video: video, router: c.read(appRouterProvider));
    }

    Future<void> go(WidgetTester t, GoRouter r, String p, [int n = 12]) async {
      r.go(p);
      await _pumpFrames(t, count: n);
    }

    testWidgets(
      'A1: swipe frames and tab exits keep 1 video surface without reload or spinner',
      (tester) async {
        final h = await pumpFullApp(tester);
        await go(tester, h.router, '/station', 16);
        expect(videoSurface, findsOneWidget);
        final before = [
          h.video.setSourceCallCount,
          h.video.pauseCallCount,
          h.video.stopCallCount,
          h.video.reducedQuality,
        ];

        final gesture = await tester.startGesture(const Offset(340, 320));
        for (var i = 0; i < 12; i++) {
          await gesture.moveBy(const Offset(-28, 0));
          await tester.pump(const Duration(milliseconds: 16));
          expect(videoSurface, findsOneWidget);
        }
        await gesture.up();
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 24));
          expect(videoSurface, findsOneWidget);
        }

        expectMiniVideo();
        expect(
          find.descendant(
            of: stationMini,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );
        expect(
          h.c.read(stationControllerProvider).status,
          StationPlaybackStatus.playing,
        );
        expect([
          h.video.setSourceCallCount,
          h.video.pauseCallCount,
          h.video.stopCallCount,
          h.video.reducedQuality,
        ], before);

        for (final path in const ['/search', '/library', '/home']) {
          await go(tester, h.router, path, 10);
          expectMiniVideo();
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A2: modal sheet, expanded 16:9 round-trip, and direct /browse push keep 1 surface',
      (tester) async {
        final h = await pumpFullApp(tester);
        await go(tester, h.router, '/station', 16);

        await tester.tap(find.byKey(const Key('station_more_btn')));
        await _pumpFrames(tester, count: 10);
        expect(
          find.byKey(const Key('station_open_in_youtube')),
          findsOneWidget,
        );
        expect(videoSurface, findsOneWidget);
        await tester.tapAt(const Offset(20, 20));
        await _pumpFrames(tester, count: 10);

        await tester.tap(find.byKey(const Key('station_layout_toggle_btn')));
        await _pumpFrames(tester, count: 18);
        expect(videoSurface, findsOneWidget);
        await go(tester, h.router, '/home');
        expectMiniVideo();
        await tester.tap(stationMini);
        await _pumpFrames(tester, count: 12);
        expect(stationMini, findsNothing);
        expect(videoSurface, findsOneWidget);

        const args = YtmCollectionRouteArgs(
          title: 'Test Album',
          browseId: 'MPRE_test',
        );
        unawaited(h.router.push('/browse', extra: args));
        await _pumpFrames(tester, count: 12);
        expect(find.byType(YtmCollectionScreen), findsOneWidget);
        expectMiniVideo();

        h.router.pop();
        await _pumpFrames(tester, count: 12);
        expect(stationMini, findsNothing);
        expect(videoSurface, findsOneWidget);

        await go(tester, h.router, '/home', 10);
        unawaited(h.router.push('/browse', extra: args));
        await _pumpFrames(tester, count: 12);
        expectMiniVideo();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A3: wide layout (915x412) and song coexistence keep <= 1 surface',
      (tester) async {
        final h = await pumpFullApp(tester, size: const Size(915, 412));
        await h.c
            .read(playerControllerProvider.notifier)
            .playTrack(_songA, queue: const [_songA]);
        await _pumpFrames(tester, count: 12);
        expect(find.byKey(const Key('mini_player_active')), findsOneWidget);

        await go(tester, h.router, '/station', 16);
        expect(videoSurface, findsNothing);

        await go(tester, h.router, '/home');
        expectMiniVideo();
        expect(find.byKey(const Key('mini_player_active')), findsNothing);

        await tester.tap(find.byKey(const Key('station_mini_close_btn')));
        await _pumpFrames(tester, count: 12);
        expect(stationMini, findsNothing);
        expect(find.byKey(const Key('mini_player_active')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A4: low-power and audio-only show static YtmArtwork in StationMiniPlayer',
      (tester) async {
        for (final lowPower in const [true, false]) {
          if (!lowPower) await tester.pumpWidget(const SizedBox.shrink());
          final h = await pumpFullApp(
            tester,
            lowPowerMode: lowPower,
            returnLiveVideo: lowPower,
          );
          await go(tester, h.router, '/station', 16);
          await go(tester, h.router, '/home');
          expect(videoSurface, findsNothing);
          expect(
            find.descendant(of: stationMini, matching: find.byType(YtmArtwork)),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A5: StationMiniPlayer video thumbnail fits at 360pt, RTL (ar), and 1.3x text scale',
      (tester) async {
        _setViewport(tester, const Size(360, 640));
        final audio = MockAudioBackend();
        final video = MockVideoBackend();
        final c = makeContainer(
          audio: audio,
          video: video,
          catalog: const [_station1],
        );
        addTearDown(() async {
          c.dispose();
          await audio.dispose();
          await video.dispose();
        });
        await c.read(stationControllerProvider.notifier).openAndPlay(_station1);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              locale: const Locale('ar'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: kAppLocalizationsDelegates,
              theme: buildYtmDarkTheme(),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(360, 640),
                  textScaler: TextScaler.linear(1.3),
                ),
                child: Scaffold(
                  body: Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 14),
                      child: StationMiniPlayer(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _pumpFrames(tester, count: 12);
        final thumb = find.byKey(const Key('station_mini_player_video'));
        expect(thumb, findsOneWidget);
        expect(videoSurface, findsOneWidget);
        expect(
          tester.getCenter(thumb).dx,
          greaterThan(
            tester
                .getCenter(find.byKey(const Key('station_mini_close_btn')))
                .dx,
          ),
        );
        expect(tester.takeException(), isNull);
      },
    );

    test('A6: privacy-safe diagnostics log visibility, buffering source, and NativeVideoBackend transitions', () async {
      final audio = MockAudioBackend();
      final video = MockVideoBackend();
      final nativeVideo = NativeVideoBackend();
      final c = makeContainer(
        audio: audio,
        video: video,
        catalog: const [_station1],
      );
      addTearDown(() async {
        c.dispose();
        await audio.dispose();
        await video.dispose();
        await nativeVideo.dispose();
      });
      final notifier = c.read(stationControllerProvider.notifier);
      notifier.setVideoSurfaceVisible(true);
      await notifier.openAndPlay(_station1);
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      DeviceLog.clearForTest();
      notifier.setVideoSurfaceVisible(false);
      notifier.setVideoSurfaceVisible(false);
      video.simulateStateOnly(PlayerPlaybackStatus.loading);
      await Future<void>.delayed(Duration.zero);
      video.simulateStateOnly(PlayerPlaybackStatus.playing);
      await Future<void>.delayed(Duration.zero);
      VideoPlayerValue v({bool b = false}) => VideoPlayerValue(
        duration: Duration.zero,
        size: const Size(1280, 720),
        isInitialized: true,
        isPlaying: true,
        isBuffering: b,
      );
      nativeVideo.handleControllerValueForTest(v(), isLive: true);
      nativeVideo.handleControllerValueForTest(v(), isLive: true);
      nativeVideo.handleControllerValueForTest(v(b: true), isLive: true);
      final dump = DeviceLog.dump();
      final lines = dump.split('\n');
      expect(
        lines.where((l) => l.contains('[station] surface visible=false')),
        hasLength(1),
      );
      expect(
        dump,
        contains('[station] buffering from=playing video=true visible=false'),
      );
      final vb = lines
          .where((l) => l.contains('[video-backend] status='))
          .toList();
      expect(vb, hasLength(2));
      expect(
        vb[0],
        contains('status=playing live=true playing=true buffering=false'),
      );
      expect(
        vb[1],
        contains('status=loading live=true playing=true buffering=true'),
      );
      for (final s in [
        _station1.title,
        _station1.artist,
        _station1.videoId,
        'video.invalid',
      ]) {
        expect(dump, isNot(contains(s)));
      }
    });
  });
}
