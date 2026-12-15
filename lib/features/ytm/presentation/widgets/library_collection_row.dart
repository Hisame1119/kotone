import 'package:material_ui/material_ui.dart';

import '../../../../app/ui_motion.dart';

/// ライブラリ・「ダウンロード」タブのまとまり（アルバム・プレイリスト・
/// アーティスト）の 1 行。寸法・文字は曲の行（`YtmTrackTile`）と同じ。
/// 右端は 3 点のボタンで、長押しでも同じメニューを開く。
class LibraryCollectionRow extends StatefulWidget {
  const LibraryCollectionRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.artwork,
    required this.onTap,
    required this.onMenu,
    this.leadingMark,
    this.isPinned = false,
  });

  final String title;
  final String subtitle;

  /// 52×52 の画像。
  final Widget artwork;
  final VoidCallback onTap;

  /// メニューを開く。[anchor] はメニューを出す位置の基準の部品、[at] は
  /// 長押しした位置（3 点のボタンでは null）。
  final void Function(BuildContext anchor, Offset? at) onMenu;

  /// 副題の先頭の印（保存済みの ✓、スマートダウンロードの ✨）。
  final IconData? leadingMark;
  final bool isPinned;

  @override
  State<LibraryCollectionRow> createState() => _LibraryCollectionRowState();
}

class _LibraryCollectionRowState extends State<LibraryCollectionRow> {
  Offset? _pressPosition;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Stack(
      children: [
        InkWell(
          onTap: widget.onTap,
          onTapDown: (details) => _pressPosition = details.globalPosition,
          onLongPress: () => widget.onMenu(context, _pressPosition),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                widget.artwork,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: (textTheme.bodyLarge ?? const TextStyle())
                            .copyWith(
                              fontWeight: FontWeight.w500,
                              color: Colors.white,
                            ),
                      ),
                      if (widget.subtitle.isNotEmpty ||
                          widget.leadingMark != null) ...[
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            if (widget.leadingMark != null) ...[
                              Icon(
                                widget.leadingMark,
                                size: 13,
                                color: Colors.white.withValues(alpha: 0.65),
                              ),
                              const SizedBox(width: 4),
                            ],
                            Expanded(
                              child: Text(
                                widget.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: Colors.white.withValues(alpha: 0.65),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                Builder(
                  builder: (buttonContext) => IconButton(
                    key: const Key('library_collection_menu_btn'),
                    tooltip: 'メニュー',
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: Colors.white.withValues(alpha: 0.68),
                    ),
                    onPressed: () => widget.onMenu(buttonContext, null),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.isPinned)
          const Positioned(left: 12, top: 4, child: LibraryPinBadge(size: 11)),
      ],
    );
  }
}

/// ピン止め済みの印（画像の左上の小さなピン）。
class LibraryPinBadge extends StatelessWidget {
  const LibraryPinBadge({super.key, this.size = 13});

  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        key: const Key('library_pin_badge'),
        padding: EdgeInsets.all(size >= 13 ? 4 : 3),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.7),
          shape: BoxShape.circle,
        ),
        child: Icon(Icons.push_pin_rounded, size: size, color: Colors.white),
      ),
    );
  }
}

/// グリッド表示のカード（プレイリストのグリッドと同じ寸法・文字）。
/// 長押しで 3 点メニューと同じメニューを開く。
class LibraryGridCard extends StatefulWidget {
  const LibraryGridCard({
    super.key,
    required this.artwork,
    required this.title,
    required this.subtitle,
    required this.onTap,
    required this.onLongPressAt,
    this.leadingMark,
    this.isPinned = false,
    this.artworkKey,
  });

  final Widget artwork;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final void Function(BuildContext anchor, Offset? at) onLongPressAt;
  final IconData? leadingMark;
  final bool isPinned;

  /// 再生時の飛行遷移で画像の位置を測るためのキー。
  final GlobalKey? artworkKey;

  @override
  State<LibraryGridCard> createState() => _LibraryGridCardState();
}

class _LibraryGridCardState extends State<LibraryGridCard> {
  Offset? _pressPosition;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final subtitleColor = Colors.white.withValues(alpha: 0.62);
    return TactileScaleTap(
      pressedScale: 0.96,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: widget.onTap,
        onTapDown: (details) => _pressPosition = details.globalPosition,
        onLongPress: () => widget.onLongPressAt(context, _pressPosition),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                KeyedSubtree(key: widget.artworkKey, child: widget.artwork),
                if (widget.isPinned)
                  const Positioned(top: 6, left: 6, child: LibraryPinBadge()),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            if (widget.subtitle.isNotEmpty || widget.leadingMark != null)
              Row(
                children: [
                  if (widget.leadingMark != null) ...[
                    Icon(widget.leadingMark, size: 12, color: subtitleColor),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: subtitleColor,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
