import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/ytm_collection_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const _listingCount = '3 件のエピソード';
const _pageCount = '1 件のエピソード • 4 分 41 秒';

const _episode = YtmTrack(
  videoId: 'episode_001',
  title: 'Saved Episode',
  artist: 'Host',
  durationSeconds: 281,
  episodeBrowseId: 'MPEDepisode_001',
);

const _page = YtmCollectionPage(
  header: YtmCollectionHeader(title: 'Saved', secondSubtitle: _pageCount),
  items: [_episode],
);

class _FakeClient extends YtmInnerTubeClient {
  _FakeClient(this.pages);
  final Stream<YtmCollectionPage> pages;

  @override
  Stream<YtmCollectionPage> watchBrowseCollection(
    String browseId, {
    String? params,
    CancelToken? cancelToken,
  }) => pages;

  @override
  Future<void> warmUpPlayerVisitorData() async {}
}

class _StubAuthController extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState();
}

class _StubPlayerController extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();
}

class _RecordingDownloadController extends DownloadController {
  final List<String?> savedSubtitles = [];

  @override
  DownloadsState build() => const DownloadsState();

  @override
  Future<int> saveCollection({
    required String id,
    required String title,
    required bool isPlaylist,
    required List<YtmTrack> tracks,
    String? subtitle,
    String? artworkUrl,
  }) async {
    savedSubtitles.add(subtitle);
    return 0;
  }
}

Future<_RecordingDownloadController> _pump(
  WidgetTester tester, {
  required String browseId,
  required String subtitle,
  Stream<YtmCollectionPage>? pages,
}) async {
  final downloads = _RecordingDownloadController();
  final container = ProviderContainer(
    overrides: [
      audioBackendProvider.overrideWithValue(MockAudioBackend()),
      ytmInnerTubeClientProvider.overrideWithValue(
        _FakeClient(pages ?? Stream.value(_page)),
      ),
      authControllerProvider.overrideWith(_StubAuthController.new),
      downloadControllerProvider.overrideWith(() => downloads),
      playerControllerProvider.overrideWith(_StubPlayerController.new),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: kAppLocalizationsDelegates,
        theme: buildYtmDarkTheme(),
        home: YtmCollectionScreen(
          args: YtmCollectionRouteArgs(
            title: 'Saved',
            browseId: browseId,
            subtitle: subtitle,
          ),
        ),
      ),
    ),
  );
  return downloads;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final browseId in ['VLSE', 'SE']) {
    testWidgets('$browseId shows only the count of the page itself', (
      tester,
    ) async {
      await _pump(tester, browseId: browseId, subtitle: _listingCount);
      await tester.pumpAndSettle();

      expect(find.text('Saved Episode'), findsOneWidget);
      expect(find.text(_pageCount), findsOneWidget);
      expect(find.text(_listingCount), findsNothing);
    });
  }

  testWidgets('the listing count is not shown while the page is loading', (
    tester,
  ) async {
    final pages = StreamController<YtmCollectionPage>();
    addTearDown(pages.close);
    await _pump(
      tester,
      browseId: 'VLSE',
      subtitle: _listingCount,
      pages: pages.stream,
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Saved Episode'), findsNothing);
    expect(find.text(_listingCount), findsNothing);
  });

  testWidgets('saving the list does not store the listing count', (
    tester,
  ) async {
    final downloads = await _pump(
      tester,
      browseId: 'VLSE',
      subtitle: _listingCount,
    );
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.tap(find.byTooltip(l10n.collectionDownloadAll));
    await tester.pumpAndSettle();

    expect(downloads.savedSubtitles, [null]);
  });

  testWidgets('other playlists keep the subtitle of the listing', (
    tester,
  ) async {
    await _pump(tester, browseId: 'VLPL_other', subtitle: 'Owner • 3 songs');
    await tester.pumpAndSettle();

    expect(find.text('Owner • 3 songs'), findsOneWidget);
    expect(find.text(_pageCount), findsOneWidget);
  });
}
