import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../ytm/domain/ytm_models.dart';
import '../domain/station_identity.dart';

/// 自分で選んで開いたステーション（新しい順、最大 [maxEntries] 件）。
///
/// ステーションページの一覧の「履歴」に使う。スワイプで通っただけの局と、
/// ステーション以外の配信中ライブは入れない。
class StationHistoryStore {
  const StationHistoryStore();

  static const String storageKey = 'station_opened_v1';

  /// Also held stations that were only swiped past, so it is not read anymore.
  static const String _oldStorageKey = 'station_history_v1';
  static const int maxEntries = 30;

  Future<List<YtmTrack>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_oldStorageKey);
      final raw = prefs.getStringList(storageKey) ?? const <String>[];
      final result = <YtmTrack>[];
      for (final entry in raw) {
        try {
          final decoded = jsonDecode(entry);
          if (decoded is! Map) continue;
          final track = YtmTrack.fromJson(Map<String, dynamic>.from(decoded));
          if (track.videoId.isEmpty || !track.isStation) continue;
          result.add(track);
        } catch (_) {
          // 壊れた 1 件は読み飛ばす。
        }
      }
      return result;
    } catch (_) {
      return const [];
    }
  }

  Future<void> save(List<YtmTrack> tracks) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(storageKey, [
        for (final t in tracks.take(maxEntries)) jsonEncode(t.toJson()),
      ]);
    } catch (_) {}
  }

  /// [track] を先頭へ入れた新しい一覧を返す（同じ局は新しい方だけを残す）。
  static List<YtmTrack> prepend(List<YtmTrack> current, YtmTrack track) {
    return [
      track,
      for (final t in current)
        if (!isSameStation(t, track)) t,
    ].take(maxEntries).toList(growable: false);
  }
}
