import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';

/// The type `LoadingAnimationWidget.staggeredDotsWave` builds; the package does
/// not export it.
final Type _dotsWave = LoadingAnimationWidget.staggeredDotsWave(
  color: const Color(0xFFFFFFFF),
  size: 1,
).runtimeType;

/// Finds the three dots a button shows while it is busy.
Finder findSpinner() =>
    find.byWidgetPredicate((widget) => widget.runtimeType == _dotsWave);
