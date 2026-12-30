import 'package:flutter/material.dart';

/// Locks everything inside it while [busy]: nothing can be tapped, typed into,
/// focused or scrolled into a different value, and the keyboard goes away.
///
/// For a form while it is being saved. Disabling the buttons alone left the
/// fields beside them live — the product could be cleared, the quantity stepped,
/// the barcode scanned — while the save was already on its way with the values
/// the form had a moment ago, so what the operator saw and what was saved came
/// apart.
///
/// The contents are dimmed while locked, so the form reads as "working" rather
/// than as broken.
class BusyLock extends StatelessWidget {
  const BusyLock({super.key, required this.busy, required this.child});

  /// Whether the contents are locked.
  final bool busy;

  final Widget child;

  /// How far the contents fade while locked.
  static const double lockedOpacity = 0.55;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: busy,
      // Taps are not the only way in: a focused field takes typing from the
      // keyboard, and a hardware keyboard or the Tab key moves focus on its
      // own. Taking the contents out of the focus tree closes the keyboard the
      // moment the lock is on and keeps every field closed until it is off.
      child: ExcludeFocus(
        excluding: busy,
        child: AnimatedOpacity(
          opacity: busy ? lockedOpacity : 1,
          duration: const Duration(milliseconds: 150),
          child: child,
        ),
      ),
    );
  }
}
