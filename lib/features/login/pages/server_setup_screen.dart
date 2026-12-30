import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../providers/login_provider.dart';
import 'credentials_screen.dart';
import '../../../core/routing/page_transition.dart';
import '../../../core/services/barcode_access_service.dart';
import 'login_layout.dart';
import 'package:mobo_barcode/core/theme/app_surfaces.dart';
import '../../../shared/widgets/dialogs/access_denied_dialog.dart';
import '../utils/sign_in_navigation.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';

/// First screen of the login flow where the user enters a server URL and
/// selects a database. On success it pushes [CredentialsScreen].
class ServerSetupScreen extends StatefulWidget {
  /// When true, the flow adds a second account rather than replacing the
  /// existing session.
  final bool isAddingAccount;

  /// Why the user was brought back here instead of being signed in — an
  /// expired database found at app start or on resume. Shown under the form
  /// until the server, protocol or database is changed.
  final String? initialError;

  /// Also says [initialError] in a snackbar once the screen is up, for a
  /// sign-out the user did not ask for (the server ended the session): the
  /// line under the form gives way to the screen's own errors, such as a
  /// database lookup that fails, and this must still be read.
  final bool announceInitialError;

  const ServerSetupScreen({
    super.key,
    this.isAddingAccount = false,
    this.initialError,
    this.announceInitialError = false,
  });

  @override
  State<ServerSetupScreen> createState() => _ServerSetupScreenState();
}

