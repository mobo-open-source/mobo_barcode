
import '../odoo/odoo_compat.dart';
import '../odoo/odoo_version.dart';
import 'odoo_session_manager.dart';

/// Sends one RPC call and answers with its result. Pass one to run a check on a
/// client that is not yet the app's active session.
typedef OdooCall = Future<dynamic> Function(Map<String, dynamic> payload);

/// Asks the server what the signed-in user may do — group membership and
/// model access — in the way the connected Odoo release understands.
///
/// Every answer is `true`, `false`, or `null` when the server could not be
/// asked (an error, an unexpected reply). Callers deny only on a definite
/// `false`: a probe that failed must never lock a user out, and a genuine
/// denial is checked again on every login, switch and resume.
class OdooAccess {
  OdooAccess._();

  /// Sends the calls below; replaced in tests.
  static OdooCall callKw = OdooSessionManager.callKwWithCompany;

  /// Whether [userId] belongs to [groupXmlId], or null when it cannot be told.
  ///
  /// `res.users.has_group` changed shape. Odoo 16 and 17 declare it
  /// `@api.model` and take the group alone; Odoo 18 made it a record method
  /// taking `([uid], group)`. Sending the 18 shape to 16 or 17 raises, and a
  /// check that swallows the error — as the access check must, to fail open —
  /// then never denies anyone on those releases. [major] picks the shape to try
  /// first (the session's own version when omitted) and the other is tried
  /// second, so a server whose version could not be read, or a release that
  /// moved the method, does not turn into a false answer either way.
  static Future<bool?> hasGroup(
    int userId,
    String groupXmlId, {
    int? major,
    OdooCall? call,
  }) async {
    final send = call ?? callKw;
    final version = major ?? await OdooVersion.major();

    Future<dynamic> asRecordMethod() => send({
          'model': 'res.users',
          'method': 'has_group',
          'args': [
            [userId],
            groupXmlId,
          ],
          'kwargs': const {},
        });

    Future<dynamic> asModelMethod() => send({
          'model': 'res.users',
          'method': 'has_group',
          'args': [groupXmlId],
          'kwargs': const {},
        });

    final attempts = OdooCompat(version).hasGroupIsRecordMethod
        ? [asRecordMethod, asModelMethod]
        : [asModelMethod, asRecordMethod];

    for (final attempt in attempts) {
      try {
        final result = await attempt();
        if (result is bool) return result;
      } catch (_) {
        // Fall through to the other calling convention.
      }
    }
    return null;
  }

  /// Whether the current user may read [model], or null when it cannot be told.
  ///
  /// Asked through the ORM's own permission API rather than by reading an error
  /// message: `has_access` from Odoo 18, `check_access_rights` before (and
  /// removed in 20). Only if neither answers does it fall back to a probing
  /// search, where just an explicit access error counts as a denial.
  static Future<bool?> canAccessModel(
    String model, {
    int? major,
    OdooCall? call,
  }) async {
    final send = call ?? callKw;
    final version = major ?? await OdooVersion.major();

    if (OdooCompat(version).hasHasAccessApi) {
      try {
        final result = await send({
          'model': model,
          'method': 'has_access',
          // An empty id list asks about the model in general — which is the
          // question: record rules do not decide whether the app can be used.
          'args': [const <int>[], 'read'],
          'kwargs': const {},
        });
        if (result is bool) return result;
      } catch (_) {
        // Not available: fall through to the older API.
      }
    }

    try {
      final result = await send({
        'model': model,
        'method': 'check_access_rights',
        'args': const ['read'],
        'kwargs': const {'raise_exception': false},
      });
      if (result is bool) return result;
    } catch (_) {
      // Fall through to the probe below.
    }

    return _probe(model, send);
  }

  /// The cheapest possible read, for a server that answers neither permission
  /// call. Only an explicit access error is a denial.
  static Future<bool?> _probe(String model, OdooCall send) async {
    try {
      await send({
        'model': model,
        'method': 'search_count',
        'args': [
          [
            ['id', '=', 0],
          ],
        ],
        'kwargs': const {},
      });
      return true;
    } catch (e) {
      final message = e.toString().toLowerCase();
      final isAccessError = message.contains('accesserror') ||
          message.contains('access error') ||
          message.contains('not allowed to access') ||
          message.contains('do not have access');
      return isAccessError ? false : null;
    }
  }
}
