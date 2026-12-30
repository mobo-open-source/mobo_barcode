import 'package:flutter/material.dart';
import 'package:upgrader/upgrader.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';

/// One Upgrader for the whole app, so the store check runs once per launch.
/// No store link is set: it finds the listing from the package ID / bundle ID.
final Upgrader appUpgrader = Upgrader(
  durationUntilAlertAgain: const Duration(days: 3), // "Maybe Later" = 3 days
);

/// Tells the user that the store has a newer version.
class AppUpdateAlert extends UpgradeAlert {
  AppUpdateAlert({super.key, Upgrader? upgrader, super.child})
    : super(
        upgrader: upgrader ?? appUpgrader,
        showIgnore: false,
        barrierDismissible: false,
      );

  @override
  UpgradeAlertState createState() => _AppUpdateAlertState();
}

/// Opens the store itself when the user chooses to update.
class _AppUpdateAlertState extends UpgradeAlertState {
  // Back button can't close a forced update.
  @override
  bool onCanPop() => !widget.upgrader.blocked();

  // On iOS the package opens the listing in a web view inside the app, where
  // the store page can't update anything. This opens the App Store itself.
  @override
  void onUserUpdated(BuildContext context, bool shouldPop) {
    final url = widget.upgrader.currentAppStoreListingURL;
    if (!widget.upgrader.state.upgraderOS.isIOS || url == null) {
      super.onUserUpdated(context, shouldPop);
      return;
    }
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).ignore();
    if (shouldPop) popNavigator(context);
  }

  @override
  Widget alertDialog(
    Key? key,
    String title,
    String message,
    String? releaseNotes,
    BuildContext context,
    bool cupertino,
    UpgraderMessages messages,
  ) {
    final forced = widget.upgrader.blocked();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    const primary = AppTheme.primaryColor;

    return Dialog(
      key: key,
      backgroundColor: isDark ? const Color(0xFF2A2A2A) : Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset(
                'assets/gifs/update.gif',
                width: 120,
                height: 120,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'Update Required',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'A new version of Mobo is available with improved performance, '
              'bug fixes and new features.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: isDark ? Colors.white70 : Colors.grey[600],
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: primary,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => onUserUpdated(context, !forced),
                child: const Text(
                  'Update Now',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            if (!forced) ...[
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => onUserLater(context, true),
                child: const Text(
                  'Maybe Later',
                  style: TextStyle(
                    color: primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
