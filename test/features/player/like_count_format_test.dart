import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/player/domain/like_count_format.dart';

void main() {
  group('formatCompactLikeCount', () {
    test('hides null, negative, and zero counts', () {
      expect(formatCompactLikeCount(null), isNull);
      expect(formatCompactLikeCount(-1), isNull);
      expect(formatCompactLikeCount(0), isNull);
    });

    test('formats counts below 1000 as plain integers', () {
      expect(formatCompactLikeCount(1), '1');
      expect(formatCompactLikeCount(42), '42');
      expect(formatCompactLikeCount(999), '999');
    });

    test('formats K tier with round half up and .0 stripped', () {
      expect(formatCompactLikeCount(1000), '1K');
      expect(formatCompactLikeCount(1049), '1K');
      expect(formatCompactLikeCount(1050), '1.1K');
      expect(formatCompactLikeCount(1949), '1.9K');
      expect(formatCompactLikeCount(1950), '2K');
      expect(formatCompactLikeCount(21375), '21.4K');
      expect(formatCompactLikeCount(336509), '336.5K');
      expect(formatCompactLikeCount(999949), '999.9K');
    });

    test('carries from K to M without producing 1000K', () {
      expect(formatCompactLikeCount(999950), '1M');
      expect(formatCompactLikeCount(999999), '1M');
      expect(formatCompactLikeCount(1000000), '1M');
      expect(formatCompactLikeCount(1670841), '1.7M');
      expect(formatCompactLikeCount(5142600), '5.1M');
      expect(formatCompactLikeCount(999949999), '999.9M');
    });

    test('carries from M to B and B to T without 1000M or 1000B', () {
      expect(formatCompactLikeCount(999950000), '1B');
      expect(formatCompactLikeCount(999999999), '1B');
      expect(formatCompactLikeCount(1000000000), '1B');
      expect(formatCompactLikeCount(1250000000), '1.3B');
      expect(formatCompactLikeCount(999949999999), '999.9B');
      expect(formatCompactLikeCount(999950000000), '1T');
      expect(formatCompactLikeCount(999999999999), '1T');
      expect(formatCompactLikeCount(1000000000000), '1T');
      expect(formatCompactLikeCount(1500000000000), '1.5T');
    });
  });
}
