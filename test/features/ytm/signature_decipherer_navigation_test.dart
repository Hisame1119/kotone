import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/ytm/data/signature_decipherer_io.dart';

void main() {
  group('解読用 WebView のナビゲーション判定', () {
    test('初回読み込み前の about:blank は許可する（iOS の loadHtmlString）', () {
      expect(
        allowsDecipherNavigation(url: 'about:blank', pageLoaded: false),
        isTrue,
      );
      expect(allowsDecipherNavigation(url: '', pageLoaded: false), isTrue);
    });

    test('読み込み完了後は about: も禁止する', () {
      expect(
        allowsDecipherNavigation(url: 'about:blank', pageLoaded: true),
        isFalse,
      );
    });

    test('外部 URL・その他のスキームは常に禁止する', () {
      for (final url in [
        'https://example.com/',
        'http://example.com/',
        'data:text/html,<p>x</p>',
        'javascript:alert(1)',
        'file:///etc/hosts',
      ]) {
        expect(
          allowsDecipherNavigation(url: url, pageLoaded: false),
          isFalse,
          reason: url,
        );
      }
    });
  });
}
