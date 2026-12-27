import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/app/app.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/features/station/data/station_live_chat_parser.dart';
import 'package:ytm_lyrics_ios/features/station/domain/station_live_chat_models.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/controllers/station_live_chat_controller.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/live_chat_image.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_channel_row.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_comments_sheet.dart';
import 'package:ytm_lyrics_ios/features/station/presentation/widgets/station_live_palette.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

// Issue #269: station UI aligned with YouTube's live player.

const _avatarUrl = 'https://yt3.ggpht.com/channel=s88';
const _badgeUrl = 'https://yt3.ggpht.com/badge=s32';

Map<String, dynamic> _nextJson({
  Object? viewers = '6527',
  Object? isLive = true,
  String avatar = _avatarUrl,
  bool chat = true,
}) => {
  'contents': {
    'twoColumnWatchNextResults': {
      if (chat)
        'conversationBar': {
          'liveChatRenderer': {
            'continuations': [
              {
                'reloadContinuationData': {'continuation': 'tok_0'},
              },
            ],
          },
        },
      'results': {
        'results': {
          'contents': [
            {
              'videoPrimaryInfoRenderer': {
                'viewCount': {
                  'videoViewCountRenderer': {
                    'viewCount': {
                      'runs': [
                        {'text': '999 watching'},
                      ],
                    },
                    'isLive': ?isLive,
                    'originalViewCount': ?viewers,
                  },
                },
              },
            },
            {
              'videoSecondaryInfoRenderer': {
                'owner': {
                  'videoOwnerRenderer': {
                    'thumbnail': {
                      'thumbnails': [
                        {'url': avatar},
                      ],
                    },
                  },
                },
                'attributedDescription': {'content': 'About this stream'},
              },
            },
          ],
        },
      },
    },
  },
};

Map<String, dynamic> _chatJson(String id, {List<dynamic>? badges}) => {
  'continuationContents': {
    'liveChatContinuation': {
      'continuations': [
        {
          'timedContinuationData': {
            'continuation': 'tok_$id',
            'timeoutMs': 15000,
          },
        },
      ],
      'actions': [
        {
          'addChatItemAction': {
            'item': {
              'liveChatTextMessageRenderer': {
                'id': id,
                'authorName': {'simpleText': 'Viewer'},
                'message': {'simpleText': 'Hi'},
                'authorBadges': ?badges,
              },
            },
          },
        },
      ],
    },
  },
};

class _RecordingAdapter implements HttpClientAdapter {
  int next = 0;
  int chat = 0;
  bool chatEnabled = true;

  /// When set, the next `next` response waits for it.
  Completer<void>? holdNext;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final Map<String, dynamic> body;
    if (options.path.contains('/next')) {
      next++;
      final hold = holdNext;
      holdNext = null;
      if (hold != null) await hold.future;
      body = _nextJson(chat: chatEnabled);
    } else {
      chat++;
      body = _chatJson('m$chat');
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _TestChatController extends StationLiveChatController {
  _TestChatController(this.initial);

  final StationLiveChatState initial;

  @override
  StationLiveChatState build() => initial;

  void show(List<StationLiveChatMessage> messages, {String videoId = 'v'}) =>
      state = state.copyWith(videoId: videoId, messages: messages);
}

class _FailingImage extends ImageProvider<_FailingImage> {
  const _FailingImage();

  @override
  Future<_FailingImage> obtainKey(ImageConfiguration configuration) async =>
      this;

  @override
  ImageStreamCompleter loadImage(
    _FailingImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(Future.error(StateError('image failed')));
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// From 200 on, rows are taller. With equal heights a full list keeps showing
/// its end by accident even without following.
StationLiveChatMessage _message(int i) => StationLiveChatMessage(
  id: 'id_$i',
  authorName: 'User$i',
  text: '${i < 200 ? '' : 'long text ' * 24}message number $i',
);

List<StationLiveChatMessage> _window(int first) => [
  for (var i = first; i < first + 200; i++) _message(i),
];

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 24));
  }
}

