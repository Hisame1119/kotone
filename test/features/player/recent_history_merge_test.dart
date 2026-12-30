import 'package:flutter_test/flutter_test.dart';
import 'package:ytm_lyrics_ios/features/player/domain/recent_history_merge.dart';
import 'package:ytm_lyrics_ios/features/ytm/domain/ytm_models.dart';

YtmTrack _t(String id) => YtmTrack(videoId: id, title: id, artist: 'a');

int _at(int hour, [int minute = 0]) =>
    DateTime.utc(2026, 12, 15, hour, minute).millisecondsSinceEpoch;

List<String> _ids(List<YtmTrack> tracks) => [for (final t in tracks) t.videoId];

void main() {
  test('公式履歴が無ければ端末内の履歴のまま', () {
    final merged = mergeRecentTracks(
      local: [_t('a'), _t('b')],
      playedAtMs: {'a': _at(10), 'b': _at(9)},
      remote: null,
      nowMs: _at(12),
    );
    expect(_ids(merged), ['a', 'b']);
  });

  test('公式にある曲は、直近の再生でも公式の並びに任せる（他の端末の新しい再生が上）', () {
    // 端末で lav 11:50・night 11:52 を再生（公式に反映済み）。
    // その後、他の端末で summer を再生し、公式は [summer, night, lav]。
    final merged = mergeRecentTracks(
      local: [_t('night'), _t('lav')],
      playedAtMs: {'night': _at(11, 52), 'lav': _at(11, 50)},
      remote: [_t('summer'), _t('night'), _t('lav')],
      remoteFetchedAtMs: _at(11, 58),
      nowMs: _at(12),
    );
    expect(_ids(merged), ['summer', 'night', 'lav']);
  });

  test('公式履歴を取り始めた後の端末内の再生は先頭に重ねる', () {
    // 取得 11:00 の後に、公式では古い位置にある a を再生し直した
    final merged = mergeRecentTracks(
      local: [_t('a'), _t('b')],
      playedAtMs: {'a': _at(11, 30), 'b': _at(9)},
      remote: [_t('y'), _t('b'), _t('a')],
      remoteFetchedAtMs: _at(11),
      nowMs: _at(13),
    );
    expect(_ids(merged), ['a', 'y', 'b']);
  });

  test('他の端末で同じ曲を後から再生しても順序が崩れない（反例 X/Z/Y）', () {
    // 端末で X 10:00・Z 10:30、他の端末で X 11:00・Y 11:05、公式 [Y, X, Z]
    final merged = mergeRecentTracks(
      local: [_t('z'), _t('x')],
      playedAtMs: {'z': _at(10, 30), 'x': _at(10)},
      remote: [_t('y'), _t('x'), _t('z')],
      remoteFetchedAtMs: _at(11, 10),
      nowMs: _at(12),
    );
    expect(_ids(merged), ['y', 'x', 'z']);
  });

  test('公式に無い取得前の再生は、直近 15 分以内だけ反映待ちとして先頭に重ねる', () {
    final merged = mergeRecentTracks(
      local: [_t('n'), _t('old')],
      playedAtMs: {'n': _at(11, 50), 'old': _at(8)},
      remote: [_t('y'), _t('z')],
      remoteFetchedAtMs: _at(11, 55),
      nowMs: _at(12),
    );
    // old（別の ID で載った曲や記録オフの再生）は先頭に居座らない
    expect(_ids(merged), ['n', 'y', 'z']);
  });

  test('時刻の無い旧データ（0）は先頭に重ねない', () {
    final merged = mergeRecentTracks(
      local: [_t('legacy'), _t('a')],
      playedAtMs: {'a': _at(10)},
      remote: [_t('y'), _t('a')],
      remoteFetchedAtMs: _at(11),
      nowMs: _at(12),
    );
    expect(_ids(merged), ['y', 'a']);
  });

  test('先頭に重ねる曲は再生時刻の新しい順', () {
    final merged = mergeRecentTracks(
      local: [_t('p2'), _t('p1'), _t('a')],
      playedAtMs: {'p2': _at(12, 5), 'p1': _at(12, 1), 'a': _at(9)},
      remote: [_t('a'), _t('r')],
      remoteFetchedAtMs: _at(12),
      nowMs: _at(12, 10),
    );
    expect(_ids(merged), ['p2', 'p1', 'a', 'r']);
  });

  test('重複は先に出た方を残し、最大件数で打ち切る', () {
    final merged = mergeRecentTracks(
      local: [_t('a')],
      playedAtMs: {'a': _at(11, 59)},
      remote: [for (var i = 0; i < 60; i++) _t(i == 3 ? 'a' : 'r$i')],
      remoteFetchedAtMs: _at(11, 58),
      nowMs: _at(12),
      limit: 50,
    );
    expect(merged, hasLength(50));
    expect(merged.first.videoId, 'a');
    expect(_ids(merged).where((id) => id == 'a'), hasLength(1));
  });

  test('with recording off, every local play goes first, newest first', () {
    // b is in the official history at an older place, c is not in it and is
    // older than 15 minutes, d has no saved play time.
    final merged = mergeRecentTracks(
      local: [_t('b'), _t('c'), _t('d')],
      playedAtMs: {'b': _at(10), 'c': _at(9)},
      remote: [_t('x'), _t('b'), _t('y')],
      remoteFetchedAtMs: _at(11),
      recordingEnabled: false,
      nowMs: _at(12),
    );
    expect(_ids(merged), ['b', 'c', 'd', 'x', 'y']);
  });

  test('with recording off, the list keeps its limit', () {
    final merged = mergeRecentTracks(
      local: [for (var i = 0; i < 30; i++) _t('l$i')],
      playedAtMs: const {},
      remote: [for (var i = 0; i < 40; i++) _t('r$i')],
      recordingEnabled: false,
      nowMs: _at(12),
    );
    expect(merged, hasLength(maxMergedRecentTracks));
    expect(merged[29].videoId, 'l29');
    expect(merged.last.videoId, 'r19');
  });
}
