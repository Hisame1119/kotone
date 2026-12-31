import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/app_theme.dart';
import '../../../l10n/app_l10n.dart';
import '../../lyrics/domain/lyrics_models.dart';
import '../../lyrics/presentation/widgets/lyrics_view.dart';
import '../../settings/presentation/providers/app_locale_provider.dart';
import '../../settings/presentation/providers/appearance_provider.dart';
import '../../tv/presentation/widgets/tv_unison_attribution_bar.dart';

const MethodChannel _tvDisplayScreenChannel = MethodChannel(
  'ytm_lyrics_ios/tv_display_screen',
);

/// Snapshot rendered by [AirPlayTvScreen].
@immutable
class AirPlayTvViewData {
  const AirPlayTvViewData({
    this.title = '',
    this.artist = '',
    this.artworkUrl,
    this.lyrics,
    this.offsetMs = 0,
    this.playing = false,
    this.paused = false,
    this.locale,
  });

  final String title;
  final String artist;
  final String? artworkUrl;
  final LyricsDocument? lyrics;
  final int offsetMs;
  final bool playing;
  final bool paused;
  final Locale? locale;

  bool get isIdle => title.isEmpty && artist.isEmpty && lyrics == null;

  bool get hasSyncedLyrics =>
      lyrics != null && lyrics!.syncLevel.isSynced && lyrics!.lines.isNotEmpty;

  bool get showUnisonAttribution =>
      hasSyncedLyrics &&
      (lyrics!.source == LyricsProviderType.unison ||
          lyrics!.attribution?.isUnison == true);

  AirPlayTvViewData copyWith({
    String? title,
    String? artist,
    String? artworkUrl,
    bool clearArtwork = false,
    LyricsDocument? lyrics,
    bool clearLyrics = false,
    int? offsetMs,
    bool? playing,
    bool? paused,
    Locale? locale,
    bool clearLocale = false,
  }) {
    return AirPlayTvViewData(
      title: title ?? this.title,
      artist: artist ?? this.artist,
      artworkUrl: clearArtwork ? null : (artworkUrl ?? this.artworkUrl),
      lyrics: clearLyrics ? null : (lyrics ?? this.lyrics),
      offsetMs: offsetMs ?? this.offsetMs,
      playing: playing ?? this.playing,
      paused: paused ?? this.paused,
      locale: clearLocale ? null : (locale ?? this.locale),
    );
  }
}

/// Validates that an artwork URL uses HTTPS before passing it to [Image.network].
String? sanitizeTvArtworkUrl(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null || !uri.isScheme('https') || uri.host.isEmpty) return null;
  return '$uri';
}

/// Root app for the iOS external display Flutter engine (`tvDisplayMain`).
class AirPlayTvApp extends StatefulWidget {
  const AirPlayTvApp({
    super.key,
    this.channel,
    @visibleForTesting this.clockMs,
  });

  final MethodChannel? channel;
  final int Function()? clockMs;

  @override
  State<AirPlayTvApp> createState() => _AirPlayTvAppState();
}

