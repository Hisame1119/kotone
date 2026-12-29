// Throwaway check of AirPlay for #105. Not meant to be merged.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/app_theme.dart';
import '../../../core/diagnostics/device_log.dart';
import '../../../l10n/app_l10n.dart';
import '../../lyrics/domain/lyrics_models.dart';
import '../../lyrics/presentation/providers/lyrics_providers.dart';
import '../../lyrics/presentation/widgets/lyrics_view.dart';
import '../../player/domain/player_models.dart';
import '../../player/presentation/providers/player_providers.dart';
import '../../settings/presentation/providers/appearance_provider.dart';
import 'cast_providers.dart';

const _phoneChannel = MethodChannel('ytm_lyrics_ios/tv_display');
const _tvChannel = MethodChannel('ytm_lyrics_ios/tv_display_screen');

/// True while the lyrics screen is on an external display.
final airPlayProbeProvider = NotifierProvider<AirPlayProbe, bool>(
  AirPlayProbe.new,
);

class AirPlayProbe extends Notifier<bool> {
  Timer? _positionTimer;
  int _ticks = 0;

  @override
  bool build() {
    if (!ref.watch(tvCastEnabledProvider) ||
        defaultTargetPlatform != TargetPlatform.iOS) {
      return false;
    }
    _phoneChannel.setMethodCallHandler(_onNative);
    final player = playerControllerProvider;
    ref
      ..listen(
        player.select((s) => (s.currentTrack, s.lyricsOutcome)),
        (_, _) => _sendSong(),
      )
      ..listen(player.select((s) => s.status), (_, status) {
        DeviceLog.write('airplay', 'status=${status.name} pos=$_position');
        _sendPosition();
      })
      ..listen(
        lyricsSettingsProvider.select((s) => s.effectiveOffsetMs),
        (_, _) => _sendPosition(),
      );
    _positionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _sendPosition();
      if (++_ticks % 15 == 0 && _playing) {
        DeviceLog.write('airplay', 'tick pos=$_position screen=$state');
      }
    });
    ref.onDispose(() => _positionTimer?.cancel());
    scheduleMicrotask(() async {
      final on = await _invoke('isShowing') == true;
      if (ref.mounted) state = on;
      _sendSong();
    });
    return false;
  }

  int get _position => ref.read(audioBackendProvider).currentPositionMs;
  bool get _playing =>
      ref.read(playerControllerProvider).status == PlayerPlaybackStatus.playing;

  Future<Object?> _invoke(String method, [Object? arguments]) async {
    try {
      return await _phoneChannel.invokeMethod<Object?>(method, arguments);
    } catch (e) {
      DeviceLog.write('airplay', '$method failed kind=${e.runtimeType}');
      return null;
    }
  }

  Future<void> _onNative(MethodCall call) async {
    if (call.method == 'log') {
      DeviceLog.write('airplay', '${call.arguments}');
    } else if (call.method == 'showing') {
      state = call.arguments == true;
      _sendSong();
    }
  }

  void _sendSong() {
    final player = ref.read(playerControllerProvider);
    final track = player.currentTrack;
    final document = player.lyricsOutcome?.document;
    unawaited(
      _invoke(
        'song',
        jsonEncode({
          'title': track?.title,
          'artist': track?.artist,
          'lyrics': document?.toJson(),
        }),
      ),
    );
    _sendPosition();
  }

  void _sendPosition() {
    unawaited(
      _invoke('position', {
        'ms': _position,
        'playing': _playing,
        'offset': ref.read(lyricsSettingsProvider).effectiveOffsetMs,
      }),
    );
  }

  Future<void> openRoutePicker() => _invoke('openRoutePicker');
}

/// The screen on the TV. It runs in an engine of its own, without plugins.
class TvDisplayApp extends StatefulWidget {
  const TvDisplayApp({super.key});

  @override
  State<TvDisplayApp> createState() => _TvDisplayAppState();
}

class _TvDisplayAppState extends State<TvDisplayApp>
    with SingleTickerProviderStateMixin {
  final _position = ValueNotifier<int>(0);
  final _clock = Stopwatch()..start();
  late final Ticker _ticker = createTicker((_) => _move());
  String _title = '';
  String _artist = '';
  LyricsDocument? _lyrics;
  int _baseMs = 0;
  int _baseAt = 0;
  int _offsetMs = 0;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    _tvChannel.setMethodCallHandler(_onMessage);
    unawaited(_ready());
    unawaited(_ticker.start());
  }

  Future<void> _ready() async {
    try {
      await _tvChannel.invokeMethod<void>('ready');
    } catch (_) {
      // Shown without data until the next message.
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _position.dispose();
    super.dispose();
  }

  void _move() {
    final now = _clock.elapsedMilliseconds;
    _position.value = _playing ? _baseMs + now - _baseAt : _baseMs;
  }

  Future<void> _onMessage(MethodCall call) async {
    switch (call.method) {
      case 'song':
        final map = jsonDecode(call.arguments as String) as Map;
        final lyrics = map['lyrics'];
        setState(() {
          _title = '${map['title'] ?? 'Kotone'}';
          _artist = '${map['artist'] ?? ''}';
          _lyrics = lyrics is Map
              ? LyricsDocument.fromJson(lyrics.cast<String, dynamic>())
              : null;
        });
      case 'position':
        final map = call.arguments as Map;
        _baseMs = map['ms'] as int;
        _baseAt = _clock.elapsedMilliseconds;
        final playing = map['playing'] as bool;
        final offset = map['offset'] as int;
        if (playing != _playing || offset != _offsetMs) {
          setState(() {
            _playing = playing;
            _offsetMs = offset;
          });
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = _lyrics;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: kAppLocalizationsDelegates,
      theme: buildYtmDarkTheme(accent: AppAccentColorOption.defaultOption),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: LayoutBuilder(
          builder: (context, constraints) => Padding(
            padding: EdgeInsets.symmetric(
              horizontal: constraints.maxWidth * 0.05,
              vertical: constraints.maxHeight * 0.05,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$_title  $_artist',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: constraints.maxHeight * 0.035,
                  ),
                ),
                Expanded(
                  child: lyrics == null || !lyrics.syncLevel.isSynced
                      ? Center(
                          child: Text(
                            _title,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: constraints.maxHeight * 0.09,
                            ),
                          ),
                        )
                      : LyricsView(
                          document: lyrics,
                          positionMsListenable: _position,
                          offsetMs: _offsetMs,
                          fontScale: constraints.maxHeight / 400,
                          showTranslation: false,
                          showTransliteration: false,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
