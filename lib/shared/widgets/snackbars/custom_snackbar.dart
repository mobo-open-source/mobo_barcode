import 'package:flutter/material.dart';

/// Defines the severity level of a [CustomSnackbar] notification.
enum SnackbarType { info, success, warning, error }

/// Utility class with static helpers for showing themed floating snack-bar notifications.
///
/// A snack bar belongs to the page's scaffold, which a sheet or a dialog opened over
/// it covers — an error raised while one is open would be hidden behind it. So from
/// inside one, the same notification is shown **over** it instead, in the same place
/// as the page's snack bar: at the bottom of the screen, lifted clear of the
/// keyboard when it is up. Everywhere else it is the page's snack bar, as before.
class CustomSnackbar {
  /// The notification now showing over a sheet or dialog, if any.
  static OverlayEntry? _overModal;

  static void _clearOverModal() {
    final entry = _overModal;
    _overModal = null;
    if (entry != null && entry.mounted) entry.remove();
  }

  /// Whether [context] is in a sheet or dialog that is open — one that is on its way
  /// out is not, and its message belongs to the page it is leaving.
  static bool _inOpenModal(BuildContext context) {
    final route = ModalRoute.of(context);
    return route is PopupRoute && route.isCurrent;
  }

  static void show({
    required BuildContext context,
    required String title,
    required String message,
    SnackbarType type = SnackbarType.info,
    Duration duration = const Duration(seconds: 3),
  }) {
    _showSnackBar(context, title, message, type, duration);
  }

  static void _showSnackBar(
    BuildContext context,
    String title,
    String message,
    SnackbarType type,
    Duration duration,
  ) {
    if (!context.mounted) {
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = _getColorsForType(type, isDark);

    if (_inOpenModal(context)) {
      final overlay = Overlay.maybeOf(context);
      if (overlay != null) {
        _clearOverModal();
        late final OverlayEntry entry;
        entry = OverlayEntry(
          builder: (_) => _OverModalSnack(
            duration: duration,
            onDone: () {
              if (identical(_overModal, entry)) _overModal = null;
              if (entry.mounted) entry.remove();
            },
            builder: (close) => _SnackBarContent(
              title: title,
              message: message,
              isDark: isDark,
              colors: colors,
              onClose: close,
              maxMessageLines: type == SnackbarType.error ? 5 : 3,
            ),
          ),
        );
        _overModal = entry;
        overlay.insert(entry);
        return;
      }
    }

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }

    _clearOverModal();
    messenger.clearSnackBars();

    messenger.showSnackBar(
      SnackBar(
        duration: duration,
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.transparent,
        elevation: 0,
        dismissDirection: DismissDirection.horizontal,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 10),
        content: _SnackBarContent(
          title: title,
          message: message,
          isDark: isDark,
          colors: colors,
          onClose: () => messenger.hideCurrentSnackBar(),
          maxMessageLines: type == SnackbarType.error ? 5 : 3,
        ),
      ),
    );
  }

  static _SnackbarColors _getColorsForType(SnackbarType type, bool isDark) {
    switch (type) {
      case SnackbarType.info:
        return _SnackbarColors(
          icon: Icons.info_outline,
          iconColor: Colors.blue[300]!,
          iconBackgroundColor: Colors.blue.withValues(alpha: 0.2),
          backgroundColor: isDark
              ? const Color(0xFF2D3748)
              : const Color(0xFF4A5568),
        );
      case SnackbarType.success:
        return _SnackbarColors(
          icon: Icons.check_circle_outline,
          iconColor: Colors.green[300]!,
          iconBackgroundColor: Colors.green.withValues(alpha: 0.2),
          backgroundColor: isDark
              ? const Color(0xFF2D4A3D)
              : const Color(0xFF4A6B5A),
        );
      case SnackbarType.warning:
        return _SnackbarColors(
          icon: Icons.warning_outlined,
          iconColor: Colors.orange[300]!,
          iconBackgroundColor: Colors.orange.withValues(alpha: 0.2),
          backgroundColor: isDark
              ? const Color(0xFF4A3D2D)
              : const Color(0xFF6B5A4A),
        );
      case SnackbarType.error:
        return _SnackbarColors(
          icon: Icons.error_outline,
          iconColor: Colors.red[300]!,
          iconBackgroundColor: Colors.red.withValues(alpha: 0.2),
          backgroundColor: isDark
              ? const Color(0xFF4A2D2D)
              : const Color(0xFF6B4A4A),
        );
    }
  }

  static void showSuccess(BuildContext context, String message) {
    show(
      context: context,
      title: 'Success',
      message: message,
      type: SnackbarType.success,
    );
  }

  static void showError(BuildContext context, String message) {
    show(
      context: context,
      title: 'Error',
      message: message,
      type: SnackbarType.error,
      duration: const Duration(seconds: 5),
    );
  }

  static void showInfo(BuildContext context, String message) {
    show(
      context: context,
      title: 'Info',
      message: message,
      type: SnackbarType.info,
    );
  }

  static void showWarning(BuildContext context, String message) {
    show(
      context: context,
      title: 'Warning',
      message: message,
      type: SnackbarType.warning,
      duration: const Duration(seconds: 4),
    );
  }

  static void showOffline(BuildContext context) {
    show(
      context: context,
      title: 'You are offline',
      message:
          'No internet connection. Please check your Wi-Fi or mobile data.',
      type: SnackbarType.error,
      duration: const Duration(seconds: 5),
    );
  }

  static void showServerUnreachable(BuildContext context) {
    show(
      context: context,
      title: 'Server unreachable',
      message:
          'Cannot reach the server. Please verify the server URL and your network connection.',
      type: SnackbarType.error,
      duration: const Duration(seconds: 5),
    );
  }

  static void showNetworkError(BuildContext context, String message) {
    show(
      context: context,
      title: 'Network Error',
      message: message,
      type: SnackbarType.error,
      duration: const Duration(seconds: 5),
    );
  }
}

