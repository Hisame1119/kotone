import 'dart:math' as math;
import 'dart:ui'
    show Display, DisplayFeature, DisplayFeatureType, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../features/lyrics/presentation/providers/lyrics_providers.dart';

/// アプリ全体のレイアウト区分。縦持ち向け（portrait）とワイド（wide）の 2 種類。
enum AppLayoutClass {
  portrait,
  wide;

  bool get isWide => this == AppLayoutClass.wide;

  /// レイアウト区分の共通判定。規則は上から順に評価する。
  ///
  /// 1. 横長で高さ 560dp 未満、かつ向きを固定できない環境なら wide（救済）
  /// 2. 横画面レイアウトがオフなら portrait
  /// 3. 幅 840dp 以上、またはスマホの横向き（横長かつ高さ 500dp 未満）なら wide
  /// 4. それ以外は portrait
  static AppLayoutClass resolve(
    Size size,
    LyricsSettingsState settings,
    bool canLockOrientation, {
    bool? deviceDefaultLandscape,
    bool forceLandscape = false,
  }) {
    final isLandscapeShape = size.width > size.height;
    if (forceLandscape && isLandscapeShape) {
      return AppLayoutClass.wide;
    }
    if (isLandscapeShape && size.height < 560 && !canLockOrientation) {
      return AppLayoutClass.wide;
    }
    final landscapeEnabled = AppLayout.effectiveLandscape(
      settings,
      deviceDefaultLandscape: deviceDefaultLandscape,
      forceLandscape: forceLandscape,
    );
    if (!landscapeEnabled) {
      return AppLayoutClass.portrait;
    }
    if (size.width >= 840 || (isLandscapeShape && size.height < 500)) {
      return AppLayoutClass.wide;
    }
    return AppLayoutClass.portrait;
  }
}

/// 横画面レイアウトまわりの共通判定（端末初期値・向き固定可否・列数・ヒンジ）。
class AppLayout {
  const AppLayout._();

  /// 端末初期値の境界。ディスプレイ短辺がこれ以上なら初期値オン。
  static const double deviceDefaultThreshold = 600.0;

  /// オフ＋固定不可の横長画面で、縦レイアウトを中央寄せする最大幅。
  static const double centeredPortraitMaxWidth = 600.0;

  /// テスト用に「向きを固定できる環境かどうか」を差し替える。
  @visibleForTesting
  static bool? debugOverrideCanLockOrientation;

  /// テスト用にディスプレイ短辺（dp）を差し替える。
  @visibleForTesting
  static double? debugOverrideDisplayShortSide;

  /// ディスプレイの短辺（dp）。取得できなければ null。
  ///
  /// アプリの窓ではなくディスプレイ自体の大きさを使うことで、
  /// 縦に固定している間は値が変わらず、折りたたみを開いたときだけ変わる。
  static double? displayShortSide({Iterable<Display>? displays}) {
    if (displays == null && debugOverrideDisplayShortSide != null) {
      return debugOverrideDisplayShortSide;
    }
    final all = displays ?? PlatformDispatcher.instance.displays;
    for (final display in all) {
      final ratio = display.devicePixelRatio;
      if (ratio <= 0) continue;
      final logical = display.size / ratio;
      return math.min(logical.width, logical.height);
    }
    return null;
  }

  /// この端末の横画面レイアウト初期値（ディスプレイ短辺 600dp 以上でオン）。
  static bool deviceDefaultLandscape({Iterable<Display>? displays}) {
    final shortSide = displayShortSide(displays: displays);
    if (shortSide == null) return false;
    return shortSide >= deviceDefaultThreshold;
  }

  /// 保存値があればそれ、なければ端末の初期値。
  /// [forceLandscape] が true のときは保存値に関わらず常に横画面を有効にする（Google TV）。
  static bool effectiveLandscape(
    LyricsSettingsState settings, {
    bool? deviceDefaultLandscape,
    bool forceLandscape = false,
  }) {
    if (forceLandscape) return true;
    return settings.landscapeLayout ??
        deviceDefaultLandscape ??
        AppLayout.deviceDefaultLandscape();
  }

  /// この環境で画面の向きを固定できるかどうか。
  ///
  /// Web・デスクトップでは固定できない。モバイルでも、窓がディスプレイ全体を
  /// 占めていない場合（iPad の分割表示・Android のマルチウィンドウ）は
  /// 固定が効かないものとして扱う。
  static bool canLockOrientation({Size? windowSize}) {
    final override = debugOverrideCanLockOrientation;
    if (override != null) return override;
    if (kIsWeb) return false;
    final platform = defaultTargetPlatform;
    if (platform != TargetPlatform.android && platform != TargetPlatform.iOS) {
      return false;
    }
    if (windowSize == null) return true;
    final displays = PlatformDispatcher.instance.displays;
    if (displays.isEmpty) return true;
    final display = displays.first;
    if (display.devicePixelRatio <= 0) return true;
    final logical = display.size / display.devicePixelRatio;
    // 向きがどちらでも、窓がディスプレイ全体と一致すれば固定できる
    final matchesDisplay =
        (windowSize.width - logical.width).abs() <= 1.0 &&
        (windowSize.height - logical.height).abs() <= 1.0;
    final matchesRotated =
        (windowSize.width - logical.height).abs() <= 1.0 &&
        (windowSize.height - logical.width).abs() <= 1.0;
    return matchesDisplay || matchesRotated;
  }

  /// オフ＋固定不可環境の横長画面で、縦レイアウトを最大幅 600dp で
  /// 中央寄せすべきかどうか（高さ 560dp 未満は wide 救済のため中央寄せしない）。
  static bool shouldCenterPortrait({
    required Size windowSize,
    required LyricsSettingsState settings,
    required bool canLockOrientation,
    bool? deviceDefaultLandscape,
    bool forceLandscape = false,
  }) {
    if (forceLandscape) return false;
    if (canLockOrientation) return false;
    if (windowSize.width <= windowSize.height) return false;
    if (windowSize.height < 560) return false;
    if (windowSize.width <= centeredPortraitMaxWidth) return false;
    return !effectiveLandscape(
      settings,
      deviceDefaultLandscape: deviceDefaultLandscape,
      forceLandscape: forceLandscape,
    );
  }

  /// ホームのクイックピック列数（最低 3 列、タイル 150dp＋間隔 10dp）。
  static int quickPickColumns(double width) {
    return math.max(3, ((width - 32 + 10) / 160).floor());
  }

  /// 検索・ライブラリのグリッド列数（最低 2 列、タイル 180dp＋間隔 12dp）。
  static int gridColumns(double width) {
    return math.max(2, ((width - 32 + 12) / 192).floor());
  }

  /// 幅のある縦向きヒンジ（Surface Duo）の矩形。なければ null。
  ///
  /// 幅 0 の折り目（Fold の fold）は無視する。
  static Rect? verticalHinge(
    Iterable<DisplayFeature> features,
    Size viewportSize,
  ) {
    for (final feature in features) {
      if (feature.type != DisplayFeatureType.hinge) continue;
      final bounds = feature.bounds;
      if (bounds.width <= 0) continue;
      if (bounds.height <= bounds.width) continue;
      if (bounds.left <= 0 || bounds.right >= viewportSize.width) continue;
      return bounds;
    }
    return null;
  }
}
