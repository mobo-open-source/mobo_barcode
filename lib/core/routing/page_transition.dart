import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

/// Slide-from-right with fade — used for forward navigation on Android.
PageRoute<T> slidingPageTransitionRL<T>(
  BuildContext context,
  Widget page, {
  RouteSettings? settings,
}) {
  const curve = Curves.easeOutCubic;
  return PageRouteBuilder<T>(
    settings: settings,
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final offsetAnimation = Tween<Offset>(
        begin: const Offset(0.3, 0.0),
        end: Offset.zero,
      ).chain(CurveTween(curve: curve)).animate(animation);

      final fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
        CurvedAnimation(parent: animation, curve: Curves.easeOut),
      );

      return SlideTransition(
        position: offsetAnimation,
        child: FadeTransition(opacity: fadeAnimation, child: child),
      );
    },
  );
}

/// Slide-from-left with fade — used for reverse/back navigation on Android.
PageRoute<T> slidingPageTransitionLR<T>(
  BuildContext context,
  Widget page, {
  RouteSettings? settings,
}) {
  const curve = Curves.easeOutCubic;
  return PageRouteBuilder<T>(
    settings: settings,
    pageBuilder: (context, animation, secondaryAnimation) => page,
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final offsetAnimation = Tween<Offset>(
        begin: const Offset(-0.3, 0.0),
        end: Offset.zero,
      ).chain(CurveTween(curve: curve)).animate(animation);

      final fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
        CurvedAnimation(parent: animation, curve: Curves.easeOut),
      );

      return SlideTransition(
        position: offsetAnimation,
        child: FadeTransition(opacity: fadeAnimation, child: child),
      );
    },
  );
}

/// Returns a platform-appropriate page route: [CupertinoPageRoute] on iOS and
/// a sliding transition on Android. Set [fromLeft] to animate from the left.
///
/// [settings] names the route, for the code that later needs to recognise it
/// in the stack (see `closeSignInScreens`).
PageRoute<T> dynamicRoute<T>(
  BuildContext context,
  Widget page, {
  bool fromLeft = false,
  RouteSettings? settings,
}) {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return CupertinoPageRoute<T>(
      builder: (context) => page,
      fullscreenDialog: false,
      settings: settings,
    );
  }
  return fromLeft
      ? slidingPageTransitionLR<T>(context, page, settings: settings)
      : slidingPageTransitionRL<T>(context, page, settings: settings);
}
