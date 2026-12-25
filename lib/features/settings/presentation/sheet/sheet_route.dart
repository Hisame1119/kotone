import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../app/tap_target.dart';
import '../../../../app/ui_motion.dart';
import '../../../../l10n/app_l10n.dart';

/// アカウントシートの開き具合（0〜1）。後ろのアプリ画面の縮小・暗転に使う。
///
/// アプリ全体を作り直さないよう `ref.watch` せず、[SheetBackdropScaler] が
/// [ValueListenableBuilder] で局所的に購読する。
final sheetBackdropProgressProvider = Provider<ValueNotifier<double>>((ref) {
  final notifier = ValueNotifier<double>(0.0);
  ref.onDispose(notifier.dispose);
  return notifier;
});

/// シートの背景色（キュー全画面シートと同系の濃色）。
const Color kSheetBackgroundColor = Color(0xFF111119);

/// シートの角丸。
const double kSheetTopRadius = 26.0;

/// シートの最大幅（横画面・タブレットでは中央寄せ）。
const double kSheetMaxWidth = 600.0;

/// 下から出るシート（iOS ミュージックのアカウント画面風）。
///
/// - [depth] 1 はアカウントシート。後ろのアプリ画面を縮小・暗転させる。
/// - [depth] 2 以上は重ねシート。1 段下のシートを少し縮めて奥へ下げる。
class StackedSheetRoute<T> extends PageRoute<T> {
  StackedSheetRoute({
    required this.builder,
    required this.depth,
    this.backdrop,
    super.settings,
  });

  final WidgetBuilder builder;
  final int depth;

  /// [depth] 1 のときだけ渡す。後ろのアプリ画面の縮小量に流す。
  final ValueNotifier<double>? backdrop;

  /// 指でドラッグ中（または指を離した直後の戻り／閉じ）は、
  /// カーブを掛けずに指の位置そのままで動かす。
  final ValueNotifier<bool> _followsFinger = ValueNotifier<bool>(false);

