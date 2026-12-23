import '../../../../core/app_message.dart';

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/dio_provider.dart';
import '../../data/unison/unison_community_service.dart';
import '../../data/unison/unison_identity_manager.dart';
import '../../data/unison/unison_identity_store.dart';
import '../../domain/lyrics_models.dart';

class UnisonVoteUiState {
  const UnisonVoteUiState({
    this.userVote,
    this.score,
    this.voteCount,
    this.isSubmitting = false,
    this.hasReported = false,
  });

  final int? userVote;
  final int? score;
  final int? voteCount;
  final bool isSubmitting;
  final bool hasReported;

  UnisonVoteUiState copyWith({
    int? userVote,
    bool clearUserVote = false,
    int? score,
    int? voteCount,
    bool? isSubmitting,
    bool? hasReported,
  }) {
    return UnisonVoteUiState(
      userVote: clearUserVote ? null : (userVote ?? this.userVote),
      score: score ?? this.score,
      voteCount: voteCount ?? this.voteCount,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      hasReported: hasReported ?? this.hasReported,
    );
  }
}

class UnisonRequestUiState {
  const UnisonRequestUiState({
    this.isSubmitting = false,
    this.status,
    this.requestCount,
  });

  final bool isSubmitting;
  final UnisonRequestStatus? status;
  final int? requestCount;

  bool get isRequested =>
      status == UnisonRequestStatus.created ||
      status == UnisonRequestStatus.alreadyRequested;

  UnisonRequestUiState copyWith({
    bool? isSubmitting,
    UnisonRequestStatus? status,
    int? requestCount,
  }) {
    return UnisonRequestUiState(
      isSubmitting: isSubmitting ?? this.isSubmitting,
      status: status ?? this.status,
      requestCount: requestCount ?? this.requestCount,
    );
  }
}

class UnisonCommunityState {
  const UnisonCommunityState({
    this.keyId,
    this.isKeyRegistered = false,
    this.isLoadingIdentity = false,
    this.votesByLyricsId = const {},
    this.requestsByVideoId = const {},
  });

  final String? keyId;
  final bool isKeyRegistered;
  final bool isLoadingIdentity;
  final Map<int, UnisonVoteUiState> votesByLyricsId;
  final Map<String, UnisonRequestUiState> requestsByVideoId;

  String? get shortKeyId {
    final id = keyId;
    if (id == null || id.isEmpty) return null;
    if (id.length <= 16) return id;
    return '${id.substring(0, 8)}…${id.substring(id.length - 8)}';
  }

  UnisonVoteUiState voteStateFor(
    int lyricsId, {
    LyricsAttribution? attribution,
  }) {
    final existing = votesByLyricsId[lyricsId];
    if (existing != null) return existing;
    return UnisonVoteUiState(
      userVote: attribution?.unisonUserVote,
      score: attribution?.unisonScore,
      voteCount: attribution?.unisonVoteCount,
    );
  }

  UnisonRequestUiState requestStateFor(String videoId) {
    return requestsByVideoId[videoId.trim()] ?? const UnisonRequestUiState();
  }

  UnisonCommunityState copyWith({
    String? keyId,
    bool? isKeyRegistered,
    bool? isLoadingIdentity,
    Map<int, UnisonVoteUiState>? votesByLyricsId,
    Map<String, UnisonRequestUiState>? requestsByVideoId,
  }) {
    return UnisonCommunityState(
      keyId: keyId ?? this.keyId,
      isKeyRegistered: isKeyRegistered ?? this.isKeyRegistered,
      isLoadingIdentity: isLoadingIdentity ?? this.isLoadingIdentity,
      votesByLyricsId: votesByLyricsId ?? this.votesByLyricsId,
      requestsByVideoId: requestsByVideoId ?? this.requestsByVideoId,
    );
  }
}

class UnisonCommunityNotifier extends Notifier<UnisonCommunityState> {
  final Set<int> _syncedSnapshotIds = <int>{};
  final Set<int> _inFlightSnapshotIds = <int>{};
  final Map<int, int> _voteMutationEpoch = <int, int>{};
  int _identityEpoch = 0;

  @override
  UnisonCommunityState build() {
    unawaited(_loadStoredIdentity());
    return const UnisonCommunityState();
  }

  UnisonIdentityManager get _identityManager =>
      ref.read(unisonIdentityManagerProvider);

  UnisonCommunityService get _service =>
      ref.read(unisonCommunityServiceProvider);

  Future<void> _loadStoredIdentity() async {
    final epoch = _identityEpoch;
    try {
      final keyId = await _identityManager.getStoredKeyId();
      final registered = await _identityManager.isKeyRegistered();
      if (!ref.mounted || epoch != _identityEpoch) return;
      state = state.copyWith(keyId: keyId, isKeyRegistered: registered);
    } catch (_) {}
  }

