import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/core/app_message.dart';
import 'package:ytm_lyrics_ios/core/diagnostics/device_log.dart';
import 'package:ytm_lyrics_ios/core/platform/tv_platform.dart';
import 'package:ytm_lyrics_ios/features/update/data/tv_apk_updater.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';

class _FakeTvPlatform implements TvPlatformService {
  _FakeTvPlatform({required this.cacheDir, this.canInstall = true});

  final String? cacheDir;
  bool canInstall;
  String? installedPath;

  @override
  Future<bool> isTv() async => true;

  @override
  Future<String> getDeviceName() async => 'Google TV';

  @override
  Future<String?> takeInitialTvLoginLink() async => null;

  @override
  Stream<String> get tvLoginLinksStream => const Stream<String>.empty();

  @override
  Future<String?> getUpdateCacheDir() async => cacheDir;

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<bool> openUnknownAppSourcesSettings() async => true;

  @override
  Future<bool> installApk(String path) async {
    installedPath = path;
    return true;
  }
}

class _FakeStreamAdapter implements HttpClientAdapter {
  _FakeStreamAdapter({required this.chunks, this.redirectUri});

  final List<List<int>> chunks;
  final Uri? redirectUri;
  int requestCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    final controller = StreamController<Uint8List>();
    unawaited(() async {
      try {
        for (final chunk in chunks) {
          if (controller.isClosed) return;
          controller.add(Uint8List.fromList(chunk));
        }
      } finally {
        if (!controller.isClosed) {
          await controller.close();
        }
      }
    }());
    final redirects = redirectUri == null
        ? <RedirectRecord>[]
        : <RedirectRecord>[RedirectRecord(302, 'GET', redirectUri!)];
    return ResponseBody(
      controller.stream,
      200,
      isRedirect: redirects.isNotEmpty,
      redirects: redirects,
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(() {
    DeviceLog.clearForTest();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('LatestVersion androidAsset parsing and channel preservation', () {
    test('tryParse handles both standard (no assets) and early (with assets.android)', () {
      final standard = LatestVersion.tryParse({
        'version': '0.2.2',
        'buildNumber': 300,
        'commitTitle': 'stable release',
      });
      expect(standard, isNotNull);
      expect(standard!.androidAsset, isNull);

      final early = LatestVersion.tryParse({
        'version': '0.2.2',
        'buildNumber': 323,
        'commitTitle': 'nightly',
        'assets': {
          'android': {
            'file': 'kotone.apk',
            'buildNumber': 323,
            'size': 85029850,
            'sha256': '2dddd80a09de6eb93d0de5ac4f3bf92a4630f38009070dce6e722eb31412d464',
          },
        },
      });
      expect(early, isNotNull);
      expect(early!.androidAsset, isNotNull);
      expect(early.androidAsset!.file, 'kotone.apk');
      expect(early.androidAsset!.buildNumber, 323);
      expect(early.androidAsset!.size, 85029850);

      // copyWith(channel: ...) must preserve androidAsset!
      final copied = early.copyWith(channel: UpdateChannel.early);
      expect(copied.channel, UpdateChannel.early);
      expect(copied.androidAsset, same(early.androidAsset));
    });

    test('UpdateChecker.check and fetchLatestForSelectedChannel preserve androidAsset', () async {
      final store = UpdateChannelStore();
      await store.saveChannel(UpdateChannel.early);
      final expectedHash = 'a' * 64;
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: store,
        fetcher: (channel) async => LatestVersion(
          version: '0.2.3',
          buildNumber: 350,
          commitTitle: 'nightly',
          androidAsset: AndroidApkAsset(
            file: 'kotone.apk',
            buildNumber: 350,
            size: 12345,
            sha256: expectedHash,
          ),
        ),
      );

      final fromCheck = await checker.check(currentBuildNumber: 320);
      expect(fromCheck, isNotNull);
      expect(fromCheck!.channel, UpdateChannel.early);
      expect(fromCheck.androidAsset?.sha256, expectedHash);

      final fromManual = await checker.fetchLatestForSelectedChannel();
      expect(fromManual, isNotNull);
      expect(fromManual!.channel, UpdateChannel.early);
      expect(fromManual.androidAsset?.sha256, expectedHash);
    });
  });

  group('validateAndroidApkForSelfUpdate fail-closed rules', () {
    final validHash = sha256.convert([1, 2, 3, 4]).toString();

    LatestVersion makeLatest({
      int buildNumber = 350,
      UpdateChannel channel = UpdateChannel.early,
      AndroidApkAsset? asset,
      bool omitAsset = false,
    }) {
      return LatestVersion(
        version: '0.2.3',
        buildNumber: buildNumber,
        commitTitle: 'test',
        channel: channel,
        androidAsset: omitAsset
            ? null
            : (asset ??
                  AndroidApkAsset(
                    file: 'kotone.apk',
                    buildNumber: buildNumber,
                    size: 4,
                    sha256: validHash,
                  )),
      );
    }

    test('accepts valid early and standard assets with strict HTTPS URI', () {
      final early = validateAndroidApkForSelfUpdate(
        latest: makeLatest(channel: UpdateChannel.early),
        currentBuildNumber: 300,
      );
      expect(early.isValid, isTrue);
      expect(
        early.update!.downloadUri.toString(),
        'https://kotone.hisameria.com/early/kotone.apk',
      );

      final std = validateAndroidApkForSelfUpdate(
        latest: makeLatest(channel: UpdateChannel.standard),
        currentBuildNumber: 300,
      );
      expect(std.isValid, isTrue);
      expect(
        std.update!.downloadUri.toString(),
        'https://kotone.hisameria.com/kotone.apk',
      );
    });

    test('rejects downgrade/same build, missing metadata, path traversal, and bad hash/size', () {
      expect(
        validateAndroidApkForSelfUpdate(
          latest: makeLatest(buildNumber: 300),
          currentBuildNumber: 300,
        ).failure,
        TvApkValidationFailure.notNewer,
      );
      expect(
        validateAndroidApkForSelfUpdate(
          latest: makeLatest(buildNumber: 299),
          currentBuildNumber: 300,
        ).failure,
        TvApkValidationFailure.notNewer,
      );
      expect(
        validateAndroidApkForSelfUpdate(
          latest: makeLatest(omitAsset: true),
          currentBuildNumber: 300,
        ).failure,
        TvApkValidationFailure.metadataUnavailable,
      );
      expect(
        validateAndroidApkForSelfUpdate(
          latest: makeLatest(
            asset: AndroidApkAsset(
              file: '../evil.apk',
              buildNumber: 350,
              size: 100,
              sha256: validHash,
            ),
          ),
          currentBuildNumber: 300,
        ).failure,
        TvApkValidationFailure.invalidMetadata,
      );
      expect(
        validateAndroidApkForSelfUpdate(
          latest: makeLatest(
            asset: AndroidApkAsset(
              file: 'kotone.apk',
              buildNumber: 349,
              size: 100,
              sha256: validHash,
            ),
          ),
          currentBuildNumber: 300,
        ).failure,
        TvApkValidationFailure.invalidMetadata,
      );
      expect(
        validateAndroidApkForSelfUpdate(
          latest: makeLatest(
            asset: AndroidApkAsset(
              file: 'kotone.apk',
              buildNumber: 350,
              size: kTvUpdateMaxApkBytes + 1,
              sha256: validHash,
            ),
          ),
          currentBuildNumber: 300,
        ).failure,
        TvApkValidationFailure.invalidMetadata,
      );
      expect(
        validateAndroidApkForSelfUpdate(
          latest: makeLatest(
            asset: const AndroidApkAsset(
              file: 'kotone.apk',
              buildNumber: 350,
              size: 100,
              sha256: 'not-a-sha256',
            ),
          ),
          currentBuildNumber: 300,
        ).failure,
        TvApkValidationFailure.invalidMetadata,
      );
    });
  });

  group('TvApkUpdater download, verification, and installer launch', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('kotone_tv_upd_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('downloads, verifies SHA-256 & size, saves under getUpdateCacheDir, and calls installApk', () async {
      final apkBytes = List<int>.generate(256, (i) => i);
      final expectedHash = sha256.convert(apkBytes).toString();
      final dio = Dio();
      dio.httpClientAdapter = _FakeStreamAdapter(
        chunks: [apkBytes.sublist(0, 100), apkBytes.sublist(100)],
      );
      final platform = _FakeTvPlatform(cacheDir: tempDir.path);
      final updater = TvApkUpdater(dio: dio, platform: platform);

      final latest = LatestVersion(
        version: '0.2.3',
        buildNumber: 350,
        commitTitle: 'nightly',
        channel: UpdateChannel.early,
        androidAsset: AndroidApkAsset(
          file: 'kotone.apk',
          buildNumber: 350,
          size: apkBytes.length,
          sha256: expectedHash,
        ),
      );

      final phases = <TvUpdatePhase>[];
      final res = await updater.downloadAndInstall(
        latest: latest,
        currentBuildNumber: 320,
        onProgress: (p) => phases.add(p.phase),
      );

      expect(res.isSuccess, isTrue);
      expect(phases, contains(TvUpdatePhase.downloading));
      expect(phases, contains(TvUpdatePhase.verifying));
      expect(phases.last, TvUpdatePhase.readyToInstall);
      expect(platform.installedPath, isNotNull);
      expect(platform.installedPath!.startsWith(tempDir.path), isTrue);
      expect(await File(platform.installedPath!).exists(), isTrue);

      // DeviceLog must never leak URLs or filesystem paths.
      final logs = DeviceLog.dump();
      expect(logs, isNot(contains('https://')));
      expect(logs, isNot(contains(tempDir.path)));
    });

    test('aborts and deletes temp file on SHA-256 mismatch, size overflow, and disallowed redirect', () async {
      final apkBytes = List<int>.generate(128, (i) => i);
      final wrongHash = sha256.convert([0, 1, 2]).toString();

      // 1. SHA-256 mismatch
      final dioBadHash = Dio()
        ..httpClientAdapter = _FakeStreamAdapter(chunks: [apkBytes]);
      final platform1 = _FakeTvPlatform(cacheDir: tempDir.path);
      final resHash = await TvApkUpdater(dio: dioBadHash, platform: platform1)
          .downloadAndInstall(
            latest: LatestVersion(
              version: '0.2.3',
              buildNumber: 351,
              commitTitle: '',
              channel: UpdateChannel.early,
              androidAsset: AndroidApkAsset(
                file: 'kotone.apk',
                buildNumber: 351,
                size: apkBytes.length,
                sha256: wrongHash,
              ),
            ),
            currentBuildNumber: 320,
          );
      expect(resHash.phase, TvUpdatePhase.error);
      expect(resHash.message?.kind, AppMessageKind.tvUpdateVerificationFailed);
      expect(platform1.installedPath, isNull);
      expect(await tempDir.list().toList(), isEmpty);

      // 2. Size overflow mid-stream
      final dioOverflow = Dio()
        ..httpClientAdapter = _FakeStreamAdapter(chunks: [apkBytes, apkBytes]);
      final platform2 = _FakeTvPlatform(cacheDir: tempDir.path);
      final resOverflow =
          await TvApkUpdater(
            dio: dioOverflow,
            platform: platform2,
          ).downloadAndInstall(
            latest: LatestVersion(
              version: '0.2.3',
              buildNumber: 352,
              commitTitle: '',
              channel: UpdateChannel.early,
              androidAsset: AndroidApkAsset(
                file: 'kotone.apk',
                buildNumber: 352,
                size: apkBytes.length,
                sha256: sha256.convert(apkBytes).toString(),
              ),
            ),
            currentBuildNumber: 320,
          );
      expect(resOverflow.phase, TvUpdatePhase.error);
      expect(
        resOverflow.message?.kind,
        AppMessageKind.tvUpdateVerificationFailed,
      );
      expect(platform2.installedPath, isNull);
      expect(await tempDir.list().toList(), isEmpty);

      // 3. Disallowed redirect host
      final dioRedirect = Dio()
        ..httpClientAdapter = _FakeStreamAdapter(
          chunks: [apkBytes],
          redirectUri: Uri.parse('https://evil.example.com/kotone.apk'),
        );
      final platform3 = _FakeTvPlatform(cacheDir: tempDir.path);
      final resRedirect =
          await TvApkUpdater(
            dio: dioRedirect,
            platform: platform3,
          ).downloadAndInstall(
            latest: LatestVersion(
              version: '0.2.3',
              buildNumber: 353,
              commitTitle: '',
              channel: UpdateChannel.early,
              androidAsset: AndroidApkAsset(
                file: 'kotone.apk',
                buildNumber: 353,
                size: apkBytes.length,
                sha256: sha256.convert(apkBytes).toString(),
              ),
            ),
            currentBuildNumber: 320,
          );
      expect(resRedirect.phase, TvUpdatePhase.error);
      expect(resRedirect.message?.kind, AppMessageKind.tvUpdateDownloadFailed);
      expect(platform3.installedPath, isNull);
    });

    test('returns permissionRequired or metadataUnavailable without making network calls', () async {
      final adapter = _FakeStreamAdapter(chunks: const []);
      final dio = Dio()..httpClientAdapter = adapter;

      // Permission denied
      final platformDenied = _FakeTvPlatform(
        cacheDir: tempDir.path,
        canInstall: false,
      );
      final resPerm = await TvApkUpdater(dio: dio, platform: platformDenied)
          .downloadAndInstall(
            latest: LatestVersion(
              version: '0.2.3',
              buildNumber: 360,
              commitTitle: '',
              channel: UpdateChannel.early,
              androidAsset: AndroidApkAsset(
                file: 'kotone.apk',
                buildNumber: 360,
                size: 100,
                sha256: 'b' * 64,
              ),
            ),
            currentBuildNumber: 320,
          );
      expect(resPerm.phase, TvUpdatePhase.permissionRequired);
      expect(adapter.requestCount, 0);

      // Missing metadata (fail-closed)
      final platformAllowed = _FakeTvPlatform(cacheDir: tempDir.path);
      final resMeta = await TvApkUpdater(dio: dio, platform: platformAllowed)
          .downloadAndInstall(
            latest: const LatestVersion(
              version: '0.2.3',
              buildNumber: 360,
              commitTitle: '',
              channel: UpdateChannel.standard,
            ),
            currentBuildNumber: 320,
          );
      expect(resMeta.phase, TvUpdatePhase.metadataUnavailable);
      expect(adapter.requestCount, 0);
    });
  });
}
