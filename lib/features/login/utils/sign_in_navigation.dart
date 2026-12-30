import 'package:flutter/material.dart';

import '../../../core/routing/app_routes.dart';

/// Names for the sign-in screens' routes, so the stack can be told which of its
/// routes are part of a sign-in attempt without counting them.
class SignInRoutes {
  SignInRoutes._();

  /// The username and password screen.
  static const String credentials = '/sign-in/credentials';

  /// The two-factor code screen, pushed on top of [credentials].
  static const String totp = '/sign-in/totp';

  /// Whether [route] is one of the sign-in screens. The named-route form of
  /// the credentials screen ([AppRoutes.login]) counts too.
  static bool isSignIn(Route<dynamic> route) {
    final name = route.settings.name;
    return name == credentials || name == totp || name == AppRoutes.login;
  }
}

/// Closes the sign-in screens, returning to whatever is beneath them.
///
/// What the "Back to Login" button of the blocking notices does when the notice
/// interrupted a sign-in: the account was refused, so the form on screen can
/// never succeed, and the way forward is back to where sign-in began — the
/// server configuration screen, with the server and database the user had
/// entered still there, for a first sign-in; the screen they were on, for a
/// re-sign-in started from the account list.
///
/// Pops only the routes that are sign-in screens and leaves every other route
/// alone, so it does not depend on how many screens the flow had stacked up
/// (credentials alone, or credentials and a two-factor page) and never rebuilds
/// or discards the screens beneath. It stops rather than pop the last route
/// left, which would leave nothing on screen.
void closeSignInScreens(BuildContext context) {
  if (!context.mounted) return;

  // The keyboard of the form being closed goes first, rather than hanging over
  // the screen it is about to reveal until the form is finally disposed.
  FocusManager.instance.primaryFocus?.unfocus();

  final navigator = Navigator.of(context);
  navigator.popUntil(
    (route) => !SignInRoutes.isSignIn(route) || !navigator.canPop(),
  );
}
