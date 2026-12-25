import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/feedback/data/feedback_client.dart';
import 'package:ytm_lyrics_ios/features/feedback/domain/feedback_models.dart';
import 'package:ytm_lyrics_ios/features/feedback/presentation/feedback_form_page.dart';
import 'package:ytm_lyrics_ios/features/feedback/presentation/providers/feedback_providers.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/account_sheet.dart';
import 'package:ytm_lyrics_ios/features/settings/presentation/sheet/sheet_route.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';
import 'package:ytm_lyrics_ios/features/update/presentation/providers/update_providers.dart';

class _FakePoster {
  _FakePoster(this.statusCode);

  int statusCode;
  int calls = 0;
  Map<String, Object?>? lastPayload;
  String? lastToken;
  Completer<int>? gate;

  Future<int> call(Map<String, Object?> payload, String? token) async {
    calls++;
    lastPayload = payload;
    lastToken = token;
    if (gate != null) return gate!.future;
    return statusCode;
  }
}

Widget _harness(
  _FakePoster poster, {
  Widget? child,
  String? osVersion,
  BuildChannel installedChannel = BuildChannel.unknown,
  Future<FeedbackEnvironment> Function()? environmentLoader,
}) {
  return ProviderScope(
    overrides: [
      feedbackClientProvider.overrideWith(
        (ref) => FeedbackClient(dio: Dio(), poster: poster.call),
      ),
      installedBuildChannelProvider.overrideWith(
        (ref) async => installedChannel,
      ),
      feedbackEnvironmentProvider.overrideWith(
        (ref) =>
            environmentLoader?.call() ??
            Future.value(
              FeedbackEnvironment(
                appVersion: '0.2.2',
                buildNumber: 215,
                platform: 'ios',
                osVersion: osVersion ?? 'Version 26.2',
              ),
            ),
      ),
    ],
    child: MaterialApp(
      home: Scaffold(
        body:
            child ??
            const FeedbackFormPage(diagnosticsTextProvider: _diagnosticsSample),
      ),
    ),
  );
}

String _diagnosticsSample() =>
    '12:00:00.000 [player] stream unavailable mail user@example.com';

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

