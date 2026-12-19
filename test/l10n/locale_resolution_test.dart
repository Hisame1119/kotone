import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/providers/app_locale_provider.dart';
import 'package:ytm_lyrics_ios/l10n/app_l10n.dart';
import 'package:ytm_lyrics_ios/l10n/app_locale_resolution.dart';

/// ロケール解決・表示言語UIの器・iOS宣言・delegate対応のテスト（段階K2a基盤）。
///
/// 解決規則は対応ロケール一覧を入力として評価するため、計画のケース表は
/// 「その言語が実装済みの一覧」を渡す形で固定する。実際に実装済みの
/// ロケールだけが解決されることは、実一覧でのテストで別に固定する。

Locale _zhHant() =>
    const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');

/// 計画の18ロケールが全て実装済みになった状態の対応一覧（ケース表用）。
List<Locale> _allPlannedLocales() => [
  const Locale('ja'),
  const Locale('en'),
  const Locale('ko'),
  const Locale('zh'),
  _zhHant(),
  const Locale('es'),
  const Locale('pt'),
  const Locale('fr'),
  const Locale('de'),
  const Locale('it'),
  const Locale('ru'),
  const Locale('uk'),
  const Locale('ar'),
  const Locale('hi'),
  const Locale('id'),
  const Locale('th'),
  const Locale('vi'),
  const Locale('tr'),
];

