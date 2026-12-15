import 'package:material_ui/material_ui.dart';

/// 縦スクロールに合わせて下部タブバーを折りたたむ・広げる判定。
///
/// タブ画面（[AppShell]）とプレイリスト・アーティスト画面で同じ判定を使う。
/// - 下へ 28dp 以上スクロール（先頭から 36dp 超）→ 折りたたむ
/// - 慣性で上端にぶつかる → 広げる
/// - 勢いよく上端を越えて短め（260ms 以内）で離す → 広げる
/// - 指を離さずに 2 回続けて上端を越える → 広げる
/// - ゆっくり戻して長めに越えてから離す → 広げない
class NavBarScrollTracker {
  NavBarScrollTracker({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  double _verticalScrollAccum = 0.0;
  int _dragTopOverscrollCount = 0;
  bool _inDragTopOverscroll = false;
  DateTime? _dragTopOverscrollEnteredAt;
  double _dragTopOverscrollPeakUpwardDy = 0.0;

  /// 折りたたみまでの下スクロール量の積算を捨てる（タブ切替・展開時など）。
  void resetAccumulation() => _verticalScrollAccum = 0.0;

  /// 縦スクロールの通知を判定し、必要なら [expand] / [collapse] を呼ぶ。
  void handle(
    ScrollNotification notification, {
    required VoidCallback expand,
    required VoidCallback collapse,
  }) {
    if (notification.metrics.axis != Axis.vertical) return;
    void doExpand() {
      _verticalScrollAccum = 0.0;
      expand();
    }

    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      _dragTopOverscrollCount = 0;
      _inDragTopOverscroll = false;
      _dragTopOverscrollEnteredAt = null;
      _dragTopOverscrollPeakUpwardDy = 0.0;
    } else if (notification is OverscrollNotification) {
      if (notification.overscroll < -2.0) {
        if (notification.dragDetails == null) {
          // 慣性で上端にぶつかったときに展開
          doExpand();
        } else {
          if (notification.overscroll < _dragTopOverscrollPeakUpwardDy) {
            _dragTopOverscrollPeakUpwardDy = notification.overscroll;
          }
          if (!_inDragTopOverscroll) {
            // 指を離さないまま 2 回目のオーバースクロールで必ず展開
            _inDragTopOverscroll = true;
            _dragTopOverscrollEnteredAt = _clock();
            _dragTopOverscrollCount++;
            if (_dragTopOverscrollCount >= 2) {
              doExpand();
            }
          }
        }
      }
    } else if (notification is ScrollUpdateNotification) {
      final pixels = notification.metrics.pixels;
      final dy = notification.scrollDelta ?? 0.0;
      if (notification.dragDetails == null) {
        // 1) 勢いよくオーバースクロールして短めで離した直後（1回目でも展開）
        if (_inDragTopOverscroll && _dragTopOverscrollEnteredAt != null) {
          final dwellMs = _clock()
              .difference(_dragTopOverscrollEnteredAt!)
              .inMilliseconds;
          final briskRelease =
              dwellMs <= 260 && _dragTopOverscrollPeakUpwardDy <= -8.0;
          _inDragTopOverscroll = false;
          _dragTopOverscrollEnteredAt = null;
          _dragTopOverscrollPeakUpwardDy = 0.0;
          if (briskRelease) {
            doExpand();
          }
        }
        // 2) 慣性（フリック後）で上端のバウンス領域へ突入した瞬間に展開
        // （丁寧に戻して長めに離した後の跳ね戻り dy > 0 では展開しない）
        if (pixels < -4.0 && dy < 0) {
          doExpand();
        }
      } else {
        if (pixels < -4.0) {
          if (dy < _dragTopOverscrollPeakUpwardDy) {
            _dragTopOverscrollPeakUpwardDy = dy;
          }
          if (!_inDragTopOverscroll) {
            _inDragTopOverscroll = true;
            _dragTopOverscrollEnteredAt = _clock();
            _dragTopOverscrollCount++;
            if (_dragTopOverscrollCount >= 2) {
              doExpand();
            }
          }
        } else if (pixels >= 0.0) {
          if (pixels > 4.0 || dy > 0) {
            _inDragTopOverscroll = false;
            _dragTopOverscrollEnteredAt = null;
            _dragTopOverscrollPeakUpwardDy = 0.0;
          }
          if (dy > 0) {
            _verticalScrollAccum += dy;
            if (_verticalScrollAccum >= 28.0 && pixels > 36.0) {
              _verticalScrollAccum = 0.0;
              collapse();
            }
          } else if (dy < 0) {
            _verticalScrollAccum = 0.0;
          }
        }
      }
    } else if (notification is ScrollEndNotification) {
      if (_inDragTopOverscroll && _dragTopOverscrollEnteredAt != null) {
        final dwellMs = _clock()
            .difference(_dragTopOverscrollEnteredAt!)
            .inMilliseconds;
        if (dwellMs <= 260 && _dragTopOverscrollPeakUpwardDy <= -8.0) {
          expand();
        }
      }
      _verticalScrollAccum = 0.0;
      _dragTopOverscrollCount = 0;
      _inDragTopOverscroll = false;
      _dragTopOverscrollEnteredAt = null;
      _dragTopOverscrollPeakUpwardDy = 0.0;
    }
  }
}
