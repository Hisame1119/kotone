import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../providers/update_providers.dart';

/// バージョン表示行。表示バージョンとビルド番号は分けて出す。
///
/// [showBuild] が true のとき（設定の詳細表示）だけ、ビルド番号を
/// 小さく添える。取得できない場合は何も出さない。
class VersionLine extends ConsumerWidget {
  const VersionLine({super.key, this.showBuild = false});

  final bool showBuild;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(packageInfoProvider).value;
    if (info == null) return const SizedBox.shrink();
    final surface = context.kotoneTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Kotone バージョン ${info.version} (beta)',
          key: const Key('settings_version_line'),
          style: TextStyle(fontSize: 12.5, color: surface.fg(0.60)),
        ),
        if (showBuild && info.buildNumber.isNotEmpty)
          Text(
            'ビルド ${info.buildNumber}',
            key: const Key('settings_build_line'),
            style: TextStyle(fontSize: 10.5, color: surface.fg(0.42)),
          ),
      ],
    );
  }
}
