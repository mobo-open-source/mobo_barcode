import '../../../core/exceptions/readable_error.dart';

/// What the operator is told when validating a transfer, or applying an
/// inventory count, fails.
abstract final class ValidationMessages {
  static const generic = 'The transfer could not be validated. Please try again.';

  static const noPermission =
      "You don't have permission to validate transfers. Ask your administrator "
      'to give you access to Inventory.';

  static const notFound =
      'This transfer could not be found. It may have been deleted.';

  static const countGeneric =
      'The inventory count could not be applied. Please try again.';

  static const countNoPermission =
      "You don't have permission to apply inventory counts. Ask your "
      'administrator to give you access to Inventory.';

  static const countNotFound =
      'Something in this count no longer exists. Refresh the count and try '
      'again.';
}

/// A short sentence for the operator about why validating failed — a transfer's
/// Validate, or with [inventoryCount] the count's.
///
/// Odoo refuses a validation with a sentence written for people ("You cannot
/// validate a transfer if no quantities are reserved nor done.", "You need to
/// supply a Lot/Serial Number for product: …"), but it arrives wrapped in the
/// whole error map. [readableOdooError] shows that sentence on its own — and
/// plain words for a lost connection, a refused permission, or anything that is
/// not a sentence at all.
String validationErrorMessage(Object error, {bool inventoryCount = false}) =>
    readableOdooError(
      error,
      generic: inventoryCount
          ? ValidationMessages.countGeneric
          : ValidationMessages.generic,
      noPermission: inventoryCount
          ? ValidationMessages.countNoPermission
          : ValidationMessages.noPermission,
      notFound: inventoryCount
          ? ValidationMessages.countNotFound
          : ValidationMessages.notFound,
    );
