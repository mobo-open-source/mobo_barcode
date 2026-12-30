import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Every outlined button in the app — text and border — is the primary colour.
///
/// The theme makes that the default (`outlined_button_test.dart`), but a button can
/// override it where it is built, and a screen did: greys, black, white, a faded
/// brand colour, the "accent" tint. This reads the source of every outlined button
/// and fails on a colour that is not the primary one, so it cannot creep back.
void main() {
  /// Colours an outlined button must not use. `Colors.transparent` is fine.
  final forbidden = <String, RegExp>{
    'Colors.white/black/grey/red': RegExp(r'Colors\.(white|black|grey|red)'),
    'a text colour': RegExp(r'textPrimary|textSecondary|textTertiary'),
    'a neutral border': RegExp(r'borderStrong|surfaces\.border|colors\.divider|\.divider'),
    'a muted icon colour': RegExp(r'iconMuted'),
    'the accent tint': RegExp(r'\baccent\b'),
    'an inverse surface': RegExp(r'inverseSurface|onInverseSurface'),
    'a faded primary': RegExp(r'(primary\w*|Primary\w*)\.(withOpacity|withValues)'),
  };

  /// Files that legitimately differ, and why.
  const exceptions = {
    // The danger variant is red on purpose: it marks a destructive action.
    'lib/shared/widgets/mobo/mobo_button.dart',
    // Defined by the theme itself, in primary; the disabled state fades it.
    'lib/core/theme/app_theme.dart',
  };

  final starts = RegExp(r'OutlinedButton(\.icon)?\(|IconButton\.outlined\(');

  /// The text from [start] to the parenthesis that closes the one it ends on.
  String block(String source, int start) {
    final open = source.indexOf('(', start);
    var depth = 0;
    for (var i = open; i < source.length; i++) {
      if (source[i] == '(') depth++;
      if (source[i] == ')') {
        depth--;
        if (depth == 0) return source.substring(start, i + 1);
      }
    }
    return source.substring(start);
  }

  test('no outlined button overrides the primary colour', () {
    final problems = <String>[];
    var checked = 0;

    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll('\\', '/');
      if (exceptions.contains(path)) continue;

      final source = file.readAsStringSync();
      for (final match in starts.allMatches(source)) {
        checked++;
        final text = block(source, match.start);
        final line = '\n'.allMatches(source.substring(0, match.start)).length + 1;
        forbidden.forEach((what, pattern) {
          final hit = pattern.firstMatch(text);
          if (hit != null) problems.add('$path:$line uses $what (${hit.group(0)})');
        });
      }
    }

    expect(checked, greaterThan(5), reason: 'the scan found the buttons');
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
