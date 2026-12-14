import 'dart:async';
import 'dart:convert';

import 'package:webview_flutter/webview_flutter.dart';

import 'signature_decipherer.dart';

/// WebView（Android: Chromium / iOS: JavaScriptCore）で EJS ソルバーを
/// 実行する解読器。
///
/// 空白ページのみを読み込み、ナビゲーションは全面禁止、JS チャンネル
/// （ホストバインディング）は登録しない。CSP でサブresource・fetch 等の
/// ネットワークアクセスも遮断する。JS 実行には各操作にタイムアウトを
/// 設け、超過時は WebView を破棄して次回再生成する（実行時間上限）。
/// プレイヤースクリプト由来のコードはこの隔離されたページ内でのみ
/// 評価される。
/// 解読用 WebView で許可するナビゲーションか。
///
/// iOS（WKWebView）は loadHtmlString 自身の about:blank 読み込みにも
/// ナビゲーション判定を求めるため、全面禁止にするとページが読み込まれず
/// 解読器が初期化できない（Android は判定を呼ばない）。最初のページ
/// 読み込み完了前の about: スキームだけを許可し、それ以外は禁止する。
bool allowsDecipherNavigation({required String url, required bool pageLoaded}) {
  if (pageLoaded) return false;
  return url.isEmpty || url.startsWith('about:');
}

class _WebViewSignatureDecipherer implements SignatureDecipherer {
  _WebViewSignatureDecipherer(this._loadSolverScripts);

  final Future<({String lib, String core})> Function() _loadSolverScripts;

  WebViewController? _controller;
  Future<void>? _initFuture;
  String? _loadedPlayerId;

  /// 解読リクエストを直列化するキュー。
  Future<void> _queue = Future<void>.value();

  /// 1 操作の上限。個々の JS 実行タイムアウトに加え、タイムアウトを
  /// 持たない WebView 操作（ページ読み込み・スクリプト注入）が応答しなく
  /// なってもキューが永久に詰まらないようにする。
  static const Duration _opTimeout = Duration(seconds: 60);

