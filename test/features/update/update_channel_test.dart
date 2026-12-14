import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_channel_store.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_checker.dart';
import 'package:ytm_lyrics_ios/features/update/data/update_credential_store.dart';
import 'package:ytm_lyrics_ios/features/update/domain/update_models.dart';

class _FakeCredentialStore implements UpdateCredentialStore {
  UpdateCredential? credential;

  @override
  Future<UpdateCredential?> load() async => credential;

  @override
  Future<void> save(UpdateCredential value) async {
    credential = value;
  }

  @override
  Future<void> clear() async {
    credential = null;
  }
}

class _CapturingAdapter implements HttpClientAdapter {
  _CapturingAdapter({this.contentType = Headers.jsonContentType});

  /// 応答の Content-Type。JSON 以外で返す配布サイトの再現用。
  final String contentType;
  RequestOptions? options;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    this.options = options;
    return ResponseBody.fromString(
      jsonEncode({
        'version': '0.2.0',
        'buildNumber': 50,
        'commitTitle': 'feat: something',
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _credential = UpdateCredential(username: 'user', password: 'pass');
const _latest50 = LatestVersion(
  version: '0.2.0',
  buildNumber: 50,
  commitTitle: 'feat: something',
);

UpdateChannelStore _storeWithCredential() {
  final credentialStore = _FakeCredentialStore()..credential = _credential;
  return UpdateChannelStore(credentialStore: credentialStore);
}

void main() {
  group('UpdateChannelStore', () {
    test('初期値は通常で、選択を保存・読み戻しできる', () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateChannelStore(credentialStore: _FakeCredentialStore());
      expect(await store.loadChannel(), UpdateChannel.standard);
      await store.saveChannel(UpdateChannel.early);
      expect(await store.loadChannel(), UpdateChannel.early);
    });

    test('不正な保存値は通常として扱う', () async {
      SharedPreferences.setMockInitialValues({updateChannelKey: 'unknown'});
      final store = UpdateChannelStore(credentialStore: _FakeCredentialStore());
      expect(await store.loadChannel(), UpdateChannel.standard);
    });

    test('認証情報を保存・読み戻し・削除できる', () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateChannelStore(credentialStore: _FakeCredentialStore());
      expect(await store.loadCredential(), isNull);
      await store.saveCredential(_credential);
      final loaded = await store.loadCredential();
      expect(loaded?.username, 'user');
      expect(loaded?.password, 'pass');
      await store.clearCredential();
      expect(await store.loadCredential(), isNull);
    });
  });

  group('UpdateCredential', () {
    test('Basic 認証ヘッダーを作る', () {
      expect(
        _credential.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('user:pass'))}',
      );
    });

    test('不正な JSON は null', () {
      expect(UpdateCredential.tryParse(null), isNull);
      expect(UpdateCredential.tryParse({'username': 'user'}), isNull);
      expect(
        UpdateCredential.tryParse({'username': '', 'password': 'pass'}),
        isNull,
      );
    });
  });