class _ServerSetupScreenState extends State<ServerSetupScreen>
    with TickerProviderStateMixin {
  late AnimationController _databaseFadeController;
  late Animation<double> _databaseFadeAnimation;

  bool _shouldValidate = false;

  bool urlHasError = false;
  bool dbHasError = false;

  String? inlineError;

  /// Why the server and database last chosen here cannot be signed in to — an
  /// expired database, which is only learned after the password is accepted.
  ///
  /// Kept apart from [inlineError], which mirrors the provider's own errors:
  /// loading the database list clears those, and that load starts by itself
  /// when the last-used server is restored, so the message would vanish the
  /// moment the screen opened. Cleared only when the user changes the server,
  /// protocol or database, since the message is about that choice.
  String? _notice;

  /// How long the URL field must sit untouched before the database list is
  /// fetched, so typing a server address does not hit the network per keystroke.
  static const _urlTypingPause = Duration(seconds: 1);

  Timer? _urlDebounce;
  bool _awaitingSuggestionSelection = false;

  @override
  void initState() {
    super.initState();
    _notice = widget.initialError;
    final announce = widget.initialError;
    if (widget.announceInitialError && announce != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        CustomSnackbar.show(
          context: context,
          title: 'Signed out',
          message: announce,
          type: SnackbarType.warning,
          duration: const Duration(seconds: 5),
        );
      });
    }

    _databaseFadeController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );

    _databaseFadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _databaseFadeController,
      curve: Curves.easeInOut,
    ));

    // Set by AppEntry when an already-logged-in session fails the access
    // check on resume and gets signed out. Shown as a blocking notice, the same
    // as "Module Missing", rather than a snackbar that vanishes unread. It is
    // consumed here, once: the account is already signed out, so the notice
    // cannot come back on the next app start.
    final signOutDenial = BarcodeAccessService.consumePendingSignOutDenial();
    if (signOutDenial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // Already on the configuration screen, so closing the notice is all
        // "Back to Login" has to do.
        showAccessDeniedDialog(context, denial: signOutDenial);
      });
    }
  }

  @override
  void dispose() {
    _urlDebounce?.cancel();
    _databaseFadeController.dispose();
    super.dispose();
  }

  void _handleDatabaseFetch(LoginProvider provider) {
    if (provider.urlCheck && provider.dropdownItems.isNotEmpty) {
      _databaseFadeController.forward();
    } else if (!provider.urlCheck || provider.dropdownItems.isEmpty) {
      _databaseFadeController.reverse();
    }
  }

  /// Drops [_notice] because the user changed what it was about.
  void _clearNotice() {
    if (_notice != null) setState(() => _notice = null);
  }

  Future<void> _goToCredentials(LoginProvider provider) async {
    // Whatever was said about the last attempt is not about this one.
    _clearNotice();

    // Pressing Next does not take focus off the URL field, and a screen gives
    // focus back to the field it last had when it is returned to — so coming
    // back from the sign-in screens (with a message, or with Back) reopened the
    // keyboard on its own.
    //
    // Unfocused through the focused field itself, not `FocusScope.of(context)`:
    // the latter drops the keyboard but clears the history of the scope
    // *above* this screen, so this screen still remembers its URL field and
    // hands focus straight back to it. The field's own `unfocus` clears this
    // screen's history.
    FocusManager.instance.primaryFocus?.unfocus();

    // The sign-in screens say nothing about an expired database themselves:
    // they pop with the message and it is shown here, where the user can pick
    // another server or database.
    final message = await Navigator.push<String>(
      context,
      dynamicRoute<String>(
        context,
        CredentialsScreen(
          url: provider.getFullUrl(),
          database: provider.databaseForSignIn,
          isAddingAccount: widget.isAddingAccount,
          fromServerSetup: true,
        ),
        settings: const RouteSettings(name: SignInRoutes.credentials),
      ),
    );

    if (message != null && mounted) setState(() => _notice = message);
  }

  bool _canProceedToCredentials(LoginProvider provider) {
    return provider.urlController.text.trim().isNotEmpty &&
        (provider.autoDatabase ||
            (provider.database != null && provider.database!.isNotEmpty)) &&
        !provider.isLoadingDatabases &&
        provider.urlCheck;
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => LoginProvider(),
      child: Consumer<LoginProvider>(
        builder: (context, provider, child) {
          _handleDatabaseFetch(provider);

          if (!provider.isLoadingDatabases &&
              provider.errorMessage != inlineError) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              setState(() {
                inlineError = provider.errorMessage;
              });
            });
          }

          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              FocusScope.of(context).unfocus();
            },
            child: LoginLayout(
              title: 'Sign In',
              subtitle: 'Configure your server connection',
              child: Form(
                key: provider.formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _CustomAutocompleteField(
                      controller: provider.urlController,
                      suggestions: provider.previousUrls,
                      enableSuggestions: !provider.isLoadingDatabases &&
                          !(provider.urlCheck && provider.dropdownItems.isNotEmpty),
                      onSuggestionSelected: (String selection) {
                        _clearNotice();
                        provider.setUrlFromFullUrl(selection);

                        provider.seedUrlToHistory(selection);

                        final domain = provider.extractDomain(selection);

                        setState(() {
                          urlHasError = domain.isEmpty;
                          _awaitingSuggestionSelection = false;
                        });

                        if (domain.trim().isNotEmpty) {
                          _urlDebounce?.cancel();
                          // Also while a check runs: it is of another address.
                          if (provider.isValidUrl(domain)) {
                            setState(() {
                              dbHasError = false;
                              inlineError = null;
                              _shouldValidate = false;
                            });
                            provider.formKey.currentState?.validate();
                            provider.fetchDatabaseList();
                          }
                        }
                      },
                      child: LoginUrlTextField(
                        controller: provider.urlController,
                        hint: 'Enter Server Address',
                        prefixIcon: Icons.dns,
                        enabled: !provider.disableFields,
                        hasError: urlHasError,
                        selectedProtocol: provider.selectedProtocol,
                        isLoading: provider.isLoadingDatabases,
                        onProtocolAutoDetected: () {
                          setState(() {
                            _awaitingSuggestionSelection = false;
                            inlineError = null;
                            dbHasError = false;
                            _shouldValidate = false;
                          });
                          // The field strips the typed protocol and calls
                          // onChanged right after this, which schedules the
                          // fetch behind the typing pause. Fetching here too
                          // would skip that pause and load the list twice.
                          _urlDebounce?.cancel();
                          provider.formKey.currentState?.validate();
                        },
                        autovalidateMode: _shouldValidate
                            ? AutovalidateMode.onUserInteraction
                            : AutovalidateMode.disabled,
                        validator: (value) {
                          if (provider.isLoadingDatabases || !_shouldValidate) {
                            return null;
                          }
                          if (value == null || value.isEmpty) {
                            return 'Server URL is required';
                          }
                          return null;
                        },
                        onChanged: (val) {
                          // The error belongs to the address that was typed
                          // before this edit. Cleared on the provider as well,
                          // or build() copies it back after every keystroke.
                          provider.clearError();
                          // Nor may an answer for that address still come in.
                          provider.clearSettledDatabase();

                          final newUrlHasError = val.isEmpty;
                          if (urlHasError != newUrlHasError ||
                              dbHasError ||
                              inlineError != null ||
                              _notice != null ||
                              _shouldValidate) {
                            setState(() {
                              urlHasError = newUrlHasError;
                              dbHasError = false;
                              inlineError = null;
                              _notice = null;
                              _shouldValidate = false;
                            });
                            provider.formKey.currentState?.validate();
                          }

                          _urlDebounce?.cancel();
                          final trimmed = val.trim();
                          if (trimmed.isEmpty) {
                            provider.fetchDatabaseList();
                          } else {
                            _urlDebounce = Timer(_urlTypingPause, () {
                              if (!mounted) return;
                              if (_awaitingSuggestionSelection) {
                                return;
                              }
                              if (provider.isValidUrl(trimmed)) {
                                if (dbHasError || inlineError != null) {
                                  setState(() {
                                    dbHasError = false;
                                    inlineError = null;
                                  });
                                  provider.formKey.currentState?.validate();
                                }
                                provider.fetchDatabaseList();
                              }
                            });
                          }
                        },
                        onProtocolChanged: (protocol) {
                          _clearNotice();
                          provider.setProtocol(protocol);
                          provider.clearSettledDatabase();
                          final trimmed = provider.urlController.text.trim();
                          if (trimmed.isNotEmpty &&
                              provider.isValidUrl(trimmed)) {
                            _urlDebounce?.cancel();
                            _urlDebounce =
                                Timer(const Duration(milliseconds: 300), () {
                              if (!mounted) return;
                              if (_awaitingSuggestionSelection) {
                                return;
                              }
                              provider.fetchDatabaseList();
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 16),

                    AnimatedBuilder(
                      animation: _databaseFadeAnimation,
                      builder: (context, child) {
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          height: _databaseFadeAnimation.value > 0 ? null : 0,
                          child: Opacity(
                            opacity: _databaseFadeAnimation.value,
                            child: Transform.translate(
                              offset: Offset(
                                  0, (1 - _databaseFadeAnimation.value) * -20),
                              child: Column(
                                children: [
                                  LoginDropdownField(
                                    hint: provider.isLoadingDatabases
                                        ? 'Loading...'
                                        : provider.errorMessage != null
                                            ? 'Unable to load'
                                            : 'Database',
                                    value: provider.database,
                                    items: provider.urlCheck &&
                                            provider.dropdownItems.isNotEmpty
                                        ? provider.dropdownItems
                                        : [],
                                    onChanged: (provider.disableFields ||
                                            provider.isLoadingDatabases)
                                        ? null
                                        : (val) {
                                            provider.setDatabase(val);
                                            setState(() {
                                              dbHasError =
                                                  (val == null || val.isEmpty);
                                              inlineError = null;
                                              _notice = null;
                                            });
                                            provider.formKey.currentState
                                                ?.validate();
                                          },
                                    validator: (value) {
                                      if (provider.isLoadingDatabases ||
                                          !_shouldValidate) {
                                        return null;
                                      }
                                      if (value == null || value.isEmpty) {
                                        return 'Database is required';
                                      }
                                      return null;
                                    },
                                    hasError: dbHasError,
                                    autovalidateMode: _shouldValidate
                                        ? AutovalidateMode.onUserInteraction
                                        : AutovalidateMode.disabled,
                                  ),
                                  const SizedBox(height: 16),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),

                    LoginInsecureProtocolNote(
                      protocol: provider.selectedProtocol,
                    ),
                    LoginErrorDisplay(error: inlineError ?? _notice),

                    LoginButton(
                      text: 'Next',
                      onPressed: _canProceedToCredentials(provider)
                          ? () => _goToCredentials(provider)
                          : null,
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

/// An overlay-based autocomplete wrapper that shows a suggestions dropdown
/// beneath the wrapped [child] field as the user types a server URL.
class _CustomAutocompleteField extends StatefulWidget {
  /// The controller shared with the wrapped text field.
  final TextEditingController controller;

  /// The list of previously used server URLs used to populate suggestions.
  final List<String> suggestions;

  /// Called with the full URL string when the user taps a suggestion.
  final Function(String) onSuggestionSelected;

  /// The text field widget to wrap.
  final Widget child;

  /// Whether the suggestions overlay should be shown at all.
  final bool enableSuggestions;

  const _CustomAutocompleteField({
    required this.controller,
    required this.suggestions,
    required this.onSuggestionSelected,
    required this.child,
    this.enableSuggestions = true,
  });

  @override
  State<_CustomAutocompleteField> createState() =>
      _CustomAutocompleteFieldState();
}

class _CustomAutocompleteFieldState extends State<_CustomAutocompleteField> {
  bool _showSuggestions = false;
  List<String> _filteredSuggestions = [];
  late FocusNode _focusNode;
  OverlayEntry? _overlayEntry;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChanged);
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(_CustomAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.suggestions != widget.suggestions) {
      if (_focusNode.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (!widget.enableSuggestions) {
            _hideSuggestions();
            return;
          }
          _updateSuggestions();
          if (_filteredSuggestions.isNotEmpty && _overlayEntry == null) {
            _showSuggestionsOverlay();
          } else if (_overlayEntry != null) {
            try {
              _overlayEntry!.markNeedsBuild();
            } catch (_) {
              // The list is already on its way out.
            }
          }
        });
      }
    }

    if (oldWidget.enableSuggestions && !widget.enableSuggestions) {
      _hideSuggestions();
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    widget.controller.removeListener(_onTextChanged);
    _focusNode.dispose();
    _removeOverlay();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus) {
      if (!widget.enableSuggestions) return;
      _updateSuggestions();
      if (_filteredSuggestions.isNotEmpty) {
        _showSuggestionsOverlay();
      }
    } else {
      _hideSuggestions();
    }
  }

  void _onTextChanged() {
    if (_focusNode.hasFocus) {
      if (!widget.enableSuggestions) {
        _hideSuggestions();
        return;
      }
      _updateSuggestions();
      if (_overlayEntry != null) {
        if (_showSuggestions && _filteredSuggestions.isNotEmpty) {
          _overlayEntry!.markNeedsBuild();
        } else {
          _removeOverlay();
        }
      }
    }
  }

  void _updateSuggestions() {
    final text = widget.controller.text.toLowerCase().trim();

    if (!widget.enableSuggestions) {
      _filteredSuggestions = [];
      if (!mounted) return;
      setState(() {
        _showSuggestions = false;
      });
      _removeOverlay();
      return;
    }

    if (text.isEmpty) {
      _filteredSuggestions = List.from(widget.suggestions);
    } else {
      _filteredSuggestions = widget.suggestions.where((suggestion) {
        final suggestionLower = suggestion.toLowerCase();

        if (text.startsWith('http://') || text.startsWith('https://')) {
          return suggestionLower.startsWith(text);
        }

        final textDomain = _extractDomainFromUrl(text);
        final suggestionDomain = _extractDomainFromUrl(suggestionLower);
        if (suggestionDomain.startsWith(textDomain)) {
          return true;
        }

        return suggestionLower.contains(textDomain);
      }).toList();
    }

    if (!mounted) return;
    setState(() {
      _showSuggestions = _filteredSuggestions.isNotEmpty;
    });

    if (_overlayEntry != null) {
      if (_filteredSuggestions.isEmpty) {
        _removeOverlay();
      } else {
        try {
          _overlayEntry!.markNeedsBuild();
        } catch (_) {
          // The list is already on its way out.
        }
      }
    } else if (_filteredSuggestions.isNotEmpty) {
      _showSuggestionsOverlay();
    }
  }

  String _extractDomainFromUrl(String url) {
    if (url.startsWith('https://')) {
      return url.substring(8);
    } else if (url.startsWith('http://')) {
      return url.substring(7);
    }
    return url;
  }

  void _showSuggestionsOverlay() {
    if (_filteredSuggestions.isEmpty || !widget.enableSuggestions) {
      return;
    }

    if (_overlayEntry != null) {
      return;
    }

    final renderBox = context.findRenderObject() as RenderBox?;
    final fieldWidth =
        renderBox?.size.width ?? (MediaQuery.of(context).size.width - 48);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaces = context.surfaces;
    final backgroundColor = surfaces.card;
    final textColor = isDark ? Colors.white : Colors.black87;
    final hoverColor =
        isDark ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.05);

    _overlayEntry = OverlayEntry(
      builder: (overlayContext) => Positioned(
        width: fieldWidth,
        child: CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          offset: const Offset(0, 60),
          child: Material(
            elevation: 12.0,
            color: backgroundColor,
            borderRadius: BorderRadius.circular(12),
            shadowColor: Colors.black.withValues(alpha: 0.2),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.1)
                      : Colors.black.withValues(alpha: 0.1),
                  width: 1,
                ),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  shrinkWrap: true,
                  itemCount: _filteredSuggestions.length,
                  itemBuilder: (context, index) {
                    final suggestion = _filteredSuggestions[index];
                    return InkWell(
                      onTap: () {
                        widget.onSuggestionSelected(suggestion);
                        _hideSuggestions();
                        _focusNode.unfocus();
                      },
                      hoverColor: hoverColor,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 14),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                suggestion,
                                style: GoogleFonts.manrope(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: textColor,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _overlayEntry == null) return;
      final overlayState = Overlay.maybeOf(context);
      if (overlayState != null && overlayState.mounted) {
        overlayState.insert(_overlayEntry!);
      }
    });
  }

  void _hideSuggestions() {
    _removeOverlay();
    setState(() {
      _showSuggestions = false;
    });
  }

  void _removeOverlay() {
    if (_overlayEntry != null) {
      _overlayEntry?.remove();
      _overlayEntry = null;
    }
  }

  final LayerLink _layerLink = LayerLink();

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: Focus(
        focusNode: _focusNode,
        child: widget.child,
      ),
    );
  }
}