class _AirPlayTvAppState extends State<AirPlayTvApp>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<int> _position = ValueNotifier<int>(0);
  final Stopwatch _clock = Stopwatch()..start();
  late final Ticker _ticker = createTicker((_) => _advancePosition());
  AirPlayTvViewData _data = const AirPlayTvViewData();
  int _baseMs = 0;
  int _baseAtMs = 0;
  double _speed = 1.0;

  MethodChannel get _channel => widget.channel ?? _tvDisplayScreenChannel;
  int get _nowMs => widget.clockMs?.call() ?? _clock.elapsedMilliseconds;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_onMessage);
    unawaited(_notifyReady());
    unawaited(_ticker.start());
  }

  Future<void> _notifyReady() async {
    try {
      await _channel.invokeMethod<void>('ready');
    } catch (_) {
      // Waits for the next push from the phone.
    }
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    _ticker.dispose();
    _position.dispose();
    super.dispose();
  }

  void _advancePosition() {
    final now = _nowMs;
    final next = _data.playing
        ? _baseMs + ((now - _baseAtMs) * _speed).round()
        : _baseMs;
    if (_position.value != next) {
      _position.value = next;
    }
  }

  Future<void> _onMessage(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      case 'song':
        final raw = call.arguments;
        if (raw is! String) return;
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return;
        final rawLyrics = decoded['lyrics'];
        final lyrics = rawLyrics is Map
            ? LyricsDocument.fromJson(rawLyrics.cast<String, dynamic>())
            : null;
        final localeOption = AppLocaleOption.fromStorage(
          decoded['locale'] as String?,
        );
        final safeArt = sanitizeTvArtworkUrl(decoded['artworkUrl'] as String?);
        setState(() {
          _data = _data.copyWith(
            title: '${decoded['title'] ?? ''}',
            artist: '${decoded['artist'] ?? ''}',
            artworkUrl: safeArt,
            clearArtwork: safeArt == null,
            lyrics: lyrics,
            clearLyrics: lyrics == null,
            locale: localeOption.locale,
            clearLocale: localeOption.locale == null,
          );
        });
      case 'position':
        final raw = call.arguments;
        if (raw is! Map) return;
        final ms = (raw['ms'] as num?)?.toInt() ?? 0;
        final playing = raw['playing'] == true;
        final paused = raw['paused'] == true;
        final offset = (raw['offset'] as num?)?.toInt() ?? 0;
        final rawSpeed = (raw['speed'] as num?)?.toDouble();
        _speed = rawSpeed != null && rawSpeed.isFinite && rawSpeed > 0
            ? rawSpeed.clamp(0.25, 4.0)
            : 1.0;
        _baseMs = ms;
        _baseAtMs = _nowMs;
        _position.value = ms;
        if (playing != _data.playing ||
            paused != _data.paused ||
            offset != _data.offsetMs) {
          setState(() {
            _data = _data.copyWith(
              playing: playing,
              paused: paused,
              offsetMs: offset,
            );
          });
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: _data.locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: kAppLocalizationsDelegates,
      theme: buildYtmDarkTheme(accent: AppAccentColorOption.defaultOption),
      home: AirPlayTvScreen(data: _data, positionMsListenable: _position),
    );
  }
}

/// Non-interactive TV screen layout shared by [AirPlayTvApp] and widget tests.
class AirPlayTvScreen extends StatelessWidget {
  const AirPlayTvScreen({
    super.key,
    required this.data,
    required this.positionMsListenable,
  });

  static const Color backgroundColor = Color(0xFF0D0F16);

  /// Target active line font size ratio of viewport height (7.2% = 77.76px at
  /// 1080p, satisfying the >= 72px 1080p legibility requirement).
  static const double activeLineHeightRatio = 0.072;

  final AirPlayTvViewData data;
  final ValueListenable<int> positionMsListenable;

