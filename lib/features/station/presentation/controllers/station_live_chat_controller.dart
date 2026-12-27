import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/app_message.dart';
import '../../../../core/diagnostics/device_log.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../../domain/station_live_chat_models.dart';

/// Clock used to stamp and age broadcast details. Overridden in tests.
final stationClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Read-only live chat loading and polling status.
enum StationLiveChatStatus { idle, loading, ready, unavailable, error }

/// Immutable state for the active station's read-only live chat sheet.
class StationLiveChatState {
  const StationLiveChatState({
    this.videoId,
    this.status = StationLiveChatStatus.idle,
    this.messages = const <StationLiveChatMessage>[],
    this.isActive = false,
    this.errorMessage,
    this.streamDetails,
  });

  final String? videoId;
  final StationLiveChatStatus status;
  final List<StationLiveChatMessage> messages;
  final bool isActive;
  final AppMessage? errorMessage;

  /// Broadcast details of [videoId], kept across polling, pauses and retries.
  final StationStreamDetails? streamDetails;

  StationLiveChatMessage? get latestMessage =>
      messages.isEmpty ? null : messages.last;

  StationLiveChatState copyWith({
    String? videoId,
    bool clearVideoId = false,
    StationLiveChatStatus? status,
    List<StationLiveChatMessage>? messages,
    bool? isActive,
    AppMessage? errorMessage,
    bool clearError = false,
    StationStreamDetails? streamDetails,
  }) {
    return StationLiveChatState(
      videoId: clearVideoId ? null : (videoId ?? this.videoId),
      status: status ?? this.status,
      messages: messages ?? this.messages,
      isActive: isActive ?? this.isActive,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      streamDetails: streamDetails ?? this.streamDetails,
    );
  }
}

/// Manages read-only live chat fetching and polling for the station comments
/// sheet. Polling only runs while active and foregrounded.
class StationLiveChatController extends Notifier<StationLiveChatState> {
  static const int maxRetainedMessages = 200;
  static const int _maxConsecutivePollErrors = 3;

  int _generation = 0;
  Timer? _pollTimer;
  CancelToken? _activeCancelToken;
  String? _nextContinuation;
  bool _appResumed = true;
  int _consecutivePollErrors = 0;

  @override
  StationLiveChatState build() {
    ref.onDispose(() {
      _generation++;
      _pollTimer?.cancel();
      _pollTimer = null;
      _activeCancelToken?.cancel('disposed');
      _activeCancelToken = null;
    });
    return const StationLiveChatState();
  }

  /// Starts or resumes live chat polling for [videoId].
  Future<void> activate(String videoId) async {
    if (!ref.mounted) return;
    final trimmed = videoId.trim();
    if (trimmed.isEmpty) {
      deactivate();
      return;
    }

    final sameVideo = state.videoId == trimmed;
    if (sameVideo &&
        state.isActive &&
        (state.status == StationLiveChatStatus.loading ||
            state.status == StationLiveChatStatus.ready)) {
      if (_appResumed &&
          state.status == StationLiveChatStatus.ready &&
          _pollTimer == null &&
          _nextContinuation != null) {
        _scheduleNextPoll(
          generation: _generation,
          videoId: trimmed,
          delayMs: StationLiveChatPage.defaultPollIntervalMs,
        );
      }
      return;
    }

    final gen = ++_generation;
    _pollTimer?.cancel();
    _pollTimer = null;
    _activeCancelToken?.cancel('superseded');
    _activeCancelToken = null;
    _consecutivePollErrors = 0;

    final api = ref.read(ytmLiveChatApiProvider);
    if (api == null) {
      _nextContinuation = null;
      state = StationLiveChatState(
        videoId: trimmed,
        status: StationLiveChatStatus.unavailable,
        messages: const <StationLiveChatMessage>[],
        isActive: true,
      );
      return;
    }

    final keepMessages = sameVideo
        ? state.messages
        : const <StationLiveChatMessage>[];
    if (!sameVideo) {
      _nextContinuation = null;
    }

    state = StationLiveChatState(
      videoId: trimmed,
      status: keepMessages.isEmpty
          ? StationLiveChatStatus.loading
          : StationLiveChatStatus.ready,
      messages: keepMessages,
      isActive: true,
      streamDetails: sameVideo ? state.streamDetails : null,
    );

    if (!_appResumed) return;

    final token = CancelToken();
    _activeCancelToken = token;
    try {
      final page = (sameVideo && _nextContinuation != null)
          ? await api.fetchLiveChatContinuation(
              _nextContinuation!,
              cancelToken: token,
            )
          : await api.fetchInitialLiveChat(trimmed, cancelToken: token);
      if (!ref.mounted || gen != _generation || !state.isActive) return;
      _applyPage(page, generation: gen, videoId: trimmed);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (!ref.mounted || gen != _generation || !state.isActive) return;
      DeviceLog.write(
        'station-chat',
        'initial fetch failed kind=${e.runtimeType}',
      );
      _handleFetchError(generation: gen, videoId: trimmed);
    } catch (e) {
      if (!ref.mounted || gen != _generation || !state.isActive) return;
      DeviceLog.write(
        'station-chat',
        'initial fetch failed kind=${e.runtimeType}',
      );
      _handleFetchError(generation: gen, videoId: trimmed);
    }
  }

