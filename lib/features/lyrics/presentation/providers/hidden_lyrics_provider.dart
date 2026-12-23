import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../ytm/domain/ytm_models.dart';
import '../../data/cache/hidden_lyrics_store.dart';
import '../../domain/hidden_lyrics_models.dart';
import '../../domain/lyrics_models.dart';

/// Reactive UI state for locally hidden lyrics entries.
class HiddenLyricsState {
  const HiddenLyricsState({this.entries = const [], this.isLoaded = false});

  final List<HiddenLyricsEntry> entries;
  final bool isLoaded;

  int get count => entries.length;

  HiddenLyricsState copyWith({
    List<HiddenLyricsEntry>? entries,
    bool? isLoaded,
  }) {
    return HiddenLyricsState(
      entries: entries ?? this.entries,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }
}

final hiddenLyricsStoreProvider = Provider<HiddenLyricsStore>((ref) {
  return HiddenLyricsStore();
});

class HiddenLyricsNotifier extends Notifier<HiddenLyricsState> {
  @override
  HiddenLyricsState build() {
    unawaited(_loadInitial());
    return const HiddenLyricsState();
  }

  HiddenLyricsStore get _store => ref.read(hiddenLyricsStoreProvider);

  Future<void> _loadInitial() async {
    final entries = await _store.loadAll();
    if (!ref.mounted) return;
    state = state.copyWith(entries: entries, isLoaded: true);
  }

  /// Ensures the store has been loaded and state is synchronized.
  Future<List<HiddenLyricsEntry>> ensureLoaded() async {
    final entries = await _store.loadAll();
    if (ref.mounted) {
      state = state.copyWith(entries: entries, isLoaded: true);
    }
    return entries;
  }

  /// Records a downvoted Unison submission as hidden for [track].
  Future<HiddenLyricsEntry?> hideUnisonSubmission({
    required YtmTrack track,
    required int lyricsId,
    String? submitterDisplayName,
    DateTime? now,
  }) async {
    if (lyricsId <= 0) return null;
    final trackKey = hiddenLyricsTrackKey(
      track.videoId,
      artist: track.artist,
      title: track.title,
    );
    if (trackKey.isEmpty) return null;
    final entry = HiddenLyricsEntry(
      kind: HiddenLyricsKind.unisonSubmission,
      videoId: trackKey,
      provider: LyricsProviderType.unison,
      unisonLyricsId: lyricsId,
      trackTitle: track.title.trim(),
      trackArtist: track.artist.trim(),
      submitterDisplayName: submitterDisplayName?.trim(),
      hiddenAt: (now ?? DateTime.now()).toUtc(),
    );
    final res = await _store.add(entry);
    if (ref.mounted) {
      state = state.copyWith(entries: res.entries, isLoaded: true);
    }
    return entry;
  }

  /// Records a non-Unison lyrics document as hidden for [track].
  Future<HiddenLyricsEntry?> hideProviderDocument({
    required YtmTrack track,
    required LyricsDocument document,
    DateTime? now,
  }) async {
    if (document.source == LyricsProviderType.unison ||
        document.source == LyricsProviderType.sample ||
        document.syncLevel == LyricsSyncLevel.none ||
        document.lines.isEmpty) {
      return null;
    }
    final trackKey = hiddenLyricsTrackKey(
      document.videoId.isNotEmpty ? document.videoId : track.videoId,
      artist: document.artist.isNotEmpty ? document.artist : track.artist,
      title: document.title.isNotEmpty ? document.title : track.title,
    );
    if (trackKey.isEmpty) return null;
    final hash = computeLyricsContentHash(document);
    final entry = HiddenLyricsEntry(
      kind: HiddenLyricsKind.providerContent,
      videoId: trackKey,
      provider: document.source,
      contentHash: hash,
      trackTitle: track.title.trim().isNotEmpty
          ? track.title.trim()
          : document.title.trim(),
      trackArtist: track.artist.trim().isNotEmpty
          ? track.artist.trim()
          : document.artist.trim(),
      hiddenAt: (now ?? DateTime.now()).toUtc(),
    );
    final res = await _store.add(entry);
    if (ref.mounted) {
      state = state.copyWith(entries: res.entries, isLoaded: true);
    }
    return entry;
  }

  /// Removes [entry] from the hidden store if still present.
  Future<bool> unhide(HiddenLyricsEntry entry) async {
    final res = await _store.remove(entry);
    if (ref.mounted) {
      state = state.copyWith(entries: res.entries, isLoaded: true);
    }
    return res.removed;
  }

  /// Clears all hidden lyrics entries and returns affected track keys.
  Future<Set<String>> clearAll() async {
    final trackKeys = await _store.clearAll();
    if (ref.mounted) {
      state = state.copyWith(entries: const [], isLoaded: true);
    }
    return trackKeys;
  }
}

final hiddenLyricsProvider =
    NotifierProvider<HiddenLyricsNotifier, HiddenLyricsState>(
      HiddenLyricsNotifier.new,
    );