void main() {
  group('ロケール解決（計画のケース表）', () {
    final supported = _allPlannedLocales();

    final cases = <(List<Locale>, Locale)>[
      ([const Locale('ja', 'JP')], const Locale('ja')),
      ([const Locale('en', 'GB')], const Locale('en')),
      ([const Locale('ko', 'KR')], const Locale('ko')),
      // 中国語: 文字体系・地域の振り分け。
      (
        [
          const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hans',
            countryCode: 'CN',
          ),
        ],
        const Locale('zh'),
      ),
      (
        [
          const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hant',
            countryCode: 'TW',
          ),
        ],
        _zhHant(),
      ),
      ([const Locale('zh', 'TW')], _zhHant()),
      ([const Locale('zh', 'HK')], _zhHant()),
      ([const Locale('zh', 'MO')], _zhHant()),
      ([const Locale('zh', 'CN')], const Locale('zh')),
      ([const Locale('zh', 'SG')], const Locale('zh')),
      ([const Locale('zh', 'MY')], const Locale('zh')),
      ([const Locale('zh')], const Locale('zh')),
      // 文字体系が地域と矛盾しても文字体系が勝つ。
      (
        [
          const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hans',
            countryCode: 'TW',
          ),
        ],
        const Locale('zh'),
      ),
      (
        [
          const Locale.fromSubtags(
            languageCode: 'zh',
            scriptCode: 'Hant',
            countryCode: 'CN',
          ),
        ],
        _zhHant(),
      ),
      // その他は言語コード一致。旧コード in は id。
      ([const Locale('es', 'MX')], const Locale('es')),
      ([const Locale('pt', 'BR')], const Locale('pt')),
      ([const Locale('pt', 'PT')], const Locale('pt')),
      ([const Locale('fr', 'CA')], const Locale('fr')),
      ([const Locale('de', 'AT')], const Locale('de')),
      ([const Locale('ar', 'EG')], const Locale('ar')),
      ([const Locale('in', 'ID')], const Locale('id')),
      // 優先一覧は順に評価し、未対応は読み飛ばす。
      (
        [const Locale('nl', 'NL'), const Locale('ko', 'KR')],
        const Locale('ko'),
      ),
      (
        [const Locale('nl', 'NL'), const Locale('pl', 'PL')],
        const Locale('en'),
      ),
      ([], const Locale('en')),
      // 明示選択はそのまま返る。
      ([_zhHant()], _zhHant()),
      ([const Locale('ar')], const Locale('ar')),
    ];

    for (final (preferred, expected) in cases) {
      test('$preferred -> $expected', () {
        expect(resolveAppLocale(preferred, supported), expected);
      });
    }

    test('優先一覧が null でも英語になる', () {
      expect(resolveAppLocale(null, supported), const Locale('en'));
    });
  });

  group('ロケール解決（中国語の部分実装）', () {
    // 簡体・繁体の片方だけ実装済みの状態では、未実装の文字体系への
    // 希望をもう一方で代用せず、次の優先ロケールへ進む。
    const ja = Locale('ja');
    const en = Locale('en');
    const simplified = Locale('zh');
    final traditional = _zhHant();
    Locale zhScript(String script, String country) => Locale.fromSubtags(
      languageCode: 'zh',
      scriptCode: script,
      countryCode: country,
    );

    test('簡体だけ実装済みでは繁体希望が簡体へ解決されない', () {
      final supported = [ja, en, simplified];
      // 文字体系指定・地域振り分けのどちらでも繁体希望は読み飛ばす。
      expect(resolveAppLocale([zhScript('Hant', 'TW'), ja], supported), ja);
      expect(resolveAppLocale([const Locale('zh', 'TW'), ja], supported), ja);
      expect(resolveAppLocale([const Locale('zh', 'HK'), ja], supported), ja);
      // 次の希望が無ければ英語（簡体ではない）。
      expect(resolveAppLocale([zhScript('Hant', 'TW')], supported), en);
      // 簡体希望は従来どおり解決する。
      expect(resolveAppLocale([zhScript('Hans', 'CN')], supported), simplified);
      expect(
        resolveAppLocale([const Locale('zh', 'CN')], supported),
        simplified,
      );
      expect(resolveAppLocale([const Locale('zh')], supported), simplified);
    });

    test('繁体だけ実装済みでは簡体希望が繁体へ解決されない', () {
      final supported = [ja, en, traditional];
      expect(resolveAppLocale([zhScript('Hans', 'CN'), ja], supported), ja);
      expect(resolveAppLocale([const Locale('zh', 'CN'), ja], supported), ja);
      expect(resolveAppLocale([const Locale('zh'), ja], supported), ja);
      expect(resolveAppLocale([zhScript('Hans', 'CN')], supported), en);
      // 繁体希望は従来どおり解決する。
      expect(
        resolveAppLocale([zhScript('Hant', 'TW')], supported),
        traditional,
      );
      expect(
        resolveAppLocale([const Locale('zh', 'TW')], supported),
        traditional,
      );
    });
  });

  group('ロケール解決（実装済み一覧での中間状態）', () {
    final supported = AppLocalizations.supportedLocales;

    test('実装済み言語は解決され、未実装言語は解決されない', () {
      expect(
        resolveAppLocale([const Locale('ja', 'JP')], supported),
        const Locale('ja'),
      );
      expect(
        resolveAppLocale([const Locale('en', 'US')], supported),
        const Locale('en'),
      );
      // 未実装言語だけなら英語。未実装を読み飛ばして次の希望を使う。
      // （ko 等が実装されたら、この期待値は実装済み側へ移る。
      //   その時点で未実装の言語コードへ差し替えること）
      final unimplemented = [
        const Locale('nl', 'NL'),
        const Locale('pl', 'PL'),
      ].where((l) => !supported.any((s) => s.languageCode == l.languageCode));
      for (final locale in unimplemented) {
        expect(
          resolveAppLocale([locale], supported),
          const Locale('en'),
          reason: '$locale は未実装なので英語へ落ちるはず',
        );
        expect(
          resolveAppLocale([locale, const Locale('ja', 'JP')], supported),
          const Locale('ja'),
        );
      }
    });

    test('明示選択は effectiveLocale で素通し、system は優先一覧で解決する', () {
      for (final option in AppLocaleOption.values.where(
        (o) => o.locale != null,
      )) {
        expect(
          option.effectiveLocale(
            platformLocales: const [Locale('nl', 'NL')],
            supportedLocales: supported,
          ),
          option.locale,
        );
      }
      expect(
        AppLocaleOption.system.effectiveLocale(
          platformLocales: const [Locale('ja', 'JP')],
          supportedLocales: supported,
        ),
        const Locale('ja'),
      );
      expect(
        AppLocaleOption.system.effectiveLocale(
          platformLocales: const [Locale('nl', 'NL')],
          supportedLocales: supported,
        ),
        const Locale('en'),
      );
    });

    test('更新情報は解決済みロケールが日本語のときだけ日本語版になる', () {
      // update_check_host と同じ判定: 日本語以外は全て英語版。
      String notesLanguage(Locale resolved) =>
          resolved.languageCode == 'ja' ? 'ja' : 'en';
      final cases = <(AppLocaleOption, List<Locale>, String)>[
        (AppLocaleOption.system, [const Locale('ja', 'JP')], 'ja'),
        (AppLocaleOption.system, [const Locale('en', 'US')], 'en'),
        (AppLocaleOption.system, [const Locale('nl', 'NL')], 'en'),
        (AppLocaleOption.ja, [const Locale('en', 'US')], 'ja'),
        (AppLocaleOption.en, [const Locale('ja', 'JP')], 'en'),
      ];
      for (final (option, platform, expected) in cases) {
        final resolved = option.effectiveLocale(
          platformLocales: platform,
          supportedLocales: supported,
        );
        expect(notesLanguage(resolved), expected, reason: '$option $platform');
      }
      // 中国語・韓国語などが実装されても英語版になることは、
      // 解決関数へ実装済み一覧を渡す形で固定する。
      for (final locale in _allPlannedLocales()) {
        final resolved = resolveAppLocale([locale], _allPlannedLocales());
        expect(
          notesLanguage(resolved),
          locale.languageCode == 'ja' ? 'ja' : 'en',
          reason: '$locale',
        );
      }
    });
  });

  group('表示言語の保存キー後方互換', () {
    test('system / ja / en は不変で、未知値は system へ落ちる', () {
      expect(AppLocaleOption.system.storageKey, 'system');
      expect(AppLocaleOption.ja.storageKey, 'ja');
      expect(AppLocaleOption.en.storageKey, 'en');
      expect(AppLocaleOption.fromStorage('system'), AppLocaleOption.system);
      expect(AppLocaleOption.fromStorage('ja'), AppLocaleOption.ja);
      expect(AppLocaleOption.fromStorage('en'), AppLocaleOption.en);
      expect(AppLocaleOption.fromStorage(null), AppLocaleOption.system);
      expect(AppLocaleOption.fromStorage(''), AppLocaleOption.system);
      expect(
        AppLocaleOption.fromStorage('unknown_lang'),
        AppLocaleOption.system,
      );
      // 設定バックアップ検証は厳格: 未知値は null。
      expect(AppLocaleOption.tryParse('unknown_lang'), isNull);
      expect(AppLocaleOption.tryParse(null), isNull);
      expect(AppLocaleOption.tryParse(''), isNull);
    });

    test('保存キーは重複せず、自言語表記は system 以外に固定で持つ', () {
      final keys = AppLocaleOption.values.map((o) => o.storageKey).toList();
      expect(keys.toSet().length, keys.length);
      expect(AppLocaleOption.system.nativeLabel, isNull);
      expect(AppLocaleOption.ja.nativeLabel, '日本語');
      expect(AppLocaleOption.en.nativeLabel, 'English');
      for (final option in AppLocaleOption.values) {
        if (option == AppLocaleOption.system) continue;
        expect(option.nativeLabel, isNotNull, reason: '$option');
        expect(option.locale, isNotNull, reason: '$option');
      }
    });
  });

  group('iOS対応言語宣言', () {
    test('Info.plist の CFBundleLocalizations が実装済みロケールと一致する', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();
      final arrayMatch = RegExp(
        r'<key>CFBundleLocalizations</key>\s*<array>(.*?)</array>',
        dotAll: true,
      ).firstMatch(plist);
      expect(arrayMatch, isNotNull, reason: 'CFBundleLocalizations が無い');
      final declared = RegExp(r'<string>([^<]+)</string>')
          .allMatches(arrayMatch!.group(1)!)
          .map((m) => m.group(1)!)
          .toList();
      // 宣言順は選択ページの並び（enum 順）で固定する。
      final expected = AppLocaleOption.values
          .where((o) => o.locale != null)
          .map((o) => iosLocalizationName(o.locale!))
          .toList();
      expect(declared, expected);
    });

    test('中国語の iOS 表記は zh-Hans / zh-Hant', () {
      expect(iosLocalizationName(const Locale('zh')), 'zh-Hans');
      expect(iosLocalizationName(_zhHant()), 'zh-Hant');
      expect(iosLocalizationName(const Locale('ja')), 'ja');
      expect(iosLocalizationName(const Locale('ar')), 'ar');
    });
  });

  group('delegate 対応と Directionality（全対応ロケール）', () {
    test('全 delegate が全対応ロケールで isSupported', () {
      for (final locale in AppLocalizations.supportedLocales) {
        for (final delegate in kAppLocalizationsDelegates) {
          expect(
            delegate.isSupported(locale),
            isTrue,
            reason: '$delegate が $locale に対応していない',
          );
        }
      }
    });

    testWidgets('ar だけ RTL で他は LTR になる', (tester) async {
      // RTL 言語は ar のみで開始する（計画の質問10）。
      const rtlLanguages = {'ar'};
      for (final locale in AppLocalizations.supportedLocales) {
        TextDirection? direction;
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: kAppLocalizationsDelegates,
            home: Builder(
              builder: (context) {
                direction = Directionality.of(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.pump();
        expect(
          direction,
          rtlLanguages.contains(locale.languageCode)
              ? TextDirection.rtl
              : TextDirection.ltr,
          reason: '$locale',
        );
      }
    });
  });
}
