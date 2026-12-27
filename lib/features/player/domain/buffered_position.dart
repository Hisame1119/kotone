import 'dart:math' as math;

/// Maximum gap (ms) between adjacent buffered ranges that are treated as one
/// contiguous buffered span, and boundary tolerance when matching a position
/// against a merged range.
const int kBufferedRangeToleranceMs = 500;

/// Resolves the buffered playback position (ms) from [ranges].
///
/// Merges overlapping or near-contiguous ranges (gap <=
/// [kBufferedRangeToleranceMs]) and returns the end of the merged span
/// covering [positionMs] (with [kBufferedRangeToleranceMs] boundary
/// tolerance), clamped to [durationMs] when known. Returns 0 when [isLive]
/// is true, [ranges] has no valid entries, or [positionMs] falls outside
/// every buffered span (e.g. right after seeking to an unbuffered region).
int resolveBufferedPositionMs(
  List<({int startMs, int endMs})> ranges, {
  required int positionMs,
  int durationMs = 0,
  bool isLive = false,
}) {
  if (isLive || ranges.isEmpty) return 0;
  final valid = <({int start, int end})>[];
  for (final range in ranges) {
    final start = math.max(0, range.startMs);
    if (range.endMs > start) {
      valid.add((start: start, end: range.endMs));
    }
  }
  if (valid.isEmpty) return 0;
  valid.sort((a, b) => a.start.compareTo(b.start));

  final merged = <({int start, int end})>[];
  for (final range in valid) {
    if (merged.isEmpty) {
      merged.add(range);
      continue;
    }
    final last = merged.last;
    if (range.start <= last.end + kBufferedRangeToleranceMs) {
      if (range.end > last.end) {
        merged[merged.length - 1] = (start: last.start, end: range.end);
      }
    } else {
      merged.add(range);
    }
  }

  final safePos = positionMs < 0 ? 0 : positionMs;
  for (final span in merged) {
    if (safePos >= span.start - kBufferedRangeToleranceMs &&
        safePos <= span.end + kBufferedRangeToleranceMs) {
      final endMs = span.end;
      if (durationMs > 0 && endMs > durationMs) return durationMs;
      return endMs;
    }
  }
  return 0;
}
