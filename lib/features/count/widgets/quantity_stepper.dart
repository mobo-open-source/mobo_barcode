import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/services/haptics_service.dart';
import '../../../core/theme/app_surfaces.dart';

/// The compact "− 3 +" control the item cards and the Producing card share.
///
/// [onChanged] gets the new value — one less or one more than [value] — and is
/// only called for a change that is allowed: not below zero, and not up when
/// [canIncrement] is false. Both buttons go quiet while [enabled] is false, so a
/// slow save cannot be tapped over.
///
/// When [onChanged] returns a future — the save — the stepper holds its own busy
/// state until it completes: a spinner takes the number's place and both buttons
/// go quiet. Without that a second tap before the first save landed was worked
/// out from the same stale number and the extra unit was lost. A save that fails
/// is the caller's to report; the stepper only unlocks, showing the old value.
class QuantityStepper extends StatefulWidget {
  /// The quantity shown between the buttons.
  final double value;

  /// Called with the new quantity when a button is tapped; null disables both.
  /// A returned future keeps the stepper busy until it completes.
  final FutureOr<void> Function(double)? onChanged;

  /// Whether "+" can be pressed — false once the demand is met, say.
  final bool canIncrement;

  /// Whether the control reacts at all.
  final bool enabled;

  /// Prefix of the buttons' test keys: `<prefix>-minus`, `<prefix>-plus`.
  final String keyPrefix;

  const QuantityStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.canIncrement = true,
    this.enabled = true,
    this.keyPrefix = 'stepper',
  });

  /// Whole numbers without a trailing `.0`; a decimal quantity keeps its digits.
  static String format(double value) =>
      value == value.roundToDouble() ? '${value.toInt()}' : '$value';

  @override
  State<QuantityStepper> createState() => _QuantityStepperState();
}

class _QuantityStepperState extends State<QuantityStepper> {
  bool _saving = false;

  Future<void> _change(double next) async {
    final result = widget.onChanged!(next);
    if (result is! Future<void>) return;
    setState(() => _saving = true);
    try {
      await result;
    } catch (_) {
      // Worded and shown by whoever owns the save.
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final surfaces = context.surfaces;
    final value = widget.value;
    final keyPrefix = widget.keyPrefix;
    final active = widget.enabled && widget.onChanged != null && !_saving;

    return Container(
      decoration: BoxDecoration(
        color: surfaces.cardMuted,
        border: Border.all(color: surfaces.borderStrong),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(
            surfaces,
            key: Key('$keyPrefix-minus'),
            icon: Icons.remove,
            enabled: active && value > 0,
            onTap: () => _change(value - 1),
          ),
          Container(
            width: 40,
            alignment: Alignment.center,
            child: _saving
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Theme.of(context).primaryColor,
                    ),
                  )
                : Text(
                    QuantityStepper.format(value),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: surfaces.textPrimary,
                    ),
                  ),
          ),
          _button(
            surfaces,
            key: Key('$keyPrefix-plus'),
            icon: Icons.add,
            enabled: active && widget.canIncrement,
            onTap: () => _change(value + 1),
          ),
        ],
      ),
    );
  }

  Widget _button(
    AppSurfaces surfaces, {
    required Key key,
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: enabled
          ? () async {
              await HapticsService.light();
              onTap();
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Icon(
          icon,
          size: 16,
          color: enabled
              ? surfaces.textPrimary
              : surfaces.iconMuted.withValues(alpha: 0.4),
        ),
      ),
    );
  }
}
