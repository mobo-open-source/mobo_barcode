import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../shared/widgets/bottom_action_bar.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../providers/count_provider.dart';
import '../../../core/exceptions/readable_error.dart';

/// The fixed bar at the foot of a transfer's screen: Put in Pack and Validate, side
/// by side, staying put while the list scrolls. (The inventory count has no fixed
/// bar; its Add and Validate end its list — see `CountFooterActions`.)
///
/// Put in Pack is there only when packing is enabled for the transfer on screen
/// (the `stock.group_tracking_lot` group). Validate spins and says "Validating..."
/// while it runs, and neither button can be pressed again until it is done.
class CountActionBar extends StatefulWidget {
  /// Whether Put in Pack is offered.
  final bool showPutInPack;

  /// Whether Validate can be pressed: there is something to validate.
  final bool canValidate;

  /// Whether Validate is running.
  final bool isValidating;

  /// Runs the screen's own validation — the unfulfilled-items question included.
  final VoidCallback onValidate;

  const CountActionBar({
    super.key,
    required this.showPutInPack,
    required this.canValidate,
    required this.isValidating,
    required this.onValidate,
  });

  @override
  State<CountActionBar> createState() => _CountActionBarState();
}

class _CountActionBarState extends State<CountActionBar> {
  bool _packing = false;

  Future<void> _putInPack() async {
    final provider = context.read<CountProvider>();
    setState(() => _packing = true);
    try {
      final result = await provider.putInPack();
      if (!mounted) return;
      if (result['success'] == true) {
        CustomSnackbar.showSuccess(context, '${result['message']}');
      } else {
        CustomSnackbar.showError(context, '${result['message']}');
      }
    } catch (e) {
      if (mounted) {
        CustomSnackbar.showError(
          context,
          readableOdooError(
            e,
            generic: "Couldn't put these items in a package. Please try again.",
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _packing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).primaryColor;
    final busy = _packing || widget.isValidating;

    return BottomActionBar(
      children: [
        if (widget.showPutInPack)
          BottomActionBar.outlined(
            key: const Key('put-in-pack'),
            onPressed: busy ? null : _putInPack,
            icon: _packing
                ? BottomActionBar.dotsWave(primary)
                : const Icon(Icons.inventory_2_outlined, size: 18),
            label: 'Put in Pack',
          ),
        BottomActionBar.filled(
          context,
          key: const Key('validate'),
          onPressed: (busy || !widget.canValidate) ? null : widget.onValidate,
          icon: widget.isValidating
              ? BottomActionBar.dotsWave(Colors.white)
              : const Icon(Icons.check, size: 18),
          label: widget.isValidating ? 'Validating...' : 'Validate',
          working: widget.isValidating,
        ),
      ],
    );
  }
}
