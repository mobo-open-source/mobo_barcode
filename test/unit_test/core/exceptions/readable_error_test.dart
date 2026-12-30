import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:mobo_barcode/core/exceptions/app_exceptions.dart';
import 'package:mobo_barcode/core/odoo/database_expiry.dart';
import 'package:mobo_barcode/core/exceptions/readable_error.dart';
import 'package:mobo_barcode/features/count/services/validation_errors.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// What `odoo_rpc` throws for a server-side error: the whole error map as the
/// exception's text. [messageFirst] puts `message` straight after `name`, as the
/// server in the field does; otherwise `debug` comes between them.
OdooException odooError(
  String sentence, {
  String name = 'odoo.exceptions.UserError',
  bool messageFirst = true,
}) {
  const traceback = 'debug: Traceback (most recent call last):\n'
      '  File "/odoo/http.py", line 1, in _call\n'
      'odoo.exceptions.UserError: boom\n';
  return OdooException(
    messageFirst
        ? '{code: 0, message: Odoo Server Error, data: {name: $name, '
            'message: $sentence, arguments: [$sentence], context: {}, '
            '$traceback}}'
        : '{code: 200, message: Odoo Server Error, data: {name: $name, '
            '$traceback, message: $sentence, arguments: [$sentence], '
            'context: {}}}',
  );
}

