import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

import 'package:provider/provider.dart';
import '../../../shared/widgets/loaders/loading_widget.dart';
import '../../../app/app_entry.dart';
import '../../../core/routing/page_transition.dart';
import '../../../core/odoo/database_expiry.dart';
import '../../../core/services/barcode_access_service.dart';
import '../../../shared/widgets/dialogs/access_denied_dialog.dart';
import '../../../shared/widgets/errors/module_not_installed_error.dart';
import '../providers/login_provider.dart';
import '../utils/auth_failure.dart';
import 'otp_page.dart';
import 'reset_password_screen.dart';
import 'login_layout.dart';
import '../../../core/services/session_service.dart';
import '../../../core/services/odoo_server_database.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/biometric_context_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/sign_in_navigation.dart';

/// Screen that collects username and password for a given server/database
/// combination and performs the Odoo login. Also supports adding a second
/// account to an existing session via [isAddingAccount].
class CredentialsScreen extends StatefulWidget {
  /// The fully-qualified server URL passed from the server-setup screen.
  final String url;

  /// The Odoo database name selected on the previous screen.
  final String database;

  /// When true the login flow stores the new session alongside the existing
  /// one rather than replacing it.
  final bool isAddingAccount;

  /// Optional username to pre-populate the email field.
  final String? prefilledUsername;

  /// Set by the server-setup screen that pushed this one. When the database
  /// turns out to have expired, this screen pops with the message and that
  /// screen — where the server and database were chosen, and so where the user
  /// can pick another — shows it. False where there is no such screen beneath
  /// (re-signing in from the account list), and the message stays on this form.
  final bool fromServerSetup;

  const CredentialsScreen({
    super.key,
    required this.url,
    required this.database,
    this.isAddingAccount = false,
    this.prefilledUsername,
    this.fromServerSetup = false,
  });

  @override
  State<CredentialsScreen> createState() => _CredentialsScreenState();
}

class _CredentialsScreenState extends State<CredentialsScreen> {
  late LoginProvider _provider;

  bool _shouldValidate = false;

  bool emailHasError = false;
  bool passwordHasError = false;

  String? inlineError;

  /// Set by [_addNewAccount] when it fails specifically because the server
  /// is missing the required barcode module, so [_handleSubmit] can show
  /// [showModuleMissingDialog] instead of an inline error for that one case.
  RequiredModule? _lastAddAccountMissingModule;

  /// Set by [_addNewAccount] when the account was refused because it is a
  /// portal user or lacks Inventory access, so [_handleSubmit] can show the
  /// access-denied dialog rather than an inline error.
  AccessDenial? _lastAddAccountDenial;

  final FocusNode _emailFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _provider = LoginProvider();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _provider.setUrlFromFullUrl(widget.url);
      _provider.setDatabase(widget.database);
      // Nothing was chosen on the server step: the server picks its own.
      _provider.autoDatabase = widget.database.isEmpty && !widget.isAddingAccount;

      if (widget.prefilledUsername != null &&
          widget.prefilledUsername!.isNotEmpty) {
        _provider.emailController.text = widget.prefilledUsername!;
      }

