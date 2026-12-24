import '../../../../l10n/app_l10n.dart';
import '../../../../l10n/app_message_l10n.dart';

import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_motion.dart';
import '../../data/parsers/lyrics_parser_dispatcher.dart';
import '../../data/providers/lyrics_repository.dart';
import '../../data/sample/sample_lyrics_data.dart';
import '../../domain/lyrics_models.dart';
import '../../domain/lyrics_time_utils.dart';
import '../audio/local_audio_player.dart';
import '../audio/local_demo_loader.dart';
import '../providers/lyrics_providers.dart';
import '../widgets/ambient_background.dart';
import '../widgets/lyrics_view.dart';

/// プレイグラウンド画面上で再生可能なトラック表現（ローカル実曲またはサンプルデモ）。
class _PlaygroundTrack {
  const _PlaygroundTrack({
    required this.id,
    required this.chipLabel,
    required this.query,
    required this.durationMs,
    required this.palette,
    required this.document,
    this.audioUrl,
    this.fallbackAudioUrl,
    this.isLocalRealAudio = false,
  });

  final String id;
  final String chipLabel;
  final LyricsQuery query;
  final int durationMs;
  final List<Color> palette;
  final LyricsDocument document;
  final String? audioUrl;
  final String? fallbackAudioUrl;
  final bool isLocalRealAudio;

  _PlaygroundTrack copyWith({LyricsQuery? query, LyricsDocument? document}) {
    return _PlaygroundTrack(
      id: id,
      chipLabel: chipLabel,
      query: query ?? this.query,
      durationMs: durationMs,
      palette: palette,
      document: document ?? this.document,
      audioUrl: audioUrl,
      fallbackAudioUrl: fallbackAudioUrl,
      isLocalRealAudio: isLocalRealAudio,
    );
  }
}

/// `chengggit` Dynamic Background + Better Lyrics 3.0.2 準拠の没入型同期歌詞プレイヤー画面。
class LyricsPlaygroundScreen extends ConsumerStatefulWidget {
  const LyricsPlaygroundScreen({super.key});

  @override
  ConsumerState<LyricsPlaygroundScreen> createState() =>
      _LyricsPlaygroundScreenState();
}