/// 描画された字形の矩形（全体座標）。全幅化した Text の箱ではなく字形で測る。
Rect _glyphRect(WidgetTester tester, Finder finder) {
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  final text = tester.widget<Text>(finder).data!;
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: text.length),
  );
  var rect = boxes.first.toRect();
  for (final box in boxes.skip(1)) {
    rect = rect.expandToInclude(box.toRect());
  }
  return rect.shift(paragraph.localToGlobal(Offset.zero));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('フラグ無効時はフォーム入口を出さず GitHub 直リンクを残す', (tester) async {
    await tester.pumpWidget(
      _harness(
        _FakePoster(201),
        child: const FeedbackSettingsPage(formEnabled: false),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_feedback_form_tile')), findsNothing);
    expect(
      find.byKey(const Key('settings_feedback_report_tile')),
      findsOneWidget,
    );
    expect(find.text('問題を報告'), findsWidgets);
  });

  testWidgets('フラグ有効時はフォーム入口と GitHub 直リンクを併記する', (tester) async {
    await tester.pumpWidget(
      _harness(
        _FakePoster(201),
        child: const FeedbackSettingsPage(formEnabled: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('settings_feedback_form_tile')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('settings_feedback_report_tile')),
      findsOneWidget,
    );
    expect(find.text('GitHubで報告'), findsOneWidget);
  });

  testWidgets('早期版ビルドではフラグ無効でもフォーム入口を出す', (tester) async {
    await tester.pumpWidget(
      _harness(
        _FakePoster(201),
        child: const FeedbackSettingsPage(),
        installedChannel: BuildChannel.early,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('settings_feedback_form_tile')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('settings_feedback_report_tile')),
      findsOneWidget,
    );
  });

  for (final channel in [BuildChannel.stable, BuildChannel.unknown]) {
    testWidgets('早期版でないビルドではフォーム入口を出さない ($channel)', (tester) async {
      await tester.pumpWidget(
        _harness(
          _FakePoster(201),
          child: const FeedbackSettingsPage(),
          installedChannel: channel,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings_feedback_form_tile')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('settings_feedback_report_tile')),
        findsOneWidget,
      );
    });
  }

  testWidgets('早期版でも検証用トークン欄は出さない', (tester) async {
    await tester.pumpWidget(
      _harness(
        _FakePoster(201),
        child: const AboutSettingsPage(),
        installedChannel: BuildChannel.early,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const Key('feedback_verification_token_field'),
        skipOffstage: false,
      ),
      findsNothing,
    );
  });

  testWidgets('本文未入力では送信せず必須エラーを出す', (tester) async {
    final poster = _FakePoster(201);
    await tester.pumpWidget(_harness(poster));
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('feedback_submit_btn'));
    await _scrollTo(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(poster.calls, 0);
    await _scrollTo(tester, find.byKey(const Key('feedback_body_field')));
    expect(find.text('内容を入力してください'), findsOneWidget);
  });

  testWidgets('自動添付情報とプライバシー要約が見え、送信成功で下書きが消える', (tester) async {
    final poster = _FakePoster(201);
    await tester.pumpWidget(_harness(poster));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('feedback_body_field')),
      '再生できません',
    );
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('feedback_attach_text')));
    expect(find.textContaining('0.2.2'), findsOneWidget);
    expect(find.textContaining('iOS'), findsOneWidget);
    await _scrollTo(tester, find.byKey(const Key('feedback_privacy_tile')));
    expect(find.textContaining('公開されません'), findsOneWidget);

    final submit = find.byKey(const Key('feedback_submit_btn'));
    await _scrollTo(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(poster.calls, 1);
    expect(poster.lastPayload?['type'], 'bug');
    expect(poster.lastPayload?['body'], '再生できません');
    expect(poster.lastPayload?['appVersion'], '0.2.2');
    expect(poster.lastPayload?['buildNumber'], 215);
    expect(poster.lastPayload?['platform'], 'ios');
    // 診断ログは除去済みの形で送る。
    final diagnostics = poster.lastPayload?['diagnostics']! as String;
    expect(diagnostics, contains('stream unavailable'));
    expect(diagnostics, isNot(contains('user@example.com')));
    expect(find.byKey(const Key('feedback_success_text')), findsOneWidget);
    expect(find.textContaining('約束するものではありません'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('feedback_draft_v1'), isFalse);
  });

  testWidgets('受付停止時は文言を出し下書きを残して再送できる', (tester) async {
    final poster = _FakePoster(503);
    await tester.pumpWidget(_harness(poster));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('feedback_body_field')),
      '要望です',
    );
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('feedback_submit_btn'));
    await _scrollTo(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('feedback_error_text')), findsOneWidget);
    expect(find.textContaining('現在受け付けていません'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('feedback_draft_v1'), isTrue);

    poster.statusCode = 201;
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(poster.calls, 2);
    expect(find.byKey(const Key('feedback_success_text')), findsOneWidget);
  });

  testWidgets('送信中は二重送信できない', (tester) async {
    final poster = _FakePoster(201)..gate = Completer<int>();
    await tester.pumpWidget(_harness(poster));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('feedback_body_field')), '本文');
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('feedback_submit_btn'));
    await _scrollTo(tester, submit);
    await tester.tap(submit);
    await tester.pump();
    await tester.tap(submit);
    await tester.pump();
    expect(poster.calls, 1);
    expect(find.text('送信中'), findsOneWidget);
    // 送信中は種別変更もできない。
    await tester.scrollUntilVisible(
      find.byType(SettingsSelectionTile<FeedbackType>),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    final typeTile = tester.widget<SettingsSelectionTile<FeedbackType>>(
      find.byType(SettingsSelectionTile<FeedbackType>),
    );
    expect(typeTile.enabled, isFalse);
    poster.gate!.complete(201);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('feedback_success_text')), findsOneWidget);
  });

  testWidgets('診断ログを外すと送信内容に含まれない', (tester) async {
    final poster = _FakePoster(201);
    await tester.pumpWidget(_harness(poster));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('feedback_body_field')), '本文');
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('feedback_diagnostics_switch'));
    await _scrollTo(tester, toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('feedback_submit_btn'));
    await _scrollTo(tester, submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(poster.lastPayload?.containsKey('diagnostics'), isFalse);
  });

  testWidgets('診断ログの内容確認では除去済みの文字列が見える', (tester) async {
    await tester.pumpWidget(_harness(_FakePoster(201)));
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('feedback_diagnostics_view_tile'));
    await _scrollTo(tester, tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('feedback_diagnostics_text')), findsOneWidget);
    expect(find.textContaining('user@example.com'), findsNothing);
    expect(find.textContaining('stream unavailable'), findsOneWidget);
  });

  testWidgets('下書きが復元される', (tester) async {
    SharedPreferences.setMockInitialValues({
      'feedback_draft_v1':
          '{"type":"feature","body":"下書き本文","contact":"",'
          '"includeDiagnostics":true,'
          '"savedAtMs":${DateTime.now().millisecondsSinceEpoch}}',
    });
    await tester.pumpWidget(_harness(_FakePoster(201)));
    await tester.pumpAndSettle();
    expect(find.text('下書き本文'), findsOneWidget);
    expect(
      find.byKey(const Key('feedback_draft_restored_text')),
      findsOneWidget,
    );
  });

  testWidgets('下書き復元では保存時刻が延びず、実編集で更新される', (tester) async {
    final savedAt = DateTime.now().subtract(const Duration(days: 29));
    SharedPreferences.setMockInitialValues({
      'feedback_draft_v1':
          '{"type":"feature","body":"下書き本文","contact":"",'
          '"includeDiagnostics":true,'
          '"savedAtMs":${savedAt.millisecondsSinceEpoch}}',
    });
    await tester.pumpWidget(_harness(_FakePoster(201)));
    await tester.pumpAndSettle();
    expect(find.text('下書き本文'), findsOneWidget);
    var prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('feedback_draft_v1'),
      contains('"savedAtMs":${savedAt.millisecondsSinceEpoch}'),
    );

    await tester.enterText(
      find.byKey(const Key('feedback_body_field')),
      '下書き本文を編集',
    );
    await tester.pumpAndSettle();
    prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('feedback_draft_v1'),
      isNot(contains('"savedAtMs":${savedAt.millisecondsSinceEpoch}')),
    );
  });

  testWidgets('診断ログ送信オフ時の内容確認は空のときと文言が違う', (tester) async {
    await tester.pumpWidget(_harness(_FakePoster(201)));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('feedback_diagnostics_switch'));
    await _scrollTo(tester, toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('feedback_diagnostics_view_tile'));
    await _scrollTo(tester, tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('feedback_diagnostics_disabled_text')),
      findsOneWidget,
    );
    expect(find.textContaining('オフのため'), findsOneWidget);
    expect(find.text('送信する診断ログはありません'), findsNothing);
  });

  testWidgets('自動添付OSバージョン表示は送信時の64文字切り詰めと一致する', (tester) async {
    await tester.pumpWidget(_harness(_FakePoster(201), osVersion: 'x' * 100));
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.byKey(const Key('feedback_attach_text')));
    expect(find.textContaining('x' * 64), findsOneWidget);
    expect(find.textContaining('x' * 65), findsNothing);
  });

  testWidgets('内部設定の検証用トークンは送信ヘッダー用にだけ渡り下書きに残らない', (tester) async {
    final poster = _FakePoster(201);
    await tester.pumpWidget(
      _harness(
        poster,
        child: const AboutSettingsPage(showFeedbackInternalSettings: true),
      ),
    );
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('feedback_verification_token_field'));
    await _scrollTo(tester, field);
    await tester.enterText(field, 'token-value');
    await tester.tap(
      find.byKey(const Key('feedback_verification_token_save_btn')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('feedback_verification_token_clear_btn')),
      findsOneWidget,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().join(','), isNot(contains('token-value')));
  });

  testWidgets('自動添付情報の行は下の行の左余白16にそろう', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // 短い環境情報で測る（長い文言だと行が全幅化し、中央寄せでも左端が一致する）。
    await tester.pumpWidget(
      _harness(
        _FakePoster(201),
        environmentLoader: () async => const FeedbackEnvironment(
          appVersion: '1',
          buildNumber: 1,
          platform: 'ios',
          osVersion: '1',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final attach = find.byKey(const Key('feedback_attach_text'));
    await _scrollTo(tester, attach);
    final switchRow = tester.getRect(
      find.byKey(const Key('feedback_diagnostics_switch')),
    );
    expect(tester.getRect(attach).left, closeTo(switchRow.left + 16, 0.01));
    expect(_glyphRect(tester, attach).left, closeTo(switchRow.left + 16, 1.0));
  });

  testWidgets('自動添付情報の読み込み中も左余白16にそろう', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // 読み込み中: 未完了の Future で固定し、pump のみで測る。
    final gate = Completer<FeedbackEnvironment>();
    await tester.pumpWidget(
      _harness(_FakePoster(201), environmentLoader: () => gate.future),
    );
    await tester.pump();
    final loading = find.byKey(const Key('feedback_attach_loading_text'));
    await tester.scrollUntilVisible(
      loading,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    final switchRow = tester.getRect(
      find.byKey(const Key('feedback_diagnostics_switch')),
    );
    expect(tester.getRect(loading).left, closeTo(switchRow.left + 16, 0.01));
    gate.complete(const FeedbackEnvironment());
    await tester.pumpAndSettle();
  });

  testWidgets('自動添付情報のエラー時も左余白16にそろう', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // エラー時: 表示文字列は空のため、行の箱の左端で測る。
    await tester.pumpWidget(
      _harness(
        _FakePoster(201),
        environmentLoader: () async => throw StateError('unavailable'),
      ),
    );
    await tester.pumpAndSettle();
    final error = find.byKey(const Key('feedback_attach_error_text'));
    await _scrollTo(tester, error);
    final switchRow = tester.getRect(
      find.byKey(const Key('feedback_diagnostics_switch')),
    );
    expect(tester.getRect(error).left, closeTo(switchRow.left + 16, 0.01));
  });

  testWidgets('診断オフ時の内容確認テキストはカード左端+16から始まる', (tester) async {
    // 横長で測る（狭い幅では長い文言が行を全幅化し、中央寄せでも左端が一致する）。
    tester.view.physicalSize = const Size(915, 412);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_harness(_FakePoster(201)));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const Key('feedback_diagnostics_switch'));
    await _scrollTo(tester, toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final tile = find.byKey(const Key('feedback_diagnostics_view_tile'));
    await _scrollTo(tester, tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    final text = find.byKey(const Key('feedback_diagnostics_disabled_text'));
    expect(text, findsOneWidget);
    final card = tester.getRect(
      find.ancestor(of: text, matching: find.byType(SettingsGroup)),
    );
    expect(tester.getRect(text).left, closeTo(card.left + 16, 0.01));
    expect(_glyphRect(tester, text).left, closeTo(card.left + 16, 1.0));
    final cardMaterial = tester.getRect(
      find.ancestor(of: text, matching: find.byType(Material)).first,
    );
    expect(cardMaterial.width, closeTo(card.width, 0.01));
  });
}
