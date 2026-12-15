import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_track_navigation.dart';

/// 「アーティスト ・ アルバム」の行。各名前を押すとその画面へ移動する
/// （全画面プレイヤーは移動時に閉じる）。
class TrackArtistAlbumLine extends ConsumerStatefulWidget {
  const TrackArtistAlbumLine({
    super.key,
    required this.track,
    this.style,
    this.textAlign = TextAlign.start,
  });

  final YtmTrack track;
  final TextStyle? style;
  final TextAlign textAlign;

  @override
  ConsumerState<TrackArtistAlbumLine> createState() =>
      _TrackArtistAlbumLineState();
}

class _TrackArtistAlbumLineState extends ConsumerState<TrackArtistAlbumLine> {
  final List<TapGestureRecognizer> _recognizers = [];
  List<InlineSpan> _spans = const [];

  @override
  void initState() {
    super.initState();
    _rebuildSpans();
  }

  @override
  void didUpdateWidget(covariant TrackArtistAlbumLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 再生位置の更新などで親が頻繁に作り直されても、押している最中の
    // recognizer を捨てないよう、曲が変わった時だけ作り直す。
    if (oldWidget.track != widget.track) _rebuildSpans();
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _onTap(VoidCallback action) {
    final recognizer = TapGestureRecognizer()..onTap = action;
    _recognizers.add(recognizer);
    return recognizer;
  }

  void _rebuildSpans() {
    _disposeRecognizers();
    final track = widget.track;
    final named = [
      for (final a in track.artists)
        if (a.name.isNotEmpty) a,
    ];
    final album = track.album?.trim() ?? '';
    final spans = <InlineSpan>[];
    if (named.isNotEmpty) {
      for (var i = 0; i < named.length; i++) {
        if (i > 0) spans.add(const TextSpan(text: '、'));
        final artist = named[i];
        spans.add(
          TextSpan(
            text: artist.name,
            recognizer: _onTap(
              () => unawaited(
                goToTrackArtist(context, ref, widget.track, artist: artist),
              ),
            ),
          ),
        );
      }
    } else if (track.artist.isNotEmpty) {
      // ID の無い曲: 押した時に watch-next で補って移動する。
      spans.add(
        TextSpan(
          text: track.artist,
          recognizer: _onTap(
            () => unawaited(goToTrackArtist(context, ref, widget.track)),
          ),
        ),
      );
    }
    if (album.isNotEmpty) {
      if (spans.isNotEmpty) spans.add(const TextSpan(text: ' • '));
      spans.add(
        TextSpan(
          text: album,
          recognizer: _onTap(
            () => unawaited(goToTrackAlbum(context, ref, widget.track)),
          ),
        ),
      );
    }
    if (spans.isEmpty) spans.add(const TextSpan(text: 'YouTube Music'));
    _spans = spans;
  }

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: _spans),
      key: const Key('player_artist_album_line'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: widget.textAlign,
      style: widget.style,
    );
  }
}
