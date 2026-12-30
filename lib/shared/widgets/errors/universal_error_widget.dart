import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import '../../../core/services/error_manager.dart';
import '../../../core/theme/app_surfaces.dart';

/// The one full-screen "this failed to load" state, shared by every screen
/// that fetches from the server.
///
/// Shows the robot animation, a short title and a one-line explanation of
/// what actually went wrong — offline, server unreachable, slow, access
/// denied, app not installed, a server fault — worked out by
/// [ErrorManager.analyzeError], with a small Retry underneath. The raw error
/// is never shown: for an Odoo failure it is a Python traceback.
///
/// Fills the space it is given, centred, and scrolls when that space is too
/// short (a small phone, landscape, large text) instead of overflowing. Give
/// it a bounded height — a [Scaffold] body or an `Expanded`. The scroll view
/// is always scrollable, so wrapping it in a [RefreshIndicator] works.
class UniversalErrorWidget extends StatelessWidget {
  /// What failed: an exception, or the string a provider kept from one.
  final Object error;

  /// Called by the Retry button; the button is hidden when null.
  final VoidCallback? onRetry;

  const UniversalErrorWidget({super.key, required this.error, this.onRetry});

  /// The robot animation, shared with the Mobo apps.
  static const lottieAsset = 'assets/lotties/error_404.json';

  static const double _maxArtSize = 190;
  static const double _minArtSize = 110;

  @override
  Widget build(BuildContext context) {
    final info = ErrorManager.analyzeError(error);
    final theme = Theme.of(context);
    final surfaces = context.surfaces;

    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedHeight;
        // Shrinks the art, not the text, when the screen is short — the
        // explanation is the part that has to stay readable.
        final artSize = bounded
            ? (constraints.maxHeight * 0.4).clamp(_minArtSize, _maxArtSize)
            : _maxArtSize;

        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: bounded ? constraints.maxHeight : 0,
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: Lottie.asset(
                        lottieAsset,
                        width: artSize,
                        height: artSize,
                        fit: BoxFit.contain,
                        repeat: true,
                        errorBuilder: (context, error, stack) => Icon(
                          info.icon,
                          size: math.min(artSize, 96),
                          color: info.color,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      info.title,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 300),
                      child: Text(
                        info.message,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: surfaces.textSecondary,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (onRetry != null) ...[
                      const SizedBox(height: 16),
                      OutlinedButton(
                        onPressed: onRetry,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.colorScheme.primary,
                          side: BorderSide(color: theme.colorScheme.primary),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 28,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text('Retry'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
