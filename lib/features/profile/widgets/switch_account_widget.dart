import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:mobo_barcode/features/operations/providers/operations_provider.dart';
import 'package:hugeicons/hugeicons.dart';

import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../app/app_entry.dart';
import '../../../core/models/appsession.dart';
import '../../../core/services/session_service.dart';
import '../../login/utils/sign_in_navigation.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/odoo/database_expiry.dart';
import '../../../core/services/barcode_access_service.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/services/biometric_context_service.dart';
import '../../../shared/widgets/dialogs/access_denied_dialog.dart';
import '../../../shared/widgets/errors/module_not_installed_error.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../company/providers/company_provider.dart';
import '../../login/pages/credentials_screen.dart';
import '../../../core/routing/page_transition.dart';
import '../../login/pages/server_setup_screen.dart';
import '../providers/profile_provider.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';

/// Thrown when the server of the account being switched to lacks the module
/// this app needs.
class _ModuleMissingException implements Exception {
  const _ModuleMissingException(this.module);

  final RequiredModule module;
}

/// A widget that lists all saved Odoo sessions and lets the user switch between accounts.
class SwitchAccountWidget extends StatelessWidget {
  const SwitchAccountWidget({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color subtitleColor = isDark ? Colors.grey[400]! : Colors.grey[600]!;
    final Color iconColor = isDark ? Colors.grey[400]! : Colors.grey[600]!;

    return Consumer<SessionService>(
      builder: (context, sessionService, child) {
        final currentSession = sessionService.currentSession;

        final otherAccounts = sessionService.storedAccounts.where((account) {
          if (currentSession == null) return false;
          if (account['userId'] == currentSession.userId) return false;

          return !_isCurrentAccount(account, sessionService);
        }).toList();


        final accountCount = otherAccounts.length;

        return Theme(
          // Keeps the row flat while it expands: no divider lines above and
          // below the children, and no ripple on the header.
          data: Theme.of(context).copyWith(
            dividerColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
          ),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            // Same padding and chevron as the Settings / Logout tiles.
            tilePadding: const EdgeInsets.only(left: 16, right: 22),
            leading: HugeIcon(
              icon: HugeIcons.strokeRoundedUserSwitch,
              size: 22,
              color: iconColor,
            ),
            trailing: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: isDark ? Colors.grey[400] : Colors.black54,
            ),
            title: Text(
              'Switch Accounts',
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontWeight: FontWeight.normal,
                fontSize: 16,
              ),
            ),
            subtitle: Text(
              accountCount > 0
                  ? '$accountCount other account${accountCount != 1 ? 's' : ''} available'
                  : 'Manage and switch between accounts',
              style: TextStyle(color: subtitleColor),
            ),
            children: [
              if (accountCount == 0)
                _buildEmptyState(context, sessionService)
              else
                ...otherAccounts.map(
                  (account) =>
                      _buildAccountTile(context, account, sessionService),
                ),
              _buildAddAccountButton(context),
            ],
          ),
        );
      },
    );
  }

  bool _isCurrentAccount(
    Map<String, dynamic> account,
    SessionService sessionService,
  ) {
    // One rule for "is this the signed-in account" shared with removal, so a
    // tile that can be tapped to delete is never the account in use.
    return sessionService.isCurrentAccount(account);
  }

  Widget _buildEmptyState(BuildContext context, SessionService sessionService) {
    final surfaces = context.surfaces;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: Theme.of(context).primaryColor.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: HugeIcon(
                icon:
                HugeIcons.strokeRoundedUserAdd01,
                size: 30,
                color: Theme.of(context).primaryColor,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'No Other Accounts',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: surfaces.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Add multiple accounts to switch between them quickly',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: surfaces.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  /// One saved account, laid out like the manufacturing app's switch-account
  /// row: the whole row switches to that account, and the trailing menu holds
  /// the destructive action instead of a second button competing with it.
  Widget _buildAccountTile(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService,
  ) {
    final surfaces = context.surfaces;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final needsReauth =
        account['needsReauth']?.toString() == 'true' ||
        account['password']?.toString().isEmpty == true;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: surfaces.inputFill,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: surfaces.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          onTap: () => _switchAccount(context, account, sessionService),
          leading: _buildUserAvatar(account, isDark, context),
          title: Text(
            account['userName'] ?? 'Unknown User',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: surfaces.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w500,
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                account['database'] ?? 'Unknown Database',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: surfaces.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                ),
              ),
              if (needsReauth)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 12,
                        color: surfaces.warning,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Needs re-authentication',
                        style: TextStyle(
                          color: surfaces.warning,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          trailing: PopupMenuButton<String>(
            tooltip: 'Account options',
            position: PopupMenuPosition.over,
            color: surfaces.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            icon: HugeIcon(
              icon: HugeIcons.strokeRoundedMoreVertical,
              color: surfaces.textSecondary,
              size: 20,
            ),
            onSelected: (value) {
              if (value == 'delete') {
                _removeAccount(context, account, sessionService);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: 'delete',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    HugeIcon(
                      icon: HugeIcons.strokeRoundedDelete02,
                      color: Colors.red,
                      size: 20,
                    ),
                    SizedBox(width: 12),
                    Text(
                      'Delete',
                      style: TextStyle(
                        color: Colors.red,
                        fontWeight: FontWeight.w500,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAddAccountButton(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16),
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: () {
          Navigator.push(
            context,
            dynamicRoute(context, ServerSetupScreen(isAddingAccount: true)),
          );
        },
        icon: const HugeIcon(icon:HugeIcons.strokeRoundedUserAdd01, size: 18),
        label: const Text('Add Account'),
        style: ElevatedButton.styleFrom(
          backgroundColor: Theme.of(context).primaryColor,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(vertical: 16),
        ),
      ),
    );
  }

  Future<void> _switchAccount(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService,
  ) async {
    final surfaces = context.surfaces;

    final needsReauth = account['needsReauth']?.toString() == 'true';
    final hasEmptyPassword = account['password']?.toString().isEmpty == true;

    if (needsReauth || hasEmptyPassword) {
      Navigator.push(
        context,
        dynamicRoute(
          context,
          CredentialsScreen(
            url: account['serverUrl'] ?? '',
            database: account['database'] ?? '',
            prefilledUsername: account['username'] ?? account['userName'],
          ),
          settings: const RouteSettings(name: SignInRoutes.credentials),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: surfaces.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: Theme.of(context).primaryColor),
              const SizedBox(height: 16),
              Text(
                'Switching Account...',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: surfaces.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    try {
      await _performDirectAccountSwitch(context, account, sessionService);
    } on AccountAccessDeniedException catch (e) {
      // The session has already been rolled back to the account that was
      // active, so this is only about telling the user why the switch did
      // not happen.
      if (context.mounted) {
        Navigator.pop(context);
        await showAccessDeniedDialog(
          context,
          denial: e.denial,
          // Stays in the app, on the account that was already signed in.
          actionLabel: 'OK',
        );
      }
    } on _ModuleMissingException catch (e) {
      // Rolled back too: the user stays on the account that was active.
      if (context.mounted) {
        Navigator.pop(context);
        await showModuleMissingDialog(
          context,
          module: e.module,
          actionLabel: 'OK',
        );
      }
    } on AccountNeedsSignInException {
      // The saved session was ended on the server. Nothing was switched; the
      // user signs in to that account again, with its password (and 2FA).
      if (context.mounted) {
        Navigator.pop(context);
        CustomSnackbar.showError(context, AccountNeedsSignInException.message);
        Navigator.push(
          context,
          dynamicRoute(
            context,
            CredentialsScreen(
              url: account['serverUrl'] ?? '',
              database: account['database'] ?? '',
              prefilledUsername: account['username'] ?? account['userName'],
            ),
            settings: const RouteSettings(name: SignInRoutes.credentials),
          ),
        );
      }
    } on DatabaseExpiredException {
      // Also rolled back to the account that was active, so the user stays
      // where they were; a snackbar, not a dialog, because there is nothing
      // to decide.
      if (context.mounted) {
        Navigator.pop(context);
        CustomSnackbar.showError(context, DatabaseExpiredException.message);
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.pop(context);

        if (e.toString().toLowerCase().contains('authentication') ||
            e.toString().toLowerCase().contains('password') ||
            e.toString().toLowerCase().contains('credentials')) {
          Navigator.push(
            context,
            dynamicRoute(
              context,
              CredentialsScreen(
                url: account['serverUrl'] ?? '',
                database: account['database'] ?? '',
                prefilledUsername: account['username'] ?? account['userName'],
              ),
              settings: const RouteSettings(name: SignInRoutes.credentials),
            ),
          );
        } else {
          _showErrorDialog(
            context,
            'Switch Failed',
            _parseAccountSwitchError(e.toString()),
          );
        }
      }
    }
  }

  Future<void> _removeAccount(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService,
  ) async {
    final surfaces = context.surfaces;

    final primary = Theme.of(context).primaryColor;
    final name = account['userName'] ?? 'this account';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: surfaces.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Account',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 18,
            color: surfaces.textPrimary,
          ),
        ),
        // Says what removing does and does not do: the account stays on the
        // server, only this device forgets it.
        content: Text(
          'Remove $name from this device? You will need to sign in again to '
          'add it back.',
          style: TextStyle(
            fontSize: 15,
            height: 1.4,
            color: surfaces.textSecondary,
          ),
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  style: ElevatedButton.styleFrom(
                    foregroundColor: primary,
                    backgroundColor: surfaces.card,
                    elevation: 0,
                    side: BorderSide(color: primary),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text(
                    'Delete',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (confirmed == true) {
      // By the account itself — user, server and database — not by a position
      // or a user id, which other accounts share. See
      // [SessionService.removeAccount].
      final removed = await sessionService.removeAccount(account);
      if (!context.mounted) return;
      CustomSnackbar.show(
        context: context,
        title: removed ? 'Success' : 'Could not remove account',
        message: removed
            ? 'Account ${account['userName']} removed'
            : 'Account ${account['userName']} could not be removed. Please '
                'try again.',
        type: removed ? SnackbarType.success : SnackbarType.error,
      );
    }
  }

  Widget _buildUserAvatar(
    Map<String, dynamic> account,
    bool isDark,
    BuildContext context,
  ) {
    final serverUrl = account['serverUrl'] as String?;
    final userId = account['userId'];

    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: context.surfaces.borderStrong,
          width: 2,
        ),
      ),
      child: ClipOval(
        child: _buildAvatarImage(serverUrl, userId, isDark, account, context),
      ),
    );
  }

  Widget _buildAvatarImage(
    String? serverUrl,
    dynamic userId,
    bool isDark,
    Map<String, dynamic>? account,
    BuildContext context,
  ) {
    final imageBase64 = account != null
        ? account['imageBase64'] as String?
        : null;
    if (imageBase64 != null && imageBase64.isNotEmpty) {
      try {
        return Image.memory(
          const Base64Decoder().convert(imageBase64),
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) {
            return CircleAvatar(
              radius: 34,
              backgroundColor: context.surfaces.cardMuted,
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedUserCircle,
                size: 30,
                color: context.surfaces.textTertiary,
              ),
            );
          },
        );
      } catch (_) {
        // Falls through to the placeholder icon.
      }
    }

    if (serverUrl == null || userId == null) {
      return _buildDefaultAvatar(isDark, context, account);
    }

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final avatarUrl =
        '$serverUrl/web/image?model=res.users&id=$userId&field=image_128&unique=$timestamp';

    return CachedNetworkImage(
      imageUrl: avatarUrl,
      fit: BoxFit.cover,
      fadeInDuration: const Duration(milliseconds: 200),
      placeholder: (context, url) {
        return Container(
          color: context.surfaces.cardMuted,
          child: HugeIcon(
            icon:
            HugeIcons.strokeRoundedUser,
            size: 20,
            color: context.surfaces.textSecondary,
          ),
        );
      },
      errorWidget: (context, url, error) {
        return _buildDefaultAvatar(isDark, context, account);
      },
    );
  }

  Widget _buildDefaultAvatar(
    bool isDark,
    BuildContext context, [
    Map<String, dynamic>? account,
  ]) {
    final userName = account?['userName'] as String?;
    if (userName != null && userName.isNotEmpty) {
      final initials = _getUserInitials(userName);
      return Container(
        color: context.surfaces.cardMuted,
        child: Center(
          child: Text(
            initials,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: context.surfaces.textSecondary,
            ),
          ),
        ),
      );
    }

    return Container(
      color: context.surfaces.cardMuted,
      child: HugeIcon(
        icon:
        HugeIcons.strokeRoundedUser,
        size: 20,
        color: context.surfaces.textSecondary,
      ),
    );
  }

  String _getUserInitials(String userName) {
    final parts = userName.trim().split(' ');
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    } else if (parts.isNotEmpty && parts[0].isNotEmpty) {
      return parts[0].substring(0, 1).toUpperCase();
    }
    return 'U';
  }

  Future<void> _performDirectAccountSwitch(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService,
  ) async {
    final biometricContext = BiometricContextService();
    biometricContext.startAccountOperation('account_switch');
    AppSessionData? previousSession;

    try {
      final username =
          account['username']?.toString() ?? account['userName']?.toString();

      // Kept with the session for the company switch; not needed to resume.
      final password =
          await sessionService.retrievePasswordWithMultiplePatterns(account) ??
              '';

      // Snapshotted so the switch can be rolled back to whatever was active
      // before it, if a later check refuses the account.
      previousSession = await OdooSessionManager.getCurrentSession();

      AppSessionData? newSession;

      final restoredSession =
          sessionService.buildSessionFromStoredAccount(account, password);
      if (restoredSession != null) {
        // Resumed with its saved session id, asked before anything is
        // switched. A session the server has ended (Devices → Log out, a
        // password change, `db_name` moved) is never brought back with the
        // stored password: the account is signed in to again by the user.
        final check = await OdooSessionManager.checkSession(
          serverUrl: restoredSession.serverUrl,
          sessionId: restoredSession.sessionId,
          userId: restoredSession.userId,
        );
        if (check.state == SessionState.unreachable) {
          throw ServerUnreachableException(
            'Unable to reach server. Please verify the URL and network.',
          );
        }
        if (check.state == SessionState.ended) {
          throw const AccountNeedsSignInException();
        }
        final resumed = check.sessionId == restoredSession.sessionId
            ? restoredSession
            : restoredSession.copyWith(
                odooSession:
                    restoredSession.odooSession.updateSessionId(check.sessionId),
              );
        await sessionService.updateSessionDirectly(resumed);

        // The first check of the switch. A saved session never goes through
        // `authenticate`, which is where a fresh sign-in is checked, so its
        // database is asked here — before the access check, and rolled back
        // to the account that was active.
        final restoredClient = await OdooSessionManager.getClientEnsured();
        if (await DatabaseExpiry.isExpired(restoredClient)) {
          if (previousSession != null) {
            await sessionService.updateSessionDirectly(previousSession);
          }
          throw const DatabaseExpiredException();
        }
        newSession = resumed;
      } else {
        // Saved before session ids were stored: the password is the only way
        // back in.
        if (password.isEmpty) throw const AccountNeedsSignInException();
        newSession = await OdooSessionManager.authenticate(
          serverUrl: account['serverUrl'],
          database: account['database'],
          username: username ?? '',
          password: password,
        );
      }
      if (newSession == null) throw Exception('Authentication failed');

      // The switch has already pointed the active session at this account,
      // so the check reads the account being switched *to*. A portal user,
      // or an internal user without Inventory access, cannot use this app at
      // all: roll back to the account that was active and report it, rather
      // than landing on a screen whose own check would sign every account
      // out on arrival.
      // Its server is asked for the module first, as at sign-in: the start-up
      // check would otherwise sign the account out on arrival.
      final missing = await BarcodeAccessService().missingRequiredModule();
      if (missing != null) {
        // The catch below goes back to the account that was active.
        throw _ModuleMissingException(missing);
      }
      final denial = await BarcodeAccessService().checkUserAccess();
      if (denial != null) {
        if (previousSession != null) {
          await sessionService.updateSessionDirectly(previousSession);
        }
        // The catch below ends the biometric account operation for every
        // way out of this method, this one included.
        throw AccountAccessDeniedException(denial);
      }

      await OdooSessionManager.getClientEnsured();

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        context.read<CompanyProvider>().initialize();
        context.read<ProfileProvider>().fetchUserProfile();

      });

      final selectedCompany = newSession.companyId;

      final fixedSession = newSession.copyWith(
        selectedCompanyId: selectedCompany,
        allowedCompanyIds: newSession.allowedCompanyIds,
      );

      /// Save corrected session, under the id Odoo may have moved it to
      /// during the checks above.
      await OdooSessionManager.updateSession(fixedSession);
      sessionService.updateSession(
        await OdooSessionManager.getCurrentSession() ?? fixedSession,
      );

      if (context.mounted) {
        // The list of operations is the old account's; the new one starts from
        // a loading state rather than from it.
        context.read<OperationsProvider>().reset();
        Navigator.pop(context);
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const AppEntry()),
              (_) => false,
        );

        biometricContext.endAccountOperation('account_switch');
      }
    } catch (e) {
      biometricContext.endAccountOperation('account_switch');
      // Failed halfway: the screen still shows the account that was active,
      // so that is the one to stay signed in to. Not when a session was ended
      // meanwhile; nobody is signed in then.
      final active = await OdooSessionManager.getCurrentSession();
      final before = previousSession;
      if (active != null &&
          before != null &&
          (active.serverUrl != before.serverUrl ||
              active.database != before.database ||
              active.userId != before.userId)) {
        await sessionService.updateSessionDirectly(before);
      }
      rethrow;
    }
  }

  String _parseAccountSwitchError(String error) {
    final errorLower = error.toLowerCase();

    // First: its wording mentions "database", which the cases below would
    // read as a wrong-database error.
    if (errorLower.contains('this database has expired')) {
      return DatabaseExpiredException.message;
    }

    if (errorLower.contains('access denied') ||
        errorLower.contains('invalid login') ||
        errorLower.contains('authentication failed') ||
        errorLower.contains('wrong login/password') ||
        errorLower.contains('invalid username or password') ||
        errorLower.contains('login failed')) {
      return 'Authentication failed. This account may need re-authentication.';
    }

    if (errorLower.contains('database') && errorLower.contains('not found')) {
      return 'Database not found. Please check your server configuration.';
    }

    if (errorLower.contains('connection') ||
        errorLower.contains('network') ||
        errorLower.contains('timeout') ||
        errorLower.contains('unreachable')) {
      return 'Unable to connect to server. Please check your internet connection.';
    }

    if (errorLower.contains('500') ||
        errorLower.contains('internal server error')) {
      return 'Server error occurred. Please try again later.';
    }

    if (errorLower.contains('permission') || errorLower.contains('access')) {
      return 'Access denied. Please check your user permissions.';
    }

    return 'Failed to switch account. Please try again or re-add this account.';
  }

  void _showErrorDialog(BuildContext context, String title, String message) {
    final surfaces = context.surfaces;

    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: surfaces.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.error_outline_rounded,
                size: 24,
                color: Colors.red.shade400,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: const TextStyle(fontSize: 15, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
