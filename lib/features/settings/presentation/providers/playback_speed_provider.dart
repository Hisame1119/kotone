import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../l10n/locale_format.dart';
import '../../../player/presentation/providers/player_providers.dart';

/// 再生速度（セッション限り・起動ごとに 1.0x へ戻る）。
class PlaybackSpeedNotifier extends Notifier<double> {
  static const double minSpeed = 0.5;
  static const double maxSpeed = 2.0;
  static const double defaultSpeed = 1.0;
  static const List<double> presets = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  double build() => defaultSpeed;

  /// 再生速度を設定し、現在のオーディオバックエンドへ即時適用する。
  Future<void> setSpeed(double speed) async {
    if (speed.isNaN || speed.isInfinite) return;
    final snapped = ((speed * 20).round() / 20.0)
        .clamp(minSpeed, maxSpeed)
        .toDouble();
    state = snapped;
    try {
      await ref.read(audioBackendProvider).setSpeed(snapped);
    } catch (_) {
      // バックエンド未初期化・非対応環境でもアプリを落とさない。
    }
    try {
      await ref.read(videoBackendProvider).setSpeed(snapped);
    } catch (_) {
      // Video backend may be uninitialized or unsupported on this platform.
    }
  }

  Future<void> reset() => setSpeed(defaultSpeed);
}

final playbackSpeedProvider = NotifierProvider<PlaybackSpeedNotifier, double>(
  PlaybackSpeedNotifier.new,
);

/// 再生速度の表示ラベル（例: `1.0x`, `1.25x`）。
String formatPlaybackSpeed(String localeName, double speed) {
  final rounded = (speed * 100).round();
  final fractionDigits = rounded % 10 == 0 ? 1 : 2;
  final value = formatLocaleDecimal(
    localeName,
    rounded / 100,
    fractionDigits: fractionDigits,
  );
  return '${value}x';
}
