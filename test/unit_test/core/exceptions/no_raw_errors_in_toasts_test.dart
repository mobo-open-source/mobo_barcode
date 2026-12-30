import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// An operator must never be shown `OdooException: {code: 200, …}` or
/// `FormatException: Unexpected character … <!DOCTYPE html>`: what a failure
/// says goes through `readableOdooError`. This reads the source for the ways a
/// raw exception reaches a notification and fails on any it finds, so a new
/// screen cannot bring the old wording back.
void main() {
  // The notification calls whose text is for the operator.
  final shown = RegExp(
    r'(?:showError|SnackBar)\(([^;]*?)\);',
    dotAll: true,
  );

  // A caught exception put into text, or run through the helpers that cut it
  // at the first comma and leave the rest of the error map in view.
  final raw = RegExp(
    r'\$\{?(?:e|err|error|ex|exception)\b'
    r'|\b(?:e|err|error|ex|exception)\.toString\(\)'
    r'|\bcleanedError\('
    r'|\berrorMessageFor\(',
  );

  test('no toast or snackbar shows a raw exception', () {
    final offences = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();

      for (final call in shown.allMatches(source)) {
        final arguments = call.group(1)!;
        if (!raw.hasMatch(arguments)) continue;

        final line = '\n'.allMatches(source.substring(0, call.start)).length + 1;
        offences.add('${entity.path}:$line  ${arguments.trim().split('\n').first}');
      }
    }

    expect(
      offences,
      isEmpty,
      reason: 'Run the error through readableOdooError(e, generic: …) '
          'instead:\n${offences.join('\n')}',
    );
  });

  test('nothing cuts an Odoo error at its first comma', () {
    // `cleanedError` / `errorMessageFor` keep what is left of the error map
    // (`Scan failed: FormatException: …`) when a failure is not one Odoo wrote
    // for people. A message a provider hands back to a screen is not inside a
    // `showError(…)` call, so it is looked for on its own.
    final cutters = RegExp(r'\b(?:cleanedError|errorMessageFor)\(');
    final offences = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();

      for (final call in cutters.allMatches(source)) {
        final line = '\n'.allMatches(source.substring(0, call.start)).length + 1;
        offences.add('${entity.path}:$line');
      }
    }

    expect(
      offences,
      isEmpty,
      reason: 'Use readableOdooError(e, generic: …) instead:\n'
          '${offences.join('\n')}',
    );
  });
}
