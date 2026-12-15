import 'package:dio/dio.dart';

import 'lyrics_models.dart';

/// 各歌詞ソース（Unison / LRCLIB / YouTube Music 等）の共通インターフェース。
///
/// 取得結果の約束:
/// - 歌詞が無い（未収録・照合で不採用など）: `null` を返す。
/// - 相手が断った・落ちている・休止中: [LyricsProviderTemporarilyUnavailable] を投げる。
/// - キャンセル（曲送り）: Dio のキャンセル例外をそのまま投げる。
abstract interface class LyricsProvider {
  LyricsProviderType get type;

  String get displayName;

  /// 指定された楽曲クエリから歌詞ドキュメントを取得する。見つからない場合は null。
  Future<LyricsDocument?> fetchLyrics(
    LyricsQuery query, {
    CancelToken? cancelToken,
  });
}

/// プロバイダが一時的に使えない（429 / 403 / 5xx / 通信失敗 / タイムアウト / 休止中）。
///
/// 「歌詞が無い」とは区別する。リポジトリはこれを受けると次のプロバイダへ進み、
/// 最終的に歌詞が無ければ、その結果を長く覚えない。
class LyricsProviderTemporarilyUnavailable implements Exception {
  const LyricsProviderTemporarilyUnavailable(this.provider, [this.reason]);

  final LyricsProviderType provider;
  final String? reason;

  @override
  String toString() =>
      'LyricsProviderTemporarilyUnavailable(${provider.name}${reason == null ? '' : ': $reason'})';
}
