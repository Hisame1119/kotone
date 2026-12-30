import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/auth/domain/auth_models.dart';
import 'package:ytm_lyrics_ios/features/auth/presentation/providers/auth_providers.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/domain/player_models.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/controllers/player_controller.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_overlay_provider.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/ytm_innertube_client.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/search_screen.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_artwork.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/widgets/ytm_track_tile.dart';

class _SignedOutAuth extends AuthController {
  @override
  YtmAuthState build() => const YtmAuthState();
}

class _NoDownloads extends DownloadController {
  @override
  DownloadsState build() => const DownloadsState();
}

class _IdlePlayer extends PlayerController {
  @override
  PlayerQueueState build() => const PlayerQueueState();
}

class _SearchClient implements YtmApiClient {
  @override
  Future<List<YtmTrack>> search(
    String query, {
    YtmSearchFilter filter = YtmSearchFilter.songs,
    dynamic cancelToken,
  }) async => const [
    YtmTrack(
      videoId: '',
      title: 'Artist row',
      artist: '',
      browseId: 'UCartist',
      itemType: YtmItemType.artist,
    ),
    YtmTrack(videoId: 'song1', title: 'Song row', artist: 'Singer'),
    YtmTrack(
      videoId: 'video1',
      title: 'Video row',
      artist: 'Singer',
      itemType: YtmItemType.video,
    ),
    YtmTrack(
      videoId: '',
      title: 'Album row',
      artist: 'Singer',
      browseId: 'MPREb_album',
      itemType: YtmItemType.album,
    ),
    YtmTrack(
      videoId: '',
      title: 'Playlist row',
      artist: 'Singer',
      browseId: 'VLPL_list',
      itemType: YtmItemType.playlist,
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('search results show round images for artists only', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ytmInnerTubeClientProvider.overrideWithValue(_SearchClient()),
          authControllerProvider.overrideWith(_SignedOutAuth.new),
          downloadControllerProvider.overrideWith(_NoDownloads.new),
          playerControllerProvider.overrideWith(_IdlePlayer.new),
          playerOverlayControllerProvider.overrideWithValue(
            PlayerOverlayController(),
          ),
        ],
        child: MaterialApp(theme: ThemeData.dark(), home: const SearchScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'singer');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    void expectArtwork(String title, double radius, IconData fallbackIcon) {
      final artwork = tester.widget<YtmArtwork>(
        find.descendant(
          of: find.widgetWithText(YtmTrackTile, title),
          matching: find.byType(YtmArtwork),
        ),
      );
      expect(artwork.size, 52, reason: title);
      expect(
        artwork.borderRadius,
        BorderRadius.circular(radius),
        reason: title,
      );
      expect(artwork.fallbackIcon, fallbackIcon, reason: title);
    }

    expectArtwork('Song row', 8, Icons.music_note_rounded);
    expectArtwork('Video row', 8, Icons.music_note_rounded);
    expectArtwork('Album row', 8, Icons.album_rounded);
    expectArtwork('Playlist row', 8, Icons.album_rounded);
    expectArtwork('Artist row', 26, Icons.person_rounded);
  });
}
