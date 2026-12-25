import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tv_login_client.dart';
import 'tv_login_discovery.dart';

final tvLoginDiscoveryScannerProvider = Provider<TvLoginDiscoveryScanner>(
  (ref) => const TvLoginDiscoveryScanner(),
);

final tvLoginClientProvider = Provider<TvLoginClient>((ref) {
  final client = TvLoginClient();
  ref.onDispose(client.dispose);
  return client;
});
