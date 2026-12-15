import 'package:dio/dio.dart';

import '../domain/ytm_models.dart';

/// プレイリストの公開設定。
enum YtmPlaylistPrivacy {
  private('PRIVATE', '非公開'),
  unlisted('UNLISTED', '限定公開'),
  public('PUBLIC', '公開');

  const YtmPlaylistPrivacy(this.apiValue, this.label);

  final String apiValue;
  final String label;

  static YtmPlaylistPrivacy? fromApi(String? value) {
    for (final p in values) {
      if (p.apiValue == value) return p;
    }
    return null;
  }
}

/// 「プレイリストに追加」の候補（自分のプレイリスト）。
class YtmPlaylistOption {
  const YtmPlaylistOption({required this.playlistId, required this.title});

  /// `VL` を付けない ID。
  final String playlistId;
  final String title;
}

/// プレイリストのおすすめの曲と、別のおすすめへ入れ替える続き。
class YtmPlaylistSuggestions {
  const YtmPlaylistSuggestions({required this.tracks, this.reloadToken});

  final List<YtmTrack> tracks;
  final String? reloadToken;
}

/// プレイリストの操作に失敗した（公式が成功を返さなかった）。
class YtmPlaylistException implements Exception {
  const YtmPlaylistException(this.operation);

  final String operation;

  @override
  String toString() => 'YtmPlaylistException($operation)';
}

/// YouTube Music に保存されるプレイリストの作成・編集（ログイン時のみ）。
abstract interface class YtmPlaylistApi {
  /// [videoId] を追加できる自分のプレイリスト。公式の応答には、曲がすでに
  /// 入っているかの情報は無い。
  Future<List<YtmPlaylistOption>> fetchAddToPlaylistOptions(
    String videoId, {
    CancelToken? cancelToken,
  });

  /// 作成して `VL` の無い playlistId を返す。
  Future<String> createPlaylist({
    required String title,
    String description = '',
    YtmPlaylistPrivacy privacy = YtmPlaylistPrivacy.private,
    List<String> videoIds = const [],
    CancelToken? cancelToken,
  });

  /// [allowDuplicate] は、すでに入っている曲を承知で追加する時に true。
  /// 追加した行の setVideoId を返す（応答に無ければ null）。
  Future<String?> addToPlaylist(
    String playlistId,
    String videoId, {
    bool allowDuplicate = false,
    CancelToken? cancelToken,
  });

  Future<void> removeFromPlaylist(
    String playlistId, {
    required String videoId,
    required String setVideoId,
    CancelToken? cancelToken,
  });

  /// [setVideoId] の行を [beforeSetVideoId] の行の前へ移す（null なら最後尾）。
  Future<void> movePlaylistItem(
    String playlistId, {
    required String setVideoId,
    String? beforeSetVideoId,
    CancelToken? cancelToken,
  });

  Future<void> editPlaylistDetails(
    String playlistId, {
    String? title,
    String? description,
    YtmPlaylistPrivacy? privacy,
    CancelToken? cancelToken,
  });

  Future<void> deletePlaylist(String playlistId, {CancelToken? cancelToken});

  /// アルバム・プレイリストを YouTube Music のライブラリに保存（[saved] が
  /// true）・削除する。[playlistId] はプレイリストなら `VL` を外した ID、
  /// アルバムなら `OLAK5uy_…`。
  Future<void> setCollectionSavedToLibrary(
    String playlistId, {
    required bool saved,
    CancelToken? cancelToken,
  });

  /// 自分のプレイリストへのおすすめの曲（[reloadToken] で別のおすすめへ）。
  Future<YtmPlaylistSuggestions> fetchPlaylistSuggestions(
    String playlistId, {
    String? reloadToken,
    CancelToken? cancelToken,
  });
}

/// `VL` を外した playlistId（編集・削除の API はこちらを受け取る）。
String bareYtmPlaylistId(String id) =>
    id.startsWith('VL') ? id.substring(2) : id;

/// 画面へ移動する時の browseId（`VL` 付き）。
String ytmPlaylistBrowseId(String id) => id.startsWith('VL') ? id : 'VL$id';
