import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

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
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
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
import 'package:ytm_lyrics_ios/features/player/presentation/widgets/video_surface_view.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/thermal_power_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/video_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/station/data/live_chat_image_cache.dart';
import 'package:ytm_lyrics_ios/features/station/data/station_hidden_store.dart';
import 'package:ytm_lyrics_ios/features/station/data/station_live_chat_parser.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_live_chat_models.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_live_chat_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/providers/station_catalog_providers.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/screens/station_screen.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/live_chat_image.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_comments_sheet.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_mini_player.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_chat_api.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_live_availability_api.dart';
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
const _station3 = YtmTrack(
  videoId: 'st_live_3',
  title: 'Ambient Rain',
  artist: 'Station Channel Three',
  liveKind: YtmLiveKind.station,
);

/// Station catalog of [_pumpStationScreen] that a test can replace.
class _TestCatalog extends Notifier<List<YtmTrack>> {
  _TestCatalog([this._initial = const []]);

  final List<YtmTrack> _initial;

  @override
  List<YtmTrack> build() => _initial;

  void replace(List<YtmTrack> tracks) => state = tracks;
}

final _testCatalogProvider = NotifierProvider<_TestCatalog, List<YtmTrack>>(
  _TestCatalog.new,
);

class _FakeStationLiveApi
    implements
        YtmApiClient,
        YtmLiveStreamApi,
        YtmLiveAvailabilityApi,
        YtmVideoStreamApi,
        YtmPairingApi,
        YtmLiveChatApi {
  bool returnLiveVideo = true;
  final Set<String> offAir = {};
  final Set<String> refused = {};
  final Set<String> ended = {};
  bool refusedOnce = false;
  final List<String> availabilityChecks = [];
  Duration liveVideoDelay = Duration.zero;
  Duration liveAudioDelay = Duration.zero;
  final List<String> liveVideoCalls = [];
  final List<String> liveAudioCalls = [];
  final List<String> chatInitialCalls = [];
  final List<String> chatContinuationCalls = [];
  final List<String> descriptionCalls = [];
  final List<({String videoId, bool liked})> likeCalls = [];

  Future<StationLiveChatPage> Function(String videoId)? onInitialChat;
  Future<StationLiveChatPage> Function(String continuation)? onContinuationChat;
  Future<String?> Function(String videoId)? onFetchDescription;

  @override
  Future<YtmLiveAvailability> checkLiveAvailability(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    availabilityChecks.add(videoId);
    return offAir.contains(videoId)
        ? YtmLiveAvailability.offAir
        : YtmLiveAvailability.onAir;
  }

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
    if (ended.contains(videoId)) throw const YtmLiveEndedException();
    if (refused.contains(videoId)) {
      if (refusedOnce) refused.remove(videoId);
      throw const YtmLiveRefusedException();
    }
    if (!returnLiveVideo || offAir.contains(videoId)) return null;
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
      streamDetails: StationStreamDetails(
        description:
            'Stream description for $videoId\nhttps://example.invalid/$videoId',
      ),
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
  Future<StationStreamDetails?> fetchStreamDetails(
    String videoId, {
    CancelToken? cancelToken,
  }) async {
    descriptionCalls.add(videoId);
    return StationStreamDetails(
      description: onFetchDescription != null
          ? await onFetchDescription!(videoId)
          : 'Stream description for $videoId\nhttps://example.invalid/$videoId',
    );
  }

  @override
  Future<void> setTrackLikeStatus(
    String videoId, {
    required bool liked,
    CancelToken? cancelToken,
  }) async {
    likeCalls.add((videoId: videoId, liked: liked));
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

class _SignedInAuth extends AuthController {
  @override
  YtmAuthState build() => YtmAuthState(
    credentials: YtmAuthCredentials(
      rawCookie: 'SAPISID=test',
      sapisid: 'test',
      savedAt: DateTime.utc(2026, 12, 24),
    ),
    isLoading: false,
  );
}

class _SignedOutAuth extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState(isLoading: false);
}

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

Future<void> _pumpSingleTapDelay(WidgetTester tester) async {
  // Wait past kDoubleTapTimeout (300ms) so GestureDetector confirms single tap.
  await tester.pump(const Duration(milliseconds: 350));
  await _pumpFrames(tester, count: 16);
}

Future<_WidgetHarness> _pumpStationScreen(
  WidgetTester tester, {
  required Size size,
  List<YtmTrack> catalog = const [_station1, _station2],
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  EdgeInsets viewPadding = EdgeInsets.zero,
  EdgeInsets systemGestureInsets = EdgeInsets.zero,
  bool disableAnimations = false,
  bool isPageVisible = true,
  bool signedIn = false,
  bool lowPowerMode = false,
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
      authControllerProvider.overrideWith(
        signedIn ? _SignedInAuth.new : _SignedOutAuth.new,
      ),
      _testCatalogProvider.overrideWith(() => _TestCatalog(catalog)),
      stationUnfilteredCatalogProvider.overrideWith(
        (ref) => ref.watch(_testCatalogProvider),
      ),
      if (lowPowerMode) effectiveLowPowerProvider.overrideWithValue(true),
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
            systemGestureInsets: systemGestureInsets,
            disableAnimations: disableAnimations,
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

  group('A2: Live chat parser, API contract, controller lifecycle, and privacy', () {
    test('extracts initial continuation and handles disabled chat', () {
      final enabledNext = {
        'contents': {
          'twoColumnWatchNextResults': {
            'conversationBar': {
              'liveChatRenderer': {
                'continuations': [
                  {
                    'reloadContinuationData': {'continuation': 'init_tok_123'},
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
      expect(page.messages[0].authorPhotoUrl, 'https://img.invalid/large.jpg');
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

    test('extractStreamDescription handles attributedDescription, legacy description, engagementPanels fallback, and blank/missing payloads', () {
      // Priority 1a: videoSecondaryInfoRenderer.attributedDescription.content
      final attributed = {
        'contents': {
          'twoColumnWatchNextResults': {
            'results': {
              'results': {
                'contents': [
                  {
                    'videoSecondaryInfoRenderer': {
                      'attributedDescription': {
                        'content': '  Attributed stream info\nLine 2  ',
                      },
                      'description': {'simpleText': 'Legacy fallback'},
                    },
                  },
                ],
              },
            },
          },
        },
      };
      expect(
        StationLiveChatParser.extractStreamDescription(attributed),
        'Attributed stream info\nLine 2',
      );

      // Priority 1b: videoSecondaryInfoRenderer.description runs
      final legacyRuns = {
        'contents': {
          'twoColumnWatchNextResults': {
            'results': {
              'results': {
                'contents': [
                  {
                    'videoSecondaryInfoRenderer': {
                      'description': {
                        'runs': [
                          {'text': 'Legacy '},
                          {'text': 'runs text'},
                        ],
                      },
                    },
                  },
                ],
              },
            },
          },
        },
      };
      expect(
        StationLiveChatParser.extractStreamDescription(legacyRuns),
        'Legacy runs text',
      );

      // Priority 2a: engagementPanels attributedDescriptionBodyText
      final panelAttributed = {
        'engagementPanels': [
          {
            'engagementPanelSectionListRenderer': {
              'content': {
                'structuredDescriptionContentRenderer': {
                  'items': [
                    {
                      'expandableVideoDescriptionBodyRenderer': {
                        'attributedDescriptionBodyText': {
                          'content': 'Panel attributed description',
                        },
                      },
                    },
                  ],
                },
              },
            },
          },
        ],
      };
      expect(
        StationLiveChatParser.extractStreamDescription(panelAttributed),
        'Panel attributed description',
      );

      // Priority 2b: engagementPanels descriptionBodyText
      final panelLegacy = {
        'engagementPanels': [
          {
            'engagementPanelSectionListRenderer': {
              'content': {
                'structuredDescriptionContentRenderer': {
                  'items': [
                    {
                      'expandableVideoDescriptionBodyRenderer': {
                        'descriptionBodyText': {
                          'simpleText': 'Panel legacy text',
                        },
                      },
                    },
                  ],
                },
              },
            },
          },
        ],
      };
      expect(
        StationLiveChatParser.extractStreamDescription(panelLegacy),
        'Panel legacy text',
      );

      // Blank / missing -> null
      expect(
        StationLiveChatParser.extractStreamDescription(const {
          'contents': {
            'twoColumnWatchNextResults': {
              'results': {
                'results': {
                  'contents': [
                    {
                      'videoSecondaryInfoRenderer': {
                        'attributedDescription': {'content': '   \n\t '},
                      },
                    },
                  ],
                },
              },
            },
          },
        }),
        isNull,
      );
      expect(StationLiveChatParser.extractStreamDescription(const {}), isNull);
    });

    test('YtmInnerTubeClient fetchInitialLiveChat preserves streamDetails and fetchStreamDetails sends signed-out WEB next', () async {
      final recorded = <RequestOptions>[];
      var includeContinuation = true;
      final dio = Dio();
      dio.httpClientAdapter = _FakeHttpAdapter((options) async {
        recorded.add(options);
        if (options.path.contains('/next')) {
          final payload = <String, dynamic>{
            'contents': {
              'twoColumnWatchNextResults': {
                if (includeContinuation)
                  'conversationBar': {
                    'liveChatRenderer': {
                      'continuations': [
                        {
                          'reloadContinuationData': {
                            'continuation': 'cont_next_1',
                          },
                        },
                      ],
                    },
                  },
                'results': {
                  'results': {
                    'contents': [
                      {
                        'videoSecondaryInfoRenderer': {
                          'attributedDescription': {
                            'content': 'Live 24/7 radio description',
                          },
                        },
                      },
                    ],
                  },
                },
              },
            },
          };
          return ResponseBody.fromString(
            jsonEncode(payload),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        final chatPayload = {
          'continuationContents': {
            'liveChatContinuation': {
              'actions': [
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatTextMessageRenderer': {
                        'id': 'c1',
                        'authorName': {'simpleText': 'Bob'},
                        'message': {'simpleText': 'Hi'},
                      },
                    },
                  },
                },
              ],
              'continuations': [
                {
                  'timedContinuationData': {
                    'continuation': 'cont_next_2',
                    'timeoutMs': 4000,
                  },
                },
              ],
            },
          },
        };
        return ResponseBody.fromString(
          jsonEncode(chatPayload),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final client = YtmInnerTubeClient(dio: dio);

      // 1. Continuation present: returns messages AND preserves streamDetails.
      final page = await client.fetchInitialLiveChat('vid_abc');
      expect(page.unavailable, isFalse);
      expect(page.messages, hasLength(1));
      expect(page.streamDetails?.description, 'Live 24/7 radio description');
      expect(recorded.first.headers.containsKey('Cookie'), isFalse);
      expect(recorded.first.headers.containsKey('Authorization'), isFalse);

      // 2. Continuation absent: unavailable page still preserves description.
      includeContinuation = false;
      final unavail = await client.fetchInitialLiveChat('vid_unavail');
      expect(unavail.unavailable, isTrue);
      expect(unavail.streamDetails?.description, 'Live 24/7 radio description');

      // 3. Standalone fetchStreamDetails calls signed-out WEB next.
      final standalone = await client.fetchStreamDetails('vid_only');
      expect(standalone?.description, 'Live 24/7 radio description');
    });

    test('StationDescriptionController reuses seeded cache, falls back to fetchStreamDetails on miss, retries on error, and keeps DeviceLog privacy-safe', () async {
      final api = _FakeStationLiveApi();
      var descAttempt = 0;
      api.onFetchDescription = (videoId) async {
        descAttempt++;
        if (descAttempt == 1) {
          throw StateError('SECRET_DESC_ERROR_777');
        }
        return 'SECRET_DESC_BODY_$videoId';
      };

      final container = ProviderContainer(
        overrides: [ytmInnerTubeClientProvider.overrideWithValue(api)],
      );
      addTearDown(container.dispose);

      // Chat activation seeds description cache -> load hits cache with 0 API calls.
      await container
          .read(stationLiveChatControllerProvider.notifier)
          .activate('vid_seeded');
      final descCtrl = container.read(
        stationDescriptionControllerProvider.notifier,
      );
      await descCtrl.load('vid_seeded');
      expect(api.descriptionCalls, isEmpty);
      expect(
        container.read(stationDescriptionControllerProvider).status,
        StationDescriptionStatus.ready,
      );
      expect(
        container.read(stationDescriptionControllerProvider).description,
        contains('Stream description for vid_seeded'),
      );

      // Uncached video triggers fetchStreamDetails, fails, then recovers on retry.
      await descCtrl.load('SECRET_DESC_VID');
      expect(api.descriptionCalls, ['SECRET_DESC_VID']);
      expect(
        container.read(stationDescriptionControllerProvider).status,
        StationDescriptionStatus.error,
      );

      await descCtrl.retry();
      expect(
        container.read(stationDescriptionControllerProvider).status,
        StationDescriptionStatus.ready,
      );
      expect(
        container.read(stationDescriptionControllerProvider).description,
        'SECRET_DESC_BODY_SECRET_DESC_VID',
      );

      final dump = DeviceLog.dump();
      expect(dump, isNot(contains('SECRET_DESC_ERROR_777')));
      expect(dump, isNot(contains('SECRET_DESC_BODY_')));
      expect(dump, isNot(contains('SECRET_DESC_VID')));
    });
  });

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
        text: 'member $body',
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
        // The sheet follows the newest message; check it, then the oldest.
        expect(find.textContaining('member $body'), findsOneWidget);
        await tester.drag(
          find.byKey(const Key('station_comments_list')),
          const Offset(0, 900),
        );
        await _pumpFrames(tester, count: 8);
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
      expect(find.byIcon(Icons.card_membership_rounded), findsWidgets);
      await tester.drag(
        find.byKey(const Key('station_comments_list')),
        const Offset(0, 900),
      );
      await _pumpFrames(tester, count: 8);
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
      'A1-A6: removes top layout button & in-screen play/pause, switches vertical <-> 16:9 on single tap, supports 16:9 vertical swipe paging, and shows description panel after closing chat',
      (tester) async {
        final harness = await _pumpStationScreen(
          tester,
          size: const Size(390, 844),
          viewPadding: const EdgeInsets.only(top: 44, bottom: 20),
        );

        // A1 & A3: No top-bar layout toggle button, no permanent play/pause
        // button, and no center play/pause indicator.
        expect(
          find.byKey(const Key('station_layout_toggle_btn')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('station_play_pause_st_live_1')),
          findsNothing,
        );
        expect(find.byKey(const Key('station_chat_btn')), findsNothing);
        expect(find.byKey(const Key('station_video_tap_area')), findsOneWidget);
        expect(
          find.byKey(const Key('station_center_playback_indicator')),
          findsNothing,
        );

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

        // Vertical stage semantics expose standard-view switch label and Like
        // custom semantics action.
        final semanticsHandle = tester.ensureSemantics();
        try {
          final stageSemantics = tester.getSemantics(
            find.byKey(const Key('station_video_tap_area')),
          );
          expect(stageSemantics.label, 'Switch to 16:9 and description layout');
          expect(
            stageSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          expect(
            stageSemantics.getSemanticsData().customSemanticsActionIds,
            isNotEmpty,
          );
        } finally {
          semanticsHandle.dispose();
        }

        // #288: Single-tapping the vertical stage enters 16:9 + description
        // without toggling play/pause; live chat opens from there.
        await tester.tapAt(const Offset(195, 360));
        await _pumpSingleTapDelay(tester);
        expect(
          find.byKey(const Key('station_description_panel')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('station_comments_sheet')), findsNothing);
        await tester.tap(find.byKey(const Key('station_reopen_chat_btn')));
        await _pumpFrames(tester, count: 16);
        expect(
          harness.container.read(stationControllerProvider).isPlaying,
          isTrue,
        );
        expect(
          find.byKey(const Key('station_layout_toggle_btn')),
          findsNothing,
        );
        final videoFrame = find.byKey(
          const Key('station_expanded_video_frame'),
        );
        final commentsSheet = find.byKey(const Key('station_comments_sheet'));
        expect(videoFrame, findsOneWidget);
        expect(commentsSheet, findsOneWidget);
        expect(find.byType(TextField), findsNothing);
        expect(find.byKey(const Key('mock_video_surface')), findsOneWidget);

        final videoRect = tester.getRect(videoFrame);
        final sheetRect = tester.getRect(commentsSheet);
        expect(videoRect.width / videoRect.height, closeTo(16 / 9, 0.02));
        expect(videoRect.top, closeTo(44.0 + 52.0, 0.5));
        // #269: live chat sits directly beneath the video.
        expect(sheetRect.top, closeTo(videoRect.bottom, 0.5));
        // Live chat messages loaded.
        expect(find.textContaining('Hello from st_live_1'), findsOneWidget);
        expect(
          harness.container.read(stationLiveChatControllerProvider).isActive,
          isTrue,
        );

        // Expanded 16:9 video semantics expose vertical-view switch label.
        final expandedSemanticsHandle = tester.ensureSemantics();
        try {
          final expandedSemantics = tester.getSemantics(
            find.byKey(const Key('station_expanded_video_tap_area')),
          );
          expect(expandedSemantics.label, 'Switch to vertical live layout');
          expect(
            expandedSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
        } finally {
          expandedSemanticsHandle.dispose();
        }

        // A6: Vertical swipe up on the 16:9 video switches to next station
        // while staying in 16:9 + live chat, and wraps at end/start (#288).
        await tester.fling(videoFrame, const Offset(0, -140), 700);
        await _pumpFrames(tester, count: 16);
        expect(harness.container.read(stationControllerProvider).index, 1);
        expect(videoFrame, findsOneWidget);
        expect(commentsSheet, findsOneWidget);
        expect(find.textContaining('Hello from st_live_2'), findsOneWidget);

        await tester.fling(videoFrame, const Offset(0, -140), 700);
        await _pumpFrames(tester, count: 16);
        expect(harness.container.read(stationControllerProvider).index, 0);

        await tester.fling(videoFrame, const Offset(0, 140), 700);
        await _pumpFrames(tester, count: 16);
        expect(harness.container.read(stationControllerProvider).index, 1);

        await tester.fling(videoFrame, const Offset(0, 140), 700);
        await _pumpFrames(tester, count: 16);
        expect(harness.container.read(stationControllerProvider).index, 0);
        expect(find.textContaining('Hello from st_live_1'), findsOneWidget);

        // A5: Dragging down the chat header closes chat -> keeps 16:9 video
        // and shows description panel while deactivating chat polling.
        await tester.fling(
          find.byKey(const Key('station_comments_drag_header')),
          const Offset(0, 220),
          900,
        );
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('station_comments_sheet')), findsNothing);
        expect(videoFrame, findsOneWidget);
        expect(
          find.byKey(const Key('station_description_panel')),
          findsOneWidget,
        );
        expect(
          find.textContaining('Stream description for st_live_1'),
          findsOneWidget,
        );
        expect(
          harness.container.read(stationLiveChatControllerProvider).isActive,
          isFalse,
        );
        // Cached from initial chat next response -> 0 extra description calls.
        expect(harness.api.descriptionCalls, isEmpty);

        // Reopen live chat button (>= 44pt) switches back to live chat.
        final reopenBtn = find.byKey(const Key('station_reopen_chat_btn'));
        expect(reopenBtn, findsOneWidget);
        expect(
          tester.getRect(reopenBtn).height,
          greaterThanOrEqualTo(kMinTapTarget),
        );
        await tester.tap(reopenBtn);
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('station_comments_sheet')), findsOneWidget);
        expect(
          harness.container.read(stationLiveChatControllerProvider).isActive,
          isTrue,
        );

        // A2 & A3: Single-tapping the 16:9 video returns to vertical mode
        // without pausing playback.
        await tester.tap(
          find.byKey(const Key('station_expanded_video_tap_area')),
        );
        await _pumpSingleTapDelay(tester);
        expect(find.byKey(const Key('station_comments_sheet')), findsNothing);
        expect(
          find.byKey(const Key('station_description_panel')),
          findsNothing,
        );
        expect(
          harness.container.read(stationControllerProvider).isPlaying,
          isTrue,
        );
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

        // Close chat -> transitions to description panel (stays 16:9); tap
        // 16:9 video to return to vertical, then switch to empty state.
        await tester.tap(find.byKey(const Key('station_chat_description_btn')));
        await _pumpFrames(tester, count: 16);
        expect(
          find.byKey(const Key('station_description_panel')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('station_expanded_video_tap_area')),
        );
        await _pumpSingleTapDelay(tester);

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

        // Close chat -> reopen chat after switching to error state.
        await tester.tap(find.byKey(const Key('station_chat_description_btn')));
        await _pumpFrames(tester, count: 16);
        mode = 'error';
        await tester.tap(find.byKey(const Key('station_reopen_chat_btn')));
        await _pumpFrames(tester, count: 12);
        await container
            .read(stationLiveChatControllerProvider.notifier)
            .retry();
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
      'A3 & A7: AppShell isPageVisible false stops chat and keeps the video playing (#207); layout holds at 360x500 tight-height, 360x640 RTL textScale 1.3 (vertical, chat, description), and 915x412 landscape',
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

        // 2. 360x640 + RTL (ar) + textScale 1.3 (vertical, 16:9 chat, and 16:9 description).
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

        await tester.tap(find.byKey(const Key('station_chat_description_btn')));
        await _pumpFrames(tester, count: 16);
        expect(
          find.byKey(const Key('station_description_panel')),
          findsOneWidget,
        );
        final arReopenRect = tester.getRect(
          find.byKey(const Key('station_reopen_chat_btn')),
        );
        expect(arReopenRect.height, greaterThanOrEqualTo(kMinTapTarget));
        expect(arReopenRect.width, greaterThanOrEqualTo(kMinTapTarget));
        expect(tester.takeException(), isNull);

        // 3. 915x412 wide/landscape safe fallback (audio-only, zero overflow,
        // no permanent play button, and tapping artwork does not toggle play/pause).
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
        expect(find.byKey(const Key('station_video_tap_area')), findsNothing);
        await tester.tapAt(const Offset(457, 160));
        await _pumpSingleTapDelay(tester);
        expect(
          wideHarness.container.read(stationControllerProvider).isPlaying,
          isTrue,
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

    testWidgets('the more sheet removes a station from the history (#301)', (
      tester,
    ) async {
      final h = await pumpFullApp(tester);
      await go(tester, h.router, '/station', 16);
      await h.c.read(stationControllerProvider.notifier).openAndPlay(_station1);
      await _pumpFrames(tester);
      const removeKey = Key('station_remove_from_history');
      final shown = h.c.read(stationControllerProvider).current!.videoId;
      List<String> history() => [
        for (final t in h.c.read(stationHistoryProvider)) t.videoId,
      ];
      expect(history(), contains(shown));

      await tester.tap(find.byKey(const Key('station_more_btn')));
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(removeKey), findsOneWidget);
      await tester.tap(find.byKey(removeKey));
      await _pumpFrames(tester, count: 10);
      expect(history(), isNot(contains(shown)));
      expect(h.c.read(stationControllerProvider).current!.videoId, shown);
      expect(
        h.c.read(stationControllerProvider).status,
        StationPlaybackStatus.playing,
      );

      await tester.tap(find.byKey(const Key('station_more_btn')));
      await _pumpFrames(tester, count: 10);
      expect(find.byKey(removeKey), findsNothing);
    });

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

        await tester.tap(find.byKey(const Key('station_live_chat_overlay')));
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
        // Stacked mini-players (#252): video surface stays on the station bar only.
        expectMiniVideo();
        expect(find.byKey(const Key('mini_player_active')), findsOneWidget);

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

    test('#296: each start logs its breakdown once, video or audio', () async {
      final audio = MockAudioBackend();
      final video = MockVideoBackend();
      final c = makeContainer(
        audio: audio,
        video: video,
        catalog: const [_station1, _station2],
      );
      addTearDown(() async {
        c.dispose();
        await audio.dispose();
        await video.dispose();
      });
      List<String> starts() => [
        for (final line in DeviceLog.dump().split('\n'))
          if (line.contains('[station] start video=')) line,
      ];
      final notifier = c.read(stationControllerProvider.notifier);
      DeviceLog.clearForTest();
      await notifier.openAndPlay(_station1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // Buffering in the middle is not another start.
      video.simulateStateOnly(PlayerPlaybackStatus.loading);
      await Future<void>.delayed(Duration.zero);
      video.simulateStateOnly(PlayerPlaybackStatus.playing);
      await Future<void>.delayed(Duration.zero);
      expect(
        starts().single,
        matches(
          RegExp(r'start video=true resolveMs=\d+ prepareMs=\d+ totalMs=\d+$'),
        ),
      );

      // A master that does not load ends up as audio.
      video.failNextLoad = true;
      await notifier.skip(1);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final state = c.read(stationControllerProvider);
      expect(state.isPlaying, isTrue);
      expect(state.isUsingVideoBackend, isFalse);
      expect(starts(), hasLength(2));
      expect(starts().last, contains('start video=false'));
      expect(starts().join(), isNot(contains(_station1.videoId)));
    });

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

    testWidgets(
      'Issue #235 A3 & A6: horizontal swipe on 16:9 video frame passes through to AppShell (/home) and StationMiniPlayer still toggles play/pause',
      (tester) async {
        final h = await pumpFullApp(tester);
        await go(tester, h.router, '/station', 16);

        // Enter 16:9 + description by single-tapping vertical stage.
        await tester.tapAt(const Offset(195, 360));
        await _pumpSingleTapDelay(tester);
        final videoFrame = find.byKey(
          const Key('station_expanded_video_frame'),
        );
        expect(videoFrame, findsOneWidget);
        expect(
          find.byKey(const Key('station_description_panel')),
          findsOneWidget,
        );

        // Horizontal drag across the 16:9 video frame navigates back to /home
        // via AppShell's horizontal PageView.
        final rect = tester.getRect(videoFrame);
        await tester.flingFrom(
          Offset(rect.right - 24, rect.center.dy),
          const Offset(-260, 0),
          900,
        );
        await _pumpFrames(tester, count: 20);
        expectMiniVideo();

        // A3: StationMiniPlayer play/pause button continues to toggle playback.
        final miniPlayPause = find.byKey(const Key('station_mini_play_btn'));
        expect(miniPlayPause, findsOneWidget);
        expect(h.c.read(stationControllerProvider).isPlaying, isTrue);
        await tester.tap(miniPlayPause);
        await _pumpFrames(tester, count: 10);
        expect(h.c.read(stationControllerProvider).isPlaying, isFalse);
        await tester.tap(miniPlayPause);
        await _pumpFrames(tester, count: 10);
        expect(h.c.read(stationControllerProvider).isPlaying, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Issue #235: double-tap like, description panel states, 16:9 vertical swipe in description, and system back', () {
    testWidgets(
      'A4: double-tap toggles like in vertical & 16:9 modes without changing playback ownership, syncs API only when signed in, and exposes dynamic Semantics action + more-menu item',
      (tester) async {
        // 1. Signed-out: double-tap saves locally without calling server API.
        final signedOut = await _pumpStationScreen(
          tester,
          size: const Size(390, 844),
          signedIn: false,
        );
        expect(
          signedOut.container.read(playbackOwnerProvider),
          PlaybackOwner.station,
        );
        expect(
          signedOut.container
              .read(playerControllerProvider)
              .likedVideoIds
              .contains(_station1.videoId),
          isFalse,
        );

        // Double-tap on vertical stage likes without entering 16:9 mode.
        await tester.tapAt(const Offset(195, 360));
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(const Offset(195, 360));
        await _pumpFrames(tester, count: 8);

        expect(
          signedOut.container
              .read(playerControllerProvider)
              .likedVideoIds
              .contains(_station1.videoId),
          isTrue,
        );
        expect(signedOut.api.likeCalls, isEmpty);
        expect(
          signedOut.container.read(playbackOwnerProvider),
          PlaybackOwner.station,
        );
        expect(
          signedOut.container.read(stationControllerProvider).isPlaying,
          isTrue,
        );
        expect(
          find.byKey(const Key('station_expanded_video_frame')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('station_like_feedback_indicator')),
          findsOneWidget,
        );

        // Feedback indicator auto-hides after likeFeedbackDuration.
        await tester.pump(StationScreen.likeFeedbackDuration);
        await _pumpFrames(tester, count: 4);
        expect(
          find.byKey(const Key('station_like_feedback_indicator')),
          findsNothing,
        );

        // 2. Signed-in: double-tap calls setTrackLikeStatus, Semantics action
        // dynamically flips Like <-> Remove like, and ... menu item works.
        SharedPreferences.setMockInitialValues({});
        final signedIn = await _pumpStationScreen(
          tester,
          size: const Size(390, 844),
          signedIn: true,
        );
        final semanticsHandle = tester.ensureSemantics();
        try {
          final nodeBefore = tester.getSemantics(
            find.byKey(const Key('station_video_tap_area')),
          );
          final actionIdsBefore = nodeBefore
              .getSemanticsData()
              .customSemanticsActionIds!;
          expect(actionIdsBefore, hasLength(1));
          final actionBefore = CustomSemanticsAction.getAction(
            actionIdsBefore.first,
          );
          expect(actionBefore?.label, 'Like');

          // Triggering custom semantics action toggles like and shows feedback.
          tester
              .renderObject(find.byKey(const Key('station_video_tap_area')))
              .owner!
              .semanticsOwner!
              .performAction(
                nodeBefore.id,
                SemanticsAction.customAction,
                actionIdsBefore.first,
              );
          await _pumpFrames(tester, count: 8);
          expect(
            signedIn.container
                .read(playerControllerProvider)
                .likedVideoIds
                .contains(_station1.videoId),
            isTrue,
          );
          expect(signedIn.api.likeCalls, [
            (videoId: _station1.videoId, liked: true),
          ]);
          expect(
            find.byKey(const Key('station_like_feedback_indicator')),
            findsOneWidget,
          );

          // Semantics action label dynamically updates to Remove like.
          final nodeAfter = tester.getSemantics(
            find.byKey(const Key('station_video_tap_area')),
          );
          final actionAfter = CustomSemanticsAction.getAction(
            nodeAfter.getSemanticsData().customSemanticsActionIds!.first,
          );
          expect(actionAfter?.label, 'Remove like');
        } finally {
          semanticsHandle.dispose();
        }

        await tester.pump(StationScreen.likeFeedbackDuration);
        await _pumpFrames(tester, count: 4);

        // Enter 16:9 mode and double-tap the 16:9 video to unlike without
        // exiting 16:9 or changing playback.
        await tester.tapAt(const Offset(195, 360));
        await _pumpSingleTapDelay(tester);
        final videoFrame = find.byKey(
          const Key('station_expanded_video_frame'),
        );
        expect(videoFrame, findsOneWidget);
        final frameCenter = tester.getCenter(videoFrame);
        await tester.tapAt(frameCenter);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(frameCenter);
        await _pumpFrames(tester, count: 8);

        expect(
          signedIn.container
              .read(playerControllerProvider)
              .likedVideoIds
              .contains(_station1.videoId),
          isFalse,
        );
        expect(signedIn.api.likeCalls.last, (
          videoId: _station1.videoId,
          liked: false,
        ));
        expect(videoFrame, findsOneWidget);
        expect(
          find.byKey(const Key('station_like_feedback_indicator')),
          findsOneWidget,
        );

        // Top ... menu includes Like/Unlike entry that toggles like.
        await tester.tap(find.byKey(const Key('station_more_btn')));
        await _pumpFrames(tester, count: 10);
        final menuLike = find.byKey(const Key('station_menu_like'));
        expect(menuLike, findsOneWidget);
        expect(
          find.descendant(of: menuLike, matching: find.text('Like')),
          findsOneWidget,
        );
        await tester.tap(menuLike);
        await _pumpFrames(tester, count: 10);
        expect(
          signedIn.container
              .read(playerControllerProvider)
              .likedVideoIds
              .contains(_station1.videoId),
          isTrue,
        );
        expect(signedIn.api.likeCalls.last, (
          videoId: _station1.videoId,
          liked: true,
        ));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'A2, A5 & A6: description panel shows loading/empty/error-retry, preserves 16:9 + description on vertical swipe, and system Back returns to vertical in 1 step',
      (tester) async {
        final api = _FakeStationLiveApi();
        // Return chat without stream description so closing chat exercises
        // the standalone fetchStreamDetails fallback & error/empty paths.
        api.onInitialChat = (videoId) async => StationLiveChatPage(
          messages: [
            StationLiveChatMessage(
              id: 'msg_$videoId',
              authorName: 'Host',
              text: 'Chat for $videoId',
            ),
          ],
          nextContinuation: 'cont_$videoId',
          pollIntervalMs: 5000,
        );

        final st1Completer = Completer<String?>();
        var st2Calls = 0;
        api.onFetchDescription = (videoId) async {
          if (videoId == _station1.videoId) {
            return st1Completer.future;
          }
          st2Calls++;
          if (st2Calls == 1) {
            throw StateError('description fetch failed');
          }
          return null; // Empty description after retry
        };

        final harness = await _pumpStationScreen(
          tester,
          size: const Size(390, 844),
          customApi: api,
        );

        // Open 16:9 + live chat, then close chat -> loading state.
        await tester.tap(find.byKey(const Key('station_live_chat_overlay')));
        await _pumpFrames(tester, count: 16);
        await tester.tap(find.byKey(const Key('station_chat_description_btn')));
        await _pumpFrames(tester, count: 12);
        expect(
          find.byKey(const Key('station_expanded_video_frame')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('station_description_loading')),
          findsOneWidget,
        );
        expect(
          harness.container.read(stationLiveChatControllerProvider).isActive,
          isFalse,
        );

        // Complete description load -> ready plain text.
        st1Completer.complete('Live lofi music\nhttps://youtube.com/watch?v=1');
        await _pumpFrames(tester, count: 12);
        expect(
          find.byKey(const Key('station_description_text')),
          findsOneWidget,
        );
        expect(find.textContaining('Live lofi music'), findsOneWidget);

        // A6: Vertical swipe up on 16:9 video while in description panel
        // switches to station 2, stays in 16:9 + description, keeps chat
        // deactivated, and fetches station 2's description (which errors first).
        final videoFrame = find.byKey(
          const Key('station_expanded_video_frame'),
        );
        await tester.fling(videoFrame, const Offset(0, -140), 700);
        await _pumpFrames(tester, count: 16);
        expect(harness.container.read(stationControllerProvider).index, 1);
        expect(videoFrame, findsOneWidget);
        expect(find.byKey(const Key('station_comments_sheet')), findsNothing);
        expect(
          find.byKey(const Key('station_description_error')),
          findsOneWidget,
        );
        expect(
          harness.container.read(stationLiveChatControllerProvider).isActive,
          isFalse,
        );

        // Tap Retry -> empty description fallback.
        await tester.tap(
          find.byKey(const Key('station_description_retry_btn')),
        );
        await _pumpFrames(tester, count: 12);
        expect(
          find.byKey(const Key('station_description_empty')),
          findsOneWidget,
        );

        // A5: System Back (PopScope) from 16:9 + description returns directly
        // to vertical full-bleed mode in 1 step and resumes inline chat.
        final popScope = tester.widget<PopScope<Object?>>(
          find.descendant(
            of: find.byType(StationScreen),
            matching: find.byWidgetPredicate((w) => w is PopScope),
          ),
        );
        expect(popScope.canPop, isFalse);
        popScope.onPopInvokedWithResult?.call(false, null);
        await _pumpFrames(tester, count: 20);
        expect(
          find.byKey(const Key('station_description_panel')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('station_expanded_video_frame')),
          findsNothing,
        );
        expect(
          harness.container.read(stationLiveChatControllerProvider).isActive,
          isTrue,
        );

        // #288: Tapping the inline chat opens 16:9 + live chat.
        await tester.tap(find.byKey(const Key('station_live_chat_overlay')));
        await _pumpFrames(tester, count: 16);
        expect(find.byKey(const Key('station_comments_sheet')), findsOneWidget);
        expect(
          find.byKey(const Key('station_description_panel')),
          findsNothing,
        );

        // System Back from 16:9 + live chat also returns to vertical in 1 step.
        final popScopeChat = tester.widget<PopScope<Object?>>(
          find.descendant(
            of: find.byType(StationScreen),
            matching: find.byWidgetPredicate((w) => w is PopScope),
          ),
        );
        expect(popScopeChat.canPop, isFalse);
        popScopeChat.onPopInvokedWithResult?.call(false, null);
        await _pumpFrames(tester, count: 20);
        expect(find.byKey(const Key('station_comments_sheet')), findsNothing);
        expect(
          find.byKey(const Key('station_expanded_video_frame')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group(
    'Issue #269: action rail, panels beneath the video, and transitions',
    () {
      final rail = find.byKey(const Key('station_action_rail'));
      final more = find.byKey(const Key('station_more_btn'));
      final chatSheet = find.byKey(const Key('station_comments_sheet'));
      final panel = find.byKey(const Key('station_description_panel'));
      final frame = find.byKey(const Key('station_expanded_video_frame'));
      final surface = find.byKey(const Key('mock_video_surface'));
      Finder railButton(String name) =>
          find.byKey(Key('station_rail_${name}_btn'));

      testWidgets(
        'A1: rail actions work, playback stays out of the screen, and only one more button exists',
        (tester) async {
          final h = await _pumpStationScreen(
            tester,
            size: const Size(390, 844),
          );
          bool liked() => h.container
              .read(playerControllerProvider)
              .likedVideoIds
              .contains(_station1.videoId);
          expect(rail, findsOneWidget);
          expect(more, findsOneWidget);
          expect(find.descendant(of: rail, matching: more), findsOneWidget);
          for (final icon in [
            Icons.play_arrow_rounded,
            Icons.pause_rounded,
            Icons.pause_circle_filled_rounded,
          ]) {
            expect(find.byIcon(icon), findsNothing);
          }

          // Like toggles without the stage heart and without changing playback.
          await tester.tap(railButton('like'));
          await _pumpFrames(tester, count: 6);
          expect(liked(), isTrue);
          expect(
            find.byKey(const Key('station_like_feedback_indicator')),
            findsNothing,
          );
          expect(
            h.container.read(playbackOwnerProvider),
            PlaybackOwner.station,
          );
          final semantics = tester.ensureSemantics();
          expect(find.bySemanticsLabel('Remove like'), findsWidgets);
          semantics.dispose();
          await tester.tap(railButton('like'));
          await _pumpFrames(tester, count: 6);
          expect(liked(), isFalse);

          // A swipe that starts on the rail still pages between stations.
          await tester.fling(railButton('chat'), const Offset(0, -400), 1200);
          await _pumpFrames(tester, count: 70);
          expect(h.container.read(stationControllerProvider).index, 1);
          await tester.fling(railButton('chat'), const Offset(0, 400), 1200);
          await _pumpFrames(tester, count: 70);
          expect(h.container.read(stationControllerProvider).index, 0);

          // Live chat: the top bar takes over the more button, never both.
          await tester.tap(railButton('chat'));
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 24));
            expect(more, findsOneWidget);
            expect(surface, findsOneWidget);
          }
          expect(chatSheet, findsOneWidget);
          expect(panel, findsNothing);
          expect(rail, findsNothing);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'A1 & A6: description opens straight from vertical and system back returns',
        (tester) async {
          final h = await _pumpStationScreen(
            tester,
            size: const Size(390, 844),
          );
          await tester.tap(railButton('description'));
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 24));
            expect(chatSheet, findsNothing);
            expect(surface, findsOneWidget);
          }
          expect(panel, findsOneWidget);
          expect(
            tester.getRect(panel).top,
            closeTo(tester.getRect(frame).bottom, 0.5),
          );
          expect(
            h.container.read(stationLiveChatControllerProvider).isActive,
            isFalse,
          );
          // Already fetched with the first chat page.
          expect(h.api.descriptionCalls, isEmpty);

          // Like from the panel.
          await tester.tap(
            find.byKey(const Key('station_description_like_btn')),
          );
          await _pumpFrames(tester, count: 4);
          expect(
            h.container
                .read(playerControllerProvider)
                .likedVideoIds
                .contains(_station1.videoId),
            isTrue,
          );
          expect(
            find.byKey(const Key('station_description_youtube_btn')),
            findsOneWidget,
          );

          // Leaving from the description never flashes the chat sheet.
          await tester.tap(
            find.byKey(const Key('station_expanded_video_tap_area')),
          );
          await tester.pump(const Duration(milliseconds: 350));
          for (var i = 0; i < 18; i++) {
            await tester.pump(const Duration(milliseconds: 24));
            expect(chatSheet, findsNothing);
          }
          expect(panel, findsNothing);
          expect(rail, findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'A6: panels slide over each other and only the target stays, also when interrupted',
        (tester) async {
          final h = await _pumpStationScreen(
            tester,
            size: const Size(390, 844),
          );
          // Opened from the description, so that is what lies beneath (#288).
          await tester.tap(railButton('description'));
          await _pumpFrames(tester, count: 20);
          await tester.tap(find.byKey(const Key('station_reopen_chat_btn')));
          await _pumpFrames(tester, count: 20);
          final restTop = tester.getRect(chatSheet).top;

          // The sheet follows the finger, revealing the description beneath.
          final header = find.byKey(const Key('station_comments_drag_header'));
          final drag = await tester.startGesture(
            tester.getCenter(header) - const Offset(80, 0),
          );
          await drag.moveBy(const Offset(0, 24));
          await drag.moveBy(const Offset(0, 40));
          await tester.pump(const Duration(milliseconds: 200));
          final dragged = tester.getRect(chatSheet).top;
          expect(dragged, greaterThan(restTop + 20));
          expect(panel, findsOneWidget);
          expect(
            h.container.read(stationLiveChatControllerProvider).isActive,
            isTrue,
          );
          // A short slow drag snaps back.
          await drag.up();
          await _pumpFrames(tester, count: 16);
          expect(tester.getRect(chatSheet).top, closeTo(restTop, 0.5));
          expect(panel, findsNothing);

          // Close: moves gradually, then the chat is gone.
          await tester.tap(
            find.byKey(const Key('station_chat_description_btn')),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 40));
          expect(chatSheet, findsOneWidget);
          expect(panel, findsOneWidget);
          final moving = tester.getRect(chatSheet).top;
          expect(moving, greaterThan(restTop));
          expect(moving, lessThan(844));
          expect(surface, findsOneWidget);
          // Going back to vertical midway must not leave anything behind.
          final popScope = tester.widget<PopScope<Object?>>(
            find.descendant(
              of: find.byType(StationScreen),
              matching: find.byWidgetPredicate((w) => w is PopScope),
            ),
          );
          popScope.onPopInvokedWithResult?.call(false, null);
          await _pumpFrames(tester, count: 24);
          expect(chatSheet, findsNothing);
          expect(panel, findsNothing);
          expect(rail, findsOneWidget);
          expect(
            h.container.read(stationLiveChatControllerProvider).isActive,
            isTrue,
          );

          // Rapid close / reopen ends on the last request.
          await tester.tap(railButton('chat'));
          await _pumpFrames(tester, count: 20);
          await tester.tap(
            find.byKey(const Key('station_chat_description_btn')),
          );
          await _pumpFrames(tester, count: 14);
          await tester.tap(find.byKey(const Key('station_reopen_chat_btn')));
          await tester.pump(const Duration(milliseconds: 40));
          // Changing the station while the sheet is still moving keeps chat.
          await tester.fling(frame, const Offset(0, -140), 700);
          await _pumpFrames(tester, count: 40);
          expect(h.container.read(stationControllerProvider).index, 1);
          expect(chatSheet, findsOneWidget);
          expect(panel, findsNothing);
          expect(surface, findsOneWidget);
          final chat = h.container.read(stationLiveChatControllerProvider);
          expect(chat.isActive, isTrue);
          expect(chat.videoId, _station2.videoId);
          expect(
            h.container.read(playbackOwnerProvider),
            PlaybackOwner.station,
          );
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('A6: low-power mode switches panels at once', (tester) async {
        await _pumpStationScreen(
          tester,
          size: const Size(390, 844),
          lowPowerMode: true,
        );
        await tester.tap(railButton('chat'));
        await _pumpFrames(tester, count: 20);
        await tester.tap(find.byKey(const Key('station_chat_description_btn')));
        await tester.pump();
        expect(chatSheet, findsNothing);
        expect(panel, findsOneWidget);
      });

      testWidgets(
        'A7: title and actions remain while the description loads and fails',
        (tester) async {
          final api = _FakeStationLiveApi()
            ..onInitialChat = ((_) async => const StationLiveChatPage());
          final pending = Completer<String?>();
          api.onFetchDescription = (_) => pending.future;
          await _pumpStationScreen(
            tester,
            size: const Size(390, 844),
            customApi: api,
          );
          await tester.tap(railButton('description'));
          await _pumpFrames(tester, count: 18);
          void expectHeader() {
            expect(
              find.descendant(of: panel, matching: find.text(_station1.title)),
              findsOneWidget,
            );
            expect(
              find.descendant(of: panel, matching: find.text(_station1.artist)),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('station_reopen_chat_btn')),
              findsOneWidget,
            );
          }

          expect(
            find.byKey(const Key('station_description_loading')),
            findsOneWidget,
          );
          expectHeader();
          pending.completeError(StateError('failed'));
          await _pumpFrames(tester, count: 6);
          expect(
            find.byKey(const Key('station_description_error')),
            findsOneWidget,
          );
          expectHeader();
          api.onFetchDescription = (_) async => null;
          await tester.tap(
            find.byKey(const Key('station_description_retry_btn')),
          );
          await _pumpFrames(tester, count: 6);
          expect(
            find.byKey(const Key('station_description_empty')),
            findsOneWidget,
          );
          expectHeader();
        },
      );

      testWidgets(
        'A2 & A8: no overflow and 44pt targets at every supported size',
        (tester) async {
          for (final (size, locale, scale) in <(Size, Locale, double)>[
            (const Size(360, 500), const Locale('en'), 1.0),
            (const Size(360, 640), const Locale('ar'), 1.3),
            (const Size(360, 780), const Locale('ar'), 1.3),
            (const Size(360, 780), const Locale('de'), 1.3),
            (const Size(360, 780), const Locale('uk'), 1.0),
            (const Size(390, 844), const Locale('ja'), 1.0),
            (const Size(390, 844), const Locale('en'), 2.0),
          ]) {
            final reason = '$size $locale $scale';
            final longTrack = _station1.copyWith(
              title:
                  'A very long station title that never fits on one line ' * 3,
              artist: 'A channel name that is far too long for this row',
            );
            await _pumpStationScreen(
              tester,
              size: size,
              locale: locale,
              textScale: scale,
              catalog: [longTrack, _station2],
              viewPadding: const EdgeInsets.only(top: 24, bottom: 20),
            );
            expect(tester.takeException(), isNull, reason: reason);

            final railRect = tester.getRect(rail);
            final overlayRect = tester.getRect(
              find.byKey(const Key('station_live_chat_overlay')),
            );
            expect(railRect.overlaps(overlayRect), isFalse, reason: reason);
            expect(railRect.top, greaterThan(24 + 52), reason: reason);
            final isRtl = locale.languageCode == 'ar';
            expect(
              isRtl ? railRect.left < 40 : railRect.right > size.width - 40,
              isTrue,
              reason: reason,
            );
            for (final target in [
              railButton('like'),
              railButton('chat'),
              railButton('description'),
              more,
            ]) {
              final targetSize = tester.getSize(target);
              expect(
                targetSize.width,
                greaterThanOrEqualTo(48),
                reason: reason,
              );
              expect(
                targetSize.height,
                greaterThanOrEqualTo(48),
                reason: reason,
              );
            }

            await tester.tap(railButton('chat'));
            await _pumpFrames(tester, count: 20);
            expect(tester.takeException(), isNull, reason: reason);
            final sheetRect = tester.getRect(chatSheet);
            expect(
              sheetRect.top,
              closeTo(tester.getRect(frame).bottom, 0.5),
              reason: reason,
            );
            expect(
              sheetRect.height - 20,
              greaterThanOrEqualTo(199.5),
              reason: reason,
            );

            await tester.tap(
              find.byKey(const Key('station_chat_description_btn')),
            );
            await _pumpFrames(tester, count: 16);
            expect(tester.takeException(), isNull, reason: reason);
            expect(
              tester.getSize(
                find.byKey(const Key('station_description_vertical_btn')),
              ),
              const Size(kMinTapTarget, kMinTapTarget),
              reason: reason,
            );
            for (final key in const [
              'station_reopen_chat_btn',
              'station_description_like_btn',
              'station_description_youtube_btn',
            ]) {
              expect(
                tester.getSize(find.byKey(Key(key))).height,
                greaterThanOrEqualTo(kMinTapTarget),
                reason: '$reason $key',
              );
            }
            await tester.pumpWidget(const SizedBox.shrink());
          }
        },
      );
    },
  );

  group('Issue #288: switching between layouts and stations', () {
    const phone = Size(390, 844);
    const insets = EdgeInsets.only(top: 44, bottom: 34);
    final rail = find.byKey(const Key('station_action_rail'));
    final railDescription = find.byKey(
      const Key('station_rail_description_btn'),
    );
    final overlay = find.byKey(const Key('station_live_chat_overlay'));
    final chatSheet = find.byKey(const Key('station_comments_sheet'));
    final header = find.byKey(const Key('station_comments_drag_header'));
    final toDescription = find.byKey(const Key('station_chat_description_btn'));
    final toVertical = find.byKey(const Key('station_chat_vertical_btn'));
    final panel = find.byKey(const Key('station_description_panel'));
    final panelToVertical = find.byKey(
      const Key('station_description_vertical_btn'),
    );
    final frame = find.byKey(const Key('station_expanded_video_frame'));
    final surface = find.byKey(const Key('mock_video_surface'));
    Finder slide(YtmTrack track) => find.descendant(
      of: find.byKey(ValueKey('station_expanded_frame_${track.videoId}')),
      matching: find.byType(VideoSurfaceView),
    );
    Finder title(YtmTrack track) =>
        find.byKey(Key('station_title_${track.videoId}'));
    StationState stateOf(_WidgetHarness h) =>
        h.container.read(stationControllerProvider);
    String count(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const Key('station_position_count')))
        .data!;

    /// The vertical page is filled by [track].
    void expectShown(WidgetTester tester, YtmTrack track) {
      expect(title(track), findsOneWidget);
      expect(
        tester.getCenter(title(track)).dy,
        inInclusiveRange(0, tester.view.physicalSize.height),
      );
    }

    Future<void> swipeUp(WidgetTester tester) async {
      final size = tester.view.physicalSize;
      await tester.flingFrom(
        Offset(size.width / 2, size.height * 0.45),
        Offset(0, -size.height * 0.35),
        1200,
      );
      await _pumpFrames(tester, count: 60);
    }

    testWidgets('A2: swiping the chat away returns to where it was opened', (
      tester,
    ) async {
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        viewPadding: insets,
      );
      await tester.tap(overlay);
      await _pumpFrames(tester, count: 20);
      final restTop = tester.getRect(chatSheet).top;
      final restFrame = tester.getRect(frame);

      // The whole layout follows the finger; the description never shows.
      var drag = await tester.startGesture(tester.getCenter(header));
      for (var i = 0; i < 4; i++) {
        await drag.moveBy(const Offset(0, 24));
        await tester.pump(const Duration(milliseconds: 100));
        expect(panel, findsNothing);
      }
      expect(tester.getRect(chatSheet).top, greaterThan(restTop + 20));
      expect(tester.getRect(frame).height, greaterThan(restFrame.height + 20));
      expect(surface, findsOneWidget);
      // A short slow drag, or a cancelled one, snaps back.
      await drag.up();
      await _pumpFrames(tester, count: 20);
      expect(tester.getRect(chatSheet).top, closeTo(restTop, 0.5));
      expect(tester.getRect(frame), restFrame);

      drag = await tester.startGesture(tester.getCenter(header));
      for (var i = 0; i < 6; i++) {
        await drag.moveBy(const Offset(0, 50));
      }
      await tester.pump();
      await drag.cancel();
      await _pumpFrames(tester, count: 20);
      expect(tester.getRect(chatSheet).top, closeTo(restTop, 0.5));

      // Dragging it all the way out still ends in the vertical view.
      drag = await tester.startGesture(tester.getCenter(header));
      for (var i = 0; i < 9; i++) {
        await drag.moveBy(const Offset(0, 80));
        await tester.pump(const Duration(milliseconds: 100));
        expect(chatSheet, findsOneWidget);
        expect(panel, findsNothing);
      }
      await drag.up();
      await _pumpFrames(tester, count: 20);
      expect(chatSheet, findsNothing);
      expect(frame, findsNothing);
      expect(rail, findsOneWidget);
      expect(
        h.container.read(stationLiveChatControllerProvider).isActive,
        isTrue,
      );

      // Opened from the description, it goes back there.
      await tester.tapAt(const Offset(195, 300));
      await _pumpSingleTapDelay(tester);
      expect(panel, findsOneWidget);
      await tester.tap(find.byKey(const Key('station_reopen_chat_btn')));
      await _pumpFrames(tester, count: 20);
      drag = await tester.startGesture(tester.getCenter(header));
      for (var i = 0; i < 9; i++) {
        await drag.moveBy(const Offset(0, 80));
        await tester.pump(const Duration(milliseconds: 100));
        expect(chatSheet, findsOneWidget);
      }
      expect(tester.getRect(frame), restFrame);
      await drag.up();
      await _pumpFrames(tester, count: 20);
      expect(chatSheet, findsNothing);
      expect(panel, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A3: the chat header leads to both views and has no close', (
      tester,
    ) async {
      await _pumpStationScreen(tester, size: phone, viewPadding: insets);
      await tester.tap(overlay);
      await _pumpFrames(tester, count: 20);
      expect(find.byKey(const Key('station_comments_close_btn')), findsNothing);
      expect(
        tester.getRect(toDescription).right,
        lessThanOrEqualTo(tester.getRect(toVertical).left),
      );
      expect(find.byTooltip('Description'), findsOneWidget);
      expect(find.byTooltip('Switch to vertical live layout'), findsOneWidget);

      await tester.tap(toDescription);
      await _pumpFrames(tester, count: 20);
      expect(panel, findsOneWidget);
      expect(chatSheet, findsNothing);
      await tester.tap(panelToVertical);
      await _pumpFrames(tester, count: 20);
      expect(frame, findsNothing);
      expect(rail, findsOneWidget);

      await tester.tap(overlay);
      await _pumpFrames(tester, count: 20);
      await tester.tap(toVertical);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 24));
        expect(panel, findsNothing);
      }
      expect(frame, findsNothing);
      expect(rail, findsOneWidget);
    });

    testWidgets('A3: the wide chat modal keeps its close button', (
      tester,
    ) async {
      await _pumpStationScreen(tester, size: const Size(915, 412));
      await tester.tap(find.byKey(const Key('station_chat_btn')));
      await _pumpFrames(tester, count: 20);
      expect(chatSheet, findsOneWidget);
      expect(toDescription, findsNothing);
      expect(toVertical, findsNothing);
      await tester.tap(find.byKey(const Key('station_comments_close_btn')));
      await _pumpFrames(tester, count: 20);
      expect(chatSheet, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A4: both vertical buttons share one position', (tester) async {
      for (final (size, locale, scale, viewers)
          in <(Size, Locale, double, int?)>[
            (phone, const Locale('en'), 1.0, null),
            (phone, const Locale('en'), 1.0, 1234),
            (phone, const Locale('ar'), 1.0, 1234),
            (const Size(360, 640), const Locale('de'), 1.3, 1234),
            (const Size(360, 640), const Locale('ar'), 1.3, null),
          ]) {
        final reason = '$size $locale $scale $viewers';
        final api = _FakeStationLiveApi()
          ..onInitialChat = (videoId) async => StationLiveChatPage(
            messages: const [
              StationLiveChatMessage(id: 'm', authorName: 'A', text: 'Hi'),
            ],
            nextContinuation: 'c',
            pollIntervalMs: 5000,
            streamDetails: StationStreamDetails(
              description: 'Text',
              viewerCount: viewers,
            ),
          );
        await _pumpStationScreen(
          tester,
          size: size,
          locale: locale,
          textScale: scale,
          viewPadding: insets,
          customApi: api,
          catalog: [
            _station1.copyWith(title: 'Long title ' * 12),
            _station2,
          ],
        );
        await tester.tap(overlay);
        await _pumpFrames(tester, count: 20);
        expect(
          find.byKey(const Key('station_chat_viewer_count')),
          viewers == null ? findsNothing : findsOneWidget,
          reason: reason,
        );
        final chatRect = tester.getRect(toVertical);
        expect(chatRect.size, const Size(kMinTapTarget, kMinTapTarget));
        expect(tester.getSize(toDescription), chatRect.size);
        await tester.tap(toDescription);
        await _pumpFrames(tester, count: 20);
        final panelRect = tester.getRect(panelToVertical);
        expect(panelRect.size, chatRect.size, reason: reason);
        expect(
          (panelRect.topLeft - chatRect.topLeft).distance,
          lessThan(0.5),
          reason: reason,
        );
        expect(tester.takeException(), isNull, reason: reason);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('A5: a 16:9 swipe moves both stations with the finger', (
      tester,
    ) async {
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        viewPadding: insets,
        catalog: const [_station1, _station2, _station3],
      );
      await tester.tap(railDescription);
      await _pumpFrames(tester, count: 20);
      final rest = tester.getRect(frame);
      expect(slide(_station2), findsNothing);

      void expectSurfaceOn(YtmTrack track) {
        expect(surface, findsOneWidget);
        expect(
          find.descendant(of: slide(track), matching: surface),
          findsOneWidget,
        );
      }

      // Below the threshold it follows and returns.
      var drag = await tester.startGesture(rest.center);
      await drag.moveBy(const Offset(0, -20));
      await drag.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 300));
      final moved = tester.getRect(slide(_station1)).top - rest.top;
      expect(moved, lessThan(-10));
      expect(
        tester.getRect(slide(_station2)).top,
        closeTo(rest.bottom + moved, 0.5),
      );
      expectSurfaceOn(_station1);
      await drag.up();
      await _pumpFrames(tester, count: 20);
      expect(stateOf(h).index, 0);
      expect(tester.getRect(slide(_station1)), rest);
      expect(slide(_station2), findsNothing);

      // So does one the OS takes over, however far it went.
      drag = await tester.startGesture(rest.center);
      for (var i = 0; i < 4; i++) {
        await drag.moveBy(const Offset(0, 40));
      }
      await tester.pump();
      expect(slide(_station3), findsOneWidget);
      await drag.cancel();
      await _pumpFrames(tester, count: 20);
      expect(stateOf(h).index, 0);
      expect(tester.getRect(slide(_station1)), rest);

      // Past the threshold the slide goes on from where the finger left it.
      drag = await tester.startGesture(rest.center);
      for (var i = 0; i < 4; i++) {
        await drag.moveBy(const Offset(0, -25));
      }
      await tester.pump(const Duration(milliseconds: 300));
      final released = tester.getRect(slide(_station2)).top;
      await drag.up();
      await tester.pump();
      expect(stateOf(h).index, 1);
      expect(tester.getRect(slide(_station2)).top, closeTo(released, 1));
      var last = released;
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 24));
        final top = tester.getRect(slide(_station2)).top;
        expect(top, lessThanOrEqualTo(last));
        expect(tester.getRect(slide(_station1)).bottom, closeTo(top, 0.5));
        if (24 * (i + 1) < StationController.settleDelay.inMilliseconds) {
          expectSurfaceOn(_station1);
        } else {
          // The next station loads already: artwork slides out instead (#296).
          expect(
            find.descendant(of: slide(_station1), matching: surface),
            findsNothing,
          );
        }
        last = top;
      }
      await _pumpFrames(tester, count: 40);
      expect(tester.getRect(slide(_station2)), rest);
      expectSurfaceOn(_station2);
      expect(panel, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A6: a drag from the bottom system area never pages', (
      tester,
    ) async {
      for (final (padding, gesture) in const [
        (EdgeInsets.only(bottom: 34), EdgeInsets.zero),
        (EdgeInsets.zero, EdgeInsets.only(bottom: 32)),
      ]) {
        final h = await _pumpStationScreen(
          tester,
          size: phone,
          viewPadding: padding,
          systemGestureInsets: gesture,
        );
        for (final step in const [3.0, 19.0, 60.0]) {
          final drag = await tester.startGesture(const Offset(195, 834));
          for (var moved = 0.0; moved < 500; moved += step) {
            await drag.moveBy(Offset(0, -step));
            await tester.pump(const Duration(milliseconds: 8));
          }
          await drag.up();
          await _pumpFrames(tester, count: 30);
          expect(stateOf(h).index, 0, reason: '$padding $gesture $step');
          expect(frame, findsNothing);
        }
        await tester.flingFrom(
          const Offset(195, 780),
          const Offset(0, -400),
          1200,
        );
        await _pumpFrames(tester, count: 60);
        expect(stateOf(h).index, 1);

        // A tap there still reaches the stage.
        await tester.tapAt(const Offset(100, 840));
        await _pumpSingleTapDelay(tester);
        expect(panel, findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('A7: vertical swipes and OS controls wrap both ways', (
      tester,
    ) async {
      for (final tracks in const [
        [_station1, _station2],
        [_station1, _station2, _station3],
      ]) {
        final n = tracks.length;
        final h = await _pumpStationScreen(
          tester,
          size: phone,
          viewPadding: insets,
          catalog: tracks,
        );
        var expected = 0;
        Future<void> check() async {
          await _pumpFrames(tester, count: 60);
          expect(stateOf(h).index, expected);
          expect(count(tester), '${expected + 1} / $n');
          expectShown(tester, tracks[expected]);
          expect(stateOf(h).loadedVideoId, tracks[expected].videoId);
          expect(surface, findsOneWidget);
        }

        for (final delta in const [-1, -1, 1, 1, 1, 1]) {
          await tester.flingFrom(
            const Offset(195, 400),
            Offset(0, -300.0 * delta),
            1200,
          );
          expected = (expected + delta) % n;
          await check();
        }

        // The new station slides in from the side of the control used.
        for (final delta in const [-1, -1, 1, 1, 1]) {
          final before = expected;
          if (delta > 0) {
            h.audio.simulateSkipNextRequest();
          } else {
            h.audio.simulateSkipPreviousRequest();
          }
          expected = (expected + delta) % n;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 24));
          await tester.pump(const Duration(milliseconds: 24));
          final incoming = tester.getCenter(title(tracks[expected])).dy;
          final outgoing = tester.getCenter(title(tracks[before])).dy;
          expect((incoming - outgoing).sign, delta);
          await check();
        }

        // Quick successive requests end on the last one.
        final station = h.container.read(stationControllerProvider.notifier);
        for (var i = 0; i < 3; i++) {
          unawaited(station.skip(1));
          await tester.pump(const Duration(milliseconds: 24));
        }
        expected = (expected + 3) % n;
        await check();
        unawaited(station.skip(1));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 48));
        unawaited(station.skip(-1));
        await check();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('#295: a swipe passes over an off-air station', (tester) async {
      const tracks = [_station1, _station2, _station3];
      final api = _FakeStationLiveApi();
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        viewPadding: insets,
        catalog: tracks,
        customApi: api,
      );
      expect(stateOf(h).loadedVideoId, _station1.videoId);
      // It ends after the list was checked.
      api.offAir.add(_station2.videoId);
      await swipeUp(tester);
      await _pumpFrames(tester, count: 60);

      expect(stateOf(h).loadedVideoId, _station3.videoId);
      expect(stateOf(h).status, StationPlaybackStatus.playing);
      expectShown(tester, _station3);
      expect(count(tester), '2 / 2');
      expect(find.byKey(const Key('station_error_text')), findsNothing);

      // The pager still pages normally afterwards.
      await swipeUp(tester);
      await _pumpFrames(tester, count: 60);
      expect(stateOf(h).loadedVideoId, _station1.videoId);
      expectShown(tester, _station1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('#104: a refused station asks twice and nothing else', (
      tester,
    ) async {
      // The second attempt may also fail for another reason.
      for (final once in [false, true]) {
        final api = _FakeStationLiveApi()
          ..refused.add(_station1.videoId)
          ..refusedOnce = once
          ..returnLiveVideo = false;
        final h = await _pumpStationScreen(
          tester,
          size: phone,
          catalog: const [_station1, _station2],
          customApi: api,
        );
        await tester.pump(StationController.resolveRetryDelay);
        await _pumpFrames(tester, count: 60);
        expect(stateOf(h).status, StationPlaybackStatus.error);
        expect(api.liveVideoCalls, [_station1.videoId, _station1.videoId]);
        expect(api.liveAudioCalls, isEmpty);
        expect(api.availabilityChecks, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('#296: stations changed while loading end up playing', (
      tester,
    ) async {
      final api = _FakeStationLiveApi();
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        catalog: const [_station1, _station2, _station3],
        customApi: api,
      );
      final station = h.container.read(stationControllerProvider.notifier);
      // Each load ends while the next one is running, in and out of order.
      for (final order in [
        [0, 1, 2],
        [2, 1, 0],
        [1, 2, 0],
      ]) {
        final gates = <Completer<void>>[];
        for (var i = 0; i < 3; i++) {
          h.video.loadGate = Completer<void>();
          gates.add(h.video.loadGate!);
          unawaited(station.skip(1));
          await _pumpFrames(tester, count: 6);
        }
        expect(stateOf(h).status, StationPlaybackStatus.loading);
        for (final i in order) {
          gates[i].complete();
          await _pumpFrames(tester, count: 6);
          // The others are still loading: they must not mute this one.
          if (i == 2) {
            expect(stateOf(h).status, StationPlaybackStatus.playing);
          }
        }
        final shown = stateOf(h).current!.videoId;
        expect(stateOf(h).status, StationPlaybackStatus.playing);
        expect(stateOf(h).isUsingVideoBackend, isTrue);
        expect(stateOf(h).loadedVideoId, shown);
        expect(h.video.lastLoadedUrl, contains(shown));
        expect(h.video.status, PlayerPlaybackStatus.playing);
      }
      expect(api.liveAudioCalls, isEmpty);

      // A failing load does not stop the next one.
      final failing = h.video.loadGate = Completer<void>();
      unawaited(station.skip(1));
      await _pumpFrames(tester, count: 6);
      h.video.loadGate = null;
      unawaited(station.skip(1));
      await _pumpFrames(tester, count: 6);
      failing.completeError(StateError('load'));
      await _pumpFrames(tester, count: 6);
      expect(stateOf(h).status, StationPlaybackStatus.playing);
      expect(h.video.status, PlayerPlaybackStatus.playing);

      // Closed while loading: nothing starts afterwards.
      final gate = h.video.loadGate = Completer<void>();
      unawaited(station.skip(1));
      await _pumpFrames(tester, count: 6);
      await station.close();
      gate.complete();
      await _pumpFrames(tester, count: 6);
      expect(h.video.status, PlayerPlaybackStatus.idle);
      expect(stateOf(h).isActive, isFalse);
    });

    testWidgets('#104: a station that is over gives way at once', (
      tester,
    ) async {
      final api = _FakeStationLiveApi()..ended.add(_station1.videoId);
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        catalog: const [_station1, _station2],
        customApi: api,
      );
      await _pumpFrames(tester, count: 40);
      expect(api.liveVideoCalls, [_station1.videoId, _station2.videoId]);
      expect(api.liveAudioCalls, isEmpty);
      expect(stateOf(h).items, [_station2]);
      expect(stateOf(h).status, StationPlaybackStatus.playing);
    });

    testWidgets('#295: the list is checked once, after playback started', (
      tester,
    ) async {
      final api = _FakeStationLiveApi()
        ..liveVideoDelay = const Duration(seconds: 3);
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        catalog: const [_station1, _station2, _station3],
        customApi: api,
      );
      expect(stateOf(h).status, StationPlaybackStatus.loading);
      expect(api.availabilityChecks, isEmpty);

      await tester.pump(const Duration(seconds: 3));
      await _pumpFrames(tester, count: 60);
      expect(stateOf(h).status, StationPlaybackStatus.playing);
      final checks = api.availabilityChecks.length;
      expect(checks, greaterThan(0));
      expect(api.availabilityChecks, isNot(contains(_station1.videoId)));

      api.liveVideoDelay = Duration.zero;
      await swipeUp(tester);
      await _pumpFrames(tester, count: 60);
      expect(stateOf(h).loadedVideoId, _station2.videoId);
      expect(api.availabilityChecks, hasLength(checks));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('#295: a station opened by name says it is off the air', (
      tester,
    ) async {
      for (final size in const [phone, Size(915, 412)]) {
        final api = _FakeStationLiveApi()..offAir.add(_station2.videoId);
        final h = await _pumpStationScreen(
          tester,
          size: size,
          catalog: const [_station1, _station2],
          customApi: api,
        );
        await h.container
            .read(stationControllerProvider.notifier)
            .openAndPlay(_station2);
        await _pumpFrames(tester, count: 60);
        expect(stateOf(h).current?.videoId, _station2.videoId);
        expect(find.text('This station is off the air'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('A7: 16:9 swipes and OS controls wrap both ways', (
      tester,
    ) async {
      for (final tracks in const [
        [_station1, _station2],
        [_station1, _station2, _station3],
      ]) {
        final n = tracks.length;
        final h = await _pumpStationScreen(
          tester,
          size: phone,
          viewPadding: insets,
          catalog: tracks,
        );
        await tester.tap(railDescription);
        await _pumpFrames(tester, count: 20);
        final rest = tester.getRect(frame);
        var expected = 0;
        for (final (delta, os) in const [
          (-1, false),
          (1, false),
          (1, false),
          (-1, true),
          (-1, true),
          (1, true),
          (1, true),
        ]) {
          final before = expected;
          expected = (expected + delta) % n;
          if (!os) {
            await tester.flingFrom(rest.center, Offset(0, -90.0 * delta), 700);
          } else if (delta > 0) {
            h.audio.simulateSkipNextRequest();
          } else {
            h.audio.simulateSkipPreviousRequest();
          }
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 24));
          final incoming = tester.getRect(slide(tracks[expected])).top;
          final outgoing = tester.getRect(slide(tracks[before])).top;
          expect((incoming - outgoing).sign, delta, reason: '$n $delta $os');
          expect(surface.evaluate().length, lessThanOrEqualTo(1));
          await _pumpFrames(tester, count: 40);
          expect(stateOf(h).index, expected);
          expect(count(tester), '${expected + 1} / $n');
          expect(tester.getRect(slide(tracks[expected])), rest);
          expect(surface, findsOneWidget);
        }
        // The vertical page underneath kept up.
        await tester.tap(panelToVertical);
        await _pumpFrames(tester, count: 20);
        expectShown(tester, tracks[expected]);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('A7: a single station stays put', (tester) async {
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        viewPadding: insets,
        catalog: const [_station1],
      );
      await swipeUp(tester);
      h.audio.simulateSkipNextRequest();
      await _pumpFrames(tester, count: 40);
      expectShown(tester, _station1);
      await tester.tap(railDescription);
      await _pumpFrames(tester, count: 20);
      final rest = tester.getRect(frame);
      final drag = await tester.startGesture(rest.center);
      await drag.moveBy(const Offset(0, -40));
      await drag.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(tester.getRect(slide(_station1)), rest);
      await drag.up();
      await _pumpFrames(tester, count: 40);
      expect(stateOf(h).index, 0);
      expect(h.api.liveVideoCalls, [_station1.videoId]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A8: the shown station survives list and layout changes', (
      tester,
    ) async {
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        catalog: const [_station1, _station2, _station3],
      );
      final catalog = h.container.read(_testCatalogProvider.notifier);
      final station = h.container.read(stationControllerProvider.notifier);
      await swipeUp(tester);
      expectShown(tester, _station2);

      catalog.replace(const [_station3, _station1, _station2]);
      await _pumpFrames(tester);
      expect(stateOf(h).index, 2);
      expectShown(tester, _station2);
      // The neighbors follow the new order.
      await swipeUp(tester);
      expect(stateOf(h).index, 0);
      expectShown(tester, _station3);

      // Replaced while the pager is still moving.
      unawaited(station.skip(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      catalog.replace(const [_station1, _station2, _station3]);
      await _pumpFrames(tester, count: 40);
      expect(stateOf(h).index, 0);
      expectShown(tester, _station1);

      // Rotating to the wide layout and back.
      unawaited(station.skip(-1));
      await _pumpFrames(tester, count: 40);
      tester.view.physicalSize = const Size(915, 412);
      await _pumpFrames(tester);
      expect(find.byKey(const Key('station_chat_btn')), findsOneWidget);
      expect(stateOf(h).index, 2);
      expectShown(tester, _station3);
      await swipeUp(tester);
      expect(stateOf(h).index, 0);
      expectShown(tester, _station1);
      tester.view.physicalSize = phone;
      await _pumpFrames(tester);
      expect(stateOf(h).index, 0);
      expectShown(tester, _station1);

      // The playing station stays until it is left (#295).
      catalog.replace(const []);
      await _pumpFrames(tester);
      expectShown(tester, _station1);
      catalog.replace(const [_station2, _station3]);
      await _pumpFrames(tester);
      expectShown(tester, _station1);
      expect(stateOf(h).loadedVideoId, _station1.videoId);
      expect(stateOf(h).items, hasLength(3));
      await swipeUp(tester);
      expectShown(tester, _station2);
      expect(stateOf(h).items.map((t) => t.videoId), [
        _station2.videoId,
        _station3.videoId,
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('#295: hiding moves on, stops at the last one, and undoing '
        'does not play', (tester) async {
      final h = await _pumpStationScreen(
        tester,
        size: phone,
        catalog: const [_station1, _station2],
      );
      Future<void> hide() async {
        await tester.tap(find.byKey(const Key('station_more_btn')).first);
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const Key('station_hide')));
        await _pumpFrames(tester, count: 40);
      }

      await hide();
      expectShown(tester, _station2);
      expect(stateOf(h).loadedVideoId, _station2.videoId);
      expect(stateOf(h).items, [_station2]);
      expect(find.text('Station hidden'), findsOneWidget);

      await hide();
      expect(find.byKey(const Key('station_empty')), findsOneWidget);
      expect(find.textContaining('hidden all stations'), findsOneWidget);
      expect(find.byKey(const Key('station_empty_retry_btn')), findsOneWidget);
      expect(stateOf(h).isActive, isFalse);

      final starts = h.api.liveVideoCalls.length;
      await tester.tap(find.text('Undo'));
      await _pumpFrames(tester, count: 40);
      expectShown(tester, _station2);
      expect(stateOf(h).isActive, isFalse);
      expect(h.api.liveVideoCalls, hasLength(starts));
      expect(tester.takeException(), isNull);
    });

    testWidgets('#295: the empty page fits narrow, wide, RTL and large text', (
      tester,
    ) async {
      for (final (size, locale) in const [
        (Size(360, 640), Locale('de')),
        (Size(360, 640), Locale('ar')),
        (Size(915, 412), Locale('de')),
      ]) {
        SharedPreferences.setMockInitialValues({
          StationHiddenStore.storageKey: [jsonEncode(_station1.toJson())],
        });
        await _pumpStationScreen(
          tester,
          size: size,
          locale: locale,
          textScale: 1.3,
          catalog: const [_station1],
        );
        expect(
          find.byKey(const Key('station_empty_retry_btn')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('A11: low power and reduced motion switch 16:9 at once', (
      tester,
    ) async {
      for (final lowPower in const [true, false]) {
        final h = await _pumpStationScreen(
          tester,
          size: phone,
          viewPadding: insets,
          lowPowerMode: lowPower,
          disableAnimations: !lowPower,
        );
        await tester.tap(railDescription);
        await _pumpFrames(tester, count: 20);
        final rest = tester.getRect(frame);
        final drag = await tester.startGesture(rest.center);
        for (var i = 0; i < 3; i++) {
          await drag.moveBy(const Offset(0, -40));
        }
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.getRect(slide(_station1)), rest);
        expect(slide(_station2), findsNothing);
        await drag.up();
        await tester.pump();
        expect(stateOf(h).index, 1);
        expect(tester.getRect(slide(_station2)), rest);
        expect(slide(_station1), findsNothing);
        await _pumpFrames(tester, count: 40);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  });

  group(
    'Issue #237: Live chat custom emojis, stickers, fallback, and layout',
    () {
      // Valid 1x1 transparent PNG.
      final testPngBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
      );

      tearDown(() {
        debugLiveChatImageProviderBuilder = null;
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      });

      test('A1-A2: parses custom emoji runs, Unicode emojis, disallowed hosts, and sticker fixtures', () {
        final response = {
          'continuationContents': {
            'liveChatContinuation': {
              'actions': [
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatTextMessageRenderer': {
                        'id': 'emoji_1',
                        'authorName': {'simpleText': 'Viewer'},
                        'message': {
                          'runs': [
                            {'text': '  Hello '},
                            {
                              'emoji': {
                                'emojiId': 'UC123/neko',
                                'shortcuts': [':neko:'],
                                'isCustomEmoji': true,
                                'image': {
                                  'thumbnails': [
                                    {
                                      'url': 'https://yt3.ggpht.com/neko=w24-h24-c-k-nd',
                                    },
                                    {
                                      'url': 'https://yt3.ggpht.com/neko=w48-h48-c-k-nd',
                                    },
                                  ],
                                },
                              },
                            },
                            {'text': ' '},
                            {
                              'emoji': {
                                'emojiId': '🎄',
                                'shortcuts': [':christmas_tree:'],
                                'image': {
                                  'thumbnails': [
                                    {
                                      'url': 'https://fonts.gstatic.com/s/e/notoemoji/15.1/1f384/72.png',
                                    },
                                  ],
                                },
                              },
                            },
                            {'text': ' '},
                            {
                              'emoji': {
                                'emojiId': 'bad_host',
                                'shortcuts': [':bad:'],
                                'isCustomEmoji': true,
                                'image': {
                                  'thumbnails': [
                                    {'url': 'https://evilggpht.com/bad.png'},
                                    {
                                      'url':
                                          'http://yt3.ggpht.com/insecure.png',
                                    },
                                  ],
                                },
                              },
                            },
                            {'text': '  '},
                          ],
                        },
                      },
                    },
                  },
                },
                // Full sticker fixture with protocol-relative URL and colors.
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatPaidStickerRenderer': {
                        'id': 'sticker_full',
                        'authorName': {'simpleText': 'StickerFan'},
                        'purchaseAmountText': {'simpleText': '¥200'},
                        'moneyChipBackgroundColor': 0xFF00BFA5,
                        'moneyChipTextColor': 0xFF000000,
                        'backgroundColor': 0xFF1DE9B6,
                        'authorNameTextColor': 0xFF004D40,
                        'sticker': {
                          'thumbnails': [
                            {'url': '//lh3.googleusercontent.com/s72.png'},
                            {'url': '//lh3.googleusercontent.com/s144.png'},
                          ],
                          'accessibility': {
                            'accessibilityData': {'label': 'Cheering bear'},
                          },
                        },
                      },
                    },
                  },
                },
                // Sticker missing colors and label, keeping URL and amount.
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatPaidStickerRenderer': {
                        'id': 'sticker_no_label',
                        'authorName': {'simpleText': 'QuietFan'},
                        'purchaseAmountText': {'simpleText': r'$2.00'},
                        'sticker': {
                          'thumbnails': [
                            {
                              'url':
                                  'https://lh3.googleusercontent.com/only.png',
                            },
                          ],
                        },
                      },
                    },
                  },
                },
                // Sticker with disallowed URL, keeping label and amount.
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatPaidStickerRenderer': {
                        'id': 'sticker_no_url',
                        'authorName': {'simpleText': 'TextFan'},
                        'purchaseAmountText': {'simpleText': r'$3.00'},
                        'sticker': {
                          'thumbnails': [
                            {'url': 'https://evil.example/nope.png'},
                          ],
                          'accessibility': {
                            'accessibilityData': {'label': 'Happy cat'},
                          },
                        },
                      },
                    },
                  },
                },
                // Empty sticker (no URL, no label, no amount) must be dropped.
                {
                  'addChatItemAction': {
                    'item': {
                      'liveChatPaidStickerRenderer': {
                        'id': 'sticker_empty',
                        'authorName': {'simpleText': 'EmptyFan'},
                      },
                    },
                  },
                },
              ],
            },
          },
        };

        final page = StationLiveChatParser.parseLiveChatResponse(response);
        expect(page.messages.length, 4);

        final emojiMsg = page.messages[0];
        expect(emojiMsg.text, 'Hello :neko: 🎄 :bad:');
        expect(emojiMsg.runs, const [
          StationLiveChatRun(text: 'Hello '),
          StationLiveChatRun(
            text: ':neko:',
            imageUrl: 'https://yt3.ggpht.com/neko=w48-h48-c-k-nd',
          ),
          StationLiveChatRun(text: ' 🎄 :bad:'),
        ]);

        final fullSticker = page.messages[1];
        expect(fullSticker.kind, StationLiveChatMessageKind.sticker);
        expect(fullSticker.isHighlighted, isTrue);
        expect(
          fullSticker.stickerImageUrl,
          'https://lh3.googleusercontent.com/s144.png',
        );
        expect(fullSticker.stickerLabel, 'Cheering bear');
        expect(fullSticker.text, 'Cheering bear');
        expect(fullSticker.purchaseAmountText, '¥200');
        expect(fullSticker.headerBackgroundColorValue, 0xFF00BFA5);
        expect(fullSticker.headerTextColorValue, 0xFF000000);
        expect(fullSticker.bodyBackgroundColorValue, 0xFF1DE9B6);
        expect(fullSticker.bodyTextColorValue, 0xFF004D40);

        final noLabelSticker = page.messages[2];
        expect(noLabelSticker.kind, StationLiveChatMessageKind.sticker);
        expect(noLabelSticker.stickerLabel, isNull);
        expect(noLabelSticker.text, '');
        expect(noLabelSticker.headerBackgroundColorValue, isNull);
        expect(
          noLabelSticker.stickerImageUrl,
          'https://lh3.googleusercontent.com/only.png',
        );

        final noUrlSticker = page.messages[3];
        expect(noUrlSticker.kind, StationLiveChatMessageKind.sticker);
        expect(noUrlSticker.stickerImageUrl, isNull);
        expect(noUrlSticker.stickerLabel, 'Happy cat');
        expect(noUrlSticker.text, 'Happy cat');
      });

      testWidgets(
        'A3: inline custom emojis scale with TextScaler, stay within the row, and avoid duplicate Semantics',
        (tester) async {
          const okUrl = 'https://yt3.ggpht.com/ok=w48-h48-c-k-nd';
          const failUrl = 'https://yt3.ggpht.com/fail=w48-h48-c-k-nd';
          debugLiveChatImageProviderBuilder = (url, _) {
            if (url == okUrl) {
              return MemoryImage(testPngBytes);
            }
            return _AlwaysFailImageProvider(url);
          };

          const plainMsg = StationLiveChatMessage(
            id: 'plain',
            authorName: 'Bob',
            text: 'Hi!',
            runs: [StationLiveChatRun(text: 'Hi!')],
          );
          const emojiMsg = StationLiveChatMessage(
            id: 'emoji',
            authorName: 'Bob',
            text: 'Hi :ok:',
            runs: [
              StationLiveChatRun(text: 'Hi '),
              StationLiveChatRun(text: ':ok:', imageUrl: okUrl),
            ],
          );
          const failEmojiMsg = StationLiveChatMessage(
            id: 'fail_emoji',
            authorName: 'Bob',
            text: 'Hi :fail:',
            runs: [
              StationLiveChatRun(text: 'Hi '),
              StationLiveChatRun(text: ':fail:', imageUrl: failUrl),
            ],
          );

          Future<void> pumpSheetMessages(
            List<StationLiveChatMessage> msgs, {
            required double scale,
          }) async {
            _setViewport(tester, const Size(360, 640));
            await tester.pumpWidget(
              ProviderScope(
                key: UniqueKey(),
                overrides: [
                  stationLiveChatControllerProvider.overrideWithBuild(
                    (ref, notifier) => StationLiveChatState(
                      status: StationLiveChatStatus.ready,
                      messages: msgs,
                      isActive: true,
                    ),
                  ),
                ],
                child: MaterialApp(
                  theme: buildYtmDarkTheme(),
                  localizationsDelegates: kAppLocalizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: MediaQuery(
                    data: MediaQueryData(
                      size: const Size(360, 640),
                      textScaler: TextScaler.linear(scale),
                    ),
                    child: StationCommentsSheet(onClose: () {}),
                  ),
                ),
              ),
            );
            await _pumpFrames(tester, count: 8);
          }

          for (final scale in <double>[1.0, 1.3]) {
            await pumpSheetMessages([plainMsg], scale: scale);
            final plainHeight = tester
                .getSize(find.textContaining('Hi!'))
                .height;

            await pumpSheetMessages([emojiMsg], scale: scale);
            final emojiRowHeight = tester
                .getSize(find.textContaining('Bob'))
                .height;
            // getRect applies WidgetSpan's _AutoScaleInlineWidget transform,
            // reflecting the actual scaled visual width on screen.
            final emojiVisualWidth = tester
                .getRect(find.byType(LiveChatInlineEmoji))
                .width;
            final expectedEmojiPx = 14 * scale * 1.5;
            expect(
              emojiVisualWidth,
              closeTo(expectedEmojiPx, 0.5),
              reason: 'scale=$scale',
            );
            expect(
              emojiRowHeight,
              inInclusiveRange(plainHeight, expectedEmojiPx + 1.0),
              reason: 'only the emoji itself may raise the row, scale=$scale',
            );
          }

          // Fallback shortcode text at 1.3x must not be double-scaled.
          await pumpSheetMessages([plainMsg], scale: 1.3);
          final plainHeight13 = tester
              .getSize(find.textContaining('Hi!'))
              .height;
          await pumpSheetMessages([failEmojiMsg], scale: 1.3);
          final failRowHeight13 = tester
              .getSize(find.textContaining('Bob'))
              .height;
          expect(failRowHeight13, closeTo(plainHeight13, 1.0));

          // Semantics: loaded image announces label once; failed image falls back to
          // unconstrained shortcode Text announced once (no duplication).
          final semanticsHandle = tester.ensureSemantics();
          try {
            await pumpSheetMessages([emojiMsg, failEmojiMsg], scale: 1.0);
            expect(find.text(':fail:'), findsOneWidget);
            final failNode = tester.getSemantics(find.text(':fail:'));
            expect(RegExp(':fail:').allMatches(failNode.label).length, 1);
            final okImageSemantics = find.byWidgetPredicate(
              (w) =>
                  w is Semantics &&
                  w.properties.label == ':ok:' &&
                  w.properties.image == true,
            );
            expect(okImageSemantics, findsOneWidget);
            final okNode = tester.getSemantics(okImageSemantics);
            expect(RegExp(':ok:').allMatches(okNode.label).length, 1);
            expect(DeviceLog.dump(), isEmpty);
          } finally {
            semanticsHandle.dispose();
          }
        },
      );

      testWidgets(
        'A4, A6, A7: stickers (72pt sheet / 40pt overlay), all fallbacks, and no overflow across 360pt, RTL, 1.3x, landscape',
        (tester) async {
          const okStickerUrl =
              'https://lh3.googleusercontent.com/ok_sticker.png';
          const failStickerUrl =
              'https://lh3.googleusercontent.com/fail_sticker.png';
          const okEmojiUrl = 'https://yt3.ggpht.com/ok=w48-h48-c-k-nd';
          debugLiveChatImageProviderBuilder = (url, _) {
            if (url == okStickerUrl || url == okEmojiUrl) {
              return MemoryImage(testPngBytes);
            }
            return _AlwaysFailImageProvider(url);
          };

          const messages = <StationLiveChatMessage>[
            StationLiveChatMessage(
              id: 's_ok',
              authorName: 'StickerFan',
              text: 'Cheering bear',
              kind: StationLiveChatMessageKind.sticker,
              purchaseAmountText: '¥200',
              stickerImageUrl: okStickerUrl,
              stickerLabel: 'Cheering bear',
              headerBackgroundColorValue: 0xFF00BFA5,
              headerTextColorValue: 0xFF000000,
              bodyBackgroundColorValue: 0xFF1DE9B6,
              bodyTextColorValue: 0xFF004D40,
            ),
            StationLiveChatMessage(
              id: 's_fail_with_label',
              authorName: 'FailFan',
              text: 'Fallback sticker label',
              kind: StationLiveChatMessageKind.sticker,
              purchaseAmountText: r'$2.00',
              stickerImageUrl: failStickerUrl,
              stickerLabel: 'Fallback sticker label',
            ),
            StationLiveChatMessage(
              id: 's_fail_no_label',
              authorName: 'NoLabelFan',
              text: '',
              kind: StationLiveChatMessageKind.sticker,
              purchaseAmountText: r'$1.00',
              stickerImageUrl: failStickerUrl,
            ),
            StationLiveChatMessage(
              id: 's_no_url_with_label',
              authorName: 'LabelOnlyFan',
              text: 'Label without URL',
              kind: StationLiveChatMessageKind.sticker,
              purchaseAmountText: r'$3.00',
              stickerLabel: 'Label without URL',
            ),
            StationLiveChatMessage(
              id: 's_amount_only',
              authorName: 'AmountOnlyFan',
              text: '',
              kind: StationLiveChatMessageKind.sticker,
              purchaseAmountText: r'$5.00',
            ),
            StationLiveChatMessage(
              id: 'n_emoji',
              authorName: 'EmojiViewer',
              text: 'Nice :ok: song',
              runs: [
                StationLiveChatRun(text: 'Nice '),
                StationLiveChatRun(text: ':ok:', imageUrl: okEmojiUrl),
                StationLiveChatRun(text: ' song'),
              ],
            ),
          ];

          for (final (size, locale, scale) in <(Size, Locale, double)>[
            (const Size(360, 640), const Locale('en'), 1.0),
            (const Size(360, 640), const Locale('ar'), 1.0),
            (const Size(360, 640), const Locale('en'), 1.3),
            (const Size(915, 412), const Locale('en'), 1.0),
          ]) {
            _setViewport(tester, size);
            await tester.pumpWidget(
              ProviderScope(
                key: UniqueKey(),
                overrides: [
                  stationLiveChatControllerProvider.overrideWithBuild(
                    (ref, notifier) => const StationLiveChatState(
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
                  home: MediaQuery(
                    data: MediaQueryData(
                      size: size,
                      textScaler: TextScaler.linear(scale),
                    ),
                    child: Column(
                      children: [
                        SizedBox(
                          height: size.height * 0.4,
                          child: StationLiveChatOverlay(
                            messages: messages,
                            maxHeight: size.height * 0.4,
                            onTap: () {},
                          ),
                        ),
                        Expanded(child: StationCommentsSheet(onClose: () {})),
                      ],
                    ),
                  ),
                ),
              ),
            );
            await _pumpFrames(tester, count: 8);
            expect(
              tester.takeException(),
              isNull,
              reason: '$size $locale $scale',
            );

            if (size == const Size(360, 640) &&
                locale == const Locale('en') &&
                scale == 1.0) {
              // The sheet follows the newest message; go back to the first.
              await tester.drag(
                find.byKey(const Key('station_comments_list')),
                const Offset(0, 900),
              );
              await _pumpFrames(tester, count: 8);

              // Sheet sticker card: 72pt image and fallback texts.
              expect(
                find.byKey(const Key('station_live_chat_sticker_card')),
                findsWidgets,
              );
              final sheetStickerImage = find.byKey(
                const Key('station_live_chat_sticker_image'),
              );
              expect(sheetStickerImage, findsWidgets);
              expect(
                tester.getSize(sheetStickerImage.first),
                const Size(72, 72),
              );
              expect(find.text('Fallback sticker label'), findsWidgets);
              expect(find.text('Label without URL'), findsWidgets);

              // Overlay sticker image: 40pt.
              final overlayStickerImage = find.byKey(
                const Key('station_live_chat_overlay_sticker_image'),
              );
              expect(overlayStickerImage, findsWidgets);
              expect(
                tester.getSize(overlayStickerImage.first),
                const Size(40, 40),
              );
            }

            await tester.pumpWidget(const SizedBox.shrink());
          }
          expect(DeviceLog.dump(), isEmpty);
        },
      );
    },
  );
}

class _AlwaysFailImageProvider extends ImageProvider<_AlwaysFailImageProvider> {
  const _AlwaysFailImageProvider(this.url);

  final String url;

  @override
  Future<_AlwaysFailImageProvider> obtainKey(ImageConfiguration configuration) {
    return Future<_AlwaysFailImageProvider>.value(this);
  }

  @override
  ImageStreamCompleter loadImage(
    _AlwaysFailImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(
      Future<ImageInfo>.error(
        const LiveChatImageException(LiveChatImageErrorKind.network),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is _AlwaysFailImageProvider && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
