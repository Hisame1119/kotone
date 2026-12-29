import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../app/app_messages.dart';
import '../../../../app/router.dart';
import '../../../../core/platform/tv_platform.dart';
import '../../../../l10n/app_l10n.dart';
import '../../../player/presentation/providers/player_overlay_provider.dart';

/// Coordinates all TV Back / Escape key presses in strict priority order so
/// root modals, player drawers, full-screen player, shell modals/sub-routes,
/// side rail, and app exit confirmation never conflict or double-fire.
class TvBackCoordinator {
  TvBackCoordinator(this._ref);

  final Ref _ref;

  bool Function()? _isPlayerDrawerOpen;
  VoidCallback? _closePlayerDrawer;
  bool Function()? _isStationCommentSheetOpen;
  VoidCallback? _closeStationCommentSheet;
  bool Function()? _isRailFocused;
  VoidCallback? _focusCurrentRailItem;
  bool _exitDialogOpen = false;
  bool _handledInMicrotask = false;

  void registerPlayerDrawer({
    required bool Function() isOpen,
    required VoidCallback close,
  }) {
    _isPlayerDrawerOpen = isOpen;
    _closePlayerDrawer = close;
  }

  void unregisterPlayerDrawer(VoidCallback close) {
    if (_closePlayerDrawer == close) {
      _isPlayerDrawerOpen = null;
      _closePlayerDrawer = null;
    }
  }

  void registerStationCommentSheet({
    required bool Function() isOpen,
    required VoidCallback close,
  }) {
    _isStationCommentSheetOpen = isOpen;
    _closeStationCommentSheet = close;
  }

  void unregisterStationCommentSheet(VoidCallback close) {
    if (_closeStationCommentSheet == close) {
      _isStationCommentSheetOpen = null;
      _closeStationCommentSheet = null;
    }
  }

  void registerRail({
    required bool Function() isFocused,
    required VoidCallback focusCurrentItem,
  }) {
    _isRailFocused = isFocused;
    _focusCurrentRailItem = focusCurrentItem;
  }

  void unregisterRail(VoidCallback focusCurrentItem) {
    if (_focusCurrentRailItem == focusCurrentItem) {
      _isRailFocused = null;
      _focusCurrentRailItem = null;
    }
  }

  /// Handles a Back press from [BackButtonListener], keyboard Escape/GoBack,
  /// or `PopScope` fallback. Returns `true` when handled.
  Future<bool> handleBack(BuildContext context) async {
    // Prevent same-turn double invocation between BackButtonListener and
    // predictive-back PopScope fallback without relying on active frame stamps.
    if (_handledInMicrotask) {
      return true;
    }
    _handledInMicrotask = true;
    unawaited(Future<void>.microtask(() => _handledInMicrotask = false));

    // 1. Root navigator modals/dialogs/sheets (AccountSheet, TvPhoneLoginView,
    //    exit confirmation dialog, update dialog, etc.).
    final rootNav = _ref.read(rootNavigatorKeyProvider).currentState;
    if (rootNav != null && rootNav.canPop()) {
      await rootNav.maybePop();
      return true;
    }

    // 2. FullScreenPlayerScreen drawer (lyrics / up-next / related).
    if (_isPlayerDrawerOpen?.call() == true) {
      _closePlayerDrawer?.call();
      return true;
    }

    // 3. Expanded FullScreenPlayerScreen -> collapse to mini player.
    final overlay = _ref.read(playerOverlayControllerProvider);
    if (overlay.progress > 0.05) {
      overlay.collapse();
      return true;
    }

    // 4. Shell navigator modals/popups and sub-routes (including wide
    //    StationScreen comment showModalBottomSheet, artist dialogs, /browse,
    //    /artist, /episode, /podcast, /history).
    final shellNav = _ref.read(shellNavigatorKeyProvider).currentState;
    if (shellNav != null && shellNav.canPop()) {
      await shellNav.maybePop();
      return true;
    }

    // 5. Fallback guard for portrait inline StationScreen comment sheet.
    if (_isStationCommentSheetOpen?.call() == true) {
      _closeStationCommentSheet?.call();
      return true;
    }

    // 6. Focus is in main content (rail collapsed) -> expand & focus side rail.
    if (_isRailFocused != null && !_isRailFocused!()) {
      _focusCurrentRailItem?.call();
      return true;
    }

    // 7. Focus is already on the side rail -> confirm exiting the TV app.
    if (!_exitDialogOpen && context.mounted) {
      _exitDialogOpen = true;
      try {
        final l10n = context.l10n;
        final confirmed = await showAppConfirmDialog(
          context,
          title: l10n.tvExitDialogTitle,
          message: l10n.tvExitDialogMessage,
          confirmLabel: l10n.tvExitConfirm,
          confirmButtonKey: const Key('tv_exit_confirm_btn'),
          autofocusCancel: true,
        );
        if (confirmed) {
          await SystemNavigator.pop();
        }
      } finally {
        _exitDialogOpen = false;
      }
    }
    return true;
  }
}

final tvBackCoordinatorProvider = Provider<TvBackCoordinator>((ref) {
  return TvBackCoordinator(ref);
});

/// Mounts the TV [BackButtonListener] and hardware Escape/GoBack key handler
/// inside `ShellRoute.builder` (a descendant of `Router`).
///
/// Using [HardwareKeyboard.addHandler] guarantees Escape/GoBack always reaches
/// [TvBackCoordinator] even when `primaryFocus` is null on a newly pushed
/// sub-route or inside a root modal dialog.
///
/// On non-TV platforms, returns [child] directly without intercepting Back.
class TvBackHost extends ConsumerStatefulWidget {
  const TvBackHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<TvBackHost> createState() => _TvBackHostState();
}

class _TvBackHostState extends ConsumerState<TvBackHost> {
  late final TvBackCoordinator _coordinator;
  bool _handlerRegistered = false;

  @override
  void initState() {
    super.initState();
    _coordinator = ref.read(tvBackCoordinatorProvider);
    if (ref.read(isTvModeProvider)) {
      HardwareKeyboard.instance.addHandler(_handleHardwareKey);
      _handlerRegistered = true;
    }
  }

  @override
  void dispose() {
    if (_handlerRegistered) {
      HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
      _handlerRegistered = false;
    }
    super.dispose();
  }

  bool _handleHardwareKey(KeyEvent event) {
    if (!mounted) return false;
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.escape &&
        event.logicalKey != LogicalKeyboardKey.goBack) {
      return false;
    }
    unawaited(_coordinator.handleBack(context));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final isTvMode = ref.watch(isTvModeProvider);
    if (!isTvMode) return widget.child;

    return BackButtonListener(
      onBackButtonPressed: () => _coordinator.handleBack(context),
      child: widget.child,
    );
  }
}
