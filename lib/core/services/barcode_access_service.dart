import 'package:flutter/foundation.dart';
import 'package:odoo_rpc/odoo_rpc.dart' show OdooException, OdooSessionExpiredException;

import '../odoo/odoo_version.dart';
import 'odoo_access.dart';
import 'odoo_session_manager.dart';

/// Why [BarcodeAccessService.checkUserAccess] refused the currently
/// authenticated user.
enum AccessDenial {
  /// The user is a portal or public user (`res.users.share == true`) — never
  /// an internal employee, regardless of any group it happens to carry.
  portalUser,

  /// An internal user whose Inventory role is "none": not a member of
  /// `stock.group_stock_user`, the group every stock/barcode operation in this
  /// app requires. Fixed in Odoo by giving the user the Inventory role (User or
  /// Administrator).
  noInventoryRole,

  /// An internal user who holds the Inventory role, but whom the server still
  /// will not let read `stock.picking` — the model every screen in this app is
  /// built on — through a customised access rule.
  noInventoryAccess,
}

/// The wording of an [AccessDenial].
extension AccessDenialMessage on AccessDenial {
  /// What to tell the user, in the same words every login screen uses.
  String get message => switch (this) {
    AccessDenial.portalUser =>
      'Portal users cannot use this app. Please log in with an internal '
          'user account.',
    AccessDenial.noInventoryRole =>
      'This user account has no Inventory access. Please ask your '
          'administrator to set the Inventory role on your user (User or '
          'Administrator).',
    AccessDenial.noInventoryAccess =>
      'This user account does not have Inventory/Barcode access. Please '
          'contact your administrator.',
  };

  /// The heading of the "Access Denied" dialog. Each kind names itself, because
  /// the heading is what tells an administrator which of the three to go and
  /// fix.
  String get title => switch (this) {
    AccessDenial.portalUser => 'Access Denied — Portal User',
    AccessDenial.noInventoryRole => 'Access Denied — No Inventory Access',
    AccessDenial.noInventoryAccess => 'Access Denied',
  };
}

/// The Odoo module the connected server must have for this app: Barcode
/// (`stock_barcode`) on Enterprise, Inventory (`stock`) on Community.
enum RequiredModule { inventory, barcode }

/// The names of a [RequiredModule].
extension RequiredModuleInfo on RequiredModule {
  /// The module's name as Odoo's Apps screen shows it.
  String get label => switch (this) {
    RequiredModule.inventory => 'Inventory',
    RequiredModule.barcode => 'Barcode',
  };

  /// The module's technical name.
  String get technicalName => switch (this) {
    RequiredModule.inventory => 'stock',
    RequiredModule.barcode => 'stock_barcode',
  };

  String get message =>
      'The required "$label" module is not installed on this server. '
      'Please contact your administrator to install it.';
}

/// Thrown when the account being switched to cannot use this app, so the
/// caller can tell the user why instead of reporting a generic failure.
class AccountAccessDeniedException implements Exception {
  const AccountAccessDeniedException(this.denial);

  final AccessDenial denial;

  String get message => denial.message;

  @override
  String toString() => message;
}

/// Checks whether the currently authenticated session is allowed to use this
/// app's barcode features: the server must have the module this app needs —
/// Barcode (`stock_barcode`) on Enterprise, Inventory (`stock`) on Community,
/// where the app does the same work through plain RPC — and the user must be
/// an internal user with Inventory access.
///
/// Both checks read the *current* session fresh on every call rather than
/// caching, matching [OdooVersion]/[OdooCompat]'s own rule: an account switch
/// must never see a stale answer computed for the previous account.
class BarcodeAccessService {
  static AccessDenial? _pendingSignOutDenial;

  /// Records why the user was signed out, to be shown once the app lands back
  /// on the server-setup screen after [AppEntry] signs a user out because their
  /// already-active session failed the access check on resume. The reason —
  /// not just its wording — is kept, so the screen can title the notice for
  /// what actually went wrong.
  static void setPendingSignOutDenial(AccessDenial denial) {
    _pendingSignOutDenial = denial;
  }

  /// Returns the denial set by [setPendingSignOutDenial], clearing it so it is
  /// only ever shown once.
  static AccessDenial? consumePendingSignOutDenial() {
    final denial = _pendingSignOutDenial;
    _pendingSignOutDenial = null;
    return denial;
  }

  /// The module the signed-in server is missing, or null when it has what this
  /// app needs: Barcode on Enterprise, Inventory on Community.
  ///
  /// Each is asked through a model only it defines — `stock_barcode.cancel.operation`
  /// (16–20) and `stock.picking` — with `fields_get`, which needs no access
  /// rights, so every user gets the true answer, not just administrators. Only a
  /// definite answer from the server turns the user away; a network failure
  /// lets them in, to find out on their first screen instead.
  Future<RequiredModule?> missingRequiredModule() async {
    if (await isEnterpriseServer()) {
      final installed = await _modelExists('stock_barcode.cancel.operation');
      return installed == false ? RequiredModule.barcode : null;
    }
    final installed = await _modelExists('stock.picking');
    return installed == false ? RequiredModule.inventory : null;
  }

