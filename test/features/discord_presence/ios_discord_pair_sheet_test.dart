import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/app/app_theme.dart';
import 'package:ytm_lyrics_ios/app/tap_target.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/data/ios_discord_credential_store.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/data/ios_discord_relay_client.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/providers/ios_discord_relay_provider.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/widgets/ios_discord_pair_link_host.dart';
import 'package:ytm_lyrics_ios/features/discord_presence/presentation/widgets/ios_discord_pair_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/appearance_provider.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';

class _FakeLinkSource implements IosDiscordPairLinkSource {
  _FakeLinkSource({this.initialLink});

  String? initialLink;
  final StreamController<String> _controller =
      StreamController<String>.broadcast();

  void emit(String link) => _controller.add(link);

  @override
  Stream<String> get linksStream => _controller.stream;

  @override
  Future<String?> takeInitialLink() async {
    final v = initialLink;
    initialLink = null;
    return v;
  }

  Future<void> close() => _controller.close();
}

class _CountingRelayClient implements IosDiscordRelayClient {
  int challengeCalls = 0;

  @override
  Future<IosPairChallengeResult> fetchChallenge({
    required String baseUrl,
    required String sessionCode,
  }) async {
    challengeCalls++;
    return const IosPairChallengeResult(outcome: IosRelayOutcome.notFound);
  }

  @override
  Future<IosPairExchangeResult> exchangePairing({
    required String baseUrl,
    required String sessionCode,
    required Uint8List aPad,
    required Uint8List m1,
  }) async => const IosPairExchangeResult(outcome: IosRelayOutcome.rejected);

  @override
  Future<IosPublishResult> publishPresence({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
    required int seq,
    required Uint8List nonce,
    required Uint8List ct,
  }) async => const IosPublishResult(outcome: IosRelayOutcome.ok);

  @override
  Future<IosRelayOutcome> clearPresence({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
  }) async => IosRelayOutcome.ok;

  @override
  Future<IosRelayOutcome> revokePairing({
    required String baseUrl,
    required String pcHostId,
    required String pairId,
    required String phoneToken,
  }) async => IosRelayOutcome.ok;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'deep link opens pairing sheet with prefilled code and never auto-submits (A2)',
    (tester) async {
      final linkSource = _FakeLinkSource(
        initialLink: 'kotone://app/discord-pair?c=ab23-cd45',
      );
      addTearDown(linkSource.close);
      final relay = _CountingRelayClient();
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            iosDiscordAvailableProvider.overrideWithValue(true),
            iosDiscordPairLinkSourceProvider.overrideWithValue(linkSource),
            iosDiscordCredentialStoreProvider.overrideWithValue(
              InMemoryIosDiscordCredentialStore(),
            ),
            iosDiscordRelayClientProvider.overrideWithValue(relay),
          ],
          child: MaterialApp(
            navigatorKey: navKey,
            theme: buildYtmDarkTheme(
              accent: AppAccentColorOption.defaultOption,
            ),
            localizationsDelegates: kAppLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('ja'),
            home: IosDiscordPairLinkHost(
              navigatorContextResolver: () => navKey.currentContext,
              child: const Scaffold(body: SizedBox.shrink()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ios_discord_pair_sheet')), findsOneWidget);
      final field = tester.widget<TextField>(
        find.byKey(const Key('ios_discord_pair_code_field')),
      );
      expect(field.controller?.text, 'AB23-CD45');
      // Must NOT auto-submit without explicit tap.
      expect(relay.challengeCalls, 0);

      // Explicit tap triggers pairing request and shows localized error on 404.
      await tester.tap(find.byKey(const Key('ios_discord_pair_submit_btn')));
      await tester.pumpAndSettle();
      expect(relay.challengeCalls, 1);
      expect(find.byKey(const Key('ios_discord_pair_error')), findsOneWidget);
    },
  );

  testWidgets('invalid code shows localized error without network call', (
    tester,
  ) async {
    final relay = _CountingRelayClient();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          iosDiscordAvailableProvider.overrideWithValue(true),
          iosDiscordCredentialStoreProvider.overrideWithValue(
            InMemoryIosDiscordCredentialStore(),
          ),
          iosDiscordRelayClientProvider.overrideWithValue(relay),
        ],
        child: MaterialApp(
          theme: buildYtmDarkTheme(accent: AppAccentColorOption.defaultOption),
          localizationsDelegates: kAppLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ja'),
          home: const Scaffold(body: IosDiscordPairSheet()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('ios_discord_pair_code_field')),
      '123',
    );
    await tester.tap(find.byKey(const Key('ios_discord_pair_submit_btn')));
    await tester.pumpAndSettle();

    expect(relay.challengeCalls, 0);
    expect(find.byKey(const Key('ios_discord_pair_error')), findsOneWidget);
    expect(find.text('8文字のペアリングコードを確認してください'), findsOneWidget);
  });

  testWidgets(
    'pairing sheet holds at 360pt, RTL (ar), text scale 1.3, and landscape 915x412 with 44pt+ tap targets (R1)',
    (tester) async {
      for (final spec in <(Size, Locale, double)>[
        (const Size(360, 640), const Locale('ja'), 1.3),
        (const Size(360, 640), const Locale('ar'), 1.3),
        (const Size(915, 412), const Locale('en'), 1.0),
      ]) {
        final (size, locale, scale) = spec;
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              iosDiscordAvailableProvider.overrideWithValue(true),
              iosDiscordCredentialStoreProvider.overrideWithValue(
                InMemoryIosDiscordCredentialStore(),
              ),
              iosDiscordRelayClientProvider.overrideWithValue(
                _CountingRelayClient(),
              ),
            ],
            child: MaterialApp(
              theme: buildYtmDarkTheme(
                accent: AppAccentColorOption.defaultOption,
              ),
              localizationsDelegates: kAppLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: locale,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: const Scaffold(
                body: IosDiscordPairSheet(initialCode: 'AB23-CD45'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final submitSize = tester.getSize(
          find.byKey(const Key('ios_discord_pair_submit_btn')),
        );
        final cancelSize = tester.getSize(
          find.byKey(const Key('ios_discord_pair_cancel_btn')),
        );
        expect(submitSize.height, greaterThanOrEqualTo(kMinTapTarget));
        expect(cancelSize.height, greaterThanOrEqualTo(kMinTapTarget));
        expect(tester.takeException(), isNull);
      }
    },
  );
}
