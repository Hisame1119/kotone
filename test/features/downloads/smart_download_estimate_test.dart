import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/features/downloads/domain/download_models.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/controllers/download_controller.dart';
import 'package:ytm_lyrics_ios/features/downloads/presentation/providers/download_providers.dart';
import 'package:ytm_lyrics_ios/features/player/data/mock_audio_backend.dart';
import 'package:ytm_lyrics_ios/features/player/presentation/providers/player_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/audio_quality_provider.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/providers/ytm_providers.dart';
import 'package:ytm_lyrics_ios/features/ytm/presentation/screens/library_screen.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

const int _mib = 1024 * 1024;
final DateTime _at = DateTime.utc(2026, 12, 27);

const Key _settingsUsage = Key('settings_smart_downloads_usage_row');
const Key _cardUsage = Key('smart_downloads_card_usage_row');
const Key _card = Key('smart_downloads_setup_card');

YtmTrack _track(String id) =>
    YtmTrack(videoId: id, title: 'Song $id', artist: 'Artist');

DownloadedTrackRecord _record(String id, {required int audio, int art = 0}) =>
    DownloadedTrackRecord(
      track: _track(id),
      mimeType: 'audio/mp4',
      audioSizeBytes: audio,
      artworkSizeBytes: art,
      downloadedAt: _at,
    );

DownloadedCollectionRecord _collection(
  String id,
  List<String> trackIds, {
  bool isSmart = true,
}) => DownloadedCollectionRecord.withTracks(
  id: id,
  title: id,
  isPlaylist: true,
  isSmart: isSmart,
  tracks: [for (final t in trackIds) _track(t)],
  downloadedAt: _at,
);

Map<String, DownloadedTrackRecord> _items(int count, {required int audio}) => {
  for (var i = 0; i < count; i++) 't$i': _record('t$i', audio: audio),
};

/// スマートのまとまりに 2 曲（計 2 GiB）が残っている状態。
DownloadsState _withSmartTracks({bool enabled = false, int maxTracks = 100}) =>
    DownloadsState(
      isLoaded: true,
      items: {
        'a': _record('a', audio: 1024 * _mib),
        'b': _record('b', audio: 1024 * _mib),
      },
      collections: {
        smartOfflineMixCollectionId: _collection(smartOfflineMixCollectionId, [
          'a',
          'b',
        ]),
      },
      smartSettings: SmartDownloadSettings(
        enabled: enabled,
        maxTracks: maxTracks,
      ),
    );

DownloadsState _empty({bool enabled = false, int maxTracks = 100}) =>
    DownloadsState(
      isLoaded: true,
      smartSettings: SmartDownloadSettings(
        enabled: enabled,
        maxTracks: maxTracks,
      ),
    );

class _FakeDownloads extends DownloadController {
  _FakeDownloads(this.initial);

  final DownloadsState initial;

  @override
  DownloadsState build() => initial;
}