/// ===== UI WIDGET =====

/// A notification over a sheet or dialog: it slides up from the bottom of the screen,
/// stays for its time, and slides away — or goes when it is tapped, swiped down or
/// closed. It sits where the page's snack bar does, above the keyboard when one is
/// open.
///
/// At the bottom it can lie over the sheet's own buttons (Discard, Confirm). A tap
/// on it dismisses it and goes no further, so it can never press the button under
/// it by accident — and the operator is one tap from reaching that button.
///
/// One controller runs all of it (in, hold, out), so there is no timer to leak.
class _OverModalSnack extends StatefulWidget {
  final Duration duration;
  final VoidCallback onDone;

  /// Builds the notification, given what closes it.
  final Widget Function(VoidCallback close) builder;

  const _OverModalSnack({
    required this.duration,
    required this.onDone,
    required this.builder,
  });

  @override
  State<_OverModalSnack> createState() => _OverModalSnackState();
}

class _OverModalSnackState extends State<_OverModalSnack>
    with SingleTickerProviderStateMixin {
  static const _transition = Duration(milliseconds: 240);

  late final AnimationController _controller;

  /// What share of the whole run the slide in, and the slide out, are.
  late final double _edge;

  @override
  void initState() {
    super.initState();
    final total = widget.duration + _transition * 2;
    _edge = _transition.inMilliseconds / total.inMilliseconds;
    _controller = AnimationController(vsync: this, duration: total)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onDone();
      })
      ..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Skips to the slide out.
  void _close() {
    if (_controller.value < 1 - _edge) {
      _controller.value = 1 - _edge;
      _controller.forward();
    }
  }

  @override
  Widget build(BuildContext context) {
    // The overlay is above the sheet and its keyboard handling, so the keyboard
    // is cleared here. `SafeArea` then adds the home-indicator gap only when the
    // keyboard is not up (the padding it reads is what the keyboard leaves).
    final keyboard = MediaQuery.of(context).viewInsets.bottom;
    return Positioned(
      bottom: keyboard,
      left: 0,
      right: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              final t = _controller.value;
              final shown =
                  (t < _edge
                          ? t / _edge
                          : t > 1 - _edge
                          ? (1 - t) / _edge
                          : 1.0)
                      .clamp(0.0, 1.0);
              final eased = Curves.easeOutCubic.transform(shown);
              return Opacity(
                opacity: eased,
                child: FractionalTranslation(
                  translation: Offset(0, (1 - eased) * 1.2),
                  child: child,
                ),
              );
            },
            child: GestureDetector(
              onTap: _close,
              onVerticalDragEnd: (details) {
                if ((details.primaryVelocity ?? 0) > 100) _close();
              },
              child: Material(
                type: MaterialType.transparency,
                child: widget.builder(_close),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The icon, title and message inside a snack bar.
class _SnackBarContent extends StatelessWidget {
  final String title;
  final String message;
  final bool isDark;
  final _SnackbarColors colors;
  final VoidCallback onClose;

  /// How many lines of [message] show. An error says why something failed, and
  /// cutting that short leaves the operator with half a reason.
  final int maxMessageLines;

  const _SnackBarContent({
    required this.title,
    required this.message,
    required this.isDark,
    required this.colors,
    required this.onClose,
    this.maxMessageLines = 3,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.backgroundColor,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: colors.iconBackgroundColor,
                shape: BoxShape.circle,
              ),
              child: Icon(colors.icon, size: 16, color: colors.iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    message,
                    maxLines: maxMessageLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.grey[300] : Colors.grey[100],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onClose,
              child: Icon(
                Icons.close,
                size: 16,
                color: isDark ? Colors.grey[300] : Colors.grey[100],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The icon and colours of one kind of snack bar.
class _SnackbarColors {
  final IconData icon;
  final Color iconColor;
  final Color iconBackgroundColor;
  final Color backgroundColor;

  _SnackbarColors({
    required this.icon,
    required this.iconColor,
    required this.iconBackgroundColor,
    required this.backgroundColor,
  });
}
