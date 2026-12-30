import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/services/connectivity_service.dart';
import 'package:mobo_barcode/core/services/error_manager.dart';

/// Providers keep a failed load as `e.toString()`, so the error screen has to
/// tell the cause apart from text alone. Each case below is a real shape of
/// error the app produces.
void main() {
  ErrorInfo analyze(Object error) => ErrorManager.analyzeError(error);

  group('connection failures', () {
    test('no internet, as the exception or as the string a provider kept', () {
      final typed = analyze(NoInternetException('offline'));
      final text = analyze(NoInternetException('offline').toString());

      expect(typed.title, "You're offline");
      expect(text.title, "You're offline");
      expect(typed.type, ErrorType.network);
    });

    test('server unreachable, typed or as a SocketException', () {
      expect(
        analyze(ServerUnreachableException('down')).title,
        "Can't reach the server",
      );
      expect(
        analyze(const SocketException('Connection refused')).title,
        "Can't reach the server",
      );
      expect(
        analyze("SocketException: Failed host lookup: 'odoo.example.com'")
            .title,
        "Can't reach the server",
      );
    });

    test('a timeout is its own message, not "unreachable"', () {
      expect(analyze(TimeoutException('slow')).title,
          'Server is taking too long');
      expect(
        analyze('Exception: Connection timed out after 30s').title,
        'Server is taking too long',
      );
    });
  });

  group('server answered with a failure', () {
    test('5xx and werkzeug NotFound are a server error', () {
      for (final raw in [
        '500 Internal Server Error',
        'ClientException: status code: 502',
        '503 Service Unavailable',
        'werkzeug.exceptions.NotFound: 404 Not Found',
      ]) {
        final info = analyze(raw);
        expect(info.title, 'Server error', reason: raw);
        expect(info.type, ErrorType.server, reason: raw);
      }
    });

    test('an AccessError traceback is access denied, not a missing app', () {
      // The traceback names stock.picking and contains "error", "not" and
      // "model" — everything the old, looser module check keyed on.
      const traceback =
          'OdooException: odoo.exceptions.AccessError: You are not allowed to '
          'access Transfer (stock.picking) records.\n'
          '  File "odoo/models.py", line 5120, in _check_access\n'
          '  File "odoo/addons/stock/models/stock_picking.py", line 33';

      final info = analyze(traceback);

      expect(info.title, 'Access denied');
      expect(info.type, ErrorType.permission);
    });

    test('a session that has expired asks for a new sign-in', () {
      expect(analyze('OdooSessionExpiredException: Session expired').title,
          'Session expired');
    });
  });

  group('app not installed', () {
    test('a KeyError on a model names the app that is missing', () {
      final info = analyze("KeyError: 'mrp.production'");

      expect(info.type, ErrorType.moduleNotInstalled);
      expect(info.moduleName, 'Manufacturing');
      expect(info.message, contains('"Manufacturing"'));
    });

    test('an unknown model still says an app is missing, without a name', () {
      final info = analyze("KeyError: 'x_custom.thing'");

      expect(info.type, ErrorType.moduleNotInstalled);
      expect(info.message, isNot(contains('Unknown Module')));
    });

    test('Odoo MissingError (deleted record) is not a missing app', () {
      const missing =
          'OdooException: odoo.exceptions.MissingError: Record does not exist '
          'or has been deleted.\n  File "odoo/models.py", line 4021';

      expect(analyze(missing).type, isNot(ErrorType.moduleNotInstalled));
    });
  });

  test('anything unrecognised gets the generic message with a Retry hint', () {
    final info = analyze(Exception('boom'));

    expect(info.title, 'Something went wrong');
    expect(info.message, contains('Retry'));
    expect(info.type, ErrorType.general);
  });
}
