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

  test('公式に反映済みの曲より後の端末内の再生を先頭に重ねる', () {
    // 端末: c 11:30（未反映）, a 10:00（反映済み）。公式: [y, a]
    final merged = mergeRecentTracks(
      local: [_t('c'), _t('a')],
      playedAtMs: {'c': _at(11, 30), 'a': _at(10)},
      remote: [_t('y'), _t('a')],
      nowMs: _at(13),
    );
    expect(_ids(merged), ['c', 'y', 'a']);
  });

  test('他の端末で同じ曲を後から再生しても順序が崩れない（反例 X/Z/Y）', () {
    // 端末で X 10:00・Z 10:30、他の端末で X 11:00・Y 11:05、公式 [Y, X, Z]
    final merged = mergeRecentTracks(
      local: [_t('z'), _t('x')],
      playedAtMs: {'z': _at(10, 30), 'x': _at(10)},
      remote: [_t('y'), _t('x'), _t('z')],
      nowMs: _at(12),
    );
    expect(_ids(merged), ['y', 'x', 'z']);
  });

  test('直近 15 分以内の再生は公式で古い位置にあっても先頭に重ねる', () {
    // a を 11:55 に再生し直したが、公式はまだ古い再生の位置（末尾）
    final merged = mergeRecentTracks(
      local: [_t('a'), _t('b')],
      playedAtMs: {'a': _at(11, 55), 'b': _at(11, 58) - 3 * 3600 * 1000},
      remote: [_t('y'), _t('b'), _t('a')],
      nowMs: _at(12),
    );
    expect(_ids(merged), ['a', 'y', 'b']);
  });

  test('公式に端末の曲が無い時は直近 15 分の再生だけを重ねる', () {
    final merged = mergeRecentTracks(
      local: [_t('n'), _t('old')],
      playedAtMs: {'n': _at(11, 50), 'old': _at(8)},
      remote: [_t('y'), _t('z')],
      nowMs: _at(12),
    );
    expect(_ids(merged), ['n', 'y', 'z']);
  });

  test('時刻の無い旧データ（0）は未反映分として扱わない', () {
    final merged = mergeRecentTracks(
      local: [_t('legacy'), _t('a')],
      playedAtMs: {'a': _at(10)},
      remote: [_t('y'), _t('a')],
      nowMs: _at(12),
    );
    expect(_ids(merged), ['y', 'a']);
  });

  test('履歴記録オフで公式に載らない再生は、反映済みの曲より新しければ先頭に積まれる', () {
    final merged = mergeRecentTracks(
      local: [_t('off2'), _t('off1'), _t('a')],
      playedAtMs: {'off2': _at(11), 'off1': _at(10, 30), 'a': _at(9)},
      remote: [_t('a'), _t('r')],
      nowMs: _at(13),
    );
    expect(_ids(merged), ['off2', 'off1', 'a', 'r']);
  });

  test('重複は先に出た方を残し、最大件数で打ち切る', () {
    final merged = mergeRecentTracks(
      local: [_t('a')],
      playedAtMs: {'a': _at(11, 59)},
      remote: [for (var i = 0; i < 60; i++) _t(i == 3 ? 'a' : 'r$i')],
      nowMs: _at(12),
      limit: 50,
    );
    expect(merged, hasLength(50));
    expect(merged.first.videoId, 'a');
    expect(_ids(merged).where((id) => id == 'a'), hasLength(1));
  });
}