  /// Stops polling and cancels in-flight requests without clearing cached
  /// messages for the current station.
  void deactivate() {
    if (!ref.mounted) return;
    _generation++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _activeCancelToken?.cancel('deactivated');
    _activeCancelToken = null;
    if (state.isActive) {
      state = state.copyWith(isActive: false);
    }
  }

  /// Retries loading live chat for the current station.
  Future<void> retry() async {
    if (!ref.mounted) return;
    final id = state.videoId;
    if (id == null || id.isEmpty) return;
    _nextContinuation = null;
    state = state.copyWith(
      status: StationLiveChatStatus.idle,
      isActive: false,
      clearError: true,
    );
    await activate(id);
  }

  /// Pauses polling while the app is backgrounded and resumes if still active.
  void setAppResumed(bool resumed) {
    if (!ref.mounted || _appResumed == resumed) return;
    _appResumed = resumed;
    if (!resumed) {
      _pollTimer?.cancel();
      _pollTimer = null;
      _activeCancelToken?.cancel('backgrounded');
      _activeCancelToken = null;
      return;
    }
    if (state.isActive && state.videoId != null) {
      final id = state.videoId!;
      if (state.status == StationLiveChatStatus.ready &&
          _nextContinuation != null) {
        _scheduleNextPoll(
          generation: _generation,
          videoId: id,
          delayMs: StationLiveChatPage.minPollIntervalMs,
        );
      } else if (state.status == StationLiveChatStatus.loading ||
          state.status == StationLiveChatStatus.error) {
        unawaited(activate(id));
      }
    }
  }

  void _applyPage(
    StationLiveChatPage page, {
    required int generation,
    required String videoId,
  }) {
    if (!ref.mounted || generation != _generation || !state.isActive) return;
    final details = page.streamDetails?.fetchedNow(
      ref.read(stationClockProvider)(),
    );
    if (details != null) {
      ref
          .read(stationDescriptionControllerProvider.notifier)
          .seed(videoId, details);
    }
    if (page.unavailable) {
      _nextContinuation = null;
      _pollTimer?.cancel();
      _pollTimer = null;
      DeviceLog.write('station-chat', 'status=unavailable');
      state = state.copyWith(
        videoId: videoId,
        status: StationLiveChatStatus.unavailable,
        messages: const <StationLiveChatMessage>[],
        clearError: true,
        streamDetails: details,
      );
      return;
    }

    _consecutivePollErrors = 0;
    _nextContinuation = page.nextContinuation;
    final merged = _mergeMessages(state.messages, page.messages);
    DeviceLog.write(
      'station-chat',
      'status=ready added=${page.messages.length} total=${merged.length} '
          'pollMs=${page.pollIntervalMs}',
    );
    state = state.copyWith(
      videoId: videoId,
      status: StationLiveChatStatus.ready,
      messages: merged,
      clearError: true,
      streamDetails: details,
    );

    if (_appResumed && _nextContinuation != null) {
      _scheduleNextPoll(
        generation: generation,
        videoId: videoId,
        delayMs: page.pollIntervalMs,
      );
    }
  }

  void _scheduleNextPoll({
    required int generation,
    required String videoId,
    required int delayMs,
  }) {
    _pollTimer?.cancel();
    final clamped = delayMs.clamp(
      StationLiveChatPage.minPollIntervalMs,
      StationLiveChatPage.maxPollIntervalMs,
    );
    _pollTimer = Timer(Duration(milliseconds: clamped), () {
      unawaited(_pollOnce(generation: generation, videoId: videoId));
    });
  }