Future<_TestChatController> _pumpSheet(
  WidgetTester tester,
  List<StationLiveChatMessage> messages, {
  StationStreamDetails? details,
  DateTime? now,
}) async {
  tester.view.physicalSize = const Size(360, 480);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final controller = _TestChatController(
    StationLiveChatState(
      videoId: 'v',
      status: StationLiveChatStatus.ready,
      messages: messages,
      isActive: true,
      streamDetails: details,
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        stationLiveChatControllerProvider.overrideWith(() => controller),
        if (now != null) stationClockProvider.overrideWithValue(() => now),
      ],
      child: MaterialApp(
        theme: buildYtmDarkTheme(),
        localizationsDelegates: kAppLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(child: StationCommentsSheet(onClose: () {})),
      ),
    ),
  );
  await _settle(tester);
  return controller;
}

Color? _spanColor(WidgetTester tester, String author) {
  Color? found;
  for (final text in tester.widgetList<RichText>(find.byType(RichText))) {
    text.text.visitChildren((span) {
      if (span is TextSpan && span.text == author) found = span.style?.color;
      return found == null;
    });
  }
  return found;
}

void main() {
  setUp(DeviceLog.clearForTest);
  tearDown(() => debugLiveChatImageProviderBuilder = null);

  group('A4: stream details', () {
    test('viewer count is numeric, live only and positive', () {
      int? parse({Object? viewers = '6527', Object? isLive = true}) =>
          StationLiveChatParser.extractStreamDetails(
            _nextJson(viewers: viewers, isLive: isLive),
          ).viewerCount;
      expect(parse(), 6527);
      expect(parse(viewers: 12), 12);
      for (final bad in <Object?>[null, '', '6,527', '0', '-4', 1.5]) {
        expect(parse(viewers: bad), isNull, reason: '$bad');
      }
      expect(parse(isLive: false), isNull);
      expect(parse(isLive: null), isNull);
      expect(
        StationLiveChatParser.extractStreamDetails(const {}).viewerCount,
        isNull,
      );
    });

    test('channel avatar must be on an allowed HTTPS host', () {
      String? parse(String url) =>
          StationLiveChatParser.extractStreamDetails(_nextJson(avatar: url))
              .channelAvatarUrl;
      expect(parse(_avatarUrl), _avatarUrl);
      expect(parse('http://yt3.ggpht.com/a'), isNull);
      expect(parse('https://evil.invalid/a'), isNull);
    });

    test('requests per type stay the same as before the rework', () async {
      final adapter = _RecordingAdapter();
      final container = ProviderContainer(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(
            YtmInnerTubeClient(dio: Dio()..httpClientAdapter = adapter),
          ),
        ],
      );
      addTearDown(container.dispose);
      final chat = container.read(stationLiveChatControllerProvider.notifier);
      final description = container.read(
        stationDescriptionControllerProvider.notifier,
      );

      // First chat load: next 1 + get_live_chat 1.
      await chat.activate('SECRET_VID_A');
      expect((adapter.next, adapter.chat), (1, 1));
      final loaded = container.read(stationLiveChatControllerProvider);
      expect(loaded.streamDetails?.viewerCount, 6527);
      expect(loaded.streamDetails?.channelAvatarUrl, _avatarUrl);

      // Description of an already loaded station: 0.
      chat.deactivate();
      await description.load('SECRET_VID_A');
      expect((adapter.next, adapter.chat), (1, 1));

      // Continuing the same chat: get_live_chat 1, details kept.
      await chat.activate('SECRET_VID_A');
      expect((adapter.next, adapter.chat), (1, 2));
      expect(
        container
            .read(stationLiveChatControllerProvider)
            .streamDetails
            ?.viewerCount,
        6527,
      );

      // Broadcast without chat: next 1, details still available.
      adapter.chatEnabled = false;
      await chat.activate('SECRET_VID_B');
      expect((adapter.next, adapter.chat), (2, 2));
      final unavailable = container.read(stationLiveChatControllerProvider);
      expect(unavailable.status, StationLiveChatStatus.unavailable);
      expect(unavailable.streamDetails?.viewerCount, 6527);

      // Leaving during the first load: the description sends its own next, and
      // the cancelled chat response is never applied.
      adapter.chatEnabled = true;
      final hold = adapter.holdNext = Completer<void>();
      final pending = chat.activate('SECRET_VID_C');
      while (adapter.next < 3) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(
        container.read(stationLiveChatControllerProvider).streamDetails,
        isNull,
        reason: 'details of the previous station must be dropped at once',
      );
      chat.deactivate();
      await description.load('SECRET_VID_C');
      hold.complete();
      await pending;
      expect((adapter.next, adapter.chat), (4, 2));
      expect(
        container.read(stationLiveChatControllerProvider).streamDetails,
        isNull,
      );
      expect(
        container.read(stationDescriptionControllerProvider).details,
        isNotNull,
      );

      final log = DeviceLog.dump();
      for (final secret in ['SECRET_VID', '6527', 'ggpht', 'tok_', 'Viewer']) {
        expect(log, isNot(contains(secret)));
      }
    });

    test('viewer count expires after 10 minutes, also through the cache', () {
      final start = DateTime.utc(2026, 12, 27, 12);
      var now = start;
      final container = ProviderContainer(
        overrides: [stationClockProvider.overrideWithValue(() => now)],
      );
      addTearDown(container.dispose);
      final description = container.read(
        stationDescriptionControllerProvider.notifier,
      );
      description.seed(
        'v',
        const StationStreamDetails(viewerCount: 905).fetchedNow(now),
      );
      now = start.add(const Duration(minutes: 10));
      description.showCached('v');
      final details = container
          .read(stationDescriptionControllerProvider)
          .details!;
      expect(details.fetchedAt, start);
      expect(details.viewerCountAt(now), 905);
      expect(
        details.viewerCountAt(now.add(const Duration(seconds: 1))),
        isNull,
      );
      // Never stamped: age unknown, so it is not shown.
      expect(
        const StationStreamDetails(viewerCount: 905).viewerCountAt(now),
        isNull,
      );
    });

    testWidgets('chat header shows a recent count and hides an old one', (
      tester,
    ) async {
      final start = DateTime.utc(2026, 12, 27, 12);
      final details = const StationStreamDetails(viewerCount: 6527)
          .fetchedNow(start);
      await _pumpSheet(tester, [_message(1)], details: details, now: start);
      expect(find.text('6,527 watching'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpSheet(
        tester,
        [_message(1)],
        details: details,
        now: start.add(const Duration(minutes: 11)),
      );
      expect(find.byKey(const Key('station_chat_viewer_count')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('channel avatar falls back to the initial', (tester) async {
      Future<void> pump(String? url) => tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: StationChannelAvatar(
              key: UniqueKey(),
              channelName: 'lofi',
              imageUrl: url,
              size: 36,
            ),
          ),
        ),
      );
      await pump(null);
      expect(find.text('L'), findsOneWidget);
      debugLiveChatImageProviderBuilder = (_, _) => const _FailingImage();
      await pump(_avatarUrl);
      await _settle(tester);
      expect(find.text('L'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('A3: author roles', () {
    test('member badge image is parsed and validated', () {
      StationLiveChatMessage parse(String url) =>
          StationLiveChatParser.parseLiveChatResponse(
            _chatJson(
              'm',
              badges: [
                {
                  'liveChatAuthorBadgeRenderer': {
                    'customThumbnail': {
                      'thumbnails': [
                        {'url': url},
                      ],
                    },
                  },
                },
              ],
            ),
          ).messages.single;
      expect(parse(_badgeUrl).memberBadgeImageUrl, _badgeUrl);
      final rejected = parse('https://evil.invalid/b.png');
      expect(rejected.memberBadgeImageUrl, isNull);
      expect(rejected.badges, [StationLiveChatAuthorBadge.member]);
    });

    testWidgets('member, owner and moderator are styled like YouTube', (
      tester,
    ) async {
      debugLiveChatImageProviderBuilder = (url, _) =>
          url == _badgeUrl ? MemoryImage(_png) : const _FailingImage();
      const member = [StationLiveChatAuthorBadge.member];
      await _pumpSheet(tester, const [
        StationLiveChatMessage(
          id: '1',
          authorName: 'Mem',
          text: 'a',
          badges: member,
          memberBadgeImageUrl: _badgeUrl,
        ),
        StationLiveChatMessage(
          id: '2',
          authorName: 'MemFail',
          text: 'b',
          badges: member,
          memberBadgeImageUrl: 'https://yt3.ggpht.com/broken',
        ),
        StationLiveChatMessage(
          id: '3',
          authorName: 'MemNoUrl',
          text: 'c',
          badges: member,
        ),
        StationLiveChatMessage(
          id: '4',
          authorName: 'Mod',
          text: 'd',
          badges: [StationLiveChatAuthorBadge.moderator],
        ),
        StationLiveChatMessage(
          id: '5',
          authorName: 'Boss',
          text: 'e',
          badges: [StationLiveChatAuthorBadge.owner],
        ),
        StationLiveChatMessage(id: '6', authorName: 'Plain', text: 'f'),
      ]);
      expect(_spanColor(tester, 'Mem'), StationLivePalette.member);
      expect(_spanColor(tester, 'Mod'), StationLivePalette.moderator);
      expect(_spanColor(tester, 'Plain'), StationLivePalette.secondaryText);
      expect(
        find.descendant(
          of: find.byKey(const Key('station_live_chat_owner_pill')),
          matching: find.text('Boss'),
        ),
        findsOneWidget,
      );
      expect(find.byType(LiveChatBadgeImage), findsNWidgets(3));
      // Only the failed and the missing image use the generic icon.
      expect(find.byIcon(Icons.card_membership_rounded), findsNWidgets(2));
      expect(find.byType(TextField), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('A5: following the newest message', () {
    final jump = find.byKey(const Key('station_chat_jump_latest_btn'));

    testWidgets('keeps following once the 200-message cap is reached', (
      tester,
    ) async {
      final chat = await _pumpSheet(tester, _window(0));
      expect(find.textContaining('message number 199'), findsOneWidget);
      for (final first in [1, 2, 30]) {
        chat.show(_window(first));
        await _settle(tester);
        expect(
          find.textContaining('message number ${first + 199}'),
          findsOneWidget,
        );
        expect(jump, findsNothing);
      }
    });

    testWidgets('holds still while reading back and returns on request', (
      tester,
    ) async {
      final chat = await _pumpSheet(tester, _window(0));
      final list = find.byKey(const Key('station_comments_list'));
      await tester.drag(list, const Offset(0, 600));
      await _settle(tester);
      expect(jump, findsOneWidget);
      expect(tester.getSize(jump).height, greaterThanOrEqualTo(kMinTapTarget));
      expect(tester.getSize(jump).width, greaterThanOrEqualTo(kMinTapTarget));

      List<String> visible() => [
        for (final text in tester.widgetList<RichText>(find.byType(RichText)))
          text.text.toPlainText(),
      ];
      final before = visible();
      chat.show(_window(40));
      await _settle(tester);
      expect(visible(), before);

      await tester.tap(jump);
      await _settle(tester);
      expect(jump, findsNothing);
      expect(find.textContaining('message number 239'), findsOneWidget);

      // Scrolling back to the end resumes as well.
      await tester.drag(list, const Offset(0, 300));
      await _settle(tester);
      chat.show(_window(50));
      await _settle(tester);
      expect(find.textContaining('message number 249'), findsNothing);
      await tester.drag(list, const Offset(0, -500));
      await _settle(tester);
      expect(jump, findsNothing);
      expect(find.textContaining('message number 249'), findsOneWidget);
    });

    testWidgets('another station discards the paused view', (tester) async {
      final chat = await _pumpSheet(tester, _window(0));
      await tester.drag(
        find.byKey(const Key('station_comments_list')),
        const Offset(0, 600),
      );
      await _settle(tester);
      expect(jump, findsOneWidget);
      chat.show([_message(900)], videoId: 'other');
      await _settle(tester);
      expect(jump, findsNothing);
      expect(find.textContaining('message number 900'), findsOneWidget);
    });

    testWidgets('inline overlay follows past the cap too', (tester) async {
      Future<void> pump(int first) => tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: kAppLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Align(
            child: SizedBox(
              width: 260,
              child: StationLiveChatOverlay(
                messages: _window(first),
                maxHeight: 190,
                onTap: () {},
              ),
            ),
          ),
        ),
      );
      for (final first in [0, 1, 25]) {
        await pump(first);
        await _settle(tester);
        expect(
          find.textContaining('message number ${first + 199}'),
          findsOneWidget,
        );
      }
    });
  });
}
