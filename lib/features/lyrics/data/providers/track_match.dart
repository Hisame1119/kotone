/// 外部の歌詞サーバーが返した曲が、いま流れている曲かどうかを確かめる補助。
///
/// BuaaaBot・LiriQo は検索が緩く、別の曲を返すことがある（実測の経緯は
/// 計画書 `plan-基本計画-歌詞プロバイダ追加-20261215215816.md` を参照）。
library;

/// 全角英数記号を半角にし、小文字化して空白を除く（NFKC の簡易版）。
String normalizeTrackText(String? raw) {
  if (raw == null) return '';
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    var r = rune;
    if (r >= 0xFF01 && r <= 0xFF5E) {
      r -= 0xFEE0; // 全角 ASCII → 半角
    } else if (r == 0x3000) {
      r = 0x20; // 全角スペース
    }
    buffer.writeCharCode(r);
  }
  return buffer.toString().toLowerCase().replaceAll(RegExp(r'\s+'), '');
}

final RegExp _titleSuffix = RegExp(
  r'^(?:[(\[【「『〈《<\-–—~〜:|/]|(?:featuring|feat|ft|with)(?![a-z]))',
);

/// 短い方の後ろに続くのが付属物（feat. や括弧書き）だけか。
bool isTitleSuffixVariant(String a, String b) {
  final short = a.length <= b.length ? a : b;
  final long = a.length <= b.length ? b : a;
  if (short.length < 2 || long == short || !long.startsWith(short)) {
    return false;
  }
  return _titleSuffix.hasMatch(long.substring(short.length));
}

/// 仮名・漢字・ハングルを含むか。ローマ字表記との食い違いを見分ける。
final RegExp cjkScriptPattern = RegExp(r'[぀-ヿㇰ-ㇿ㐀-䶿一-鿿가-힯ｦ-ﾟ]');

/// 曲名が一致するか、付属物だけの違いか。
bool titlesMatch(String? candidate, String? wanted) {
  final c = normalizeTrackText(candidate);
  final w = normalizeTrackText(wanted);
  if (c.isEmpty || w.isEmpty) return false;
  return c == w || isTitleSuffixVariant(c, w);
}

/// 曲名検索で返ってきた曲を採用してよいか（BuaaaBot の曲名検索用）。
///
/// - 曲名: 一致か付属物だけの違い
/// - 長さ（分かるとき）: 歌詞の終わりが曲の長さ +[overrunSec] 以内で、
///   曲の [minCoverage] 以上を覆うこと
/// - 歌手: 一致（どちらかがもう一方を含む）。文字の種類が違って突き合わせられない
///   ときは、曲名が完全一致で、歌詞が曲の終わりの [romanizedOutroSec] 秒前以降まで
///   続いていれば採用
bool searchResultMatchesTrack({
  required String? candidateTitle,
  required String? candidateArtist,
  required int? lyricEndMs,
  required String wantTitle,
  required String wantArtist,
  required int? wantDurationSec,
  int overrunSec = 3,
  double minCoverage = 0.75,
  int romanizedOutroSec = 15,
}) {
  final title = normalizeTrackText(candidateTitle);
  final want = normalizeTrackText(wantTitle);
  if (title.isEmpty || want.isEmpty) return false;
  final sameTitle = title == want;
  if (!sameTitle && !isTitleSuffixVariant(title, want)) return false;

  final lengthKnown =
      wantDurationSec != null &&
      wantDurationSec > 0 &&
      lyricEndMs != null &&
      lyricEndMs > 0;
  if (lengthKnown) {
    final endSec = lyricEndMs / 1000;
    if (endSec > wantDurationSec + overrunSec) return false;
    if (endSec < wantDurationSec * minCoverage) return false;
  }

  final artist = normalizeTrackText(candidateArtist);
  final wantArtistNorm = normalizeTrackText(wantArtist);
  if (artist.isNotEmpty &&
      wantArtistNorm.isNotEmpty &&
      (artist.contains(wantArtistNorm) || wantArtistNorm.contains(artist))) {
    return true;
  }

  if (!sameTitle || !lengthKnown) return false;
  final cannotCompare =
      artist.isEmpty ||
      wantArtistNorm.isEmpty ||
      cjkScriptPattern.hasMatch(candidateArtist ?? '') !=
          cjkScriptPattern.hasMatch(wantArtist);
  if (!cannotCompare) return false;
  return wantDurationSec - lyricEndMs / 1000 <= romanizedOutroSec;
}