  /// Computes the [LyricsView.fontScale] that yields >= 72px active lines on a
  /// 1080p screen while scaling smoothly on other external display sizes.
  static double computeLyricsFontScale({
    required double maxWidth,
    required double maxHeight,
  }) {
    final baseFontSize = maxWidth >= 500 ? 35.0 : 27.0;
    final targetFontSize = maxHeight * activeLineHeightRatio;
    return (targetFontSize / baseFontSize).clamp(1.0, 3.0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: backgroundColor,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final height = constraints.maxHeight;
          final padX = width * 0.05;
          final padY = height * 0.05;

          return Stack(
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY),
                child: data.isIdle
                    ? _buildIdle(height)
                    : data.hasSyncedLyrics
                    ? _buildSyncedLyrics(context, width, height)
                    : _buildSongCard(context, width, height),
              ),
              if (data.paused && !data.isIdle)
                PositionedDirectional(
                  top: padY,
                  end: padX,
                  child: Container(
                    key: const Key('airplay_tv_paused'),
                    padding: EdgeInsets.all(math.max(8.0, height * 0.012)),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.pause_rounded,
                      color: Colors.white.withValues(alpha: 0.90),
                      size: (height * 0.042).clamp(20.0, 48.0),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildIdle(double height) {
    return Center(
      child: Text(
        'Kotone',
        key: const Key('airplay_tv_idle'),
        style: TextStyle(
          color: const Color(0xFFF4F5FA),
          fontSize: (height * 0.06).clamp(28.0, 72.0),
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  Widget _buildSyncedLyrics(BuildContext context, double width, double height) {
    final lyrics = data.lyrics!;
    final fontScale = computeLyricsFontScale(
      maxWidth: width,
      maxHeight: height,
    );
    final artSize = (height * 0.095).clamp(44.0, 110.0);
    final titleSize = (height * 0.036).clamp(16.0, 42.0);
    final artistSize = (height * 0.026).clamp(13.0, 30.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LyricsView(
            key: const Key('airplay_tv_lyrics_view'),
            document: lyrics,
            positionMsListenable: positionMsListenable,
            offsetMs: data.offsetMs,
            fontScale: fontScale,
            maxContentWidth: double.infinity,
            showTranslation: false,
            showTransliteration: false,
            showAttributionFooter: false,
            controlsBottomInset: 0,
          ),
        ),
        SizedBox(height: (height * 0.02).clamp(8.0, 24.0)),
        Row(
          children: [
            if (data.artworkUrl != null) ...[
              _TvArtwork(
                url: data.artworkUrl,
                size: artSize,
                radius: (artSize * 0.12).clamp(6.0, 14.0),
              ),
              SizedBox(width: (width * 0.018).clamp(12.0, 28.0)),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    data.title,
                    key: const Key('airplay_tv_title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: const Color(0xFFF4F5FA),
                      fontSize: titleSize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (data.artist.isNotEmpty)
                    Text(
                      data.artist,
                      key: const Key('airplay_tv_artist'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.70),
                        fontSize: artistSize,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (data.showUnisonAttribution) ...[
          SizedBox(height: (height * 0.014).clamp(6.0, 18.0)),
          MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear((height / 640).clamp(1.0, 1.75)),
            ),
            child: TvUnisonAttributionBar(
              source: lyrics.source,
              attribution: lyrics.attribution,
              videoId: lyrics.videoId,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSongCard(BuildContext context, double width, double height) {
    final isLandscape = width >= height;
    final artSize = isLandscape
        ? math.min(height * 0.56, width * 0.38).clamp(120.0, 620.0)
        : math.min(width * 0.62, height * 0.38).clamp(120.0, 460.0);
    final titleSize = (height * 0.068).clamp(24.0, 76.0);
    final artistSize = (height * 0.042).clamp(16.0, 48.0);

    final art = _TvArtwork(
      key: const Key('airplay_tv_song_artwork'),
      url: data.artworkUrl,
      size: artSize,
      radius: (artSize * 0.05).clamp(10.0, 28.0),
    );
    final meta = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: isLandscape
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          data.title,
          key: const Key('airplay_tv_song_title'),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          textAlign: isLandscape ? TextAlign.start : TextAlign.center,
          style: TextStyle(
            color: const Color(0xFFF4F5FA),
            fontSize: titleSize,
            fontWeight: FontWeight.w700,
            height: 1.2,
          ),
        ),
        if (data.artist.isNotEmpty) ...[
          SizedBox(height: (height * 0.018).clamp(8.0, 20.0)),
          Text(
            data.artist,
            key: const Key('airplay_tv_song_artist'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: isLandscape ? TextAlign.start : TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: artistSize,
              fontWeight: FontWeight.w500,
              height: 1.25,
            ),
          ),
        ],
      ],
    );

    if (isLandscape) {
      return Center(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            art,
            SizedBox(width: (width * 0.045).clamp(20.0, 72.0)),
            Expanded(child: meta),
          ],
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          art,
          SizedBox(height: (height * 0.035).clamp(16.0, 36.0)),
          meta,
        ],
      ),
    );
  }
}

class _TvArtwork extends StatelessWidget {
  const _TvArtwork({
    super.key,
    required this.url,
    required this.size,
    required this.radius,
  });

  final String? url;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final safeUrl = sanitizeTvArtworkUrl(url);
    final placeholder = Container(
      width: size,
      height: size,
      color: const Color(0xFF1C2030),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: size * 0.42,
        color: Colors.white.withValues(alpha: 0.35),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: safeUrl == null
          ? placeholder
          : Image.network(
              safeUrl,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}
