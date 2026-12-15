import 'timed_words.dart';

/// Lyricify Syllable（`.lys`）形式のパーサー。
///
/// 1 行は `[行属性]語(開始ms,長さms)語(開始ms,長さms)…`。時刻のタグは語の「後ろ」に付く。
/// `(0,0)` は語の区切りの空白なので、直前の語の後ろに付ける（行頭なら捨てる）。
/// 行の終わりは最後の語の「開始＋長さ」。
class LysParser {
  const LysParser();

  static final RegExp _headPattern = RegExp(r'^\[(\d+)\]');
  static final RegExp _tagPattern = RegExp(r'\((\d+),(\d+)\)');

  List<TimedLine> parse(String raw) {
    final result = <TimedLine>[];
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final head = _headPattern.firstMatch(line);
      if (head == null) continue; // [ti:…] などのメタ行
      final rest = line.substring(head.end);

      final words = <_MutableWord>[];
      var textFrom = 0;
      int? endMs;
      for (final m in _tagPattern.allMatches(rest)) {
        final text = rest.substring(textFrom, m.start);
        textFrom = m.end;
        final start = int.parse(m.group(1)!);
        final dur = int.parse(m.group(2)!);
        if (start == 0 && dur == 0) {
          if (words.isNotEmpty && text.isNotEmpty) {
            words.last.text += text;
          }
          continue;
        }
        if (text.isEmpty) continue;
        words.add(_MutableWord(text, start, start + dur));
        endMs = start + dur;
      }
      if (words.isEmpty) continue;

      result.add(
        TimedLine(
          startMs: words.first.startMs,
          endMs: endMs,
          text: words.map((w) => w.text).join(),
          words: [
            for (final w in words)
              TimedWord(text: w.text, startMs: w.startMs, endMs: w.endMs),
          ],
        ),
      );
    }
    return result;
  }
}

class _MutableWord {
  _MutableWord(this.text, this.startMs, this.endMs);

  String text;
  final int startMs;
  final int endMs;
}