  /// 未生成なら鍵ペアを生成して読み込み、設定画面やエクスポートで利用可能にする。
  Future<String> ensureIdentityReady() async {
    if (state.keyId != null && state.keyId!.isNotEmpty) {
      return state.keyId!;
    }
    state = state.copyWith(isLoadingIdentity: true);
    try {
      final identity = await _identityManager.getOrCreateIdentity();
      final registered = await _identityManager.isKeyRegistered();
      if (ref.mounted) {
        state = state.copyWith(
          keyId: identity.keyId,
          isKeyRegistered: registered,
          isLoadingIdentity: false,
        );
      }
      return identity.keyId;
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(isLoadingIdentity: false);
      }
      rethrow;
    }
  }

  /// キャッシュ復元済み Unison 歌詞の最新投票状態をバックグラウンドで同期する。
  Future<void> syncVoteSnapshotIfNeeded(int lyricsId) async {
    if (_syncedSnapshotIds.contains(lyricsId) ||
        _inFlightSnapshotIds.contains(lyricsId)) {
      return;
    }
    _inFlightSnapshotIds.add(lyricsId);
    final epoch = _identityEpoch;
    final voteEpochAtStart = _voteMutationEpoch[lyricsId] ?? 0;
    try {
      final snapshot = await _service.fetchVoteSnapshot(lyricsId);
      if (!ref.mounted || epoch != _identityEpoch || snapshot == null) {
        return;
      }
      _syncedSnapshotIds.add(lyricsId);
      if ((_voteMutationEpoch[lyricsId] ?? 0) != voteEpochAtStart) {
        return;
      }
      final current =
          state.votesByLyricsId[lyricsId] ?? const UnisonVoteUiState();
      if (current.isSubmitting) return;
      final nextMap = Map<int, UnisonVoteUiState>.from(state.votesByLyricsId);
      nextMap[lyricsId] = current.copyWith(
        userVote: snapshot.userVote,
        clearUserVote: snapshot.userVote == null,
        score: snapshot.score,
        voteCount: snapshot.voteCount,
      );
      state = state.copyWith(votesByLyricsId: nextMap);
    } finally {
      _inFlightSnapshotIds.remove(lyricsId);
    }
  }

  /// 高評価 (`1`) または低評価 (`-1`) をトグル送信する。同じ方向を再押下すると取消。
  Future<UnisonVoteResponse> toggleVote({
    required int lyricsId,
    required int vote,
    LyricsAttribution? attribution,
  }) async {
    final initial = state.voteStateFor(lyricsId, attribution: attribution);
    if (initial.isSubmitting) {
      return const UnisonVoteResponse(
        success: false,
        message: AppMessage(AppMessageKind.unisonSending),
      );
    }

    final epoch = _identityEpoch;
    _voteMutationEpoch[lyricsId] = (_voteMutationEpoch[lyricsId] ?? 0) + 1;
    final isRemoving = initial.userVote == vote;
    final prevVote = initial.userVote ?? 0;
    final pendingMap = Map<int, UnisonVoteUiState>.from(state.votesByLyricsId);
    pendingMap[lyricsId] = initial.copyWith(isSubmitting: true);
    state = state.copyWith(votesByLyricsId: pendingMap);

    UnisonVoteResponse result;
    try {
      result = isRemoving
          ? await _service.removeVote(lyricsId: lyricsId)
          : await _service.castVote(lyricsId: lyricsId, vote: vote);
    } catch (_) {
      result = const UnisonVoteResponse(
        success: false,
        message: AppMessage(AppMessageKind.unisonVoteSendFailed),
      );
    }

    final keyId = await _identityManager.getStoredKeyId();
    final registered = await _identityManager.isKeyRegistered();
    if (!ref.mounted || epoch != _identityEpoch) return result;

    // 並行実行された報告等の更新（hasReported など）を消さないよう最新状態を読み直す
    final latest = state.voteStateFor(lyricsId, attribution: attribution);
    final updatedMap = Map<int, UnisonVoteUiState>.from(state.votesByLyricsId);
    if (result.success) {
      final nextVote = isRemoving ? 0 : vote;
      final scoreDelta = result.counted ? (nextVote - prevVote) : 0;
      final countDelta = isRemoving
          ? (prevVote != 0 ? -1 : 0)
          : (prevVote == 0 && result.counted ? 1 : 0);

      updatedMap[lyricsId] = latest.copyWith(
        userVote: isRemoving ? null : vote,
        clearUserVote: isRemoving,
        score: latest.score != null ? latest.score! + scoreDelta : null,
        voteCount: latest.voteCount != null
            ? (latest.voteCount! + countDelta).clamp(0, 1 << 30)
            : null,
        isSubmitting: false,
      );
      _syncedSnapshotIds.add(lyricsId);
    } else {
      updatedMap[lyricsId] = latest.copyWith(isSubmitting: false);
    }

    state = state.copyWith(
      keyId: keyId ?? state.keyId,
      isKeyRegistered: registered,
      votesByLyricsId: updatedMap,
    );
    return result;
  }

  /// Cancels an active downvote on [lyricsId] (used by Undo after downvote).
  ///
  /// Returns `null` if the submission is not currently recorded as downvoted
  /// or if a vote request is already in flight.
  Future<UnisonVoteResponse?> cancelDownvoteIfActive({
    required int lyricsId,
    LyricsAttribution? attribution,
  }) async {
    final current = state.voteStateFor(lyricsId, attribution: attribution);
    if (current.isSubmitting || current.userVote != -1) {
      return null;
    }
    return toggleVote(lyricsId: lyricsId, vote: -1, attribution: attribution);
  }

  /// BetterLyrics (Unison) へ歌詞をリクエストする。
  Future<UnisonLyricsRequestResponse> requestLyrics({
    required String videoId,
    required String song,
    required String artist,
    String? thumbnailUrl,
  }) async {
    final trimmedId = videoId.trim();
    final initial = state.requestStateFor(trimmedId);
    if (initial.isSubmitting) {
      return const UnisonLyricsRequestResponse(
        success: false,
        message: AppMessage(AppMessageKind.unisonRequestSending),
      );
    }

    final epoch = _identityEpoch;
    final pendingMap = Map<String, UnisonRequestUiState>.from(
      state.requestsByVideoId,
    );
    pendingMap[trimmedId] = initial.copyWith(isSubmitting: true);
    state = state.copyWith(requestsByVideoId: pendingMap);

    UnisonLyricsRequestResponse result;
    try {
      result = await _service.requestLyrics(
        videoId: trimmedId,
        song: song,
        artist: artist,
        thumbnailUrl: thumbnailUrl,
      );
    } catch (_) {
      result = const UnisonLyricsRequestResponse(
        success: false,
        message: AppMessage(AppMessageKind.unisonRequestSendFailed),
      );
    }

    final keyId = await _identityManager.getStoredKeyId();
    final registered = await _identityManager.isKeyRegistered();
    if (!ref.mounted || epoch != _identityEpoch) return result;

    final latest = state.requestStateFor(trimmedId);
    final updatedMap = Map<String, UnisonRequestUiState>.from(
      state.requestsByVideoId,
    );
    updatedMap[trimmedId] = result.success
        ? latest.copyWith(
            isSubmitting: false,
            status: result.status ?? UnisonRequestStatus.created,
            requestCount: result.requestCount ?? latest.requestCount,
          )
        : latest.copyWith(isSubmitting: false);

    state = state.copyWith(
      keyId: keyId ?? state.keyId,
      isKeyRegistered: registered,
      requestsByVideoId: updatedMap,
    );
    return result;
  }

  /// Unison 歌詞の問題を報告する。
  Future<UnisonReportResponse> reportLyrics({
    required int lyricsId,
    required UnisonReportReason reason,
    String? details,
    LyricsAttribution? attribution,
  }) async {
    final epoch = _identityEpoch;
    UnisonReportResponse result;
    try {
      result = await _service.reportLyrics(
        lyricsId: lyricsId,
        reason: reason,
        details: details,
      );
    } catch (_) {
      result = const UnisonReportResponse(
        success: false,
        message: AppMessage(AppMessageKind.unisonReportSendFailed),
      );
    }
    final keyId = await _identityManager.getStoredKeyId();
    final registered = await _identityManager.isKeyRegistered();
    if (!ref.mounted || epoch != _identityEpoch) return result;

    // 並行実行中の投票状態（isSubmitting / userVote / score）を巻き戻さないよう最新状態を読み直す
    final latest = state.voteStateFor(lyricsId, attribution: attribution);
    final updatedMap = Map<int, UnisonVoteUiState>.from(state.votesByLyricsId);
    if (result.success || result.statusCode == 409) {
      updatedMap[lyricsId] = latest.copyWith(hasReported: true);
    }
    state = state.copyWith(
      keyId: keyId ?? state.keyId,
      isKeyRegistered: registered,
      votesByLyricsId: updatedMap,
    );
    return result;
  }

  /// BetterLyrics 拡張互換の Identity JSON をエクスポートする。
  Future<String> exportIdentityJson() async {
    await ensureIdentityReady();
    return _identityManager.exportIdentityJson();
  }

  /// BetterLyrics 拡張互換の Identity JSON をインポートし、セッション状態を初期化する。
  Future<String> importIdentityJson(String rawJson) async {
    final imported = await _identityManager.importIdentityJson(rawJson);
    _identityEpoch++;
    _syncedSnapshotIds.clear();
    _inFlightSnapshotIds.clear();
    _voteMutationEpoch.clear();
    if (ref.mounted) {
      state = UnisonCommunityState(
        keyId: imported.keyId,
        isKeyRegistered: false,
        isLoadingIdentity: false,
      );
    }
    return imported.keyId;
  }
}

final unisonIdentityStoreProvider = Provider<UnisonIdentityStore>((ref) {
  return createDefaultUnisonIdentityStore();
});

final unisonIdentityManagerProvider = Provider<UnisonIdentityManager>((ref) {
  return UnisonIdentityManager(store: ref.watch(unisonIdentityStoreProvider));
});

final unisonCommunityServiceProvider = Provider<UnisonCommunityService>((ref) {
  return UnisonCommunityService(
    dio: ref.watch(dioProvider),
    identityManager: ref.watch(unisonIdentityManagerProvider),
  );
});

final unisonCommunityProvider =
    NotifierProvider<UnisonCommunityNotifier, UnisonCommunityState>(
      UnisonCommunityNotifier.new,
    );