  /// Whether the server runs Odoo Enterprise. `web_enterprise` adds `warning`
  /// and `expiration_date` to the session info of every internal user, on 16
  /// through 20; Community's `web` never sends them. (`server_version_info`
  /// cannot tell: a source install reports `''` with Enterprise addons too.)
  @visibleForTesting
  Future<bool> isEnterpriseServer() async {
    try {
      final info = await sessionInfoCall().timeout(_probeTimeout);
      return info is Map &&
          (info.containsKey('expiration_date') || info.containsKey('warning'));
    } catch (_) {
      return false;
    }
  }

  /// True when [model] exists on the server, false when the server says it does
  /// not, null when there was no answer.
  Future<bool?> _modelExists(String model) async {
    try {
      final fields = await moduleProbeCall({
        'model': model,
        'method': 'fields_get',
        'args': const [],
        'kwargs': const {
          'attributes': ['string'],
        },
      }).timeout(_probeTimeout);
      // Anything else is not Odoo's answer, e.g. a proxy's maintenance page.
      return fields is Map ? fields.isNotEmpty : null;
    } on OdooSessionExpiredException {
      return null;
    } on OdooException catch (e) {
      // A dead session can answer with an error that looks like a missing
      // model; check before calling the module missing.
      final state = await OdooSessionManager.verifiedState();
      // Not a missing model either while Odoo can't reach its database: it
      // then answers 404 too.
      if (state == SessionState.ended || state == SessionState.unreachable) {
        return null;
      }
      // The server answered and refused the model: it is not installed
      // (a `KeyError` on 16–18, a 404 on 19 and 20). Any other fault of its
      // own says nothing about the model.
      final text = e.toString();
      return text.contains('KeyError') || text.contains('404') ? false : null;
    } catch (_) {
      await OdooSessionManager.expireIfRevoked();
      return null;
    }
  }

  static const Duration _probeTimeout = Duration(seconds: 10);

  /// Reads the session info of the signed-in server. Replaceable in tests.
  @visibleForTesting
  static Future<dynamic> Function() sessionInfoCall = _sessionInfo;

  /// The RPC [missingRequiredModule] asks its models through. Replaceable in
  /// tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload)
      moduleProbeCall = OdooSessionManager.callKwWithCompany;

  static Future<dynamic> _sessionInfo() async {
    final client = await OdooSessionManager.getClientEnsured();
    return client.callRPC('/web/session/get_session_info', 'call', const {});
  }

  /// Returns the reason the current user is refused, or null when they may
  /// proceed.
  ///
  /// The checks run from the broadest to the narrowest — is this an internal
  /// user at all, do they hold an Inventory role, and will the server actually
  /// let them touch `stock.picking` — so the message names the first thing an
  /// administrator would have to fix.
  Future<AccessDenial?> checkUserAccess() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final userId = session?.userId;
      if (userId == null) return null;
      return await checkAccessFor(
        userId,
        major: OdooVersion.parseMajor(session?.odooSession.serverVersion),
      );
    } catch (_) {
      await OdooSessionManager.expireIfRevoked();
      // Fail open: never lock a user out over a transient RPC failure. A
      // genuine denial is re-checked on every login/switch/resume, so it
      // cannot be permanently bypassed by one flaky request.
      return null;
    }
  }

  /// [checkUserAccess] for [userId] on a server of [major] version.
  ///
  /// `res.users.share` is read first: a plain field read, and the definitive
  /// "this is not an internal employee" signal on every version. When it
  /// cannot be read, `base.group_user` stands in for it. Everything after that
  /// — the group and the model permission — goes through [OdooAccess], which
  /// speaks each release's own dialect, and only a definite `false` denies: an
  /// unanswerable probe leaves the user in.
  @visibleForTesting
  Future<AccessDenial?> checkAccessFor(int userId, {int? major}) async {
    bool? isInternal;
    try {
      final read = await OdooAccess.callKw({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [userId],
          ['share'],
        ],
        'kwargs': const {},
      });
      if (read is List && read.isNotEmpty) {
        final row = read.first;
        if (row is Map && row['share'] is bool) {
          if (row['share'] == true) return AccessDenial.portalUser;
          // `share == false` *is* the internal-user answer.
          isInternal = true;
        }
      }
    } catch (_) {
      // Unreadable: decided by the group below. Not allowed to end the check,
      // or the Inventory checks that follow would never run.
    }

    isInternal ??=
        await OdooAccess.hasGroup(userId, 'base.group_user', major: major);
    if (isInternal == false) return AccessDenial.portalUser;

    final hasRole = await OdooAccess.hasGroup(
      userId,
      'stock.group_stock_user',
      major: major,
    );
    if (hasRole == false) return AccessDenial.noInventoryRole;

    // With the role, a customised ACL can still refuse the model outright, so
    // its own permission is asked for rather than inferred from the groups.
    final canUse = await OdooAccess.canAccessModel(
      'stock.picking',
      major: major,
    );
    if (canUse == false) return AccessDenial.noInventoryAccess;

    return null;
  }
}