class _EmptyLibrary extends YtmAccountLibraryNotifier {
  @override
  Future<List<YtmShelf>> build() async => const [];
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Widget home,
  DownloadsState downloads, {
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  Size size = const Size(360, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        downloadControllerProvider.overrideWith(
          () => _FakeDownloads(downloads),
        ),
        ytmAccountLibraryProvider.overrideWith(_EmptyLibrary.new),
        audioBackendProvider.overrideWithValue(MockAudioBackend()),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: kAppLocalizationsDelegates,
        theme: buildYtmDarkTheme(accent: AppAccentColorOption.rose),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(
    tester.element(find.byType(home.runtimeType)),
  );
}

Future<ProviderContainer> _pumpSettings(
  WidgetTester tester,
  DownloadsState downloads, {
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  Size size = const Size(360, 800),
}) => _pump(
  tester,
  const Scaffold(body: DownloadsSettingsPage()),
  downloads,
  locale: locale,
  textScale: textScale,
  size: size,
);

Future<ProviderContainer> _pumpCard(
  WidgetTester tester,
  DownloadsState downloads, {
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  Size size = const Size(360, 800),
}) async {
  final container = await _pump(
    tester,
    const LibraryScreen(),
    downloads,
    locale: locale,
    textScale: textScale,
    size: size,
  );
  await tester.tap(find.byKey(const Key('library_filter_downloads')));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('容量目安の計算', () {
    test('保存済み 0 曲では音質別の初期値だけを使う', () {
      const state = DownloadsState();
      String format({required bool high}) => formatStorageBytes(
        'en',
        state.estimateOfflineMixBytes(maxTracks: 100, highQuality: high),
      );
      expect(format(high: true), '750.0 MB');
      expect(format(high: false), '380.0 MB');
    });

    test('10 曲保存すると初期値と実測の中間になり、曲が増えるほど実測へ寄る', () {
      // 初期値 7.5 MiB、実測は音声 4 ＋ ジャケット 0.5 で 4.5 MiB
      final ten = DownloadsState(
        items: {
          for (var i = 0; i < 10; i++)
            't$i': _record('t$i', audio: 4 * _mib, art: _mib ~/ 2),
        },
      );
      expect(
        ten.estimateOfflineMixBytes(maxTracks: 100, highQuality: true),
        600 * _mib,
      );
      final many = DownloadsState(items: _items(990, audio: 4 * _mib));
      expect(
        many.estimateOfflineMixBytes(maxTracks: 100, highQuality: true) / _mib,
        closeTo(403.5, 0.01),
      );
    });

    test('音声サイズが 0 の記録は実測に含めない', () {
      final state = DownloadsState(
        items: {'x': _record('x', audio: 0, art: _mib)},
      );
      expect(
        state.estimateOfflineMixBytes(maxTracks: 100, highQuality: true),
        750 * _mib,
      );
    });

    test('1024 MiB 以上は GB で表す', () {
      expect(formatStorageBytes('en', 1024 * _mib), '1.00 GB');
      expect(formatStorageBytes('en', 1023 * _mib), '1,023.0 MB');
      expect(
        formatStorageBytes(
          'en',
          const DownloadsState().estimateOfflineMixBytes(
            maxTracks: 500,
            highQuality: true,
          ),
        ),
        '3.66 GB',
      );
    });
  });

  test('使用量は重複を 1 回だけ数え、手動だけの曲と未保存の曲を含めない', () {
    final state = DownloadsState(
      items: {
        'shared': _record('shared', audio: 100, art: 1),
        'both': _record('both', audio: 200, art: 2),
        'library': _record('library', audio: 300, art: 3),
        'manualOnly': _record('manualOnly', audio: 5000),
      },
      collections: {
        smartOfflineMixCollectionId: _collection(smartOfflineMixCollectionId, [
          'shared',
          'both',
          'notSaved',
        ]),
        'VLPL1': _collection('VLPL1', ['shared', 'library']),
        'VLPL2': _collection('VLPL2', ['both', 'manualOnly'], isSmart: false),
      },
      standaloneTrackIds: const {'both'},
    );
    expect(state.smartUsage, (count: 3, bytes: 606));
    expect(const DownloadsState().smartUsage, (count: 0, bytes: 0));
  });

  group('設定の表示', () {
    testWidgets('オンなら 0 曲でも使用量を出し、目安は GB に切り替わる', (tester) async {
      await _pumpSettings(tester, _empty(enabled: true, maxTracks: 500));
      expect(find.textContaining('~3.66 GB'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_settingsUsage),
          matching: find.text('Smart downloads usage: 0 B (0 songs)'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('オンで保存済みの曲があれば実際の使用量を出す', (tester) async {
      await _pumpSettings(tester, _withSmartTracks(enabled: true));
      expect(
        find.text('Smart downloads usage: 2.00 GB (2 songs)'),
        findsOneWidget,
      );
    });

    testWidgets('オフでは保存済みの曲が残るときだけ使用量を出す', (tester) async {
      await _pumpSettings(tester, _withSmartTracks());
      expect(find.byKey(_settingsUsage), findsOneWidget);
      await _pumpSettings(tester, _empty());
      expect(find.byKey(_settingsUsage), findsNothing);
    });

    testWidgets('音質を切り替えると目安が変わる', (tester) async {
      final container = await _pumpSettings(tester, _empty(enabled: true));
      expect(find.textContaining('~750.0 MB'), findsOneWidget);
      await container
          .read(audioQualityProvider.notifier)
          .setQuality(AudioQuality.normal);
      await tester.pumpAndSettle();
      expect(find.textContaining('~380.0 MB'), findsOneWidget);
    });

    testWidgets('保存値が標準なら読み込み後に標準の目安になる', (tester) async {
      SharedPreferences.setMockInitialValues({
        AudioQualityNotifier.prefKey: AudioQuality.normal.name,
      });
      await _pumpSettings(tester, _empty(enabled: true));
      expect(find.textContaining('~380.0 MB'), findsOneWidget);
    });
  });

  group('ライブラリのカードの表示', () {
    testWidgets('目安は音質に従い、残っている曲が無ければ使用量を出さない', (tester) async {
      final container = await _pumpCard(tester, _empty());
      expect(find.byKey(_card), findsOneWidget);
      expect(find.textContaining('~750.0 MB'), findsOneWidget);
      expect(find.byKey(_cardUsage), findsNothing);
      await container
          .read(audioQualityProvider.notifier)
          .setQuality(AudioQuality.normal);
      await tester.pumpAndSettle();
      expect(find.textContaining('~380.0 MB'), findsOneWidget);
    });

    testWidgets('残っている曲があれば使用量を出す', (tester) async {
      await _pumpCard(tester, _withSmartTracks());
      expect(
        tester.widget<Text>(find.byKey(_cardUsage)).data,
        'Smart downloads usage: 2.00 GB (2 songs)',
      );
    });
  });

  for (final size in const [Size(360, 800), Size(915, 412)]) {
    testWidgets('文字倍率 1.3・${size.width.toInt()}×${size.height.toInt()} で溢れない', (
      tester,
    ) async {
      // 設定ページ全体は文字倍率 1.3 の代表ロケールで見る
      for (final locale in const [
        Locale('ja'),
        Locale('en'),
        Locale('de'),
        Locale('ar'),
      ]) {
        await _pumpSettings(
          tester,
          _withSmartTracks(enabled: true, maxTracks: 500),
          locale: locale,
          textScale: 1.3,
          size: size,
        );
        await tester.ensureVisible(find.byKey(_settingsUsage));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '設定 $locale');
        expect(find.byKey(_settingsUsage), findsOneWidget);
      }
      for (final locale in AppLocalizations.supportedLocales) {
        await _pumpCard(
          tester,
          _withSmartTracks(maxTracks: 500),
          locale: locale,
          textScale: 1.3,
          size: size,
        );
        await tester.ensureVisible(find.byKey(_cardUsage));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'カード $locale');
        final card = tester.getRect(find.byKey(_card));
        final row = tester.getRect(find.byKey(_cardUsage));
        expect(row.left, greaterThanOrEqualTo(card.left));
        expect(row.right, lessThanOrEqualTo(card.right));
      }
    });
  }
}
