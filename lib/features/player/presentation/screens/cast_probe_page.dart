import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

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

  final _log = <String>[];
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
    const appId = GoogleCastDiscoveryCriteria.kDefaultApplicationId;
    try {
      if (!_initialized) {
        await GoogleCastContext.instance.setSharedInstanceWithOptions(
          Platform.isIOS
              ? IOSGoogleCastOptions(
                  GoogleCastDiscoveryCriteriaInitialize.initWithApplicationID(
                    appId,
                  ),
                  suspendSessionsWhenBackgrounded: false,
                  startDiscoveryAfterFirstTapOnCastButton: false,
                )
              : GoogleCastOptionsAndroid(appId: appId),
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
    ].take(3);
    final items = <GoogleCastQueueItem>[];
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
      items.add(
        GoogleCastQueueItem(
          mediaInformation: _media(track, url, mime, live: false),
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
  }

  Future<void> _playStation() async {
    final stations = ref.read(stationCatalogProvider);
    if (stations.isEmpty) throw StateError('no station');
    final track = stations.first;
    final info = await ref
        .read(ytmLiveStreamApiProvider)
        ?.resolveLiveAudioStream(track.videoId);
    _add('station resolved=${info != null} hls=${info?.isHls}');
    if (info == null) throw StateError('no stream');
    await GoogleCastRemoteMediaClient.instance.loadMedia(
      _media(track, info.url, 'application/x-mpegURL', live: true),
    );
  }

  GoogleCastMediaInformation _media(
    YtmTrack track,
    String url,
    String mime, {
    required bool live,
  }) {
    final art = Uri.tryParse(track.artworkUrl ?? '');
    return GoogleCastMediaInformation(
      contentId: url,
      contentUrl: Uri.parse(url),
      contentType: mime,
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
