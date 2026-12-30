import 'package:flutter/material.dart';

import '../../../core/theme/app_surfaces.dart';
import '../snackbars/custom_snackbar.dart';

/// Pull to refresh, the one way the app does it.
///
/// [onRefresh] brings the list up to date behind the rows on screen and answers
/// whether it did. The spinner stays up for at least [minimum] — a refresh that
/// finishes in a blink would otherwise look as if the pull did nothing — and a
/// refresh that failed says so, rather than leaving the old rows to pass for new.
///
/// The list under it has to be scrollable even when it is short — give it
/// [AlwaysScrollableScrollPhysics] — or a short list cannot be pulled at all.
class AppRefreshIndicator extends StatelessWidget {
  /// Refreshes the list; true when it is up to date, false when it could not be.
  final Future<bool> Function() onRefresh;

  /// The scrollable to pull.
  final Widget child;

  /// What a failed refresh says.
  final String failureMessage;

  /// The least time the spinner stays up.
  final Duration minimum;

  const AppRefreshIndicator({
    super.key,
    required this.onRefresh,
    required this.child,
    this.failureMessage = "Couldn't refresh. Showing what was loaded before.",
    this.minimum = const Duration(milliseconds: 600),
  });

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      color: Theme.of(context).primaryColor,
      backgroundColor: context.surfaces.card,
      onRefresh: () async {
        final started = DateTime.now();
        final upToDate = await onRefresh();
        final elapsed = DateTime.now().difference(started);
        if (elapsed < minimum) await Future<void>.delayed(minimum - elapsed);
        if (!upToDate && context.mounted) {
          CustomSnackbar.showError(context, failureMessage);
        }
      },
      child: child,
    );
  }
}
