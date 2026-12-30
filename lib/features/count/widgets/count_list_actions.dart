import 'package:flutter/material.dart';

import '../../../core/theme/app_surfaces.dart';
import '../../../shared/widgets/bottom_action_bar.dart';
import '../../../shared/widgets/navigation/app_bottom_nav.dart';

/// The inventory count's Add: a compact button at the right, above the first
/// product, scrolling with the list.
class CountAddButton extends StatelessWidget {
  /// Opens the add-product sheet.
  final VoidCallback? onAdd;

  const CountAddButton({super.key, required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Align(
        alignment: Alignment.centerRight,
        child: ElevatedButton.icon(
          key: const Key('add-product'),
          onPressed: onAdd,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Add'),
          style: ElevatedButton.styleFrom(
            backgroundColor: surfaces.inverseSurface,
            foregroundColor: surfaces.onInverseSurface,
            disabledBackgroundColor: surfaces.inverseSurface.withValues(alpha: 0.4),
            disabledForegroundColor: surfaces.onInverseSurface.withValues(alpha: 0.7),
            elevation: 2,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
    );
  }
}

/// The inventory count's Validate: a full-width button after the last product,
/// scrolling with the list.
///
/// The count is a tab under the app's bottom navigation, whose round scan button
/// rises into the space above it; the button ends clear of that, so it is never
/// behind the scan button when the list is scrolled to its end.
class CountValidateButton extends StatelessWidget {
  /// Whether Validate can be pressed: there is something to validate.
  final bool canValidate;

  /// Whether Validate is running. It spins and says "Validating...", and cannot
  /// be pressed again until it is done.
  final bool isValidating;

  /// Validates the whole count.
  final VoidCallback onValidate;

  const CountValidateButton({
    super.key,
    required this.canValidate,
    required this.isValidating,
    required this.onValidate,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        top: 8,
        bottom: AppBottomNav.scanButtonOverhang + 16,
      ),
      child: SizedBox(
        width: double.infinity,
        child: BottomActionBar.filled(
          context,
          key: const Key('validate'),
          onPressed: (isValidating || !canValidate) ? null : onValidate,
          icon: isValidating
              ? BottomActionBar.dotsWave(Colors.white)
              : const Icon(Icons.check, size: 18),
          label: isValidating ? 'Validating...' : 'Validate',
          working: isValidating,
        ),
      ),
    );
  }
}
