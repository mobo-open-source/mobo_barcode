/// What the operator chose in the unfulfilled-items dialog before validating.
///
/// A dedicated type rather than a nullable bool: `showDialog` returns `null`
/// when the dialog is dismissed with the back button or a tap outside, and with
/// a `bool?` that was indistinguishable from an explicit answer. Encoding the
/// three outcomes as `true` / `false` / `null` meant backing out of the dialog
/// validated the picking and dropped the unfulfilled quantities.
enum ValidationChoice {
  /// Abandon validation and stay on the screen.
  cancel,

  /// Validate and let Odoo create a backorder for the remaining quantities.
  createBackorder,

  /// Validate without a backorder; the remaining quantities are dropped.
  validateAnyway,
}

/// Thrown when Odoo finds quantities missing on a transfer and the operator has
/// not yet said what should happen to them. Nothing has been validated.
class BackorderChoiceNeeded implements Exception {
  const BackorderChoiceNeeded();

  @override
  String toString() =>
      'Some quantities are missing. Choose whether to create a backorder.';
}
