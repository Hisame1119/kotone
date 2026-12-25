import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_message.dart';
import '../../../core/diagnostics/device_log.dart';
import '../../../core/platform/tv_platform.dart';
import '../domain/update_models.dart';

/// Lifecycle phase of an in-app Android TV APK self-update.
enum TvUpdatePhase {
  idle,
  checking,
  permissionRequired,
  downloading,
  verifying,
  readyToInstall,
  metadataUnavailable,
  upToDate,
  cancelled,
  error,
}

/// Progress snapshot reported during TV APK download and verification.
class TvUpdateProgress {
  const TvUpdateProgress({
    required this.phase,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.message,
  });

  final TvUpdatePhase phase;
  final int receivedBytes;
  final int totalBytes;
  final AppMessage? message;

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
}

/// Final outcome of a TV APK self-update attempt.
class TvUpdateResult {
  const TvUpdateResult({
    required this.phase,
    this.message,
    this.installedApkPath,
  });

  final TvUpdatePhase phase;
  final AppMessage? message;
  final String? installedApkPath;

  bool get isSuccess => phase == TvUpdatePhase.readyToInstall;
}

/// Downloads, cryptographically verifies (size + SHA-256), and launches the
/// Android package installer for TV in-app self-updates.
class TvApkUpdater {
  TvApkUpdater({required this.dio, required this.platform});

  final Dio dio;
  final TvPlatformService platform;