void main() {
  group('readableOdooError', () {
    const sentence = 'You cannot validate a transfer if no quantities are '
        'reserved nor done. To force the transfer, switch in edit mode and '
        'encode the done quantities.';

    test('shows the sentence Odoo wrote, not the error map around it', () {
      for (final messageFirst in [true, false]) {
        final shown =
            readableOdooError(odooError(sentence, messageFirst: messageFirst));
        expect(shown, sentence);
        expect(shown, isNot(contains('OdooException')));
        expect(shown, isNot(contains('{')));
      }
    });

    test('keeps the commas inside the sentence', () {
      expect(
        readableOdooError(odooError('Lot A, lot B and lot C are blocked.')),
        'Lot A, lot B and lot C are blocked.',
      );
    });

    test('reads a validation error of Odoo\'s as the same sentence', () {
      expect(
        readableOdooError(odooError(
          'You need to supply a Lot/Serial Number for product:\n'
          ' - Office Chair\n - Drawer Black',
          name: 'odoo.exceptions.ValidationError',
        )),
        'You need to supply a Lot/Serial Number for product: - Office Chair '
        '- Drawer Black',
      );
    });

    test('a failure that is not a sentence for people is said in general words',
        () {
      // A ValueError's text names fields and models, not what to do.
      expect(
        readableOdooError(odooError(
          "Invalid field 'x' on 'stock.quant'",
          name: 'builtins.ValueError',
        )),
        ReadableErrorMessages.generic,
      );
      expect(readableOdooError(OdooException('Odoo Server Error')),
          ReadableErrorMessages.generic);
      expect(
        readableOdooError(Exception("type 'Null' is not a subtype of 'int'")),
        ReadableErrorMessages.generic,
      );
      expect(readableOdooError(Exception('')), ReadableErrorMessages.generic);
    });

    test('a message the app raised itself is passed on', () {
      expect(
        readableOdooError(Exception(
          'Nothing has been scanned for this transfer yet. Scan at least one '
          'item.',
        )),
        'Nothing has been scanned for this transfer yet. Scan at least one '
        'item.',
      );
    });

    test('says plainly when the user may not do it, in the screen\'s words', () {
      final refused = odooError(
        "You are not allowed to modify 'Transfer' (stock.picking) records.",
        name: 'odoo.exceptions.AccessError',
      );
      expect(readableOdooError(refused), ReadableErrorMessages.noPermission);
      expect(readableOdooError(refused, noPermission: 'Not for you.'),
          'Not for you.');
    });

    test('a transfer deleted while open, and two people at once', () {
      expect(
        readableOdooError(odooError(
          'Record does not exist or has been deleted.\n'
          '(Record: stock.picking(5,), User: 2)',
          name: 'odoo.exceptions.MissingError',
        )),
        ReadableErrorMessages.notFound,
      );
      expect(
        readableOdooError(
            odooError('could not serialize access due to concurrent update')),
        ReadableErrorMessages.busy,
      );
    });

    test('a lost connection and an expired session are said as such', () {
      expect(readableOdooError(const SocketException('lost')),
          ReadableErrorMessages.offline);
      expect(readableOdooError(OdooSessionExpiredException('gone')),
          ReadableErrorMessages.sessionExpired);
    });

    group('a reply that is not Odoo\'s data', () {
      const page = '<!DOCTYPE html>\n<html><head><title>502 Bad Gateway</title>'
          '</head></html>';

      test('a web page where JSON should be is said in plain words', () {
        // What odoo_rpc throws when the proxy answers with its error page.
        final error = FormatException('Unexpected character', page, 0);
        final shown = readableOdooError(error);
        expect(shown, ReadableErrorMessages.badResponse);
        expect(shown, isNot(contains('FormatException')));
        expect(shown, isNot(contains('<')));
      });

      test('the same, once a provider has kept only the text of it', () {
        expect(
          readableOdooError(
            'FormatException: Unexpected character (at character 1)\n'
            '<!DOCTYPE html>\n^\n',
          ),
          ReadableErrorMessages.badResponse,
        );
        expect(
          readableOdooError(OdooException(page)),
          ReadableErrorMessages.badResponse,
        );
      });

      test('keeps the screen\'s own wording out of it', () {
        // The screen's `generic` is for failures with nothing to say; a page
        // where data should be has something to say.
        expect(
          readableOdooError(
            const FormatException('Unexpected character'),
            generic: 'Scan failed.',
          ),
          ReadableErrorMessages.badResponse,
        );
      });

      test('a bad number or date inside the app is not blamed on the server',
          () {
        expect(
          readableOdooError(const FormatException('Invalid double')),
          ReadableErrorMessages.generic,
        );
      });
    });

    test('a dropped http connection is a lost connection', () {
      expect(
        readableOdooError(ClientException('Connection closed before full '
            'header was received')),
        ReadableErrorMessages.offline,
      );
      expect(readableOdooError(const HttpException('Connection reset')),
          ReadableErrorMessages.offline);
    });

    test('a Dart fault is said in general words, with the screen\'s own', () {
      expect(readableOdooError(TypeError()), ReadableErrorMessages.generic);
      expect(
        readableOdooError(ArgumentError('bad'), generic: 'Nope.'),
        'Nope.',
      );
      expect(
        readableOdooError("PlatformException(error, boom, null, null)",
            generic: 'Nope.'),
        'Nope.',
      );
      expect(
        readableOdooError("NoSuchMethodError: The method 'x' was called on null.",
            generic: 'Nope.'),
        'Nope.',
      );
    });

    test('the app\'s own exceptions say what they were written to say', () {
      expect(readableOdooError(const DatabaseExpiredException()),
          DatabaseExpiredException.message);
      expect(
        readableOdooError(NetworkException('Connection timed out. Try again.')),
        'Connection timed out. Try again.',
      );
      // Not "NetworkException: …".
      expect(
        readableOdooError(AuthException('Your session has expired.')),
        isNot(contains('AuthException')),
      );
    });

    test('a very long sentence is cut at a word, not mid-way through one', () {
      final long = List.filled(60, 'warehouse').join(' ');
      final shown = readableOdooError(odooError(long));
      expect(shown.length, lessThanOrEqualTo(241));
      expect(shown, endsWith('…'));
      expect(shown, isNot(contains('wareh…')));
    });
  });

  group('validationErrorMessage', () {
    test('is what the transfer\'s Validate shows for Odoo\'s refusal', () {
      expect(
        validationErrorMessage(odooError(
          'You cannot validate a transfer if no quantities are reserved nor '
          'done.',
        )),
        'You cannot validate a transfer if no quantities are reserved nor '
        'done.',
      );
    });

    test('names what failed when there is nothing better to say', () {
      expect(validationErrorMessage(OdooException('Odoo Server Error')),
          ValidationMessages.generic);
      expect(
        validationErrorMessage(OdooException('Odoo Server Error'),
            inventoryCount: true),
        ValidationMessages.countGeneric,
      );
    });

    test('says what the user may not do', () {
      final refused = odooError("You are not allowed to modify 'Transfer'.",
          name: 'odoo.exceptions.AccessError');
      expect(validationErrorMessage(refused), ValidationMessages.noPermission);
      expect(validationErrorMessage(refused, inventoryCount: true),
          ValidationMessages.countNoPermission);
    });
  });
}
