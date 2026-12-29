import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../ytm/domain/ytm_models.dart';

/// Stations the user does not want to see, newest first. Kept on the device for
/// all accounts and left out of the settings backup.
class StationHiddenStore {
  const StationHiddenStore();

  static const String storageKey = 'station_hidden_v1';
  static const int maxEntries = 200;

  Future<List<YtmTrack>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final result = <YtmTrack>[];
      for (final entry in prefs.getStringList(storageKey) ?? const <String>[]) {
        try {
          final track = YtmTrack.fromJson(
            Map<String, dynamic>.from(jsonDecode(entry) as Map),
          );
          if (track.videoId.isNotEmpty) result.add(track);
        } catch (_) {
          // Skip a broken entry.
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
        for (final t in tracks) jsonEncode(t.toJson()),
      ]);
    } catch (_) {}
  }
}
