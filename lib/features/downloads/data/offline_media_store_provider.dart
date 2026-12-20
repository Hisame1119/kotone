import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'offline_media_store.dart';

/// オフライン保存ストアのプロバイダ。
///
/// ピン止め側（ytm_providers）からも循環なしに読めるよう、ダウンロード
/// コントローラに依存しない下位層へ置く。
final offlineMediaStoreProvider = Provider<OfflineMediaStore>((ref) {
  final store = createOfflineMediaStore();
  ref.onDispose(() {
    store.dispose();
  });
  return store;
});