  Future<void> _pollOnce({
    required int generation,
    required String videoId,
  }) async {
    _pollTimer = null;
    if (!ref.mounted ||
        generation != _generation ||
        !state.isActive ||
        !_appResumed) {
      return;
    }
    final continuation = _nextContinuation;
    final api = ref.read(ytmLiveChatApiProvider);
    if (continuation == null || api == null) return;

    final token = CancelToken();
    _activeCancelToken = token;
    try {
      final page = await api.fetchLiveChatContinuation(
        continuation,
        cancelToken: token,
      );
      if (!ref.mounted || generation != _generation || !state.isActive) return;
      _applyPage(page, generation: generation, videoId: videoId);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (!ref.mounted || generation != _generation || !state.isActive) return;
      DeviceLog.write('station-chat', 'poll failed kind=${e.runtimeType}');
      _handleFetchError(generation: generation, videoId: videoId);
    } catch (e) {
      if (!ref.mounted || generation != _generation || !state.isActive) return;
      DeviceLog.write('station-chat', 'poll failed kind=${e.runtimeType}');
      _handleFetchError(generation: generation, videoId: videoId);
    }
  }

  void _handleFetchError({required int generation, required String videoId}) {
    if (!ref.mounted || generation != _generation || !state.isActive) return;
    if (state.messages.isEmpty) {
      state = state.copyWith(
        videoId: videoId,
        status: StationLiveChatStatus.error,
        errorMessage: const AppMessage(AppMessageKind.networkError),
      );
      return;
    }
    _consecutivePollErrors++;
    if (_consecutivePollErrors <= _maxConsecutivePollErrors &&
        _appResumed &&
        _nextContinuation != null) {
      final backoffMs =
          StationLiveChatPage.defaultPollIntervalMs * _consecutivePollErrors;
      _scheduleNextPoll(
        generation: generation,
        videoId: videoId,
        delayMs: backoffMs,
      );
    }
  }

  static List<StationLiveChatMessage> _mergeMessages(
    List<StationLiveChatMessage> existing,
    List<StationLiveChatMessage> incoming,
  ) {
    if (incoming.isEmpty) return existing;
    final seen = <String>{for (final m in existing) m.id};
    final combined = List<StationLiveChatMessage>.from(existing);
    for (final msg in incoming) {
      if (seen.add(msg.id)) {
        combined.add(msg);
      }
    }
    if (combined.length > maxRetainedMessages) {
      return List<StationLiveChatMessage>.unmodifiable(
        combined.sublist(combined.length - maxRetainedMessages),
      );
    }
    return List<StationLiveChatMessage>.unmodifiable(combined);
  }
}

final stationLiveChatControllerProvider =
    NotifierProvider<StationLiveChatController, StationLiveChatState>(
      StationLiveChatController.new,
    );

/// Loading status for the active station's plain-text stream description panel.
enum StationDescriptionStatus { idle, loading, ready, empty, error }

/// Immutable state for the station stream description panel.
class StationDescriptionState {
  const StationDescriptionState({
    this.videoId,
    this.status = StationDescriptionStatus.idle,
    this.details,
    this.errorMessage,
  });

  final String? videoId;
  final StationDescriptionStatus status;
  final StationStreamDetails? details;
  final AppMessage? errorMessage;

  String? get description => _normalizeDescription(details?.description);
}

