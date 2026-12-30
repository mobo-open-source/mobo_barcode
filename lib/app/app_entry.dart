import 'package:flutter/material.dart';
import 'package:odoo_rpc/odoo_rpc.dart' show OdooSessionExpiredException;
import 'package:shared_preferences/shared_preferences.dart';

import '../shared/widgets/loaders/loading_indicator.dart';
import '../shared/widgets/errors/module_not_installed_error.dart';

import '../features/login/pages/server_setup_screen.dart';
import '../features/login/pages/app_lock_screen.dart';

import '../core/services/session_service.dart';
import '../core/odoo/database_expiry.dart';
import '../core/services/odoo_session_manager.dart';
import '../core/services/barcode_access_service.dart';
import '../core/services/biometric_context_service.dart';
import '../core/services/connectivity_service.dart';
import '../core/routing/page_transition.dart';

import 'home_scaffold.dart';

/// Entry point widget that resolves authentication state and routes the user
/// to the appropriate screen on app launch.
class AppEntry extends StatefulWidget {
  /// When true, the biometric prompt is bypassed for this navigation.
  final bool skipBiometric;

  const AppEntry({super.key, this.skipBiometric = false});

  @override
  State<AppEntry> createState() => _AppEntryState();
}

/// Why [AppEntry] signs the saved account out; all null when it doesn't.
typedef _Refusal = ({
  bool databaseExpired,
  RequiredModule? missing,
  AccessDenial? denial,
});

class _AppEntryState extends State<AppEntry> {
  late Future<Map<String, dynamic>> _initFuture;
  bool _moduleDialogShown = false;

  @override
  void initState() {
    super.initState();
    ConnectivityService.instance.startMonitoring();
    _initFuture = _checkAuthStatus();
  }

  Future<Map<String, dynamic>> _checkAuthStatus() async {
    await SessionService.instance.initialize();
    final prefs = await SharedPreferences.getInstance();

    final session = SessionService.instance.currentSession;
    final isLoggedIn = session != null;
    final biometricEnabled = prefs.getBool('biometric_enabled') ?? false;

    bool sessionValid = false;
    bool signedOut = false;
    bool databaseExpired = false;
    RequiredModule? moduleMissingOnResume;

    if (isLoggedIn) {
      sessionValid = await OdooSessionManager.isSessionValid();

      if (sessionValid) {
        try {
          // A server that never answers must not keep the app on the loader.
          // Nothing is signed out in there, so an answer that comes too late
          // changes nothing.
          final refusal = await _refusalByServer().timeout(_serverLimit);

          if (refusal != null) {
            // Undone right here rather than left for a dialog button to do
            // later — otherwise `isLoggedIn` stays true in prefs and every
            // subsequent app start re-hits and re-shows the same failure
            // forever with nothing the user can do about it.
            await OdooSessionManager.logout();
            signedOut = true;
            databaseExpired = refusal.databaseExpired;
            moduleMissingOnResume = refusal.missing;
            final denial = refusal.denial;
            if (denial != null) {
              BarcodeAccessService.setPendingSignOutDenial(denial);
            }
          } else {
            final currentSession = await OdooSessionManager.getCurrentSession();
            if (currentSession == null) {
              // Expired (and signed out) by the revoked-session handler
              // while the checks ran; it is already navigating.
              signedOut = true;
            } else {
              await SessionService.instance
                  .storeAccount(
                    currentSession,
                    currentSession.password,
                    markAsCurrent: true,
                  )
                  .timeout(const Duration(seconds: 5));
            }
          }
        } on OdooSessionExpiredException {
          // Already signed out by the session manager's handler.
          signedOut = true;
        } catch (_) {
          // A server that failed to answer says nothing about the session,
          // the module or the access: the app opens as usual, unless the
          // session was ended while the checks ran.
          signedOut = await OdooSessionManager.getCurrentSession() == null;
        }
      }
    }

    return {
      'isLoggedIn': isLoggedIn && sessionValid && !signedOut,
      'biometricEnabled': biometricEnabled,
      'moduleMissingOnResume': moduleMissingOnResume,
      'databaseExpired': databaseExpired,
    };
  }

  /// How long the server may take to answer the start-up checks.
  static const Duration _serverLimit = Duration(seconds: 16);

  /// Why the signed-in account can't be used any more, or null when it can.
  ///
  /// The database comes first: one that has expired since this session was
  /// made is refused whoever the user is.
  Future<_Refusal?> _refusalByServer() async {
    // Through the session manager, so a session the server ended while the
    // app was closed signs out here rather than at the first screen.
    final info = await OdooSessionManager.safeCallRPC(
      '/web/session/get_session_info',
      'call',
      {},
    );
    if (info is Map && DatabaseExpiry.hasExpired(info['expiration_date'])) {
      return (databaseExpired: true, missing: null, denial: null);
    }

    final accessService = BarcodeAccessService();
    final missing = await accessService.missingRequiredModule();
    if (missing != null) {
      return (databaseExpired: false, missing: missing, denial: null);
    }
    final denial = await accessService.checkUserAccess();
    return denial == null
        ? null
        : (databaseExpired: false, missing: null, denial: denial);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _initFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: LoadingIndicator()),
          );
        }

        if (snapshot.hasError || snapshot.data == null) {
          return const ServerSetupScreen();
        }

        final data = snapshot.data!;
        final isLoggedIn = data['isLoggedIn'] as bool;
        final biometricEnabled = data['biometricEnabled'] as bool;
        final moduleMissingOnResume =
            data['moduleMissingOnResume'] as RequiredModule?;
        final databaseExpired = data['databaseExpired'] == true;

        // Already signed out in `_checkAuthStatus` above; this is where the
        // user lands, and the screen says why.
        if (databaseExpired) {
          return const ServerSetupScreen(
            initialError: DatabaseExpiredException.message,
          );
        }

        final biometricContext = BiometricContextService();
        final shouldSkipBiometric =
            widget.skipBiometric || biometricContext.shouldSkipBiometric;

        if (isLoggedIn && biometricEnabled && !shouldSkipBiometric) {
          return AppLockScreen(
            onAuthenticationSuccess: () {
              Navigator.pushReplacement(
                context,
                dynamicRoute(
                  context,
                  const AppEntry(skipBiometric: true),
                ),
              );
            },
          );
        }

        // The account was already signed out in `_checkAuthStatus` above —
        // this dialog is just a notification, so its own button only needs
        // to close it, not sign anything out itself.
        if (moduleMissingOnResume != null) {
          if (!_moduleDialogShown) {
            _moduleDialogShown = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              showModuleMissingDialog(context, module: moduleMissingOnResume);
            });
          }
          return const ServerSetupScreen();
        }

        if (isLoggedIn) {
          return const HomeScaffold();
        }

        return const ServerSetupScreen();
      },
    );
  }
}