  group('UpdateChecker の受け取り方', () {
    test('早めの取得では認証情報を渡し、通常側の記録では抑制しない', () async {
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
        dismissedBuildKey: 99,
      });
      UpdateChannel? seenChannel;
      UpdateCredential? seenCredential;
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: _storeWithCredential(),
        fetcher: (channel, credential) async {
          seenChannel = channel;
          seenCredential = credential;
          return _latest50;
        },
      );
      final result = await checker.check(currentBuildNumber: 49);
      expect(seenChannel, UpdateChannel.early);
      expect(seenCredential?.username, 'user');
      expect(result?.buildNumber, 50);
      expect(result?.channel, UpdateChannel.early);
    });

    test('早め側で閉じた記録は早め側のキーだけに残る', () async {
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
      });
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: _storeWithCredential(),
        fetcher: (_, _) async => _latest50,
      );
      await checker.recordDismissed(50, channel: UpdateChannel.early);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(earlyDismissedBuildKey), 50);
      expect(prefs.getInt(dismissedBuildKey), isNull);
      expect(await checker.check(currentBuildNumber: 49), isNull);
    });

    test('認証失敗（401）では通常の判定へ戻り、通常側の記録を使う', () async {
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
        dismissedBuildKey: 50,
      });
      final seenChannels = <UpdateChannel>[];
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: _storeWithCredential(),
        fetcher: (channel, credential) async {
          seenChannels.add(channel);
          if (channel == UpdateChannel.early) {
            final requestOptions = RequestOptions(path: earlyLatestVersionUrl);
            throw DioException(
              requestOptions: requestOptions,
              response: Response<Object?>(
                requestOptions: requestOptions,
                statusCode: 401,
              ),
            );
          }
          expect(credential, isNull);
          return _latest50;
        },
      );
      // 通常側で閉じたビルドなので通知しない。
      expect(await checker.check(currentBuildNumber: 49), isNull);
      expect(seenChannels, [UpdateChannel.early, UpdateChannel.standard]);
    });

    test('認証失敗で戻した通知は通常側として返る', () async {
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
        earlyDismissedBuildKey: 99,
      });
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: _storeWithCredential(),
        fetcher: (channel, _) async {
          if (channel == UpdateChannel.early) {
            final requestOptions = RequestOptions(path: earlyLatestVersionUrl);
            throw DioException(
              requestOptions: requestOptions,
              response: Response<Object?>(
                requestOptions: requestOptions,
                statusCode: 403,
              ),
            );
          }
          return _latest50;
        },
      );
      final result = await checker.check(currentBuildNumber: 49);
      expect(result?.buildNumber, 50);
      expect(result?.channel, UpdateChannel.standard);
    });

    test('認証情報がなければ通常の判定へ戻る', () async {
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
      });
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: UpdateChannelStore(
          credentialStore: _FakeCredentialStore(),
        ),
        fetcher: (channel, credential) async {
          expect(channel, UpdateChannel.standard);
          expect(credential, isNull);
          return _latest50;
        },
      );
      final result = await checker.check(currentBuildNumber: 49);
      expect(result?.channel, UpdateChannel.standard);
    });

    test('認証以外の取得失敗では通常へ戻さず沈黙する', () async {
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
      });
      var calls = 0;
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: _storeWithCredential(),
        fetcher: (_, _) async {
          calls++;
          throw Exception('offline');
        },
      );
      expect(await checker.check(currentBuildNumber: 49), isNull);
      expect(calls, 1);
    });

    test('認証ヘッダーはリクエスト単位で、共有クライアントに残らない', () async {
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
      });
      final adapter = _CapturingAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      final checker = UpdateChecker(
        dio: dio,
        channelStore: _storeWithCredential(),
      );
      final result = await checker.check(currentBuildNumber: 49);
      expect(result?.buildNumber, 50);
      expect(adapter.options?.uri.toString(), earlyLatestVersionUrl);
      expect(
        adapter.options?.headers['Authorization'],
        _credential.authorizationHeader,
      );
      expect(dio.options.headers.containsKey('Authorization'), isFalse);
    });
  });

  test('version.json が JSON 以外の Content-Type でも最新版を読める', () async {
    SharedPreferences.setMockInitialValues({});
    final dio = Dio()
      ..httpClientAdapter = _CapturingAdapter(
        contentType: 'text/plain; charset=utf-8',
      );
    final checker = UpdateChecker(
      dio: dio,
      channelStore: UpdateChannelStore(credentialStore: _FakeCredentialStore()),
    );
    final latest = await checker.check(currentBuildNumber: 40);
    expect(latest?.buildNumber, 50);
  });

  group('consumeUpdateReport の記録は受け取り方に関係なく共通', () {
    test('早めを選んでいても共通キーで判定・記録する', () async {
      SharedPreferences.setMockInitialValues({
        updateChannelKey: UpdateChannel.early.name,
        lastSeenBuildKey: 20,
      });
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: _storeWithCredential(),
        fetcher: (_, _) async => null,
      );
      expect(await checker.consumeUpdateReport(currentBuildNumber: 21), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(lastSeenBuildKey), 21);
    });

    test('受け取り方を戻しても同じ更新を二度報告しない', () async {
      // 通常 10 → 早め 15 へ更新 → 通常へ戻して 15 のまま再起動
      SharedPreferences.setMockInitialValues({lastSeenBuildKey: 10});
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: UpdateChannelStore(
          credentialStore: _FakeCredentialStore(),
        ),
        fetcher: (_, _) async => null,
      );
      expect(await checker.consumeUpdateReport(currentBuildNumber: 15), isTrue);
      expect(
        await checker.consumeUpdateReport(currentBuildNumber: 15),
        isFalse,
      );
    });

    test('引き継ぎ時に同じビルドでも記録を失わず、次の更新を報告する', () async {
      SharedPreferences.setMockInitialValues({earlyLastSeenBuildKey: 20});
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: UpdateChannelStore(
          credentialStore: _FakeCredentialStore(),
        ),
        fetcher: (_, _) async => null,
      );
      expect(
        await checker.consumeUpdateReport(currentBuildNumber: 20),
        isFalse,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(lastSeenBuildKey), 20);
      expect(await checker.consumeUpdateReport(currentBuildNumber: 21), isTrue);
    });

    test('旧版で両方に記録があれば新しい方で判定する', () async {
      SharedPreferences.setMockInitialValues({
        lastSeenBuildKey: 10,
        earlyLastSeenBuildKey: 20,
      });
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: UpdateChannelStore(
          credentialStore: _FakeCredentialStore(),
        ),
        fetcher: (_, _) async => null,
      );
      // 端末は既に 20 なので、誤って更新報告しない
      expect(
        await checker.consumeUpdateReport(currentBuildNumber: 20),
        isFalse,
      );
    });

    test('旧版の早め側の記録は共通キーへ引き継いで削除する', () async {
      SharedPreferences.setMockInitialValues({earlyLastSeenBuildKey: 20});
      final checker = UpdateChecker(
        dio: Dio(),
        channelStore: UpdateChannelStore(
          credentialStore: _FakeCredentialStore(),
        ),
        fetcher: (_, _) async => null,
      );
      expect(await checker.consumeUpdateReport(currentBuildNumber: 21), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(lastSeenBuildKey), 21);
      expect(prefs.containsKey(earlyLastSeenBuildKey), isFalse);
    });
  });
}