      if (mounted) {
        if (_provider.emailController.text.isEmpty) {
          FocusScope.of(context).requestFocus(_emailFocus);
        } else {
          FocusScope.of(context).requestFocus(_passwordFocus);
        }
      }
    });
  }

  Future<void> _handleSubmit(LoginProvider provider) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _shouldValidate = true;
    });
    final formValid = provider.formKey.currentState?.validate() ?? false;
    setState(() {
      emailHasError = provider.emailController.text.isEmpty;
      final pwd = provider.passwordController.text;
      passwordHasError = pwd.isEmpty;
      inlineError = null;
    });

    if (!formValid) {
      await HapticFeedback.lightImpact();
      return;
    }

    if (widget.isAddingAccount) {
      _lastAddAccountMissingModule = null;
      _lastAddAccountDenial = null;
      final success = await _addNewAccount(provider);
      if (!mounted) return;
      if (success) {
        setState(() {
          inlineError = null;
        });
      } else if (_lastAddAccountDenial != null) {
        final screenContext = context;
        // The dialog carries the reason; the provider's copy is cleared with
        // the inline one so [build]'s sync cannot put that same text back
        // under the form behind the dialog.
        setState(() {
          inlineError = null;
          provider.errorMessage = null;
        });
        showAccessDeniedDialog(
          context,
          denial: _lastAddAccountDenial!,
          // Returns to the account that started the flow, not to the login.
          actionLabel: 'OK',
          onClose: () {
            // Pops CredentialsScreen and the ServerSetupScreen beneath it,
            // back to the already-logged-in account this flow started from —
            // the same way the missing-module case below leaves this form.
            final navigator = Navigator.of(screenContext);
            for (var i = 0; i < 2 && navigator.canPop(); i++) {
              navigator.pop();
            }
          },
        );
      } else if (_lastAddAccountMissingModule != null) {
        final module = _lastAddAccountMissingModule!;
        final screenContext = context;
        setState(() {
          inlineError = null;
          provider.errorMessage = null;
        });
        showModuleMissingDialog(
          context,
          module: module,
          onClose: () {
            // Pops CredentialsScreen and the ServerSetupScreen beneath it,
            // back to the already-logged-in account this flow started
            // from. Guarded with canPop() so a shallower-than-expected
            // stack stops instead of popping past the app's own root.
            final navigator = Navigator.of(screenContext);
            for (var i = 0; i < 2 && navigator.canPop(); i++) {
              navigator.pop();
            }
          },
        );
      } else if (provider.errorMessage != null) {
        await HapticFeedback.heavyImpact();
        if (!mounted) return;
        setState(() {
          inlineError = provider.errorMessage;
        });
      } else {
        // The attempt failed but deliberately left no message — the 2FA case,
        // which has already pushed the OTP screen on top of this one.
        setState(() {
          inlineError = null;
        });
      }
    } else {
      final biometricContext = BiometricContextService();
      biometricContext.startAccountOperation('login');

      final ok = await provider.login(context);

      if (!mounted) return;

      switch (ok) {
        case LoginResult.success:
          setState(() {
            inlineError = null;
          });

          await Future.delayed(const Duration(milliseconds: 100));
          TextInput.finishAutofillContext(shouldSave: true);
          if (!mounted) return;

          Navigator.of(context).pushAndRemoveUntil(
            dynamicRoute(context, const AppEntry()),
            (route) => false,
          );
          break;

        case LoginResult.twoFactorRequired:
          unawaited(_openTotpPage(provider));
          break;

        // Both of these take the provider's own message rather than a
        // literal: [build] syncs `inlineError` back to
        // `provider.errorMessage` on the next frame regardless, so a
        // different literal here only flashes for one frame before being
        // replaced by the provider's wording.
        case LoginResult.invalidCredentials:
          setState(() => inlineError = provider.errorMessage ??
              'Incorrect email or password. Please check your login '
                  'credentials.');
          break;

        case LoginResult.networkError:
          setState(() => inlineError = provider.errorMessage ??
              'Network error occurred. Please check your internet connection '
                  'and server URL.');
          break;

        // The account itself was fine, so no dialog: the message goes back to
        // the URL screen when there is one, else it is shown under the form.
        case LoginResult.databaseExpired:
          _showDatabaseExpired(provider);
          break;

        case LoginResult.moduleMissing:
          final moduleContext = context;
          showModuleMissingDialog(
            context,
            module: provider.missingModule ?? RequiredModule.inventory,
            onClose: () => closeSignInScreens(moduleContext),
          );
          break;

        case LoginResult.accessDenied:
          // A blocking dialog, like the missing-module case above: the
          // account is refused by the server outright, which an inline hint
          // under the form is easy to miss.
          setState(() => inlineError = null);
          final deniedContext = context;
          showAccessDeniedDialog(
            context,
            denial: provider.accessDenial ?? AccessDenial.noInventoryRole,
            onClose: () => closeSignInScreens(deniedContext),
          );
          break;
      }
    }
  }

  @override
  void dispose() {
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _provider.dispose();
    super.dispose();
  }

  Future<bool> _addNewAccount(LoginProvider provider) async {
    // Cleared up front the same way [LoginProvider.login] clears it, so a
    // message left over from the previous attempt cannot be restored by the
    // provider/inline-error sync in [build] while this attempt is running.
    provider.errorMessage = null;
    provider.setBusy(true);

    try {
      final biometricContext = BiometricContextService();
      biometricContext.startAccountOperation('add_account');

      final sessionService = SessionService.instance;
      final current = sessionService.currentSession;
      String serverUrl = widget.url.isNotEmpty
          ? widget.url
          : (current?.serverUrl ?? '');
      // An empty name with a server URL given means the server picks its own
      // database; only fall back to the active account's when no URL was.
      String database = widget.database.isNotEmpty || widget.url.isNotEmpty
          ? widget.database
          : (current?.database ?? '');

      serverUrl = _ensureScheme(serverUrl);

      if (serverUrl.isEmpty) {
        provider.errorMessage =
            'Server URL or Database is missing. Please go back and try again.';
        biometricContext.endAccountOperation('add_account');
        return false;
      }

      // The server hides its list and picks its own database: resolve the
      // name through its sign-in form.
      if (database.isEmpty) {
        try {
          database = await OdooServerDatabase.resolveDatabase(
            serverUrl: serverUrl,
            login: provider.emailController.text.trim(),
            password: provider.passwordController.text,
          );
        } on ServerDatabaseTwoFactorRequired catch (e) {
          final resolved = await OdooServerDatabase.databaseOfSession(
            serverUrl: serverUrl,
            sessionId: e.sessionId,
          );
          if (resolved == null) rethrow;
          database = resolved;
          // Carry on: authenticate below raises the usual 2FA step.
        }
        provider.setDatabase(database);
      }

      final newSession = await OdooSessionManager.authenticate(
        serverUrl: serverUrl,
        database: database,
        username: provider.emailController.text.trim(),
        password: provider.passwordController.text,
      );

      if (newSession == null) {
        provider.errorMessage =
            'Incorrect email or password. Please check your login credentials.';
        biometricContext.endAccountOperation('add_account');
        return false;
      }

      // OdooSessionManager.authenticate() already pointed the active session
      // at this new account the moment Odoo accepted the password — if the
      // checks below reject it, `current` (captured before authenticating)
      // is what gets restored so the previously active account is never
      // silently lost.
      //
      // Module is checked first: a server missing Inventory is always
      // reported as that, rather than blamed on the user's own access
      // rights (admins typically never bother granting them on a server
      // that doesn't have the module installed anyway). Portal/access is
      // only checked once the module is confirmed present.
      final accessService = BarcodeAccessService();
      final missing = await accessService.missingRequiredModule();
      if (missing != null) {
        if (current != null) {
          await OdooSessionManager.updateSession(current);
        }
        _lastAddAccountMissingModule = missing;
        biometricContext.endAccountOperation('add_account');
        return false;
      }

      final denial = await accessService.checkUserAccess();
      if (denial != null) {
        if (current != null) {
          await OdooSessionManager.updateSession(current);
        }
        _lastAddAccountDenial = denial;
        provider.errorMessage = denial.message;
        biometricContext.endAccountOperation('add_account');
        return false;
      }

      await OdooSessionManager.getClientEnsured();

      await OdooSessionManager.getAllowedCompaniesList();

      final selectedCompany = newSession.companyId;
      final fixedSession = newSession.copyWith(
        selectedCompanyId: selectedCompany,
        allowedCompanyIds: newSession.allowedCompanyIds,
      );
      await fixedSession.saveToPrefs();
      await OdooSessionManager.updateSession(fixedSession);
      sessionService.updateSession(fixedSession);

      try {
        final prefs = await SharedPreferences.getInstance();
        List<String> urls = prefs.getStringList('previous_server_urls') ?? [];
        if (!urls.contains(serverUrl)) {
          urls.insert(0, serverUrl);
          if (urls.length > 10) {
            urls = urls.take(10).toList();
          }
          await prefs.setStringList('previous_server_urls', urls);
        }
        await prefs.setString('server_db_$serverUrl', database);
      } catch (_) {
        // Only the suggestions for the next sign-in.
      }

      await sessionService.switchToAccount(newSession);

      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          dynamicRoute(context, const AppEntry()),
          (route) => false,
        );
      }

      biometricContext.endAccountOperation('add_account');
      return true;
    } catch (e) {
      // By type, ahead of the text matching below: the message mentions
      // "database", and nothing here may read it as anything but what it is.
      // `authenticate` refuses an expired database before this account becomes
      // the active one, so there is nothing to roll back.
      if (e is DatabaseExpiredException) {
        BiometricContextService().endAccountOperation('add_account');
        if (mounted) _showDatabaseExpired(provider);
        return false;
      }

      if (isTwoFactorError(e)) {
        // The account operation is deliberately left open across this hop:
        // ending it starts the biometric grace period, which would let the
        // app lock fire while the user is still entering their OTP. The OTP
        // screen closes it out when it finishes.
        if (!mounted) return false;
        unawaited(_openTotpPage(provider, isAddingAccount: true));
        // Left blank rather than set: the OTP screen is now on top, and an
        // inline error under the form behind it is both unreachable and
        // wrong — the account was not refused, it just needs a second factor.
        provider.errorMessage = null;
        return false;
      }

      // A wrong password reaches here as the raw OdooException from
      // [OdooSessionManager.authenticate], whose toString() is Odoo's whole
      // error map — server traceback included. Classified into the same one
      // sentence the sign-in screen shows instead of being dumped into the
      // inline error row verbatim.
      provider.errorMessage = e is ServerDatabaseSignInException
          ? e.message
          : authFailureMessage(
        e,
        fallback: 'Could not add the account. Please check your credentials '
            'and server settings.',
      );
      BiometricContextService().endAccountOperation('add_account');

      return false;
    } finally {
      provider.setBusy(false);
    }
  }

  /// Opens the two-factor page and handles how it comes back. It pops with a
  /// [TotpRejection] when the code was fine but the account was refused, and
  /// with nothing on Back; a successful sign-in replaces the whole stack.
  Future<void> _openTotpPage(
    LoginProvider provider, {
    bool isAddingAccount = false,
  }) async {
    final rejection = await Navigator.push<TotpRejection>(
      context,
      MaterialPageRoute<TotpRejection>(
        settings: const RouteSettings(name: SignInRoutes.totp),
        builder: (_) => TotpPage(
          protocol: provider.selectedProtocol,
          serverUrl: provider.getFullUrl(),
          database: provider.database!,
          username: provider.emailController.text.trim(),
          password: provider.passwordController.text.trim(),
          isAddingAccount: isAddingAccount,
        ),
      ),
    );

    switch (rejection) {
      case TotpRejection.databaseExpired:
        // The add-account operation was left open across the hop to the OTP
        // page, and the page that would have ended it never got that far.
        if (isAddingAccount) {
          BiometricContextService().endAccountOperation('add_account');
        }
        if (mounted) _showDatabaseExpired(provider);
      case null:
        break;
    }
  }

  /// Reports that the database has expired. Whoever signs in is refused, so
  /// nothing on this form can fix it: where the server and database were
  /// chosen on the screen beneath, this pops with the message for that screen to
  /// show; otherwise it is shown under the form.
  void _showDatabaseExpired(LoginProvider provider) {
    if (widget.fromServerSetup) {
      Navigator.of(context).pop(DatabaseExpiredException.message);
      return;
    }

    // Both copies: [build] syncs `inlineError` back to the provider's, so
    // setting only this one would be undone on the next frame.
    provider.errorMessage = DatabaseExpiredException.message;
    setState(() => inlineError = DatabaseExpiredException.message);
  }

  /// Prepends 'https://' to [url] if it has no scheme.
  /// Prefixes [url] with a scheme when it has none.
  ///
  /// Uses [_provider.selectedProtocol] — the protocol the user actually
  /// selected on the server-setup screen — rather than hard-coding
  /// `https://`. A schemeless [url] should not reach this method in the
  /// normal flow (both call sites already pass a value built from
  /// [LoginProvider.getFullUrl] or a stored, already-schemed session URL),
  /// but forcing HTTPS here would silently break an HTTP-only server if it
  /// ever did.
  String _ensureScheme(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return trimmed;
    final hasScheme =
        trimmed.startsWith('http://') || trimmed.startsWith('https://');
    return hasScheme ? trimmed : '${_provider.selectedProtocol}$trimmed';
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _provider,
      child: Consumer<LoginProvider>(
        builder: (context, provider, child) {
          if (provider.errorMessage != inlineError) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              setState(() {
                inlineError = provider.errorMessage;
              });
            });
          }

          return LoginLayout(
            title: widget.isAddingAccount ? 'Add Account' : 'Sign In',
            subtitle: widget.isAddingAccount
                ? 'Enter credentials for the new account'
                : 'Enter your credentials to continue',
            backButton: Positioned(
              top: 24,
              left: 0,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => Navigator.of(context).pop(),
                  borderRadius: BorderRadius.circular(32),
                  child: Container(
                    height: 64,
                    width: 64,
                    alignment: Alignment.center,
                    child: const HugeIcon(
                      icon: HugeIcons.strokeRoundedArrowLeft01,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                ),
              ),
            ),
            child: Form(
              key: provider.formKey,
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    LoginTextField(
                      autofillHints: const [
                        AutofillHints.username,
                        AutofillHints.email,
                      ],
                      controller: provider.emailController,
                      hint: 'Email',
                      prefixIcon: HugeIcon(icon: HugeIcons.strokeRoundedMail01),
                      keyboardType: TextInputType.emailAddress,
                      enabled: !provider.disableFields,
                      focusNode: _emailFocus,
                      textInputAction: TextInputAction.next,
                      hasError: emailHasError,
                      autovalidateMode: _shouldValidate
                          ? AutovalidateMode.onUserInteraction
                          : AutovalidateMode.disabled,
                      validator: (value) {
                        if (provider.isLoadingDatabases || !_shouldValidate) {
                          return null;
                        }
                        if (value == null || value.isEmpty) {
                          return 'Email is required';
                        }
                        return null;
                      },
                      onChanged: (val) {
                        setState(() {
                          emailHasError = val.isEmpty;
                          // The provider's copy is cleared alongside the
                          // local one: [build] syncs `inlineError` back to
                          // `provider.errorMessage`, so clearing only the
                          // local field would put the message straight back
                          // on the next frame.
                          inlineError = null;
                          provider.errorMessage = null;
                        });
                      },
                      onFieldSubmitted: (_) {
                        FocusScope.of(context).requestFocus(_passwordFocus);
                      },
                    ),
                    const SizedBox(height: 16),

                    LoginTextField(
                      autofillHints: const [AutofillHints.password],
                      controller: provider.passwordController,
                      hint: 'Password',
                      prefixIcon: HugeIcon(icon: HugeIcons.strokeRoundedLockPassword),
                      obscureText: provider.obscurePassword,
                      enabled: !provider.disableFields,
                      focusNode: _passwordFocus,
                      textInputAction: TextInputAction.done,
                      hasError: passwordHasError,
                      autovalidateMode: _shouldValidate
                          ? AutovalidateMode.onUserInteraction
                          : AutovalidateMode.disabled,
                      validator: (value) {
                        if (provider.isLoadingDatabases || !_shouldValidate) {
                          return null;
                        }
                        if (value == null || value.isEmpty) {
                          return 'Password is required';
                        }
                        if (value.isEmpty) {
                          return 'Password must be at least 1 characters';
                        }
                        return null;
                      },
                      suffixIcon: IconButton(
                        icon: Icon(
                          provider.obscurePassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          color: Colors.black54,
                          size: 20,
                        ),
                        onPressed: provider.togglePasswordVisibility,
                      ),
                      onChanged: (val) {
                        setState(() {
                          passwordHasError = val.isEmpty;
                          inlineError = null;
                          provider.errorMessage = null;
                        });
                      },
                      onFieldSubmitted: (_) async {
                        if (!(provider.isLoading ||
                            provider.isLoadingDatabases)) {
                          await _handleSubmit(provider);
                        }
                      },
                    ),
                    const SizedBox(height: 8),

                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            dynamicRoute(
                              context,
                              ResetPasswordScreen(
                                url: widget.url,
                                database: widget.database,
                              ),
                            ),
                          );
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          'Forgot Password?',
                          style: GoogleFonts.manrope(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    LoginInsecureProtocolNote(protocol: provider.getFullUrl()),
                    LoginErrorDisplay(error: inlineError),

                    LoginButton(
                      text: widget.isAddingAccount ? 'Add Account' : 'Sign In',
                      isLoading: provider.isLoading,
                      loadingWidget: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            widget.isAddingAccount
                                ? 'Adding Account'
                                : 'Signing In',
                            style: GoogleFonts.manrope(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 12),
                          const LoadingWidget(
                            color: Colors.white,
                            size: 28,
                            variant: LoadingVariant.staggeredDots,
                          ),
                        ],
                      ),
                      onPressed:
                          provider.isLoading || provider.isLoadingDatabases
                          ? null
                          : () async {
                              await _handleSubmit(provider);
                            },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
