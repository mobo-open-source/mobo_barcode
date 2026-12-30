import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/count/model/validation_choice.dart';
import 'package:mobo_barcode/shared/widgets/dialogs/common_dialog.dart';

/// The "Unfulfilled Items" / "Order Not Fully Produced" prompt shown before a
/// picking or production order is validated with quantities still outstanding.
///
/// One implementation for every screen that asks, so the layout stays the same
/// everywhere: Cancel is the close (X) icon in the title row, and "Create
/// Backorder" (outlined in the brand colour) and "Validate Anyway" (filled)
/// share the button row.
///
/// Returns [ValidationChoice.cancel] for the X, and `null` when the dialog is
/// dismissed with the back button or a tap outside — callers must treat both
/// as "do nothing" (see [ValidationChoice]).
Future<ValidationChoice?> showValidationChoiceDialog(
  BuildContext context, {
  required String title,
  required String message,
}) {
  return showDialog<ValidationChoice>(
    context: context,
    builder: (ctx) => CommonDialog(
      title: title,
      message: message,
      onClose: () => Navigator.of(ctx).pop(ValidationChoice.cancel),
      secondaryLabel: 'Create Backorder',
      onSecondary: () =>
          Navigator.of(ctx).pop(ValidationChoice.createBackorder),
      primaryLabel: 'Validate Anyway',
      onPrimary: () => Navigator.of(ctx).pop(ValidationChoice.validateAnyway),
    ),
  );
}
