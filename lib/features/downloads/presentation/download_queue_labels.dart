import '../../../l10n/generated/app_localizations.dart';
import '../../../l10n/locale_format.dart';
import '../domain/download_models.dart';

/// ダウンロードキューの状態ラベル。待機中は順序付き、実行中は局面
/// （取得中／保存中）と進捗で区別する。ジャケット待ちは保存局面として
/// 「保存中」に寄せる。
String downloadQueueStatusLabel(
  AppLocalizations l10n,
  DownloadQueueEntry entry,
) {
  if (entry.isWaiting) {
    return l10n.downloadsQueueWaiting(entry.waitingPosition ?? 1);
  }
  final percent = formatLocalePercent(l10n.localeName, entry.progress);
  return switch (entry.phase) {
    DownloadPhase.normal => l10n.downloadsQueueDownloading(percent),
    DownloadPhase.artwork ||
    DownloadPhase.saving => l10n.downloadsQueueSaving(percent),
  };
}

/// Summary label for the smart download queue on the Downloads page.
/// During checking, keeps the default summary label.
String smartDownloadQueueSummaryLabel(
  AppLocalizations l10n, {
  required int count,
  required SmartDownloadHoldReason holdReason,
}) {
  return switch (holdReason) {
    SmartDownloadHoldReason.waitingForWifi =>
      l10n.downloadsQueueSmartWaitingWifi(count),
    SmartDownloadHoldReason.offline => l10n.downloadsQueueSmartWaitingOffline(
      count,
    ),
    SmartDownloadHoldReason.none ||
    SmartDownloadHoldReason.checking => l10n.downloadsQueueSmartSummary(count),
  };
}

/// Hold reason label shown in settings while smart downloads wait for Wi-Fi or
/// an internet connection. Returns null when no hold message should be shown.
String? smartDownloadHoldLabel(
  AppLocalizations l10n, {
  required int count,
  required SmartDownloadHoldReason holdReason,
}) {
  if (count <= 0) return null;
  return switch (holdReason) {
    SmartDownloadHoldReason.waitingForWifi =>
      l10n.downloadsQueueSmartWaitingWifi(count),
    SmartDownloadHoldReason.offline => l10n.downloadsQueueSmartWaitingOffline(
      count,
    ),
    SmartDownloadHoldReason.none || SmartDownloadHoldReason.checking => null,
  };
}
