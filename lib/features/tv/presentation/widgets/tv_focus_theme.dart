import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_theme.dart';
import '../../../../core/platform/tv_platform.dart';

/// Minimum horizontal overscan inset (dp) applied to TV interactive content via
/// [TvInputHost] while keeping full-bleed backgrounds edge-to-edge.
const double kTvOverscanHorizontal = 24.0;

/// Minimum vertical overscan inset (dp) applied to TV interactive content via
/// [TvInputHost] while keeping full-bleed backgrounds edge-to-edge.
const double kTvOverscanVertical = 14.0;

/// Shared [FocusNode] for the song TV mini player so content boundaries can
/// hand focus directly to the mini player on Down and return on Up.
final tvMiniPlayerFocusNodeProvider = Provider<FocusNode>((ref) {
  final node = FocusNode(debugLabel: 'tv_mini_player');
  ref.onDispose(node.dispose);
  return node;
});

/// Shared [FocusNode] for the station TV mini player so both single and
/// dual-stacked mini-player layouts remain D-pad reachable.
final tvStationMiniPlayerFocusNodeProvider = Provider<FocusNode>((ref) {
  final node = FocusNode(debugLabel: 'tv_station_mini_player');
  ref.onDispose(node.dispose);
  return node;
});

/// Remembers the last focused node in shell content before focus moved to the
/// mini player so Up from the mini player restores the user's exact spot.
class TvMiniPlayerReturnFocusNotifier extends Notifier<FocusNode?> {
  @override
  FocusNode? build() => null;

  void remember(FocusNode? node) => state = node;
}

final tvMiniPlayerReturnFocusProvider =
    NotifierProvider<TvMiniPlayerReturnFocusNotifier, FocusNode?>(
      TvMiniPlayerReturnFocusNotifier.new,
    );

/// Applies high-contrast D-pad focus rings and focus colors to standard
/// Material controls when running on Android TV / Google TV.
///
/// Never called on phone/tablet (`isTvMode == false`).
ThemeData applyTvFocusTheme(ThemeData base, KotoneSurfaceTheme surface) {
  final accent = surface.accent;
  final focusRing = BorderSide(color: accent, width: 2.5);
  final focusBg = accent.withValues(alpha: 0.18);

  WidgetStateProperty<BorderSide?> ringSide([BorderSide? fallback]) {
    return WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) return focusRing;
      return fallback;
    });
  }

  WidgetStateProperty<Color?> focusOverlay() {
    return WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.focused)) return focusBg;
      return null;
    });
  }

  return base.copyWith(
    focusColor: focusBg,
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(overlayColor: focusOverlay(), side: ringSide()),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(overlayColor: focusOverlay(), side: ringSide()),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(overlayColor: focusOverlay(), side: ringSide()),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        overlayColor: focusOverlay(),
        side: ringSide(BorderSide(color: surface.hairline(0.24))),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ButtonStyle(overlayColor: focusOverlay(), side: ringSide()),
    ),
    listTileTheme: base.listTileTheme.copyWith(
      selectedTileColor: accent.withValues(alpha: 0.16),
    ),
  );
}

/// Top-level TV input & overscan host mounted under `MaterialApp.router`'s
/// `builder` so it applies uniformly to shell routes and root modals.
///
/// On TV:
/// - Forces [NavigationMode.directional] so sliders adjust on Left/Right and
///   release focus on Up/Down without trapping the D-pad.
/// - Guarantees minimum overscan insets in [MediaQueryData.padding] and
///   [MediaQueryData.viewPadding] without wrapping backgrounds in a letterbox.
/// - Does NOT install a global FocusManager auto-scroll listener so native
///   directional traversal handles scrolling without shifting [PageView]s.
///
/// On non-TV platforms, returns [child] untouched.
class TvInputHost extends ConsumerWidget {
  const TvInputHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTvMode = ref.watch(isTvModeProvider);
    if (!isTvMode) return child;

