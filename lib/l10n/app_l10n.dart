import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:material_ui/material_ui.dart';

import 'generated/app_localizations.dart';
import 'generated/app_localizations_ja.dart';

export 'generated/app_localizations.dart';

/// アプリ全体で使用する多言語 delegate 一覧（`material_ui` / `cupertino_ui` 互換）。
const List<LocalizationsDelegate<dynamic>> kAppLocalizationsDelegates = [
  AppLocalizations.delegate,
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
];

final AppLocalizations _fallbackJaLocalizations = AppLocalizationsJa();

/// `Localizations` が注入されていない単体テスト環境でも安全に日本語へフォールバックする拡張。
extension AppL10nContext on BuildContext {
  AppLocalizations get l10n =>
      Localizations.of<AppLocalizations>(this, AppLocalizations) ??
      _fallbackJaLocalizations;
}
