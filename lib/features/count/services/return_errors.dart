import '../../../core/exceptions/readable_error.dart';

/// A return that cannot be made, with the reason already worded for the
/// operator — thrown by the return flow itself, as opposed to the raw error
/// Odoo answers with (which [returnErrorMessage] words).
class ReturnException implements Exception {
  const ReturnException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What the operator is told when a return fails.
abstract final class ReturnMessages {
  /// Odoo's own wording for this, in the barcode app: "Returns can only be
  /// created for pickings that are done, please validate first."
  static const notDone =
      'Returns can only be created for transfers that are done. '
      'Validate this transfer first.';

  /// Odoo's own: "All products have been returned already".
  static const nothingLeft = 'All products have been returned already.';

  static const notFound =
      'This transfer could not be found. It may have been deleted.';

  static const notCreated =
      'The return was not created. Odoo did not answer with the new '
      'transfer, so please try again.';

  static const couldNotStart =
      'The return could not be started. Please try again.';

  static const oneAtATime = 'Only one transfer can be returned at a time.';

  static const busy = ReadableErrorMessages.busy;

  static const noPermission =
      "You don't have permission to create returns. Ask your administrator "
      'to give you access to Inventory.';

  static const offline = ReadableErrorMessages.offline;

  static const sessionExpired = ReadableErrorMessages.sessionExpired;

  static const generic = 'The return could not be created. Please try again.';
}

/// A short sentence for the operator about why a return failed.
///
/// Odoo refuses a return with a `UserError` whose text is written for people —
/// but it arrives wrapped in the whole error map, traceback included, so
/// [readableOdooError] pulls it out. On top of that, the refusals the return
/// flow can meet are worded the same way on every Odoo version, which phrase
/// them differently:
///
/// * not Done: 16-19's "You may only return Done pickings."
/// * nothing left: 17's "No products to return (only lines in Done state and
///   not fully returned yet can be returned)." and 18+'s "Please specify at
///   least one non-zero quantity." — the flow fills every line itself, so zero
///   means everything has already come back.
/// * more than left: a transfer returned past what it delivered — Odoo 18 and
///   19's own barcode Return does that when pressed twice — leaves nothing for
///   the return to reserve, and Odoo answers "Nothing to check the availability
///   for." (17-19) or "There is nothing to reserve." (20). That comes to the
///   same thing, so it is said the same way.
///
/// Anything else is [readableOdooError]'s: Odoo's own sentence, tidied, when it
/// wrote one for people; otherwise [ReturnMessages.generic].
String returnErrorMessage(Object error) {
  if (error is ReturnException) return error.message;

  final lower = odooErrorSentence(error).toLowerCase();

  if (lower.contains('only return done')) return ReturnMessages.notDone;

  if (lower.contains('no products to return') ||
      lower.contains('non-zero quantity') ||
      lower.contains('returned already') ||
      lower.contains('nothing to check the availability') ||
      lower.contains('nothing to reserve')) {
    return ReturnMessages.nothingLeft;
  }

  if (lower.contains('only return one picking')) {
    return ReturnMessages.oneAtATime;
  }

  return readableOdooError(
    error,
    generic: ReturnMessages.generic,
    noPermission: ReturnMessages.noPermission,
    notFound: ReturnMessages.notFound,
  );
}