String? _normalizeDescription(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// Manages session-cached broadcast details for the description panel.
///
/// Reuses details already extracted during initial live chat `next`
/// requests via [seed], and falls back to standalone `fetchStreamDetails`
/// when opening the description panel before chat resolution finishes.
class StationDescriptionController extends Notifier<StationDescriptionState> {
  static const int maxCachedEntries = 20;

  final Map<String, StationStreamDetails> _cache = {};
  int _generation = 0;
  CancelToken? _activeCancelToken;

  @override
  StationDescriptionState build() {
    ref.onDispose(() {
      _generation++;
      _activeCancelToken?.cancel('disposed');
      _activeCancelToken = null;
    });
    return const StationDescriptionState();
  }

  /// Stores details already obtained from a signed-out `next` response.
  void seed(String videoId, StationStreamDetails details) {
    if (!ref.mounted) return;
    final trimmed = videoId.trim();
    if (trimmed.isEmpty) return;
    _putCache(trimmed, details);

    if (state.videoId == trimmed &&
        (state.status == StationDescriptionStatus.loading ||
            state.status == StationDescriptionStatus.idle)) {
      _generation++;
      _activeCancelToken?.cancel('seeded');
      _activeCancelToken = null;
      state = _loadedState(trimmed, details);
    }
  }

  /// Shows [videoId] from the session cache without ever sending a request.
  void showCached(String videoId) {
    if (_cache.containsKey(videoId.trim())) unawaited(load(videoId));
  }

  static StationDescriptionState _loadedState(
    String videoId,
    StationStreamDetails details,
  ) => StationDescriptionState(
    videoId: videoId,
    status: _normalizeDescription(details.description) != null
        ? StationDescriptionStatus.ready
        : StationDescriptionStatus.empty,
    details: details,
  );

  /// Loads the stream description for [videoId], reusing the in-memory cache
  /// unless [forceRefresh] is true.
  Future<void> load(String videoId, {bool forceRefresh = false}) async {
    if (!ref.mounted) return;
    final trimmed = videoId.trim();
    if (trimmed.isEmpty) {
      clear();
      return;
    }

    if (!forceRefresh && _cache.containsKey(trimmed)) {
      _generation++;
      _activeCancelToken?.cancel('cache_hit');
      _activeCancelToken = null;
      final cached = _cache[trimmed]!;
      _putCache(trimmed, cached);
      state = _loadedState(trimmed, cached);
      return;
    }

    if (!forceRefresh &&
        state.videoId == trimmed &&
        state.status == StationDescriptionStatus.loading) {
      return;
    }

    final gen = ++_generation;
    _activeCancelToken?.cancel('superseded');
    _activeCancelToken = null;

    final api = ref.read(ytmLiveChatApiProvider);
    if (api == null) {
      state = StationDescriptionState(
        videoId: trimmed,
        status: StationDescriptionStatus.empty,
      );
      return;
    }

    state = StationDescriptionState(
      videoId: trimmed,
      status: StationDescriptionStatus.loading,
    );

    final token = CancelToken();
    _activeCancelToken = token;
    try {
      final raw = await api.fetchStreamDetails(trimmed, cancelToken: token);
      if (!ref.mounted || gen != _generation) return;
      final details = (raw ?? const StationStreamDetails()).fetchedNow(
        ref.read(stationClockProvider)(),
      );
      _putCache(trimmed, details);
      state = _loadedState(trimmed, details);
      DeviceLog.write('station-description', 'status=${state.status.name}');
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) return;
      if (!ref.mounted || gen != _generation) return;
      DeviceLog.write(
        'station-description',
        'fetch failed kind=${e.runtimeType}',
      );
      state = StationDescriptionState(
        videoId: trimmed,
        status: StationDescriptionStatus.error,
        errorMessage: const AppMessage(AppMessageKind.networkError),
      );
    } catch (e) {
      if (!ref.mounted || gen != _generation) return;
      DeviceLog.write(
        'station-description',
        'fetch failed kind=${e.runtimeType}',
      );
      state = StationDescriptionState(
        videoId: trimmed,
        status: StationDescriptionStatus.error,
        errorMessage: const AppMessage(AppMessageKind.networkError),
      );
    }
  }

  /// Retries fetching the description for the current station.
  Future<void> retry() async {
    if (!ref.mounted) return;
    final id = state.videoId;
    if (id == null || id.isEmpty) return;
    await load(id, forceRefresh: true);
  }

  /// Cancels any in-flight description request and resets visible state while
  /// keeping the session cache intact.
  void clear() {
    if (!ref.mounted) return;
    _generation++;
    _activeCancelToken?.cancel('cleared');
    _activeCancelToken = null;
    if (state.status != StationDescriptionStatus.idle ||
        state.videoId != null) {
      state = const StationDescriptionState();
    }
  }

  void _putCache(String videoId, StationStreamDetails details) {
    _cache.remove(videoId);
    _cache[videoId] = details;
    while (_cache.length > maxCachedEntries) {
      _cache.remove(_cache.keys.first);
    }
  }
}

final stationDescriptionControllerProvider =
    NotifierProvider<StationDescriptionController, StationDescriptionState>(
      StationDescriptionController.new,
    );
