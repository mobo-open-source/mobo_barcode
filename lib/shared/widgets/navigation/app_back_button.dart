import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

/// The app's back arrow: the Hugeicons rounded "arrow left", in the colour the app
/// bar gives its icons unless [color] says otherwise.
///
/// The theme uses it for every automatic back button too
/// (`ActionIconThemeData.backButtonIconBuilder`), so an app bar with no `leading`
/// of its own shows the same arrow as one that sets [AppBackButton].
class AppBackIcon extends StatelessWidget {
  final double size;
  final Color? color;

  const AppBackIcon({super.key, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) {
    return HugeIcon(
      icon: HugeIcons.strokeRoundedArrowLeft01,
      size: size,
      color: color ?? IconTheme.of(context).color,
    );
  }
}

/// The back button of an app bar — [AppBackIcon] in a button that goes back, or
/// runs [onPressed] when the screen has something to ask first.
class AppBackButton extends StatelessWidget {
  /// What the button does; by default it pops the screen.
  final VoidCallback? onPressed;

  /// The arrow's colour; by default the app bar's own.
  final Color? color;

  const AppBackButton({super.key, this.onPressed, this.color});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      onPressed: onPressed ?? () => Navigator.maybePop(context),
      icon: AppBackIcon(color: color),
    );
  }
}
