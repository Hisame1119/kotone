import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../app/dio_provider.dart';
import '../../data/update_channel_store.dart';
import '../../data/update_checker.dart';
import '../../domain/update_models.dart';

/// 受け取り方の選択の保存先と旧版の認証情報の後始末。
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

/// ビルドへ埋め込まれた種別。テストでは差し替える。
final embeddedBuildChannelProvider = Provider<BuildChannel>((ref) {
  return parseEmbeddedBuildChannel(embeddedBuildChannelValue);
});

/// インストール済みビルドの素性（設定のバージョン行の表示判定）。
///
/// 埋め込み種別が確定していればそれを使い、不明な場合は記録済みの
/// 安定版ビルド番号と自ビルド番号を照合する。記録は起動時の更新確認で
/// 更新され、更新完了時にホストがこのプロバイダを無効化するため、
/// 取得前に古い記録で判定済みでも取得完了後に再判定される。
/// 判定できない場合は [BuildChannel.unknown]（通常表記）。
final installedBuildChannelProvider = FutureProvider<BuildChannel>((ref) async {
  final embedded = ref.watch(embeddedBuildChannelProvider);
  if (embedded != BuildChannel.unknown) return embedded;
  final info = await ref.watch(packageInfoProvider.future);
  final stableBuild = await ref
      .watch(updateCheckerProvider)
      .loadCachedStableBuildNumber();
  return resolveInstalledBuildChannel(
    embedded: embedded,
    currentBuildNumber: int.tryParse(info.buildNumber),
    stableBuildNumber: stableBuild,
  );
});
