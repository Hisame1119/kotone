import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/tap_target.dart';
import '../../../ytm/domain/ytm_models.dart';
import '../../../ytm/presentation/widgets/ytm_track_navigation.dart';

/// 「アーティスト ・ アルバム」の行を構成する断片。
///
/// [link] があるものは押すとその画面へ移動する名前、無いものは区切り文字
/// などの飾り。
@immutable
class TrackArtistAlbumSegment {
  const TrackArtistAlbumSegment(this.text, {this.link});

  final String text;
  final TrackArtistAlbumLinkTarget? link;
}

/// 名前を押したときの移動先。
@immutable
class TrackArtistAlbumLinkTarget {
  const TrackArtistAlbumLinkTarget.artist(this.artist) : isAlbum = false;
  const TrackArtistAlbumLinkTarget.album() : artist = null, isAlbum = true;

  /// 移動先のアーティスト。ID の無い曲では null（押した時に補って移動）。
  final YtmArtistRef? artist;
  final bool isAlbum;
}

/// 曲から「アーティスト ・ アルバム」の断片を組み立てる。表示と当たり判定で
/// 同じ並びを使う。
List<TrackArtistAlbumSegment> buildTrackArtistAlbumSegments(YtmTrack track) {
  final named = [
    for (final a in track.artists)
      if (a.name.isNotEmpty) a,
  ];
  final album = track.album?.trim() ?? '';
  final segments = <TrackArtistAlbumSegment>[];
  if (named.isNotEmpty) {
    for (var i = 0; i < named.length; i++) {
      if (i > 0) segments.add(const TrackArtistAlbumSegment('、'));
      segments.add(
        TrackArtistAlbumSegment(
          named[i].name,
          link: TrackArtistAlbumLinkTarget.artist(named[i]),
        ),
      );
    }
  } else if (track.artist.isNotEmpty) {
    // ID の無い曲: 押した時に watch-next で補って移動する。
    segments.add(
      TrackArtistAlbumSegment(
        track.artist,
        link: const TrackArtistAlbumLinkTarget.artist(null),
      ),
    );
  }
  if (album.isNotEmpty) {
    if (segments.isNotEmpty) {
      segments.add(const TrackArtistAlbumSegment(' • '));
    }
    segments.add(
      TrackArtistAlbumSegment(
        album,
        link: const TrackArtistAlbumLinkTarget.album(),
      ),
    );
  }
  if (segments.isEmpty) {
    segments.add(const TrackArtistAlbumSegment('YouTube Music'));
  }
  return segments;
}

TextSpan _buildSpan(List<TrackArtistAlbumSegment> segments) =>
    TextSpan(children: [for (final s in segments) TextSpan(text: s.text)]);

/// 「アーティスト ・ アルバム」の行の見た目（1 行・省略あり）。
///
/// 押す操作と読み上げは、タイトル列に重ねる [TrackArtistAlbumHitLayer] が
/// 受け持つ（行の高さだけでは 44pt のタップ領域が取れないため）。名前が
/// 1 つも無い行（YouTube Music の表示だけ）は、この行が読み上げを持つ。
class TrackArtistAlbumLine extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final segments = buildTrackArtistAlbumSegments(track);
    final text = Text.rich(
      _buildSpan(segments),
      key: const Key('player_artist_album_line'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      style: style,
    );
    final hasLinks = segments.any((s) => s.link != null);
    return hasLinks ? ExcludeSemantics(child: text) : text;
  }
}

/// タイトル列（曲名＋間隔＋[TrackArtistAlbumLine]）に重ねる当たり判定。
///
/// 列と同じ大きさで重ね、アーティスト行の各名前の文字の範囲に、下端を
/// 行の下端にそろえた高さ [kMinTapTarget] の透明な箱を置く。箱は上側で
/// 曲名の下部に重なる（曲名にはタップ操作が無い）。レイアウトは変えない。
/// 文字の範囲は描画側と同じ条件の [TextPainter] で求め、省略で見えない
/// 名前には箱を作らない。各箱が読み上げ（リンク）を持つ。
///
/// 描画側の [TrackArtistAlbumLine] は列の最後の子で、列の交差軸の揃え
/// （[centered] なら中央、そうでなければ開始側）に従う前提。
class TrackArtistAlbumHitLayer extends ConsumerWidget {
  const TrackArtistAlbumHitLayer({
    super.key,
    required this.track,
    required this.centered,
    this.style,
  });

  final YtmTrack track;
  final bool centered;
  final TextStyle? style;

  void _open(
    BuildContext context,
    WidgetRef ref,
    TrackArtistAlbumLinkTarget t,
  ) {
    if (t.isAlbum) {
      unawaited(goToTrackAlbum(context, ref, track));
    } else {
      unawaited(goToTrackArtist(context, ref, track, artist: t.artist));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final segments = buildTrackArtistAlbumSegments(track);
    if (!segments.any((s) => s.link != null)) return const SizedBox.shrink();
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    final textScaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (!maxWidth.isFinite || !height.isFinite || maxWidth <= 0) {
          return const SizedBox.shrink();
        }
        final painter = TextPainter(
          text: TextSpan(
            style: effectiveStyle,
            children: [for (final s in segments) TextSpan(text: s.text)],
          ),
          textAlign: centered ? TextAlign.center : TextAlign.start,
          textDirection: direction,
          textScaler: textScaler,
          maxLines: 1,
          ellipsis: '…',
        )..layout(maxWidth: maxWidth);
        // 描画側の行の左端（列の交差軸の揃えに合わせる）
        final lineLeft = centered
            ? (maxWidth - painter.width) / 2
            : (direction == TextDirection.rtl ? maxWidth - painter.width : 0.0);
        final boxHeight = height < kMinTapTarget ? height : kMinTapTarget;
        final boxes = <Widget>[];
        var offset = 0;
        for (var i = 0; i < segments.length; i++) {
          final segment = segments[i];
          final start = offset;
          offset += segment.text.length;
          final link = segment.link;
          if (link == null) continue;
          final rects = painter.getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: offset),
          );
          if (rects.isEmpty) continue;
          var left = double.infinity;
          var right = double.negativeInfinity;
          for (final r in rects) {
            if (r.left < left) left = r.left;
            if (r.right > right) right = r.right;
          }
          // 省略で切られた先の名前は、範囲が表示幅の外か幅ほぼ 0 になる
          left = left.clamp(0.0, painter.width);
          right = right.clamp(0.0, painter.width);
          if (right - left < 1) continue;
          boxes.add(
            Positioned(
              key: Key('player_artist_album_hit_$i'),
              left: lineLeft + left,
              width: right - left,
              bottom: 0,
              height: boxHeight,
              child: Semantics(
                link: true,
                label: segment.text,
                onTap: () => _open(context, ref, link),
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _open(context, ref, link),
                ),
              ),
            ),
          );
        }
        painter.dispose();
        return Stack(children: boxes);
      },
    );
  }
}