    final mq = MediaQuery.of(context);
    final paddedPadding = EdgeInsets.fromLTRB(
      math.max(mq.padding.left, kTvOverscanHorizontal),
      math.max(mq.padding.top, kTvOverscanVertical),
      math.max(mq.padding.right, kTvOverscanHorizontal),
      math.max(mq.padding.bottom, kTvOverscanVertical),
    );
    final paddedViewPadding = EdgeInsets.fromLTRB(
      math.max(mq.viewPadding.left, kTvOverscanHorizontal),
      math.max(mq.viewPadding.top, kTvOverscanVertical),
      math.max(mq.viewPadding.right, kTvOverscanHorizontal),
      math.max(mq.viewPadding.bottom, kTvOverscanVertical),
    );

    return MediaQuery(
      data: mq.copyWith(
        navigationMode: NavigationMode.directional,
        padding: paddedPadding,
        viewPadding: paddedViewPadding,
      ),
      child: child,
    );
  }
}

/// Draws a 3dp accent focus ring in the foreground (`foregroundDecoration`)
/// when focused on Google TV so image cards and custom buttons remain clearly
/// visible under D-pad navigation.
///
/// When [ownsFocus] is `false` (default), observes descendant focus (e.g. an
/// inner `InkWell` or `MinTapTarget`) without adding a duplicate tab stop.
/// When [ownsFocus] is `true`, creates a focusable node with optional
/// [focusNode], [onActivate], and [onKeyEvent].
///
/// On non-TV platforms (`isTvModeProvider == false`), returns [child] directly.
class TvFocusSurface extends ConsumerStatefulWidget {
  const TvFocusSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.ownsFocus = false,
    this.focusNode,
    this.autofocus = false,
    this.onActivate,
    this.onKeyEvent,
    this.onFocusChange,
    this.semanticLabel,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final bool ownsFocus;
  final FocusNode? focusNode;
  final bool autofocus;
  final VoidCallback? onActivate;
  final FocusOnKeyEventCallback? onKeyEvent;
  final ValueChanged<bool>? onFocusChange;
  final String? semanticLabel;

  @override
  ConsumerState<TvFocusSurface> createState() => _TvFocusSurfaceState();
}

class _TvFocusSurfaceState extends ConsumerState<TvFocusSurface> {
  bool _focused = false;

  static bool _isActivationKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final custom = widget.onKeyEvent?.call(node, event);
    if (custom == KeyEventResult.handled) {
      return KeyEventResult.handled;
    }
    if (widget.onActivate != null &&
        event is KeyDownEvent &&
        _isActivationKey(event.logicalKey)) {
      widget.onActivate!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handleFocusChange(bool hasFocus) {
    if (_focused != hasFocus) {
      setState(() => _focused = hasFocus);
    }
    widget.onFocusChange?.call(hasFocus);
  }

  @override
  Widget build(BuildContext context) {
    final isTvMode = ref.watch(isTvModeProvider);
    if (!isTvMode) return widget.child;

    final surface = context.kotoneTheme;
    // Always keep DecoratedBox in the tree (never toggle Container's
    // foregroundDecoration between non-null and null) so focus changes never
    // unmount/remount child widgets or destroy their FocusNodes.
    final decorated = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _focused
          ? BoxDecoration(
              borderRadius: widget.borderRadius,
              border: Border.all(color: surface.accent, width: 3.0),
            )
          : const BoxDecoration(),
      child: widget.child,
    );

    final focusWidget = Focus(
      focusNode: widget.ownsFocus ? widget.focusNode : null,
      autofocus: widget.ownsFocus && widget.autofocus,
      canRequestFocus: widget.ownsFocus,
      skipTraversal: !widget.ownsFocus,
      onFocusChange: _handleFocusChange,
      onKeyEvent: widget.ownsFocus ? _handleKeyEvent : null,
      child: decorated,
    );

    if (widget.semanticLabel != null) {
      return Semantics(
        label: widget.semanticLabel,
        focused: _focused,
        child: focusWidget,
      );
    }
    return focusWidget;
  }
}
