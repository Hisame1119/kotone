import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../app/dio_provider.dart';
import '../../data/update_channel_store.dart';
import '../../data/update_checker.dart';
import '../../domain/update_models.dart';

/// 受け取り方の選択と認証情報の保存先。
final updateChannelStoreProvider = Provider<UpdateChannelStore>((ref) {
  return UpdateChannelStore();
});

/// アップデート確認プロバイダ。
final updateCheckerProvider = Provider<UpdateChecker>((ref) {
  return UpdateChecker(
    dio: ref.watch(dioProvider),
    channelStore: ref.watch(updateChannelStoreProvider),
  );
});

/// 自アプリのバージョン情報。設定画面の表示とアップデート確認で共有する。
final packageInfoProvider = FutureProvider<PackageInfo>((ref) {
  return PackageInfo.fromPlatform();
});

/// アップデートの受け取り方の選択。初期値は通常。
class UpdateChannelNotifier extends Notifier<UpdateChannel> {
  bool _userChanged = false;

  @override
  UpdateChannel build() {
    unawaited(_load());
    return UpdateChannel.standard;
  }

  Future<void> _load() async {
    final channel = await ref.read(updateChannelStoreProvider).loadChannel();
    if (!ref.mounted || _userChanged) return;
    state = channel;
  }

  Future<void> setChannel(UpdateChannel channel) async {
    _userChanged = true;
    state = channel;
    try {
      await ref.read(updateChannelStoreProvider).saveChannel(channel);
    } catch (_) {}
  }
}

final updateChannelProvider =
    NotifierProvider<UpdateChannelNotifier, UpdateChannel>(
      UpdateChannelNotifier.new,
    );