  CurvedAnimation? _curved;

  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => navigator?.context.l10n.commonClose;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 380);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);

  /// 下のページ（タブ画面）を横へずらすような遷移を起こさない。重ねシート同士だけ連動する。
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) =>
      previousRoute is StackedSheetRoute;

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is StackedSheetRoute || nextRoute is PageRoute;

  /// 表示上の開き具合（0〜1）。ドラッグ中はカーブなし。
  double get displayProgress {
    final parent = animation;
    if (parent == null) return 0.0;
    if (_followsFinger.value) return parent.value;
    return (_curved ??= CurvedAnimation(
      parent: parent,
      curve: AppMotion.standard,
      reverseCurve: Curves.easeInCubic,
    )).value;
  }

  void _syncBackdrop() {
    backdrop?.value = displayProgress.clamp(0.0, 1.0);
  }

  @override
  TickerFuture didPush() {
    animation?.addListener(_syncBackdrop);
    return super.didPush();
  }

  @override
  void dispose() {
    animation?.removeListener(_syncBackdrop);
    backdrop?.value = 0.0;
    _curved?.dispose();
    _followsFinger.dispose();
    super.dispose();
  }

  // --- 下スワイプで閉じる ---------------------------------------------------

  void _handleDragStart() {
    if (!isCurrent || controller == null) return;
    _followsFinger.value = true;
    navigator?.didStartUserGesture();
  }

  void _handleDragUpdate(double deltaDy, double sheetHeight) {
    final c = controller;
    if (c == null || !_followsFinger.value) return;
    c.value = (c.value - deltaDy / math.max(sheetHeight, 1.0)).clamp(0.0, 1.0);
    _syncBackdrop();
  }

  void _handleDragEnd(double velocityDy) {
    final c = controller;
    if (c == null || !_followsFinger.value) return;
    final shouldClose =
        velocityDy > 700 || (velocityDy > -300 && c.value < 0.6);
    if (shouldClose) {
      // 指の位置から直線的に閉じる（カーブで跳ねないよう _followsFinger は戻さない）
      navigator?.pop();
    } else {
      unawaited(
        c
            .animateTo(
              1.0,
              duration: const Duration(milliseconds: 260),
              curve: AppMotion.standard,
            )
            .whenComplete(() {
              _followsFinger.value = false;
            }),
      );
    }
    navigator?.didStopUserGesture();
  }

  /// このシートを閉じる（一番上にあるときだけ）。
  void close() {
    if (isCurrent) navigator?.pop();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _SheetScope(
      route: this,
      child: _SheetFrame(
        route: this,
        child: Builder(builder: builder),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return AnimatedBuilder(
      animation: Listenable.merge([
        animation,
        secondaryAnimation,
        _followsFinger,
      ]),
      child: child,
      builder: (context, child) {
        final t = disableAnimations ? animation.value : displayProgress;
        // 上に重ねシートが来たら、このシートは少し縮んで奥へ下がる
        final s = Curves.easeOutCubic.transform(
          secondaryAnimation.value.clamp(0.0, 1.0),
        );
        return FractionalTranslation(
          translation: Offset(0, 1.0 - t),
          child: Transform.scale(
            scale: 1.0 - 0.06 * s,
            alignment: Alignment.topCenter,
            child: Stack(
              fit: StackFit.expand,
              children: [
                child!,
                IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.32 * s),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// [context] を含むシートのルート。
  static StackedSheetRoute<dynamic>? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<_SheetScope>()?.route;
  }
}

class _SheetScope extends InheritedWidget {
  const _SheetScope({required this.route, required super.child});

  final StackedSheetRoute<dynamic> route;

  @override
  bool updateShouldNotify(_SheetScope oldWidget) => route != oldWidget.route;
}

/// シート本体の枠（上の隙間・角丸・背景・最大幅・独自の ScaffoldMessenger）。
class _SheetFrame extends StatelessWidget {
  const _SheetFrame({required this.route, required this.child});

  final StackedSheetRoute<dynamic> route;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final surface = context.kotoneTheme;
    // 重ねるほど少しずつ下げ、下のシートの上端が覗くようにする
    final topGap = media.padding.top + 10.0 + 12.0 * (route.depth - 1);
    return Stack(
      children: [
        // 上の隙間（後ろが見えている部分）をタップしたら閉じる
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: topGap,
          child: GestureDetector(
            key: Key('sheet_top_gap_${route.depth}'),
            behavior: HitTestBehavior.opaque,
            onTap: route.close,
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          top: topGap,
          bottom: 0,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kSheetMaxWidth),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return _SheetHeightScope(
                    height: constraints.maxHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(kSheetTopRadius),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: surface.isDark ? 0.45 : 0.16,
                            ),
                            blurRadius: 28,
                            offset: const Offset(0, -4),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(kSheetTopRadius),
                        ),
                        child: MediaQuery.removePadding(
                          context: context,
                          removeTop: true,
                          child: ScaffoldMessenger(
                            child: Scaffold(
                              backgroundColor: surface.sheetBg,
                              resizeToAvoidBottomInset: false,
                              body: child,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SheetHeightScope extends InheritedWidget {
  const _SheetHeightScope({required this.height, required super.child});

  final double height;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SheetHeightScope>()?.height ??
      MediaQuery.sizeOf(context).height;

  @override
  bool updateShouldNotify(_SheetHeightScope oldWidget) =>
      height != oldWidget.height;
}

/// この領域の縦ドラッグでシートを下へ閉じられるようにする（ヘッダー用）。
class SheetDragRegion extends StatelessWidget {
  const SheetDragRegion({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final route = StackedSheetRoute.maybeOf(context);
    if (route == null) return child;
    final height = _SheetHeightScope.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: (_) => route._handleDragStart(),
      onVerticalDragUpdate: (d) => route._handleDragUpdate(d.delta.dy, height),
      onVerticalDragEnd: (d) => route._handleDragEnd(d.primaryVelocity ?? 0.0),
      onVerticalDragCancel: () => route._handleDragEnd(0.0),
      child: child,
    );
  }
}

/// シート最上部の掴み（グラバー）。
class SheetGrabber extends StatelessWidget {
  const SheetGrabber({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 2),
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: context.kotoneTheme.dragHandle,
            borderRadius: BorderRadius.circular(999),
          ),
        ),
      ),
    );
  }
}

/// 後ろのアプリ画面を、アカウントシートの開き具合に合わせて縮小・角丸・暗転させる。
///
/// シートの開閉でツリー構造が変わらないよう、常に同じウィジェット構成を返す。
class SheetBackdropScaler extends ConsumerWidget {
  const SheetBackdropScaler({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.read(sheetBackdropProgressProvider);
    return ColoredBox(
      color: Colors.black,
      child: ValueListenableBuilder<double>(
        valueListenable: progress,
        child: child,
        builder: (context, p, child) {
          return Transform.scale(
            scale: 1.0 - 0.08 * p,
            alignment: Alignment.center,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14.0 * p),
              clipBehavior: p > 0.001 ? Clip.antiAlias : Clip.none,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  child!,
                  IgnorePointer(
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.36 * p),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 重ねシートを開く（シートの中から呼ぶ）。
Future<T?> showStackedSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
}) {
  final parent = StackedSheetRoute.maybeOf(context);
  return Navigator.of(context, rootNavigator: true).push<T>(
    StackedSheetRoute<T>(builder: builder, depth: (parent?.depth ?? 0) + 1),
  );
}

/// 重ねシート用のシンプルなページ（タイトル・閉じる・本文・下部ボタン）。
///
/// 本文はスクロールでき、キーボードの分だけ持ち上がる。
class StackedSheetPage extends StatelessWidget {
  const StackedSheetPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Column(
      children: [
        SheetDragRegion(
          child: Column(
            children: [
              const SheetGrabber(),
              SheetHeaderBar(
                title: title,
                leading: SheetCircleButton(
                  buttonKey: const Key('stacked_sheet_close_btn'),
                  icon: Icons.close_rounded,
                  tooltip: context.l10n.commonClose,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: AnimatedPadding(
            duration: AppMotion.fast,
            curve: AppMotion.standard,
            padding: EdgeInsets.only(bottom: insets),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                18,
                8,
                18,
                (insets > 0 ? 16 : bottomPad) + 16,
              ),
              children: [
                ...children,
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: actions,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// シート内ヘッダー（開始側に戻る／閉じる、中央にタイトル、末尾側に閉じる）。
///
/// 両端のボタンは端から同じ余白で固定し、タイトルの長さで動かない。
/// RTL では開始側・末尾側が反転する。
class SheetHeaderBar extends StatelessWidget {
  const SheetHeaderBar({
    super.key,
    required this.title,
    this.leading,
    this.trailing,
  });

  final String title;
  final Widget? leading;
  final Widget? trailing;

  static const double _edgeInset =
      12 - (kMinTapTarget - SheetCircleButton.visualSize) / 2;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    // 幅を全幅に固定しないとタイトル幅まで縮んで中央に寄り、
    // 左右のボタンが端に付かない。
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 64),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: surface.foreground,
              ),
            ),
          ),
          if (leading != null)
            PositionedDirectional(
              // 見た目の円（34）の端を従来どおり 12 に置き、タップ領域
              // （44）は外側へ 5 はみ出させる
              start: _edgeInset,
              top: 0,
              bottom: 0,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: 1.0,
                child: leading,
              ),
            ),
          if (trailing != null)
            PositionedDirectional(
              // 見た目の円（34）の端を従来どおり 12 に置き、タップ領域
              // （44）は外側へ 5 はみ出させる
              end: _edgeInset,
              top: 0,
              bottom: 0,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                widthFactor: 1.0,
                child: trailing,
              ),
            ),
        ],
      ),
    );
  }
}

/// ヘッダーの丸いボタン（× や ‹）。
///
/// 見た目の円は 34 のまま、タップ領域は [kMinTapTarget] 四方にする。
/// [filled] が false のときは塗りなし（アイコンのみ）にし、下位ページの
/// 末尾側の閉じる（シート全体を閉じる）を、先頭側の戻るより控えめに見せる。
class SheetCircleButton extends StatelessWidget {
  const SheetCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.buttonKey,
    this.filled = true,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Key? buttonKey;
  final bool filled;

  /// 見た目の円の直径。
  static const double visualSize = 34;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return TactileScaleTap(
      pressedScale: 0.90,
      child: SizedBox(
        width: kMinTapTarget,
        height: kMinTapTarget,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (filled)
              IgnorePointer(
                child: Container(
                  width: visualSize,
                  height: visualSize,
                  decoration: BoxDecoration(
                    color: surface.fill(0.12),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            IconButton(
              key: buttonKey,
              padding: EdgeInsets.zero,
              constraints: kMinTapTargetConstraints,
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              tooltip: tooltip,
              onPressed: onPressed,
              icon: Icon(
                icon,
                size: 19,
                color: filled
                    ? surface.foreground
                    : surface.foreground.withValues(alpha: 0.72),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// iOS 風のグループ（角丸カード＋区切り線）。
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({
    super.key,
    required this.children,
    this.header,
    this.footer,
  });

  final List<Widget> children;
  final String? header;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(
          Divider(
            height: 1,
            thickness: 0.6,
            indent: 16,
            color: surface.hairline(0.08),
          ),
        );
      }
      rows.add(children[i]);
    }
    // Stretch both columns so the card fills the available width and
    // plain text rows start at the card inset instead of being centred
    // (or shrinking the card) by the column defaults.
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                header!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: surface.fg(0.55),
                ),
              ),
            ),
          Material(
            color: surface.isDark ? const Color(0xFF1C1C26) : surface.cardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: surface.isDark
                  ? BorderSide.none
                  : BorderSide(color: surface.hairline(0.08), width: 0.8),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Text(
                footer!,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: surface.fg(0.50),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// グループ内の 1 行。
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.title,
    this.subtitle,
    this.leadingIcon,
    this.trailingText,
    this.trailing,
    this.onTap,
    this.showChevron = false,
    this.destructive = false,
    this.accent = false,
  });

  final String title;
  final String? subtitle;
  final IconData? leadingIcon;
  final String? trailingText;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showChevron;

  /// 赤字（ログアウトなど）。
  final bool destructive;

  /// アクセント色の文字（外部リンクなど）。
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    final titleColor = destructive
        ? (surface.isDark ? const Color(0xFFFF5A6E) : const Color(0xFFD32F2F))
        : accent
        ? surface.accent
        : surface.foreground;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 50),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              if (leadingIcon != null) ...[
                Icon(leadingIcon, size: 20, color: surface.fg(0.70)),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          color: surface.fg(0.58),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailingText != null)
                // 値の枠を余り幅いっぱいに広げ、右寄せで描く。枠が値の実幅まで
                // 縮むと値とシェブロンの組が左へずれ、行ごとに位置がばらつく。
                Expanded(
                  child: Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8),
                    child: Text(
                      trailingText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: TextStyle(fontSize: 13, color: surface.fg(0.55)),
                    ),
                  ),
                ),
              ?trailing,
              if (showChevron)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 22,
                    color: surface.fg(0.38),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// スイッチ付きの行。
class SettingsSwitchTile extends StatelessWidget {
  const SettingsSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final surface = context.kotoneTheme;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: SwitchListTile(
        title: Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: surface.foreground,
          ),
        ),
        subtitle: subtitle == null
            ? null
            : Text(
                subtitle!,
                style: TextStyle(fontSize: 12, color: surface.fg(0.58)),
              ),
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

/// シート内ページへのスライド遷移ルート（戻るスワイプは開始側の端から効く）。
Route<void> sheetPageRoute(WidgetBuilder builder) =>
    CupertinoPageRoute<void>(builder: builder);

/// シート内のネスト Navigator へ次のページを積む。
void pushSheetPage(BuildContext context, WidgetBuilder builder) {
  unawaited(Navigator.of(context).push(sheetPageRoute(builder)));
}

/// シート内の 1 画面（グラバー・ヘッダー・スクロール本文）。
///
/// 先頭ページ（[isRoot]）は開始側が閉じるだけ、下位ページは開始側に戻る・
/// 末尾側にシート全体を閉じるボタンを置く（RTL では左右が反転する）。
class SheetPage extends StatelessWidget {
  const SheetPage({
    super.key,
    required this.pageKey,
    required this.title,
    required this.children,
    this.isRoot = false,
    this.rootCloseButtonKey = const Key('account_sheet_close_btn'),
  });

  final Key pageKey;
  final String title;
  final List<Widget> children;
  final bool isRoot;

  /// 先頭ページの閉じるボタンの Key（シートごとに変えられる）。
  final Key rootCloseButtonKey;

  @override
  Widget build(BuildContext context) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return ColoredBox(
      key: pageKey,
      color: context.kotoneTheme.sheetBg,
      child: Column(
        children: [
          SheetDragRegion(
            child: Column(
              children: [
                const SheetGrabber(),
                SheetHeaderBar(
                  title: title,
                  leading: isRoot
                      ? SheetCircleButton(
                          buttonKey: rootCloseButtonKey,
                          icon: Icons.close_rounded,
                          tooltip: context.l10n.commonClose,
                          onPressed: () =>
                              StackedSheetRoute.maybeOf(context)?.close(),
                        )
                      : SheetCircleButton(
                          buttonKey: const Key('sheet_page_back_btn'),
                          icon: Icons.arrow_back_ios_new_rounded,
                          tooltip: context.l10n.commonBack,
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                  // 先頭ページは開始側が閉じるため末尾側は出さない。
                  // 下位ページは末尾側の閉じるでシート全体を閉じる。
                  trailing: isRoot
                      ? null
                      : SheetCircleButton(
                          buttonKey: const Key('sheet_page_close_btn'),
                          filled: false,
                          icon: Icons.close_rounded,
                          tooltip: context.l10n.commonClose,
                          onPressed: () =>
                              StackedSheetRoute.maybeOf(context)?.close(),
                        ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 8, 16, bottomPad + 24),
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

/// 選択ページの 1 候補。
class SettingsSelectionOption<T> {
  const SettingsSelectionOption({
    required this.value,
    required this.label,
    required this.keyName,
    this.subtitle,
  });

  final T value;
  final String label;
  final String? subtitle;

  /// 候補行の Key 名（テスト・識別用）。
  final String keyName;
}

/// 現在値を右に表示し、タップで選択ページへ進む設定行。
///
/// 横並びチップ選択の置き換え用共通部品。選択ページは候補のリストに
/// チェックマークで現在値を示す。タイトル・候補は表示言語の切替に
/// 追従できるよう、描画のたびに builder で解決する。
class SettingsSelectionTile<T> extends StatelessWidget {
  const SettingsSelectionTile({
    super.key,
    required this.tileKeyName,
    required this.titleBuilder,
    required this.optionsBuilder,
    required this.selectedValue,
    required this.onSelected,
    this.subtitle,
    this.leadingIcon,
    this.footerBuilder,
    this.enabled = true,
  });

  /// 入口行の Key 名。選択ページの Key は `<tileKeyName>_page`。
  final String tileKeyName;
  final String Function(BuildContext context) titleBuilder;
  final List<SettingsSelectionOption<T>> Function(BuildContext context)
  optionsBuilder;
  final T selectedValue;
  final FutureOr<void> Function(T value) onSelected;
  final String? subtitle;
  final IconData? leadingIcon;

  /// 選択ページの候補リスト下に置く説明文。
  final String? Function(BuildContext context)? footerBuilder;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    String? currentLabel;
    for (final option in optionsBuilder(context)) {
      if (option.value == selectedValue) {
        currentLabel = option.label;
        break;
      }
    }
    final tile = SettingsTile(
      key: Key(tileKeyName),
      leadingIcon: leadingIcon,
      title: titleBuilder(context),
      subtitle: subtitle,
      trailingText: currentLabel,
      showChevron: enabled,
      onTap: enabled
          ? () => pushSheetPage(
              context,
              (_) => _SettingsSelectionPage<T>(
                pageKeyName: '${tileKeyName}_page',
                titleBuilder: titleBuilder,
                optionsBuilder: optionsBuilder,
                initialValue: selectedValue,
                onSelected: onSelected,
                footerBuilder: footerBuilder,
              ),
            )
          : null,
    );
    return enabled ? tile : Opacity(opacity: 0.45, child: tile);
  }
}

/// 候補リスト＋チェックマークの選択ページ。
class _SettingsSelectionPage<T> extends StatefulWidget {
  const _SettingsSelectionPage({
    required this.pageKeyName,
    required this.titleBuilder,
    required this.optionsBuilder,
    required this.initialValue,
    required this.onSelected,
    this.footerBuilder,
  });

  final String pageKeyName;
  final String Function(BuildContext context) titleBuilder;
  final List<SettingsSelectionOption<T>> Function(BuildContext context)
  optionsBuilder;
  final T initialValue;
  final FutureOr<void> Function(T value) onSelected;
  final String? Function(BuildContext context)? footerBuilder;

  @override
  State<_SettingsSelectionPage<T>> createState() =>
      _SettingsSelectionPageState<T>();
}

class _SettingsSelectionPageState<T> extends State<_SettingsSelectionPage<T>> {
  late T _selected = widget.initialValue;

  Future<void> _select(T value) async {
    setState(() => _selected = value);
    await widget.onSelected(value);
  }

  @override
  Widget build(BuildContext context) {
    final surface = context.kotoneTheme;
    return SheetPage(
      pageKey: Key(widget.pageKeyName),
      title: widget.titleBuilder(context),
      children: [
        SettingsGroup(
          footer: widget.footerBuilder?.call(context),
          children: [
            for (final option in widget.optionsBuilder(context))
              SettingsTile(
                key: Key(option.keyName),
                title: option.label,
                subtitle: option.subtitle,
                trailing: option.value == _selected
                    ? Icon(Icons.check_rounded, size: 22, color: surface.accent)
                    : null,
                onTap: () => unawaited(_select(option.value)),
              ),
          ],
        ),
      ],
    );
  }
}