  /// 操作を直列キューへ積む。JS がタイムアウトした場合は WebView を
  /// 破棄し、キューが詰まったままにならないようにする。
  Future<T> _enqueue<T>(Future<T> Function() op, T fallback) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await op().timeout(_opTimeout));
      } on TimeoutException {
        _discardController();
        completer.complete(fallback);
      } catch (_) {
        completer.complete(fallback);
      }
    });
    return completer.future;
  }

  /// WebView を破棄する。次回操作で再生成される。
  void _discardController() {
    _controller = null;
    _initFuture = null;
    _loadedPlayerId = null;
  }

  @override
  Future<String?> prepare({
    required String playerId,
    required String playerJs,
  }) {
    return _enqueue(() async {
      final loaded = await _ensurePlayerLoaded(playerId, playerJs);
      return loaded?.preprocessed;
    }, null);
  }

  @override
  Future<bool> preparePreprocessed({
    required String playerId,
    required String preprocessed,
  }) {
    return _enqueue(() async {
      if (_loadedPlayerId == playerId) return true;
      final controller = await _ensureController();
      final loaded = await _runJson(
        controller,
        'globalThis.__kotone.loadPreprocessed(${jsonEncode(preprocessed)})',
      ).timeout(const Duration(seconds: 30));
      final ok = loaded != null && loaded['error'] == null;
      // 打ち切られた後に遅れて戻った場合、作り直した WebView を
      // ロード済みと誤認させない。
      if (!identical(_controller, controller)) return false;
      _loadedPlayerId = ok ? playerId : null;
      return ok;
    }, false);
  }

  @override
  void reset() {
    _loadedPlayerId = null;
  }

  @override
  Future<DecipherResult?> decipher({
    required String playerId,
    required String playerJs,
    required String sigChallenge,
    required String nChallenge,
  }) {
    return _enqueue(
      () => _decipherNow(
        playerId: playerId,
        playerJs: playerJs,
        sigChallenge: sigChallenge,
        nChallenge: nChallenge,
      ),
      null,
    );
  }

  /// プレイヤーを WebView へロードし、前処理済み関数を用意する。
  /// ロード済みなら前処理時間は null のレコードを返す。失敗時は null。
  Future<({int? preprocessMs, int? evalMs, String? preprocessed})?>
  _ensurePlayerLoaded(String playerId, String playerJs) async {
    final controller = await _ensureController();
    if (_loadedPlayerId == playerId) {
      return (preprocessMs: null, evalMs: null, preprocessed: null);
    }
    final loaded = await _runJson(
      controller,
      'globalThis.__kotone.loadPlayer(${jsonEncode(playerId)}, ${jsonEncode(playerJs)})',
    ).timeout(const Duration(seconds: 30));
    // 打ち切られた後に遅れて戻った場合、作り直した WebView を
    // ロード済みと誤認させない。
    if (!identical(_controller, controller)) return null;
    if (loaded == null || loaded['error'] != null) {
      _loadedPlayerId = null;
      return null;
    }
    _loadedPlayerId = playerId;
    final preprocessed = loaded['preprocessed'];
    return (
      preprocessMs: (loaded['preprocessMs'] as num?)?.toInt(),
      evalMs: (loaded['evalMs'] as num?)?.toInt(),
      preprocessed: preprocessed is String ? preprocessed : null,
    );
  }

  Future<DecipherResult?> _decipherNow({
    required String playerId,
    required String playerJs,
    required String sigChallenge,
    required String nChallenge,
  }) async {
    final loaded = await _ensurePlayerLoaded(playerId, playerJs);
    if (loaded == null) return null;
    final controller = await _ensureController();

    final solved = await _runJson(
      controller,
      'globalThis.__kotone.solve(${jsonEncode(sigChallenge)}, ${jsonEncode(nChallenge)})',
    ).timeout(const Duration(seconds: 15));
    if (solved == null || solved['error'] != null) {
      return null;
    }
    final sig = solved['sig'];
    final n = solved['n'];
    // n チャレンジがないフォーマットでは n は空でよい（sig のみ解読）。
    // sig チャレンジがない直リンクでは sig は空でよい（n のみ解読）。
    if (sig is! String || n is! String) {
      return null;
    }
    if (sigChallenge.isNotEmpty && sig.isEmpty) {
      return null;
    }
    if (nChallenge.isNotEmpty && n.isEmpty) {
      return null;
    }
    return DecipherResult(
      sig: sig,
      n: n,
      solveMs: (solved['ms'] as num?)?.toInt() ?? 0,
      preprocessMs: loaded.preprocessMs,
      evalMs: loaded.evalMs,
    );
  }

  Future<WebViewController> _ensureController() async {
    final existing = _controller;
    if (existing != null) {
      try {
        await _initFuture;
        return existing;
      } catch (_) {
        // 初期化失敗をキャッシュしない。破棄して下で再生成する。
        _discardController();
      }
    }
    final pageLoaded = Completer<void>();
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) =>
              allowsDecipherNavigation(
                url: request.url,
                pageLoaded: pageLoaded.isCompleted,
              )
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onPageFinished: (_) {
            if (!pageLoaded.isCompleted) pageLoaded.complete();
          },
        ),
      );
    _controller = controller;
    final initFuture = () async {
      const stepTimeout = Duration(seconds: 15);
      await controller
          .loadHtmlString(
            '<!doctype html><html><head><meta charset="utf-8">'
            '<meta http-equiv="Content-Security-Policy" content="'
            "default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'"
            '"></head><body></body></html>',
          )
          .timeout(stepTimeout);
      await pageLoaded.future.timeout(stepTimeout);
      final scripts = await _loadSolverScripts();
      await controller.runJavaScript(scripts.lib).timeout(stepTimeout);
      await controller
          .runJavaScript(
            'Object.assign(globalThis, lib);'
            'globalThis.require = function (name) { return lib[name]; };',
          )
          .timeout(stepTimeout);
      await controller.runJavaScript(scripts.core).timeout(stepTimeout);
      await controller.runJavaScript(_bootstrapJs).timeout(stepTimeout);
    }();
    _initFuture = initFuture;
    try {
      await initFuture;
    } catch (_) {
      // 失敗した初期化を残すとセッション中回復しないため破棄する。
      if (identical(_controller, controller)) {
        _discardController();
      }
      rethrow;
    }
    return controller;
  }

  Future<Map<String, dynamic>?> _runJson(
    WebViewController controller,
    String js,
  ) async {
    final raw = await controller.runJavaScriptReturningResult(js);
    Object? value = raw;
    // Android では文字列結果が JSON エンコードされて返ることがある。
    for (var i = 0; i < 2 && value is String; i++) {
      try {
        value = jsonDecode(value);
      } catch (_) {
        return null;
      }
    }
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), v));
    }
    return null;
  }

  static const String _bootstrapJs = r'''
globalThis.__kotone = {
  fns: null,
  loadPlayer: function (playerId, playerJs) {
    try {
      var t0 = performance.now();
      var out = jsc.default({
        type: 'player',
        player: playerJs,
        output_preprocessed: true,
        requests: []
      });
      var t1 = performance.now();
      if (!out || !out.preprocessed_player) {
        return JSON.stringify({error: 'no_preprocessed'});
      }
      var _result = {};
      var _yt_player = {};
      new Function('_result', '_yt_player', out.preprocessed_player)(
        _result, _yt_player);
      if (typeof _result.n !== 'function' ||
          typeof _result.sig !== 'function') {
        return JSON.stringify({error: 'no_functions'});
      }
      this.fns = _result;
      return JSON.stringify({
        preprocessMs: Math.round(t1 - t0),
        evalMs: Math.round(performance.now() - t1),
        preprocessed: out.preprocessed_player
      });
    } catch (e) {
      return JSON.stringify({error: (e && e.name) || 'error'});
    }
  },
  loadPreprocessed: function (preprocessed) {
    try {
      var _result = {};
      var _yt_player = {};
      new Function('_result', '_yt_player', preprocessed)(
        _result, _yt_player);
      if (typeof _result.n !== 'function' ||
          typeof _result.sig !== 'function') {
        return JSON.stringify({error: 'no_functions'});
      }
      this.fns = _result;
      return JSON.stringify({ok: true});
    } catch (e) {
      return JSON.stringify({error: (e && e.name) || 'error'});
    }
  },
  solve: function (sig, n) {
    try {
      var t0 = performance.now();
      var solvedSig = sig ? this.fns.sig(sig) : '';
      var solvedN = n ? this.fns.n(n) : '';
      return JSON.stringify({
        sig: solvedSig,
        n: solvedN,
        ms: Math.round(performance.now() - t0)
      });
    } catch (e) {
      return JSON.stringify({error: (e && e.name) || 'error'});
    }
  }
};
''';
}

SignatureDecipherer createSignatureDecipherer({
  required Future<({String lib, String core})> Function() loadSolverScripts,
}) {
  return _WebViewSignatureDecipherer(loadSolverScripts);
}