  Future<TvUpdateResult> downloadAndInstall({
    required LatestVersion latest,
    required int currentBuildNumber,
    CancelToken? cancelToken,
    void Function(TvUpdateProgress progress)? onProgress,
  }) async {
    final validation = validateAndroidApkForSelfUpdate(
      latest: latest,
      currentBuildNumber: currentBuildNumber,
    );
    if (!validation.isValid) {
      switch (validation.failure!) {
        case TvApkValidationFailure.notNewer:
          DeviceLog.write('tv-update', 'skip not_newer');
          const msg = AppMessage(AppMessageKind.tvUpdateNoNewerVersion);
          onProgress?.call(
            const TvUpdateProgress(phase: TvUpdatePhase.upToDate, message: msg),
          );
          return const TvUpdateResult(
            phase: TvUpdatePhase.upToDate,
            message: msg,
          );
        case TvApkValidationFailure.metadataUnavailable:
        case TvApkValidationFailure.invalidMetadata:
          DeviceLog.write('tv-update', 'fail metadata_unavailable');
          const msg = AppMessage(AppMessageKind.tvUpdateMetadataUnavailable);
          onProgress?.call(
            const TvUpdateProgress(
              phase: TvUpdatePhase.metadataUnavailable,
              message: msg,
            ),
          );
          return const TvUpdateResult(
            phase: TvUpdatePhase.metadataUnavailable,
            message: msg,
          );
      }
    }

    final validated = validation.update!;

    final canInstall = await platform.canRequestPackageInstalls();
    if (!canInstall) {
      DeviceLog.write('tv-update', 'blocked permission_required');
      const msg = AppMessage(AppMessageKind.tvUpdatePermissionRequired);
      onProgress?.call(
        const TvUpdateProgress(
          phase: TvUpdatePhase.permissionRequired,
          message: msg,
        ),
      );
      return const TvUpdateResult(
        phase: TvUpdatePhase.permissionRequired,
        message: msg,
      );
    }

    final cacheDirPath = await platform.getUpdateCacheDir();
    if (cacheDirPath == null || cacheDirPath.isEmpty) {
      DeviceLog.write('tv-update', 'fail storage_unavailable');
      const msg = AppMessage(AppMessageKind.tvUpdateStorageUnavailable);
      onProgress?.call(
        const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
      );
      return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
    }

    final cacheDir = Directory(cacheDirPath);
    try {
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
      await _cleanupOldUpdateFiles(cacheDir);
    } catch (_) {
      DeviceLog.write('tv-update', 'fail storage_prepare');
      const msg = AppMessage(AppMessageKind.tvUpdateStorageUnavailable);
      onProgress?.call(
        const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
      );
      return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
    }

    final baseName = 'kotone-update-${validated.buildNumber}.apk';
    final partFile = File(
      '${cacheDir.path}${Platform.pathSeparator}$baseName.part',
    );
    final finalFile = File(
      '${cacheDir.path}${Platform.pathSeparator}$baseName',
    );

    onProgress?.call(
      TvUpdateProgress(
        phase: TvUpdatePhase.downloading,
        receivedBytes: 0,
        totalBytes: validated.expectedSize,
      ),
    );
    DeviceLog.write(
      'tv-update',
      'start expected_bytes=${validated.expectedSize}',
    );

    IOSink? sink;
    try {
      final response = await dio.get<ResponseBody>(
        validated.downloadUri.toString(),
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          maxRedirects: 5,
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(minutes: 5),
        ),
      );

      final finalUri = response.realUri;
      if (finalUri.scheme != 'https' || finalUri.host != kTvUpdateAllowedHost) {
        DeviceLog.write('tv-update', 'fail redirect_rejected');
        await _safeDelete(partFile);
        const msg = AppMessage(AppMessageKind.tvUpdateDownloadFailed);
        onProgress?.call(
          const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
        );
        return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
      }

      final body = response.data;
      if (body == null) {
        DeviceLog.write('tv-update', 'fail empty_body');
        await _safeDelete(partFile);
        const msg = AppMessage(AppMessageKind.tvUpdateDownloadFailed);
        onProgress?.call(
          const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
        );
        return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
      }

      final digestSink = _SingleDigestSink();
      final hashInput = sha256.startChunkedConversion(digestSink);
      final activeSink = partFile.openWrite();
      sink = activeSink;

      var received = 0;
      await for (final chunk in body.stream) {
        if (cancelToken?.isCancelled ?? false) {
          throw DioException.requestCancelled(
            requestOptions: response.requestOptions,
            reason: 'cancelled',
          );
        }
        received += chunk.length;
        if (received > validated.expectedSize ||
            received > kTvUpdateMaxApkBytes) {
          await activeSink.close();
          sink = null;
          await _safeDelete(partFile);
          DeviceLog.write('tv-update', 'fail size_exceeded');
          const msg = AppMessage(AppMessageKind.tvUpdateVerificationFailed);
          onProgress?.call(
            const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
          );
          return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
        }
        activeSink.add(chunk);
        hashInput.add(chunk);
        onProgress?.call(
          TvUpdateProgress(
            phase: TvUpdatePhase.downloading,
            receivedBytes: received,
            totalBytes: validated.expectedSize,
          ),
        );
      }

      onProgress?.call(
        TvUpdateProgress(
          phase: TvUpdatePhase.verifying,
          receivedBytes: received,
          totalBytes: validated.expectedSize,
        ),
      );

      await activeSink.flush();
      await activeSink.close();
      sink = null;
      hashInput.close();

      final actualSize = await partFile.length();
      final actualHash = digestSink.digest?.toString().toLowerCase();
      if (received != validated.expectedSize ||
          actualSize != validated.expectedSize ||
          actualHash != validated.expectedSha256Lower) {
        await _safeDelete(partFile);
        DeviceLog.write('tv-update', 'fail verification_mismatch');
        const msg = AppMessage(AppMessageKind.tvUpdateVerificationFailed);
        onProgress?.call(
          const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
        );
        return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
      }

      if (await finalFile.exists()) {
        await _safeDelete(finalFile);
      }
      await partFile.rename(finalFile.path);
      DeviceLog.write('tv-update', 'verified bytes=$actualSize');

      final launched = await platform.installApk(finalFile.path);
      if (!launched) {
        DeviceLog.write('tv-update', 'fail install_launch');
        const msg = AppMessage(AppMessageKind.tvUpdateInstallFailed);
        onProgress?.call(
          const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
        );
        return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
      }

      DeviceLog.write('tv-update', 'install_launched');
      onProgress?.call(
        TvUpdateProgress(
          phase: TvUpdatePhase.readyToInstall,
          receivedBytes: actualSize,
          totalBytes: actualSize,
        ),
      );
      return TvUpdateResult(
        phase: TvUpdatePhase.readyToInstall,
        installedApkPath: finalFile.path,
      );
    } on DioException catch (e) {
      await _safeClose(sink);
      await _safeDelete(partFile);
      if (e.type == DioExceptionType.cancel) {
        DeviceLog.write('tv-update', 'cancelled');
        onProgress?.call(
          const TvUpdateProgress(phase: TvUpdatePhase.cancelled),
        );
        return const TvUpdateResult(phase: TvUpdatePhase.cancelled);
      }
      DeviceLog.write('tv-update', 'fail network_error');
      const msg = AppMessage(AppMessageKind.tvUpdateDownloadFailed);
      onProgress?.call(
        const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
      );
      return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
    } catch (_) {
      await _safeClose(sink);
      await _safeDelete(partFile);
      DeviceLog.write('tv-update', 'fail unexpected');
      const msg = AppMessage(AppMessageKind.tvUpdateDownloadFailed);
      onProgress?.call(
        const TvUpdateProgress(phase: TvUpdatePhase.error, message: msg),
      );
      return const TvUpdateResult(phase: TvUpdatePhase.error, message: msg);
    }
  }

  Future<void> _cleanupOldUpdateFiles(Directory dir) async {
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (lower.endsWith('.apk') || lower.endsWith('.part')) {
        await _safeDelete(entity);
      }
    }
  }

  Future<void> _safeClose(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {}
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? digest;

  @override
  void add(Digest data) {
    digest = data;
  }

  @override
  void close() {}
}

final tvApkUpdaterProvider = Provider<TvApkUpdater>((ref) {
  final dio = Dio();
  ref.onDispose(dio.close);
  return TvApkUpdater(dio: dio, platform: ref.watch(tvPlatformServiceProvider));
});
