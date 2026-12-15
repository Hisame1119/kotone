import '../../domain/lyrics_models.dart';

/// 単語（音節）1 つ分の時刻つきテキスト。
class TimedWord {
  const TimedWord({required this.text, required this.startMs, this.endMs});

  /// 前後の空白を含む元のテキスト（末尾の空白は語間の区切りとして扱う）。
  final String text;
  final int startMs;
  final int? endMs;
}

/// 行 1 つ分。[words] が空なら行同期として扱う。
class TimedLine {
  const TimedLine({
    required this.startMs,
    required this.text,
    this.endMs,
    this.words = const [],
  });

  final int startMs;
  final int? endMs;
  final String text;
  final List<TimedWord> words;
}

/// 外部形式（LYS / LyricsPlus 互換 JSON / LiriQo JSON）を共通の
/// [LyricsLine] に組み立てる。
///
/// - 行は開始時刻で並べ直し、番号を振り直す。
/// - 語の終わりが無い場合は次の語の開始（最後の語は行の終わり）で補う。
/// - 行の終わりが無い場合は最後の語の終わり、それも無ければ次の行の開始
///   （最後の行は曲の長さ、または開始 + 4 秒）で補う。
List<LyricsLine> buildLyricsLines(List<TimedLine> source, {int songMs = 0}) {
  final sorted = [
    for (final line in source)
      if (line.text.trim().isNotEmpty || line.words.isNotEmpty) line,
  ]..sort((a, b) => a.startMs.compareTo(b.startMs));

  final result = <LyricsLine>[];
  for (var i = 0; i < sorted.length; i++) {
    final line = sorted[i];
    final nextStart = i + 1 < sorted.length ? sorted[i + 1].startMs : null;

    final spans = <LyricsSpan>[];
    final words = line.words;
    for (var w = 0; w < words.length; w++) {
      final word = words[w];
      final trimmedLeft = word.text.trimLeft();
      final clean = trimmedLeft.trimRight();
      if (clean.isEmpty) {
        // 空白だけの語は直前の語の後ろの空白として扱う
        if (spans.isNotEmpty && word.text.isNotEmpty) {
          spans[spans.length - 1] = spans.last.copyWith(hasTrailingSpace: true);
        }
        continue;
      }
      final nextWordStart = w + 1 < words.length ? words[w + 1].startMs : null;
      var end = word.endMs ?? nextWordStart ?? line.endMs ?? nextStart;
      if (end == null || end <= word.startMs) {
        end = word.startMs + 200;
      }
      spans.add(
        LyricsSpan(
          text: clean,
          startMs: word.startMs,
          endMs: end,
          hasTrailingSpace: trimmedLeft != clean,
        ),
      );
    }

    final text = spans.isNotEmpty
        ? spans.map((s) => s.displayText).join().trim()
        : line.text.trim();
    if (text.isEmpty) continue;

    var endMs = line.endMs ?? (spans.isNotEmpty ? spans.last.endMs : null);
    if (endMs == null || endMs <= line.startMs) {
      endMs =
          nextStart ?? (songMs > line.startMs ? songMs : line.startMs + 4000);
    }

    result.add(
      LyricsLine(
        index: result.length,
        startMs: line.startMs,
        endMs: endMs,
        spans: spans,
        text: text,
      ),
    );
  }
  return result;
}

/// 行の並びから歌詞ドキュメントを作る。語を持つ行が 1 つでもあれば単語同期、
/// 無ければ行同期。行が無ければ null。
LyricsDocument? buildTimedDocument(
  List<TimedLine> source, {
  required LyricsQuery query,
  required LyricsProviderType provider,
  LyricsAttribution? attribution,
}) {
  final lines = buildLyricsLines(
    source,
    songMs: (query.durationSeconds ?? 0) * 1000,
  );
  if (lines.isEmpty) return null;
  final hasWords = lines.any((l) => l.spans.isNotEmpty);
  return LyricsDocument(
    videoId: query.videoId,
    title: query.title,
    artist: query.artist,
    album: query.album,
    syncLevel: hasWords ? LyricsSyncLevel.syllable : LyricsSyncLevel.line,
    lines: lines,
    source: provider,
    attribution: attribution,
  );
}

/// 歌詞の終わり（ミリ秒）。行と語の終わりのうち最も遅いもの。無ければ null。
int? timedLinesEndMs(List<TimedLine> lines) {
  int? end;
  void take(int? value) {
    if (value == null) return;
    if (end == null || value > end!) end = value;
  }

  for (final line in lines) {
    take(line.endMs ?? line.startMs);
    for (final word in line.words) {
      take(word.endMs ?? word.startMs);
    }
  }
  return end;
}
