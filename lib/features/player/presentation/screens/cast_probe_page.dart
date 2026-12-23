import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../lyrics/domain/lyrics_models.dart';
import '../../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../../station/presentation/providers/station_catalog_providers.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/providers/ytm_providers.dart';
import '../providers/player_providers.dart';

/// Throwaway page for the TV cast feasibility checks. Never merged.
///
/// The log must not contain titles, video ids, URLs or device names.
class CastProbePage extends ConsumerStatefulWidget {
  const CastProbePage({super.key});

  @override
  ConsumerState<CastProbePage> createState() => _CastProbePageState();
}

class _CastProbePageState extends ConsumerState<CastProbePage>
    with WidgetsBindingObserver {
  static bool _initialized = false;
  static const _tail = Duration(seconds: 40);
  static const _songCount = 10;
  static const _namespace = 'urn:x-cast:kotone.probe';

  /// Cast application id of the receiver under test.
  static const _appId = '96BC758A';

  /// Characters per lyrics message. Cast messages are limited to 64 KB and
  /// one character can take up to three bytes.
  static const _chunkChars = 16000;

  // Kept across page visits so that reopening the page loses nothing.
  static final _log = <String>[];
  final _subs = <StreamSubscription<Object?>>[];
  List<GoogleCastDevice> _devices = const [];
  GoogleCastConnectState _connection = GoogleCastConnectState.disconnected;
  String? _lastStatus;
  Duration _position = Duration.zero;
  bool _busy = false;

  GoogleCastSessionManagerPlatformInterface get _session =>
      GoogleCastSessionManager.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_init());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _add(
      'app ${state.name} connection=${_session.connectionState.name} '
      'tv=$_lastStatus',
    );
  }

  void _add(String line) {
    final stamp = DateTime.now().toIso8601String().substring(11, 23);
    if (!mounted) return;
    setState(() => _log.add('$stamp $line'));
  }

  Future<void> _init() async {
    try {
      if (!_initialized) {
        await GoogleCastContext.instance.setSharedInstanceWithOptions(
          Platform.isIOS
              ? IOSGoogleCastOptions(
                  GoogleCastDiscoveryCriteriaInitialize.initWithApplicationID(
                    _appId,
                  ),
                  suspendSessionsWhenBackgrounded: true,
                  startDiscoveryAfterFirstTapOnCastButton: false,
                )
              : GoogleCastOptionsAndroid(appId: _appId),
        );
        _initialized = true;
      }
      _subs
        ..add(
          GoogleCastDiscoveryManager.instance.devicesStream.listen((devices) {
            if (devices.length != _devices.length) {
              _add('devices=${devices.length}');
            }
            if (mounted) setState(() => _devices = devices);
          }),
        )
        ..add(
          _session.currentSessionStream.listen((_) {
            final next = _session.connectionState;
            if (next != _connection) _add('connection=${next.name}');
            if (mounted) setState(() => _connection = next);
          }),
        )
        ..add(
          GoogleCastRemoteMediaClient.instance.mediaStatusStream.listen((s) {
            final text = s == null
                ? 'none'
                : '${s.playerState.name} item=${s.currentItemId} '
                      'idle=${s.idleReason?.name}';
            if (text != _lastStatus) {
              _lastStatus = text;
              _add('tv $text pos=${_position.inSeconds}s');
            }
          }),
        )
        ..add(
          GoogleCastRemoteMediaClient.instance.playerPositionStream.listen((p) {
            if (mounted) setState(() => _position = p);
          }),
        );
      _subs.add(
        _session.messageStream.listen((m) {
          if (m.namespace != _namespace) return;
          try {
            final data = jsonDecode(m.message);
            if (data case {'v': 1, 'line': final String line}) _add('rx $line');
          } catch (_) {
            _add('rx unreadable');
          }
        }),
      );
      await _session.addMessageChannel(_namespace);
      await GoogleCastDiscoveryManager.instance.startDiscovery();
      _add('ready');
    } catch (e) {
      _add('init failed ${e.runtimeType}');
    }
  }

  Future<void> _run(String label, Future<void> Function() body) async {
    if (_busy) return;
    setState(() => _busy = true);
    _add('$label start');
    try {
      if (ref.read(playerControllerProvider).isPlaying) {
        await ref.read(playerControllerProvider.notifier).togglePlayPause();
      }
      await body();
      _add('$label sent');
    } catch (e) {
      _add('$label failed ${e.runtimeType}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _playSongs() async {
    final player = ref.read(playerControllerProvider);
    final seen = <String>{};
    final tracks = [
      for (final t in [...player.queue, ...player.recentTracks])
        if (t.isPlayable && !t.isLiveStream && seen.add(t.videoId)) t,
    ].take(_songCount).toList();
    final items = <GoogleCastQueueItem>[];
    final sent = <(String, YtmTrack)>[];
    for (final track in tracks) {
      final info = await ref
          .read(ytmInnerTubeClientProvider)
          .resolveAudioStream(track.videoId, track: track);
      // The receiver cannot read HLS from another origin, so use the plain
      // audio file whenever there is one.
      final url = info == null
          ? null
          : info.isHls
          ? info.fallbackUrl
          : info.url;
      if (info == null || url == null) {
        _add('song ${items.length + 1} no direct url hls=${info?.isHls}');
        continue;
      }
      final mime = info.isHls ? 'audio/mp4' : info.mimeType.split(';').first;
      final total = Duration(
        milliseconds:
            info.durationMs ??
            (info.durationSeconds ?? track.durationSeconds ?? 0) * 1000,
      );
      _add(
        'song ${items.length + 1} mime=$mime bitrate=${info.bitrate} '
        'fromHls=${info.isHls} seconds=${total.inSeconds}',
      );
      final key = 's${items.length + 1}';
      sent.add((key, track));
      items.add(
        GoogleCastQueueItem(
          mediaInformation: _media(track, url, mime, live: false, key: key),
          startTime: total > _tail ? total - _tail : null,
          preLoadTime: const Duration(seconds: 20),
        ),
      );
    }
    if (items.isEmpty) throw StateError('no songs');
    await GoogleCastRemoteMediaClient.instance.queueLoadItems(
      items,
      options: GoogleCastQueueLoadOptions(
        playPosition: items.first.startTime ?? Duration.zero,
      ),
    );
    for (final (key, track) in sent) {
      await _sendLyrics(key, track);
    }
  }

  Future<bool> _send(Map<String, Object?> body) =>
      _session.sendMessage(_namespace, jsonEncode({'v': 1, ...body}));

  Future<void> _sendLyrics(String key, YtmTrack track) async {
    try {
      final outcome = await ref
          .read(lyricsRepositoryProvider)
          .getLyrics(track.toLyricsQuery());
      final doc = outcome.document;
      final credit = doc.attribution;
      final data = jsonEncode({
        'sync': switch (doc.syncLevel) {
          LyricsSyncLevel.syllable => 'word',
          LyricsSyncLevel.line => 'line',
          _ => 'none',
        },
        'offset': doc.defaultOffsetMs,
        'credit': [
          doc.source.displayName,
          ?credit?.submitterDisplayName,
          ?credit?.songPageUrl,
        ].join(' / '),
        'lines': [
          for (final line in doc.lines)
            {
              's': line.startMs,
              'e': line.endMs,
              't': line.text,
              'w': [
                for (final w in line.spans)
                  {'t': w.displayText, 's': w.startMs, 'e': w.endMs},
              ],
            },
        ],
      });
      final n = (data.length / _chunkChars).ceil();
      var ok = true;
      for (var i = 0; i < n; i++) {
        final end = (i + 1) * _chunkChars;
        ok &= await _send({
          'type': 'lyrics',
          'key': key,
          'rev': 1,
          'i': i,
          'n': n,
          'data': data.substring(
            i * _chunkChars,
            end < data.length ? end : data.length,
          ),
        });
      }
      _add('lyrics $key sync=${doc.syncLevel.name} parts=$n sent=$ok');
    } catch (e) {
      _add('lyrics $key failed ${e.runtimeType}');
    }
  }

  Future<(YtmTrack, String)> _resolveStation() async {
    await ref.read(stationSearchDiscoveryProvider.notifier).ensureFetched();
    final stations = ref.read(stationCatalogProvider);
    if (stations.isEmpty) throw StateError('no station');
    final track = stations.first;
    final info = await ref
        .read(ytmLiveStreamApiProvider)
        ?.resolveLiveAudioStream(track.videoId);
    _add('station resolved=${info != null} hls=${info?.isHls}');
    if (info == null) throw StateError('no stream');
    return (track, info.url);
  }

  /// Asks the receiver to play the stream with a bare media element, which
  /// does not need CORS when the TV supports HLS by itself.
  Future<void> _playStationNative() async {
    final (_, url) = await _resolveStation();
    await GoogleCastRemoteMediaClient.instance.pause();
    _add('native sent=${await _send({'type': 'nativeHls', 'url': url})}');
  }

  Future<void> _checkSize() async {
    for (final kb in [32, 60, 63]) {
      final ok = await _send({'type': 'size', 'pad': 'x' * (kb * 1024)});
      _add('size ${kb}KB sent=$ok');
    }
  }

  Future<void> _playStation() async {
    final (track, url) = await _resolveStation();
    await GoogleCastRemoteMediaClient.instance.loadMedia(
      _media(track, url, 'application/x-mpegURL', live: true),
    );
  }

  GoogleCastMediaInformation _media(
    YtmTrack track,
    String url,
    String mime, {
    required bool live,
    String? key,
  }) {
    final art = Uri.tryParse(track.artworkUrl ?? '');
    return GoogleCastMediaInformation(
      contentId: url,
      contentUrl: Uri.parse(url),
      contentType: mime,
      customData: key == null ? null : {'k': key},
      streamType: live
          ? CastMediaStreamType.live
          : CastMediaStreamType.buffered,
      hlsSegmentFormat: live ? CastHlsSegmentFormat.aac : null,
      metadata: GoogleCastMusicMediaMetadata(
        title: track.title,
        artist: track.artist,
        images: [
          if (art != null && art.isScheme('https'))
            GoogleCastImage(url: art, width: 544, height: 544),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connection == GoogleCastConnectState.connected;
    final client = GoogleCastRemoteMediaClient.instance;
    Widget button(String label, VoidCallback? onPressed) =>
        FilledButton(onPressed: onPressed, child: Text(label));
    return Scaffold(
      appBar: AppBar(title: const Text('TV cast probe')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${_connection.name} / $_lastStatus / ${_position.inSeconds}s',
            ),
            for (final device in _devices)
              ListTile(
                leading: const Icon(Icons.tv_rounded),
                title: Text(device.friendlyName),
                onTap: () => unawaited(_session.startSessionWithDevice(device)),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                button(
                  '1. Songs',
                  connected && !_busy
                      ? () => unawaited(_run('songs', _playSongs))
                      : null,
                ),
                button(
                  '2. Station',
                  connected && !_busy
                      ? () => unawaited(_run('station', _playStation))
                      : null,
                ),
                button(
                  '3. Station B',
                  connected && !_busy
                      ? () => unawaited(_run('station B', _playStationNative))
                      : null,
                ),
                button(
                  '4. Size',
                  connected && !_busy
                      ? () => unawaited(_run('size', _checkSize))
                      : null,
                ),
                button(
                  'Pause',
                  connected ? () => unawaited(client.pause()) : null,
                ),
                button(
                  'Play',
                  connected ? () => unawaited(client.play()) : null,
                ),
                button(
                  'Next',
                  connected ? () => unawaited(client.queueNextItem()) : null,
                ),
                button(
                  'Disconnect',
                  connected
                      ? () => unawaited(_session.endSessionAndStopCasting())
                      : null,
                ),
                button('Copy log', () {
                  unawaited(
                    Clipboard.setData(ClipboardData(text: _log.join('\n'))),
                  );
                }),
              ],
            ),
            const SizedBox(height: 12),
            for (final line in _log.reversed)
              Text(line, style: const TextStyle(fontSize: 11)),
          ],
        ),
      ),
    );
  }
}
