import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_barcode/core/odoo/database_expiry.dart';
import 'package:mobo_barcode/features/login/utils/auth_failure.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

void main() {
  // A fixed "now", so the rule is tested against dates, not today's date.
  final now = DateTime.utc(2026, 10, 12, 12);

  group('hasExpired — the Odoo web client\'s rule', () {
    // The panel rounds the days left and calls the database expired at 0 or
    // below (`Math.round(diff.days) <= 0`).
    bool expired(Object? value, {DateTime? at}) =>
        DatabaseExpiry.hasExpired(value, now: at ?? now);

    test('a date in the past is expired', () {
      expect(expired('2026-10-11 12:00:00'), isTrue);
      expect(expired('2025-01-01 00:00:00'), isTrue);
    });

    test('a date in the future is not expired', () {
      expect(expired('2026-10-13 12:00:00'), isFalse);
      expect(expired('2026-11-12 00:00:00'), isFalse);
    });

    test('a date-only value counts from the start of that day, in UTC', () {
      expect(expired('2026-10-11'), isTrue);
      expect(expired('2026-10-20'), isFalse);
    });

    test('exactly now is expired', () {
      expect(expired('2026-10-12 12:00:00'), isTrue);
    });

    test('rounds to the nearest day, like the web client', () {
      // 11h59m left rounds to 0 → expired.
      expect(expired('2026-10-12 23:59:00'), isTrue);
      // Exactly 12h left rounds up to 1 → still valid.
      expect(expired('2026-10-13 00:00:00'), isFalse);
      // 12h past rounds away from zero to -1 → expired.
      expect(expired('2026-10-12 00:00:00'), isTrue);
      // A minute short of a full day and a half left is still valid.
      expect(expired('2026-10-13 11:59:00'), isFalse);
    });

    test('accepts the ISO form', () {
      expect(expired('2026-10-01T00:00:00'), isTrue);
      expect(expired('2027-01-01T00:00:00'), isFalse);
    });

    test('ignores a fractional-second or zone tail', () {
      expect(expired('2026-10-01 00:00:00.123456'), isTrue);
      expect(expired('2026-10-01T00:00:00Z'), isTrue);
      expect(expired('2026-10-01T00:00:00+05:30'), isTrue);
      expect(expired('2027-01-01 00:00:00.999'), isFalse);
      expect(expired('2027-01-01T00:00:00+05:30'), isFalse);
    });

    test('anything that is not a date string is not expired', () {
      expect(expired(null), isFalse);
      expect(expired(false), isFalse);
      expect(expired(true), isFalse);
      expect(expired(''), isFalse);
      expect(expired('never'), isFalse);
      expect(expired(20200101), isFalse);
      expect(expired(0), isFalse);
      expect(expired(const <String>[]), isFalse);
    });

    test('a date that matches the pattern but does not exist is not expired',
        () {
      // All of these would be long past if `DateTime.utc` were allowed to
      // roll them over into a real date.
      expect(expired('2020-13-01'), isFalse);
      expect(expired('2020-00-10'), isFalse);
      expect(expired('2020-02-30'), isFalse);
      expect(expired('2021-02-29'), isFalse);
      expect(expired('2020-04-31 00:00:00'), isFalse);
      expect(expired('2020-01-00'), isFalse);
      expect(expired('2020-01-01 24:00:00'), isFalse);
      expect(expired('2020-01-01 00:60:00'), isFalse);
      expect(expired('2020-01-01 00:00:60'), isFalse);
      // …while the real thing next to them is.
      expect(expired('2020-02-29'), isTrue);
    });

    test('is the same whatever zone "now" is given in', () {
      final local = DateTime(2026, 10, 12, 12);
      final inUtc = local.toUtc();
      for (final value in [
        '2026-10-11 12:00:00',
        '2026-10-12 23:59:00',
        '2026-10-13 00:00:00',
        '2026-10-13 12:00:00',
      ]) {
        expect(
          DatabaseExpiry.hasExpired(value, now: local),
          DatabaseExpiry.hasExpired(value, now: inUtc),
          reason: value,
        );
      }
      // The same instant read off a non-UTC clock gives the same answer as the
      // fixed UTC "now" the rest of this group uses.
      final sameInstant = DateTime.fromMillisecondsSinceEpoch(
        now.millisecondsSinceEpoch,
      );
      expect(sameInstant.isUtc, isFalse);
      expect(DatabaseExpiry.hasExpired('2026-10-12 11:59:00', now: sameInstant),
          isTrue);
      expect(DatabaseExpiry.hasExpired('2026-10-13 00:00:00', now: sameInstant),
          isFalse);
    });
  });

  group('check — reading the date from the server', () {
    const past = '2020-01-01 00:00:00';
    const future = '2999-01-01 00:00:00';

    late int parameterReads;
    Future<dynamic> parameter(Object? value) async {
      parameterReads++;
      return value;
    }

    setUp(() => parameterReads = 0);

    test('an expired date in the session info is expired', () async {
      expect(
        await DatabaseExpiry.check(
          readSessionInfo: () async => {'expiration_date': past},
          readParameter: () => parameter(future),
        ),
        isTrue,
      );
      expect(parameterReads, 0);
    });

    test('a valid date in the session info is not expired', () async {
      expect(
        await DatabaseExpiry.check(
          readSessionInfo: () async => {'expiration_date': future},
          readParameter: () => parameter(past),
        ),
        isFalse,
      );
      expect(parameterReads, 0);
    });

    test('a map without the key (Community) is not expired, and the parameter '
        'is not read', () async {
      expect(
        await DatabaseExpiry.check(
          readSessionInfo: () async => {'uid': 2},
          readParameter: () => parameter(past),
        ),
        isFalse,
      );
      expect(parameterReads, 0);
    });

    test('a date the server reports as false is not expired, and the '
        'parameter is not read', () async {
      expect(
        await DatabaseExpiry.check(
          readSessionInfo: () async => {'expiration_date': false},
          readParameter: () => parameter(past),
        ),
        isFalse,
      );
      expect(parameterReads, 0);
    });

    test('an answer that is not a map is not expired, and the parameter is '
        'not read', () async {
      for (final answer in <Object?>['not a map', null, false, 42, <int>[]]) {
        expect(
          await DatabaseExpiry.check(
            readSessionInfo: () async => answer,
            readParameter: () => parameter(past),
          ),
          isFalse,
          reason: '$answer',
        );
      }
      expect(parameterReads, 0);
    });

    test('falls back to the parameter when the session info call throws',
        () async {
      expect(
        await DatabaseExpiry.check(
          readSessionInfo: () async => throw Exception('offline'),
          readParameter: () => parameter(past),
        ),
        isTrue,
      );
      expect(parameterReads, 1);

      expect(
        await DatabaseExpiry.check(
          readSessionInfo: () async => throw Exception('offline'),
          readParameter: () => parameter(future),
        ),
        isFalse,
      );
      // The parameter is unset on a database that never expires.
      expect(
        await DatabaseExpiry.check(
          readSessionInfo: () async => throw Exception('offline'),
          readParameter: () => parameter(false),
        ),
        isFalse,
      );
    });

    test('lets the user in when nothing can be read', () async {
      expect(
        await DatabaseExpiry.check(
          readSessionInfo: () async => throw Exception('offline'),
          readParameter: () async => throw Exception('access denied'),
        ),
        isFalse,
      );
    });
  });

  group('isExpired — through a client over a fake server', () {
    const past = '2020-01-01 00:00:00';
    const future = '2999-01-01 00:00:00';
    const sessionInfoPath = '/web/session/get_session_info';
    const callKwPath = '/web/dataset/call_kw';

    http.Response result(Object? value) => http.Response(
          jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': value}),
          200,
          headers: {'content-type': 'application/json'},
        );

    http.Response failure() => http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'error': {
              'code': 200,
              'message': 'Odoo Server Error',
              'data': {'name': 'odoo.exceptions.AccessError', 'message': 'no'},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );

    OdooClient clientFor(
      Future<http.Response> Function(http.Request request) handler,
    ) =>
        OdooClient('https://odoo.test', httpClient: MockClient(handler));

    test('reads the date from /web/session/get_session_info', () async {
      final requests = <http.Request>[];
      final client = clientFor((request) async {
        requests.add(request);
        return result({'uid': 2, 'expiration_date': past});
      });

      expect(await DatabaseExpiry.isExpired(client), isTrue);

      expect(requests, hasLength(1));
      expect(requests.single.url.path, sessionInfoPath);
      expect(requests.single.method, 'POST');
      expect(jsonDecode(requests.single.body)['method'], 'call');
    });

    test('a valid date is not expired', () async {
      final client = clientFor((request) async =>
          result({'uid': 2, 'expiration_date': future}));

      expect(await DatabaseExpiry.isExpired(client), isFalse);
    });

    test('a server without the key (Community) is not expired and is asked '
        'once', () async {
      final paths = <String>[];
      final client = clientFor((request) async {
        paths.add(request.url.path);
        return result({'uid': 2});
      });

      expect(await DatabaseExpiry.isExpired(client), isFalse);
      expect(paths, [sessionInfoPath]);
    });

    test('falls back to ir.config_parameter when the session info fails',
        () async {
      final requests = <http.Request>[];
      final client = clientFor((request) async {
        requests.add(request);
        if (request.url.path == sessionInfoPath) return failure();
        return result(past);
      });

      expect(await DatabaseExpiry.isExpired(client), isTrue);

      expect(requests.map((r) => r.url.path), [sessionInfoPath, callKwPath]);
      final params = jsonDecode(requests.last.body)['params'];
      expect(params['model'], 'ir.config_parameter');
      expect(params['method'], 'get_param');
      expect(params['args'], ['database.expiration_date']);
    });

    test('lets the user in when both reads fail', () async {
      final client = clientFor((request) async => failure());

      expect(await DatabaseExpiry.isExpired(client), isFalse);
    });

    test('lets the user in when the server is not Odoo at all', () async {
      final client = clientFor(
        (request) async => http.Response('<html>502 Bad Gateway</html>', 502),
      );

      expect(await DatabaseExpiry.isExpired(client), isFalse);
    });

    testWidgets('gives up after ten seconds and lets the user in',
        (tester) async {
      final paths = <String>[];
      final client = clientFor((request) {
        paths.add(request.url.path);
        // A server that accepts the request and never answers.
        return Completer<http.Response>().future;
      });

      bool? answer;
      unawaited(DatabaseExpiry.isExpired(client).then((v) => answer = v));

      await tester.pump(const Duration(seconds: 9));
      expect(answer, isNull, reason: 'still waiting at 9 s');

      await tester.pump(const Duration(seconds: 2));
      expect(answer, isFalse, reason: 'gave up, and let the user in');
      // One budget for the whole check: it did not start a second read.
      expect(paths, [sessionInfoPath]);
    });
  });

  group('the error itself', () {
    test('reads as the message', () {
      expect(const DatabaseExpiredException().toString(),
          DatabaseExpiredException.message);
      expect(
        DatabaseExpiredException.message,
        'This database has expired. Please contact your administrator or '
        'Odoo to renew the subscription.',
      );
      expect('${const DatabaseExpiredException()}',
          DatabaseExpiredException.message);
    });

    test('is classified as expired, not as a wrong database', () {
      // Its wording contains "database", which the text matching would
      // otherwise take for "Database access failed".
      expect(classifyAuthFailure(const DatabaseExpiredException()),
          AuthFailure.databaseExpired);
      expect(authFailureMessage(const DatabaseExpiredException()),
          DatabaseExpiredException.message);
      expect(
        authFailureMessage(const DatabaseExpiredException(),
            fallback: 'something else'),
        DatabaseExpiredException.message,
      );
    });

    test('ordinary database and access errors still classify as before', () {
      expect(classifyAuthFailure(Exception('invalid database')),
          AuthFailure.server);
      expect(
        authFailureMessage(Exception('Database "x" does not exist')),
        'Database access failed. Please verify the selected database is '
        'correct.',
      );
      expect(classifyAuthFailure(Exception('Access Denied')),
          AuthFailure.invalidCredentials);
      expect(classifyAuthFailure(Exception('Wrong login/password')),
          AuthFailure.invalidCredentials);
      expect(
        authFailureMessage(Exception('Access Denied')),
        'Incorrect email or password. Please check your login credentials.',
      );
      expect(classifyAuthFailure(Exception('something else')),
          AuthFailure.unknown);
    });

    test('is not mistaken for a two-factor prompt', () {
      expect(isTwoFactorError(const DatabaseExpiredException()), isFalse);
    });
  });
}
