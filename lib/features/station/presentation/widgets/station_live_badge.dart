import 'package:material_ui/material_ui.dart';

import '../../../../l10n/app_l10n.dart';

/// ステーション・配信中ライブの LIVE バッジ。
class StationLiveBadge extends StatelessWidget {
  const StationLiveBadge({super.key, this.compact = false});

  final bool compact;

  /// 配信中を示す赤（表示テーマにかかわらず同じ）。
  static const Color liveColor = Color(0xFFE53935);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: const Key('station_live_badge'),
      decoration: BoxDecoration(
        color: liveColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 4 : 6,
          vertical: compact ? 1 : 2,
        ),
        child: Text(
          context.l10n.stationLiveBadge,
          maxLines: 1,
          style: TextStyle(
            fontSize: compact ? 9.5 : 11,
            height: 1.2,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.3,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