class _LyricsPlaygroundScreenState extends ConsumerState<LyricsPlaygroundScreen>
    with SingleTickerProviderStateMixin {
  static const LyricsParserDispatcher _parserDispatcher =
      LyricsParserDispatcher();

  late final Ticker _playbackTicker;
  late final LocalAudioPlayer _localAudioPlayer;
  final ValueNotifier<int> _positionMsNotifier = ValueNotifier<int>(0);

  late final List<_PlaygroundTrack> _sampleTracks;
  _PlaygroundTrack? _bundledLocalTrack;
  _PlaygroundTrack? _pickedLocalTrack;
  String? _activePickedAudioObjectUrl;
  final Map<String, ImageProvider> _artworkProvidersByTrackId = {};

  late _PlaygroundTrack _activeTrack;
  LyricsDocument? _liveDocument;
  LyricsFetchOutcome? _liveOutcome;
  bool _isFetchingLive = false;
  bool _isAudioLoading = false;
  String? _liveFetchError;
  String? _audioNotice;

  bool _isPlaying = true;
  bool _isLooping = true;
  bool _showOffsetControls = false;
  double _volume = 0.85;
  double _lastNonZeroVolume = 0.85;
  int _durationMs = 32000;
  Duration? _lastTickElapsed;

  @override
  void initState() {
    super.initState();
    _sampleTracks = SampleLyricsData.tracks
        .map(
          (t) => _PlaygroundTrack(
            id: t.id,
            chipLabel: t.label,
            query: t.query,
            durationMs: t.durationMs,
            palette: t.palette,
            document: t.buildDocument(_parserDispatcher),
          ),
        )
        .toList(growable: false);

    _activeTrack = _sampleTracks.first;
    _durationMs = _activeTrack.durationMs;

    _localAudioPlayer = createLocalAudioPlayer()
      ..setVolume(_volume)
      ..setLooping(_isLooping)
      ..onMetadataLoaded = (durMs) {
        if (!mounted || !_isAudioBacked || durMs <= 0) return;
        setState(() {
          _durationMs = durMs;
        });
      }
      ..onAudioMetadataExtracted = _handleExtractedAudioMetadata
      ..onPlaybackStateChanged = (playing) {
        if (!mounted || !_isAudioBacked) return;
        setState(() {
          _isPlaying = playing;
          if (playing) {
            _audioNotice = null;
          }
        });
        if (playing) {
          if (!_playbackTicker.isActive) {
            _playbackTicker.start();
          }
        } else {
          _playbackTicker.stop();
        }
      }
      ..onEnded = () {
        if (!mounted || !_isAudioBacked) return;
        if (!_isLooping) {
          _playbackTicker.stop();
          _positionMsNotifier.value = _durationMs;
          setState(() {
            _isPlaying = false;
          });
        }
      }
      ..onError = (message) {
        if (!mounted || !_isAudioBacked) return;
        _playbackTicker.stop();
        setState(() {
          _isPlaying = false;
          _isAudioLoading = false;
          _audioNotice = context.l10n.resolveAppMessage(message);
        });
      };

    _playbackTicker = createTicker(_onPlaybackTick);
    if (_isPlaying) {
      _playbackTicker.start();
    }

    Future.microtask(() async {
      if (!mounted) return;
      await ref
          .read(lyricsSettingsProvider.notifier)
          .loadOffsetForTrack(_activeTrack.query.storageKey);
      await _tryLoadBundledLocalDemo();
    });
  }

  @override
  void dispose() {
    _playbackTicker.dispose();
    _localAudioPlayer.dispose();
    if (_activePickedAudioObjectUrl != null) {
      revokeObjectUrl(_activePickedAudioObjectUrl!);
    }
    _positionMsNotifier.dispose();
    super.dispose();
  }

  List<_PlaygroundTrack> get _allTracks => [
    ?_pickedLocalTrack,
    ?_bundledLocalTrack,
    ..._sampleTracks,
  ];

  bool get _isAudioBacked =>
      _liveDocument == null &&
      _localAudioPlayer.isSupported &&
      _activeTrack.audioUrl != null;

  LyricsDocument get _activeDocument => _liveDocument ?? _activeTrack.document;

  List<Color> get _activePalette {
    if (_liveDocument != null) {
      return const [Color(0xFF1E1B4B), Color(0xFF7E22CE), Color(0xFF0F766E)];
    }
    return _activeTrack.palette;
  }

  ImageProvider? get _activeArtworkProvider {
    if (_liveDocument != null) return null;
    return _artworkProvidersByTrackId[_activeTrack.id];
  }

  void _handleExtractedAudioMetadata(ExtractedAudioMetadata metadata) {
    if (!mounted) return;
    final targetId = _activeTrack.id;
    var updated = false;

    if (metadata.coverArtBytes != null && metadata.coverArtBytes!.isNotEmpty) {
      _artworkProvidersByTrackId[targetId] = MemoryImage(
        metadata.coverArtBytes!,
      );
      updated = true;
    }

    // ローカルファイル読込で拡張ファイル名しかなかった場合はタグ情報を反映
    if (_pickedLocalTrack != null && _pickedLocalTrack!.id == targetId) {
      final tagTitle = metadata.title?.trim();
      final tagArtist = metadata.artist?.trim();
      final tagAlbum = metadata.album?.trim();
      final currentDoc = _pickedLocalTrack!.document;
      final nextDoc = currentDoc.copyWith(
        title: (tagTitle != null && tagTitle.isNotEmpty) ? tagTitle : null,
        artist: (tagArtist != null && tagArtist.isNotEmpty) ? tagArtist : null,
        album: (tagAlbum != null && tagAlbum.isNotEmpty) ? tagAlbum : null,
      );
      if (nextDoc != currentDoc) {
        final patched = _pickedLocalTrack!.copyWith(
          document: nextDoc,
          query: LyricsQuery(
            videoId: _pickedLocalTrack!.query.videoId,
            title: nextDoc.title,
            artist: nextDoc.artist,
            album: nextDoc.album,
          ),
        );
        _pickedLocalTrack = patched;
        if (_activeTrack.id == patched.id) {
          _activeTrack = patched;
        }
        updated = true;
      }
    }

    if (updated) {
      setState(() {});
    }
  }

  Future<void> _tryLoadBundledLocalDemo() async {
    if (!_localAudioPlayer.isSupported) {
      return;
    }
    final loaded = await loadBundledLocalDemo();
    if (!mounted || loaded == null) {
      return;
    }

    final query = LyricsQuery(
      videoId: loaded.manifest.videoId,
      title: loaded.manifest.title,
      artist: loaded.manifest.artist,
    );
    final doc = _parserDispatcher.parse(
      rawLyrics: loaded.rawLyrics,
      query: query,
      source: LyricsProviderType.unison,
      formatHint: loaded.manifest.format,
      attribution: const LyricsAttribution(
        providerName: 'Local Demo',
        providerUrl: 'https://unison.betterlyrics.org/',
      ),
    );

    if (doc.lines.isEmpty) {
      return;
    }

    final estDuration = math.max(10000, doc.totalDurationMs + 4000);
    final localTrack = _PlaygroundTrack(
      id: 'bundled_local_demo',
      chipLabel: 'ローカル実曲: ${loaded.manifest.title}',
      query: query,
      durationMs: estDuration,
      palette: const [Color(0xFF1E3A8A), Color(0xFF6D28D9), Color(0xFF0F766E)],
      document: doc,
      audioUrl: loaded.manifest.audioPath,
      fallbackAudioUrl: loaded.manifest.fallbackAudioPath,
      isLocalRealAudio: true,
    );

    if (loaded.manifest.coverPath != null) {
      _artworkProvidersByTrackId[localTrack.id] = NetworkImage(
        loaded.manifest.coverPath!,
      );
    }

    setState(() {
      _bundledLocalTrack = localTrack;
    });

    // 初回自動ロード時は音声Blobとアルバムアートを先読みし、クリック再生へ即応できるようにする
    await _selectTrack(localTrack, autoPlay: false);
  }

  Future<void> _selectTrack(
    _PlaygroundTrack track, {
    required bool autoPlay,
  }) async {
    _playbackTicker.stop();
    _localAudioPlayer.pause();
    _lastTickElapsed = null;
    _positionMsNotifier.value = 0;

    final usesAudio = _localAudioPlayer.isSupported && track.audioUrl != null;

    setState(() {
      _activeTrack = track;
      _liveDocument = null;
      _liveOutcome = null;
      _liveFetchError = null;
      _durationMs = track.durationMs;
      _isPlaying = usesAudio ? false : autoPlay;
      _isAudioLoading = usesAudio;
      _audioNotice = usesAudio ? '音声とアートワークを準備中...' : null;
    });

    await ref
        .read(lyricsSettingsProvider.notifier)
        .loadOffsetForTrack(track.query.storageKey);

    if (!mounted) return;

    if (usesAudio) {
      await _localAudioPlayer.loadUrl(
        track.audioUrl!,
        fallbackUrl: track.fallbackAudioUrl,
      );
      if (!mounted || _activeTrack.id != track.id) return;

      _localAudioPlayer.setLooping(_isLooping);
      _localAudioPlayer.setVolume(_volume);

      setState(() {
        _isAudioLoading = false;
        if (_localAudioPlayer.lastErrorMessage != null) {
          _audioNotice = context.l10n.resolveAppMessage(
            _localAudioPlayer.lastErrorMessage!,
          );
        } else if (!autoPlay) {
          _audioNotice = null;
        }
      });

      if (autoPlay && _localAudioPlayer.isLoaded) {
        final started = await _localAudioPlayer.play();
        if (!mounted || _activeTrack.id != track.id) return;
        if (started) {
          setState(() {
            _isPlaying = true;
            _audioNotice = null;
          });
          if (!_playbackTicker.isActive) {
            _playbackTicker.start();
          }
        } else {
          setState(() {
            _isPlaying = false;
            _audioNotice = _localAudioPlayer.lastErrorMessage != null
                ? context.l10n.resolveAppMessage(
                    _localAudioPlayer.lastErrorMessage!,
                  )
                : '▶ を押して再生';
          });
        }
      }
    } else if (autoPlay && !_playbackTicker.isActive) {
      _playbackTicker.start();
    }
  }

  void _onPlaybackTick(Duration elapsed) {
    if (_isAudioBacked) {
      if (!_localAudioPlayer.isPlaying) {
        return;
      }
      final audioPos = _localAudioPlayer.currentPositionMs.clamp(
        0,
        _durationMs,
      );
      if (_positionMsNotifier.value != audioPos) {
        _positionMsNotifier.value = audioPos;
      }
      return;
    }

    if (!_isPlaying) {
      _lastTickElapsed = elapsed;
      return;
    }
    final prev = _lastTickElapsed;
    _lastTickElapsed = elapsed;
    if (prev == null) return;

    final deltaMs = (elapsed - prev).inMilliseconds;
    if (deltaMs <= 0) return;

    final next = _positionMsNotifier.value + deltaMs;
    if (next >= _durationMs) {
      if (_isLooping) {
        _positionMsNotifier.value = 0;
      } else {
        _positionMsNotifier.value = _durationMs;
        setState(() {
          _isPlaying = false;
        });
        _playbackTicker.stop();
      }
    } else {
      _positionMsNotifier.value = next;
    }
  }

  Future<void> _togglePlayPause() async {
    if (_isAudioBacked) {
      if (_isAudioLoading) {
        setState(() {
          _audioNotice = '音声の読み込み完了を待っています...';
        });
        return;
      }
      if (!_localAudioPlayer.isLoaded && _activeTrack.audioUrl != null) {
        setState(() {
          _isAudioLoading = true;
          _audioNotice = '音声を再読込しています...';
        });
        await _localAudioPlayer.loadUrl(
          _activeTrack.audioUrl!,
          fallbackUrl: _activeTrack.fallbackAudioUrl,
        );
        if (!mounted) return;
        setState(() {
          _isAudioLoading = false;
        });
      }
      if (_isPlaying) {
        _localAudioPlayer.pause();
        _playbackTicker.stop();
        setState(() {
          _isPlaying = false;
        });
      } else {
        if (_positionMsNotifier.value >= _durationMs) {
          _localAudioPlayer.seekToMs(0);
          _positionMsNotifier.value = 0;
        }
        final started = await _localAudioPlayer.play();
        if (!mounted) return;
        if (started) {
          setState(() {
            _isPlaying = true;
            _audioNotice = null;
          });
          if (!_playbackTicker.isActive) {
            _playbackTicker.start();
          }
        } else {
          setState(() {
            _isPlaying = false;
            _audioNotice = _localAudioPlayer.lastErrorMessage != null
                ? context.l10n.resolveAppMessage(
                    _localAudioPlayer.lastErrorMessage!,
                  )
                : '再生に失敗しました。もう一度 ▶ を押してください。';
          });
        }
      }
      return;
    }

    setState(() {
      _isPlaying = !_isPlaying;
    });
    _lastTickElapsed = null;
    if (_isPlaying) {
      if (_positionMsNotifier.value >= _durationMs) {
        _positionMsNotifier.value = 0;
      }
      if (!_playbackTicker.isActive) {
        _playbackTicker.start();
      }
    } else {
      if (_playbackTicker.isActive) {
        _playbackTicker.stop();
      }
    }
  }

  void _seekToMs(int ms) {
    final clamped = ms.clamp(0, _durationMs);
    _positionMsNotifier.value = clamped;
    if (_isAudioBacked) {
      _localAudioPlayer.seekToMs(clamped);
    }
  }

  void _setVolume(double next) {
    final clamped = next.clamp(0.0, 1.0);
    setState(() {
      _volume = clamped;
      if (clamped > 0.0) {
        _lastNonZeroVolume = clamped;
      }
    });
    _localAudioPlayer.setVolume(clamped);
  }

  void _toggleMute() {
    if (_volume > 0.0) {
      _setVolume(0.0);
    } else {
      _setVolume(_lastNonZeroVolume > 0.05 ? _lastNonZeroVolume : 0.85);
    }
  }

  Future<void> _openLocalFilePickerDialog() async {
    PickedLocalFile? audioFile;
    PickedLocalFile? lyricsFile;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF14141B),
              title: const Text('ローカル音声・歌詞ファイル読込'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '手元の音声（.opus / .m4a / .mp3 等）と歌詞（.ttml / .lrc）を読み込んで同期再生します。',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await pickLocalAudioFile();
                      if (picked == null) return;
                      if (audioFile?.objectUrl != null) {
                        revokeObjectUrl(audioFile!.objectUrl!);
                      }
                      setDialogState(() {
                        audioFile = picked;
                      });
                    },
                    icon: const Icon(Icons.audio_file_outlined, size: 18),
                    label: Text(
                      audioFile?.fileName ?? '音声ファイルを選択（.opus / .m4a / .mp3）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await pickLocalLyricsFile();
                      if (picked == null) return;
                      setDialogState(() {
                        lyricsFile = picked;
                      });
                    },
                    icon: const Icon(Icons.lyrics_outlined, size: 18),
                    label: Text(
                      lyricsFile?.fileName ?? '歌詞ファイルを選択（.ttml / .lrc）',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    if (audioFile?.objectUrl != null) {
                      revokeObjectUrl(audioFile!.objectUrl!);
                    }
                    Navigator.of(dialogContext).pop(false);
                  },
                  child: const Text('キャンセル'),
                ),
                FilledButton(
                  onPressed: audioFile != null && lyricsFile != null
                      ? () => Navigator.of(dialogContext).pop(true)
                      : null,
                  child: const Text('読み込む'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed != true ||
        audioFile?.objectUrl == null ||
        lyricsFile?.textContent == null ||
        !mounted) {
      return;
    }

    final baseTitle = lyricsFile!.fileName.replaceFirst(
      RegExp(r'\.[^.]+$'),
      '',
    );
    final query = LyricsQuery(
      videoId: 'local_file_${baseTitle.hashCode}',
      title: baseTitle,
      artist: audioFile!.fileName,
    );
    final formatHint = lyricsFile!.fileName.toLowerCase().endsWith('.ttml')
        ? 'ttml'
        : null;
    final doc = _parserDispatcher.parse(
      rawLyrics: lyricsFile!.textContent!,
      query: query,
      source: LyricsProviderType.sample,
      formatHint: formatHint,
      attribution: const LyricsAttribution(
        providerName: 'Local File',
        providerUrl: 'https://unison.betterlyrics.org/',
      ),
    );

    if (_activePickedAudioObjectUrl != null) {
      revokeObjectUrl(_activePickedAudioObjectUrl!);
    }
    _activePickedAudioObjectUrl = audioFile!.objectUrl;

    final track = _PlaygroundTrack(
      id: 'picked_local_${DateTime.now().millisecondsSinceEpoch}',
      chipLabel: 'ローカル読込: $baseTitle',
      query: query,
      durationMs: math.max(10000, doc.totalDurationMs + 3000),
      palette: const [Color(0xFF312E81), Color(0xFF0F766E), Color(0xFF701A75)],
      document: doc,
      audioUrl: audioFile!.objectUrl,
      isLocalRealAudio: true,
    );

    setState(() {
      _pickedLocalTrack = track;
    });
    await _selectTrack(track, autoPlay: true);
  }

  Future<void> _openLiveFetchDialog() async {
    final videoIdController = TextEditingController(text: 'Ugr4KKK_SqY');
    final titleController = TextEditingController(text: 'Explorer');
    final artistController = TextEditingController(
      text: 'Justice, Connan Mockasin',
    );
    final durationController = TextEditingController(text: '250');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF14141B),
          title: const Text('実 API 歌詞取得テスト'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Unison (videoId) → LRCLIB の優先順で実データを取得します。',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: videoIdController,
                  decoration: const InputDecoration(
                    labelText: 'YouTube videoId（Unison 優先用）',
                    hintText: '例: Ugr4KKK_SqY',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(
                    labelText: '曲名（LRCLIB フォールバック用）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: artistController,
                  decoration: const InputDecoration(
                    labelText: 'アーティスト名',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: durationController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '再生時間（秒・任意）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('キャンセル'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('取得する'),
            ),
          ],
        );
      },
    );

    final query = LyricsQuery(
      videoId: videoIdController.text.trim(),
      title: titleController.text.trim(),
      artist: artistController.text.trim(),
      durationSeconds: int.tryParse(durationController.text.trim()),
    );

    videoIdController.dispose();
    titleController.dispose();
    artistController.dispose();
    durationController.dispose();

    if (confirmed != true || !mounted) {
      return;
    }

    await _fetchLiveLyrics(query);
  }

  Future<void> _fetchLiveLyrics(LyricsQuery query) async {
    _localAudioPlayer.pause();
    setState(() {
      _isFetchingLive = true;
      _liveFetchError = null;
      _audioNotice = null;
    });

    try {
      final repo = ref.read(lyricsRepositoryProvider);
      final outcome = await repo.getLyrics(query, forceRefresh: true);
      if (!mounted) return;

      final doc = outcome.document;
      final durationFromLyrics = doc.totalDurationMs;
      final fallbackDuration = (query.durationSeconds ?? 180) * 1000;
      final effectiveDuration = math.max(
        10000,
        math.max(durationFromLyrics + 3000, fallbackDuration),
      );

      setState(() {
        _liveOutcome = outcome;
        _liveDocument = doc;
        _isFetchingLive = false;
        _durationMs = effectiveDuration;
        _isPlaying = true;
      });
      _positionMsNotifier.value = 0;
      _lastTickElapsed = null;
      if (!_playbackTicker.isActive) {
        _playbackTicker.start();
      }

      await ref
          .read(lyricsSettingsProvider.notifier)
          .loadOffsetForTrack(query.storageKey);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isFetchingLive = false;
        _liveFetchError = '取得に失敗しました: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(lyricsSettingsProvider);
    final settingsNotifier = ref.read(lyricsSettingsProvider.notifier);
    final doc = _activeDocument.resolveEmbeddedTranslations(
      settings.targetLanguage.code,
    );
    final artworkProvider = _activeArtworkProvider;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0F),
      body: Stack(
        children: [
          AmbientBackgroundWidget(
            palette: _activePalette,
            artworkProvider: artworkProvider,
            lowPowerMode: settings.lowPowerMode,
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWideCornerLayout = constraints.maxWidth >= 760;
                if (isWideCornerLayout) {
                  return _buildDesktopCornerLayout(
                    constraints: constraints,
                    doc: doc,
                    artworkProvider: artworkProvider,
                    settings: settings,
                    settingsNotifier: settingsNotifier,
                  );
                }
                return _buildMobileDynamicLayout(
                  doc: doc,
                  artworkProvider: artworkProvider,
                  settings: settings,
                  settingsNotifier: settingsNotifier,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// `chengggit/YouTube-Music-Dynamic-Theme` の Corner Layout (wide/desktop)
  Widget _buildDesktopCornerLayout({
    required BoxConstraints constraints,
    required LyricsDocument doc,
    required ImageProvider? artworkProvider,
    required LyricsSettingsState settings,
    required LyricsSettingsNotifier settingsNotifier,
  }) {
    final totalHeight = constraints.maxHeight;
    final leftPaneWidth = constraints.maxWidth * 0.45;
    final artSize = math
        .min(leftPaneWidth * 0.46, totalHeight * 0.36)
        .clamp(112.0, 260.0);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
          child: Row(
            children: [
              Expanded(child: _buildDemoSelectorRow(horizontalPadding: 0)),
              const SizedBox(width: 14),
              _buildActionPill(
                settings: settings,
                settingsNotifier: settingsNotifier,
              ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                flex: 45,
                child: Align(
                  alignment: AlignmentDirectional.bottomStart,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      32,
                      12,
                      24,
                      28,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_audioNotice != null) ...[
                          _buildGlassBanner(_audioNotice!),
                          const SizedBox(height: 10),
                        ],
                        if (_liveOutcome != null) ...[
                          _buildLiveFetchBanner(_liveOutcome!),
                          const SizedBox(height: 10),
                        ],
                        if (_liveFetchError != null) ...[
                          _buildGlassBanner(_liveFetchError!, isError: true),
                          const SizedBox(height: 10),
                        ],
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            _buildArtworkCard(
                              size: artSize,
                              borderRadius: 20,
                              artworkProvider: artworkProvider,
                              iconSize: artSize * 0.32,
                            ),
                            const SizedBox(width: 20),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    doc.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 22,
                                      height: 1.18,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.3,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    doc.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white.withValues(
                                        alpha: 0.64,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  _buildSourceBadge(doc),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),
                        _buildTransportControls(
                          settings: settings,
                          compact: false,
                        ),
                        SmoothContentSwitcher(
                          duration: AppMotion.fast,
                          beginOffset: const Offset(0, 0.06),
                          alignment: Alignment.topCenter,
                          child: _showOffsetControls
                              ? Padding(
                                  key: const ValueKey(
                                    'playground_desktop_offset_on',
                                  ),
                                  padding: const EdgeInsets.only(top: 10),
                                  child: _buildOffsetPanel(
                                    settings,
                                    settingsNotifier,
                                  ),
                                )
                              : const SizedBox.shrink(
                                  key: ValueKey(
                                    'playground_desktop_offset_off',
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 55,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 16),
                  child: _buildLyricsStage(doc, settings),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// iOS 縦画面・モバイル幅向けの Dynamic Background レイアウト
  Widget _buildMobileDynamicLayout({
    required LyricsDocument doc,
    required ImageProvider? artworkProvider,
    required LyricsSettingsState settings,
    required LyricsSettingsNotifier settingsNotifier,
  }) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            children: [
              _buildArtworkCard(
                size: 48,
                borderRadius: 10,
                artworkProvider: artworkProvider,
                iconSize: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      doc.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            doc.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.white.withValues(alpha: 0.68),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _buildSourceBadge(doc),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: _buildActionPill(
                settings: settings,
                settingsNotifier: settingsNotifier,
              ),
            ),
          ),
        ),
        _buildDemoSelectorRow(horizontalPadding: 16),
        if (_audioNotice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: _buildGlassBanner(_audioNotice!),
          ),
        if (_liveOutcome != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: _buildLiveFetchBanner(_liveOutcome!),
          ),
        if (_liveFetchError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: _buildGlassBanner(_liveFetchError!, isError: true),
          ),
        Expanded(child: _buildLyricsStage(doc, settings)),
        SmoothContentSwitcher(
          duration: AppMotion.fast,
          beginOffset: const Offset(0, 0.06),
          alignment: Alignment.topCenter,
          child: _showOffsetControls
              ? Padding(
                  key: const ValueKey('playground_mobile_offset_on'),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: _buildOffsetPanel(settings, settingsNotifier),
                )
              : const SizedBox.shrink(
                  key: ValueKey('playground_mobile_offset_off'),
                ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.0),
                Colors.black.withValues(alpha: 0.44),
              ],
            ),
          ),
          child: _buildTransportControls(settings: settings, compact: true),
        ),
      ],
    );
  }

  Widget _buildLyricsStage(LyricsDocument doc, LyricsSettingsState settings) {
    if (_isFetchingLive) {
      return const Center(child: CircularProgressIndicator());
    }
    return LyricsView(
      document: doc,
      positionMsListenable: _positionMsNotifier,
      offsetMs: settings.offsetMs,
      showTranslation: settings.showTranslation,
      showTransliteration: settings.showTransliteration,
      lowPowerMode: settings.lowPowerMode,
      textEffects: settings.textEffects,
      onSeekToMs: _seekToMs,
      onRetryFetch: _liveDocument != null
          ? () => _fetchLiveLyrics(
              LyricsQuery(
                videoId: doc.videoId,
                title: doc.title,
                artist: doc.artist,
                album: doc.album,
              ),
            )
          : null,
    );
  }

  Widget _buildArtworkCard({
    required double size,
    required double borderRadius,
    required ImageProvider? artworkProvider,
    required double iconSize,
  }) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.34),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [_activePalette.first, _activePalette.last],
            ),
          ),
          child: artworkProvider != null
              ? Image(
                  image: artworkProvider,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      Icons.album_rounded,
                      color: Colors.white.withValues(alpha: 0.85),
                      size: iconSize,
                    ),
                  ),
                )
              : Center(
                  child: Icon(
                    _isAudioBacked
                        ? Icons.graphic_eq_rounded
                        : Icons.album_rounded,
                    color: Colors.white.withValues(alpha: 0.90),
                    size: iconSize,
                  ),
                ),
        ),
      ),
    );
  }

  String _syncLevelLabel(LyricsSyncLevel level) {
    final l10n = context.l10n;
    return switch (level) {
      LyricsSyncLevel.syllable => l10n.lyricsSyncSyllable,
      LyricsSyncLevel.line => l10n.lyricsSyncLine,
      LyricsSyncLevel.plain => l10n.lyricsSyncPlain,
      LyricsSyncLevel.instrumental => l10n.lyricsSyncInstrumental,
      LyricsSyncLevel.none => l10n.lyricsSyncNone,
    };
  }

  Widget _buildSourceBadge(LyricsDocument doc) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Text(
        '${doc.source.displayName} · ${_syncLevelLabel(doc.syncLevel)}',
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: Colors.white.withValues(alpha: 0.88),
        ),
      ),
    );
  }

  Widget _buildActionPill({
    required LyricsSettingsState settings,
    required LyricsSettingsNotifier settingsNotifier,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '翻訳表示',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.all(6),
            onPressed: settingsNotifier.toggleTranslation,
            icon: Icon(
              Icons.translate_rounded,
              size: 19,
              color: settings.showTranslation
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.42),
            ),
          ),
          IconButton(
            tooltip: 'ローマ字表示',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.all(6),
            onPressed: settingsNotifier.toggleTransliteration,
            icon: Icon(
              Icons.abc_rounded,
              size: 21,
              color: settings.showTransliteration
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.42),
            ),
          ),
          IconButton(
            tooltip: '省電力モード',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.all(6),
            onPressed: settingsNotifier.toggleLowPowerMode,
            icon: Icon(
              settings.lowPowerMode
                  ? Icons.battery_saver_rounded
                  : Icons.bolt_rounded,
              size: 19,
              color: settings.lowPowerMode
                  ? const Color(0xFF86EFAC)
                  : Colors.white.withValues(alpha: 0.72),
            ),
          ),
          IconButton(
            tooltip: 'タイミングオフセット調整',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.all(6),
            onPressed: () {
              setState(() {
                _showOffsetControls = !_showOffsetControls;
              });
            },
            icon: Icon(
              Icons.tune_rounded,
              size: 19,
              color: _showOffsetControls || settings.offsetMs != 0
                  ? const Color(0xFFFCD34D)
                  : Colors.white.withValues(alpha: 0.72),
            ),
          ),
          if (_localAudioPlayer.isSupported)
            IconButton(
              tooltip: 'ローカル音声・歌詞ファイル読込',
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: const EdgeInsets.all(6),
              onPressed: _openLocalFilePickerDialog,
              icon: Icon(
                Icons.folder_open_rounded,
                size: 19,
                color: Colors.white.withValues(alpha: 0.88),
              ),
            ),
          IconButton(
            tooltip: '実 API 取得テスト',
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.all(6),
            onPressed: _openLiveFetchDialog,
            icon: Icon(
              Icons.cloud_download_outlined,
              size: 19,
              color: Colors.white.withValues(alpha: 0.88),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDemoSelectorRow({required double horizontalPadding}) {
    final tracks = _allTracks;
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
        itemCount: tracks.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final track = tracks[index];
          final selected = _liveDocument == null && _activeTrack.id == track.id;
          return ChoiceChip(
            label: Text(
              track.chipLabel,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.78),
              ),
            ),
            selected: selected,
            showCheckmark: false,
            selectedColor: Colors.white.withValues(alpha: 0.22),
            backgroundColor: Colors.white.withValues(alpha: 0.08),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            side: BorderSide(
              color: Colors.white.withValues(alpha: selected ? 0.28 : 0.12),
            ),
            visualDensity: VisualDensity.compact,
            onSelected: (_) => _selectTrack(track, autoPlay: true),
          );
        },
      ),
    );
  }

  Widget _buildGlassBanner(String message, {bool isError = false}) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: isError
            ? const Color(0xFFEF4444).withValues(alpha: 0.16)
            : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isError
              ? const Color(0xFFFCA5A5).withValues(alpha: 0.30)
              : Colors.white.withValues(alpha: 0.12),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          children: [
            Icon(
              isError ? Icons.error_outline_rounded : Icons.volume_up_rounded,
              size: 16,
              color: isError
                  ? const Color(0xFFFCA5A5)
                  : Colors.white.withValues(alpha: 0.85),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 12,
                  color: isError
                      ? const Color(0xFFFCA5A5)
                      : Colors.white.withValues(alpha: 0.88),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveFetchBanner(LyricsFetchOutcome outcome) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '試行プロバイダ: ${outcome.attemptedProviders.join(' → ')}'
                '${outcome.fromCache ? '（キャッシュ）' : ''}',
                style: TextStyle(
                  fontSize: 11.5,
                  color: Colors.white.withValues(alpha: 0.78),
                ),
              ),
            ),
            TextButton(
              onPressed: () => _selectTrack(_activeTrack, autoPlay: true),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: Colors.white,
              ),
              child: const Text('デモに戻す', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOffsetPanel(
    LyricsSettingsState settings,
    LyricsSettingsNotifier notifier,
  ) {
    final sign = settings.offsetMs > 0 ? '+' : '';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _OffsetButton(
              label: '-100ms',
              onPressed: () => notifier.adjustOffsetMs(-100),
            ),
            _OffsetButton(
              label: '-50ms',
              onPressed: () => notifier.adjustOffsetMs(-50),
            ),
            InkWell(
              onTap: notifier.resetOffsetMs,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  'オフセット: $sign${settings.offsetMs}ms',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFFCD34D),
                  ),
                ),
              ),
            ),
            _OffsetButton(
              label: '+50ms',
              onPressed: () => notifier.adjustOffsetMs(50),
            ),
            _OffsetButton(
              label: '+100ms',
              onPressed: () => notifier.adjustOffsetMs(100),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransportControls({
    required LyricsSettingsState settings,
    required bool compact,
  }) {
    final tracks = _allTracks;
    final currentIdx = tracks.indexWhere((t) => t.id == _activeTrack.id);
    final safeIdx = currentIdx < 0 ? 0 : currentIdx;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<int>(
          valueListenable: _positionMsNotifier,
          builder: (context, posMs, _) {
            final clamped = posMs.clamp(0, _durationMs);
            return Column(
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5.5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 12,
                    ),
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                    thumbColor: Colors.white,
                  ),
                  // シークは時間方向として固定する（本画面と同じ決め。
                  // 開発画面でも RTL で反転させない）。
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Slider(
                      value: clamped.toDouble(),
                      min: 0,
                      max: _durationMs.toDouble(),
                      onChanged: (v) => _seekToMs(v.round()),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  // 再生時間は経過が左・全体が右で固定する。
                  child: Row(
                    textDirection: TextDirection.ltr,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        formatDurationMs(clamped),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: Colors.white.withValues(alpha: 0.68),
                        ),
                      ),
                      if (settings.offsetMs != 0)
                        Text(
                          'Offset ${settings.offsetMs > 0 ? '+' : ''}${settings.offsetMs}ms',
                          style: TextStyle(
                            fontSize: 11,
                            color: const Color(0xFFFCD34D)
                                .withValues(alpha: 0.88),
                          ),
                        ),
                      Text(
                        formatDurationMs(_durationMs),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: Colors.white.withValues(alpha: 0.68),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 6),
        FittedBox(
          fit: BoxFit.scaleDown,
          // 再生操作の並びは RTL でも鏡映しにしない。
          child: Row(
            textDirection: TextDirection.ltr,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: '前のデモ',
                onPressed: () {
                  final prev = (safeIdx - 1 + tracks.length) % tracks.length;
                  _selectTrack(tracks[prev], autoPlay: true);
                },
                icon: Icon(
                  Icons.skip_previous_rounded,
                  size: compact ? 28 : 30,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: _togglePlayPause,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.16),
                  foregroundColor: Colors.white,
                  shape: const CircleBorder(),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.22)),
                  padding: EdgeInsets.all(compact ? 12 : 14),
                ),
                child: _isAudioLoading
                    ? const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        _isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: compact ? 28 : 30,
                      ),
              ),
              const SizedBox(width: 12),
              IconButton(
                tooltip: '次のデモ',
                onPressed: () {
                  final next = (safeIdx + 1) % tracks.length;
                  _selectTrack(tracks[next], autoPlay: true);
                },
                icon: Icon(
                  Icons.skip_next_rounded,
                  size: compact ? 28 : 30,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'ループ再生',
                onPressed: () {
                  setState(() {
                    _isLooping = !_isLooping;
                  });
                  _localAudioPlayer.setLooping(_isLooping);
                },
                icon: Icon(
                  Icons.repeat_rounded,
                  size: 20,
                  color: _isLooping
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.42),
                ),
              ),
              if (_isAudioBacked) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: _volume <= 0.0 ? 'ミュート解除' : 'ミュート',
                  onPressed: _toggleMute,
                  icon: Icon(
                    _volume <= 0.0
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    size: 20,
                    color: Colors.white.withValues(alpha: 0.82),
                  ),
                ),
                SizedBox(
                  width: 82,
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 2.5,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 4.5,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 10,
                      ),
                      activeTrackColor: Colors.white,
                      inactiveTrackColor: Colors.white.withValues(alpha: 0.22),
                      thumbColor: Colors.white,
                    ),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Slider(
                        value: _volume,
                        min: 0.0,
                        max: 1.0,
                        onChanged: _setVolume,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _OffsetButton extends StatelessWidget {
  const _OffsetButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      ),
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}
