import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/login/services/totp_http_login_service.dart';

/// Exercises [OdooTotpHttpClient] against a stand-in for Odoo's real login
/// controllers, so the handshake is checked end to end over a real socket:
/// cookies, redirects, CSRF tokens and form encoding included.
///
/// The stand-in answers exactly what `addons/web/controllers/home.py` and
/// `addons/auth_totp/controllers/home.py` answer on Odoo 16 through 19 — the
/// `ensure_db` bounce, `303 /web/login/totp` on a good password, the session
/// id rotating on `Session.finalize`, and the form re-rendered with an
/// `alert-danger` block when something is refused.
void main() {
  late _FakeOdooServer server;

  setUp(() async => server = await _FakeOdooServer.start());
  tearDown(() async => server.stop());

  group('begin', () {
    test('reaches the code prompt and keeps the pre-auth session', () async {
      final client = _clientFor(server);
      addTearDown(client.close);

      final handshake = await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );

      expect(handshake.outcome, TotpHandshakeOutcome.codeRequired);
      // The `?db=` bounce Odoo does to attach a session cookie, the login
      // page itself, and the password POST.
      expect(server.requests.map((r) => '${r.method} ${r.path}'), [
        'GET /web/login',
        'GET /web/login',
        'POST /web/login',
      ]);
      expect(server.requests.last.form['csrf_token'], server.csrfToken);
      expect(server.requests.last.form['login'], 'picker@example.com');
      expect(server.requests.last.form['db'], 'testdb');
    });

    test('reports the server\'s own wording for a refused password', () async {
      final client = _clientFor(server);
      addTearDown(client.close);

      final handshake = await client.begin(
        login: 'picker@example.com',
        password: 'wrong',
      );

      expect(handshake.outcome, TotpHandshakeOutcome.credentialsRejected);
      expect(handshake.message, 'Wrong login/password');
    });

    test('signs straight in when the account no longer has 2FA', () async {
      server.twoFactorEnabled = false;
      final client = _clientFor(server);
      addTearDown(client.close);

      final handshake = await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );

      expect(handshake.outcome, TotpHandshakeOutcome.authenticated);
      expect(handshake.sessionId, isNotEmpty);
    });

    test('gives up on a login page with no CSRF field', () async {
      server.serveCsrfField = false;
      final client = _clientFor(server);
      addTearDown(client.close);

      expect(
        () => client.begin(login: 'picker@example.com', password: 'x'),
        throwsA(isA<TotpHandshakeUnsupported>()),
      );
    });

    test('gives up when the login hands off to somewhere it cannot drive',
        () async {
      // An SSO authorize endpoint is not a completed sign-in, and must not
      // be mistaken for one just because a cookie came back with it.
      server.loginRedirectsTo = 'https://sso.example.net/authorize';
      final client = _clientFor(server);
      addTearDown(client.close);

      expect(
        () => client.begin(
          login: 'picker@example.com',
          password: 'correct-horse',
        ),
        throwsA(isA<TotpHandshakeUnsupported>()),
      );
    });

    test('stays on the origin the user reached when a proxy redirects to its '
        'own internal hostname', () async {
      // Odoo behind a reverse proxy routinely emits a Location naming the
      // host it sees itself as. Following that verbatim would send the
      // session cookie somewhere the device cannot reach.
      server.totpRedirectPrefix = 'http://odoo-internal.lan:8069';
      final client = _clientFor(server);
      addTearDown(client.close);

      final handshake = await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );

      expect(handshake.outcome, TotpHandshakeOutcome.codeRequired);
      final submission = await client.submitCode('123456');
      expect(submission.outcome, TotpSubmitOutcome.authenticated);
    });

    test('gives up when the server asks for a database to be picked',
        () async {
      server.redirectsToDatabaseManager = true;
      final client = _clientFor(server);
      addTearDown(client.close);

      expect(
        () => client.begin(
          login: 'picker@example.com',
          password: 'correct-horse',
        ),
        throwsA(isA<TotpHandshakeUnsupported>()),
      );
    });

    test('accepts a challenge rendered in place of a redirect to it', () async {
      server.rendersChallengeInline = true;
      final client = _clientFor(server);
      addTearDown(client.close);

      final handshake = await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );

      expect(handshake.outcome, TotpHandshakeOutcome.codeRequired);
      final submission = await client.submitCode('123456');
      expect(submission.outcome, TotpSubmitOutcome.authenticated);
    });
  });

  group('submitCode', () {
    test('returns the rotated session id for a correct code', () async {
      final client = _clientFor(server);
      addTearDown(client.close);

      await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );
      final preAuthSessionId = server.issuedSessionIds.last;

      final submission = await client.submitCode('123456');

      expect(submission.outcome, TotpSubmitOutcome.authenticated);
      // Odoo rotates the session id in `Session.finalize`, so the id this
      // app keeps has to be the one that came back with the code, not the
      // partial one the password step left behind.
      expect(submission.sessionId, server.issuedSessionIds.last);
      expect(submission.sessionId, isNot(preAuthSessionId));
    });

    test('reports a refused code without losing the handshake', () async {
      final client = _clientFor(server);
      addTearDown(client.close);

      await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );

      final rejected = await client.submitCode('000000');
      expect(rejected.outcome, TotpSubmitOutcome.codeRejected);
      expect(
        rejected.message,
        'Verification failed, please double-check the 6-digit code',
      );

      // The partial session survives a wrong code, so the next one goes
      // through without replaying the password step.
      final accepted = await client.submitCode('123456');
      expect(accepted.outcome, TotpSubmitOutcome.authenticated);
    });

    test('re-reads the token and resends when the CSRF check fails', () async {
      final client = _clientFor(server);
      addTearDown(client.close);

      await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );
      server.rotateCsrfToken();

      final submission = await client.submitCode('123456');

      expect(submission.outcome, TotpSubmitOutcome.authenticated);
      expect(
        server.requests.map((r) => '${r.method} ${r.path}').toList(),
        containsAllInOrder([
          'POST /web/login/totp', // refused: stale token
          'GET /web/login/totp', // the token re-read off the form
          'POST /web/login/totp', // the same code, resent
        ]),
      );
    });

    test('reports an expired partial session separately from a bad code',
        () async {
      final client = _clientFor(server);
      addTearDown(client.close);

      await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );
      server.dropPartialSessions();

      final submission = await client.submitCode('123456');
      expect(submission.outcome, TotpSubmitOutcome.handshakeExpired);
    });

    test('never offers back a trusted-device cookie', () async {
      // A `td_id` Odoo already trusts would let the server finalize a
      // session without a code, which is the one thing this screen exists to
      // prevent — so the client must not keep one, even when handed one.
      server.setsTrustedDeviceCookie = true;
      final client = _clientFor(server);
      addTearDown(client.close);

      await client.begin(
        login: 'picker@example.com',
        password: 'correct-horse',
      );
      await client.submitCode('123456');

      expect(
        server.requests.every((r) => !r.cookies.containsKey('td_id')),
        isTrue,
      );
    });
  });

  group('fetchSessionInfo', () {
    test('returns the result map for a live session', () async {
      final info = await OdooTotpHttpClient.fetchSessionInfo(
        serverUrl: server.url,
        sessionId: 'authenticated-session',
      );

      expect(info, isNotNull);
      expect(info!['uid'], 7);
      expect(info['username'], 'picker@example.com');
    });

    test('returns null when the session is not authenticated', () async {
      final info = await OdooTotpHttpClient.fetchSessionInfo(
        serverUrl: server.url,
        sessionId: 'stale-session',
      );

      expect(info, isNull);
    });
  });
}

OdooTotpHttpClient _clientFor(_FakeOdooServer server) =>
    OdooTotpHttpClient(serverUrl: server.url, database: 'testdb');

class _RecordedRequest {
  _RecordedRequest({
    required this.method,
    required this.path,
    required this.form,
    required this.cookies,
  });

  final String method;
  final String path;
  final Map<String, String> form;
  final Map<String, String> cookies;
}

/// A stand-in for Odoo's `/web/login`, `/web/login/totp` and
/// `/web/session/get_session_info` routes.
class _FakeOdooServer {
  _FakeOdooServer._(this._server);

  static const String _validCode = '123456';
  static const String _validPassword = 'correct-horse';

  final HttpServer _server;

  final List<_RecordedRequest> requests = [];
  final List<String> issuedSessionIds = [];

  /// Session ids the password step handed out, i.e. sessions holding a
  /// `pre_uid` and waiting on a code.
  final Set<String> _partialSessions = {};

  String csrfToken = 'csrf-token-one';
  bool twoFactorEnabled = true;
  bool serveCsrfField = true;
  bool setsTrustedDeviceCookie = false;
  bool redirectsToDatabaseManager = false;
  bool rendersChallengeInline = false;
  String? loginRedirectsTo;

  /// Set to an absolute origin to answer the password POST with a Location
  /// naming that host instead of a root-relative path, the way Odoo behind a
  /// reverse proxy does.
  String totpRedirectPrefix = '';

  int _sessionCounter = 0;

  String get url => 'http://127.0.0.1:${_server.port}';

  void rotateCsrfToken() => csrfToken = 'csrf-token-two';

  void dropPartialSessions() => _partialSessions.clear();

  static Future<_FakeOdooServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeOdooServer._(server);
    server.listen(fake._handle);
    return fake;
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final form = _decodeForm(body);
    final cookies = _decodeCookies(request);

    requests.add(
      _RecordedRequest(
        method: request.method,
        path: request.uri.path,
        form: form,
        cookies: cookies,
      ),
    );

    switch (request.uri.path) {
      case '/web/login':
        await _handleLogin(request, form, cookies);
      case '/web/login/totp':
        await _handleTotp(request, form, cookies);
      case '/web/database/selector':
        await _html(request.response, '<html><body>Select a database</body></html>');
      case '/web/session/get_session_info':
        await _handleSessionInfo(request, cookies);
      default:
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
    }
  }

  Future<void> _handleLogin(
    HttpRequest request,
    Map<String, String> form,
    Map<String, String> cookies,
  ) async {
    // `ensure_db`: a database asked for on a session-less request is stored
    // and the same URL is served again, this time with the cookie set.
    if (!cookies.containsKey('session_id')) {
      _setSessionCookie(request.response, _newSessionId());
      return _redirect(request.response, request.uri.toString(), 302);
    }

    if (redirectsToDatabaseManager) {
      return _redirect(request.response, '/web/database/selector', 303);
    }

    if (request.method == 'GET') {
      return _html(request.response, _loginPage());
    }

    if (form['password'] != _validPassword) {
      return _html(
        request.response,
        _loginPage(error: 'Wrong login/password'),
      );
    }

    if (loginRedirectsTo != null) {
      return _redirect(request.response, loginRedirectsTo!, 303);
    }

    if (!twoFactorEnabled) {
      // `Session.finalize` runs inline, which rotates the id.
      _setSessionCookie(request.response, _newSessionId());
      return _redirect(request.response, '/odoo', 303);
    }

    _partialSessions.add(cookies['session_id']!);

    if (rendersChallengeInline) {
      return _html(request.response, _totpPage());
    }

    return _redirect(
      request.response,
      '$totpRedirectPrefix/web/login/totp',
      303,
    );
  }

  Future<void> _handleTotp(
    HttpRequest request,
    Map<String, String> form,
    Map<String, String> cookies,
  ) async {
    // No `pre_uid` on this session: Odoo bounces back to the password form.
    if (!_partialSessions.contains(cookies['session_id'])) {
      return _redirect(request.response, '/web/login', 303);
    }

    if (request.method == 'GET') {
      return _html(request.response, _totpPage());
    }

    if (form['csrf_token'] != csrfToken) {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write('Session expired (invalid CSRF token)');
      return request.response.close();
    }

    if (form['totp_token'] != _validCode) {
      return _html(
        request.response,
        _totpPage(
          error: 'Verification failed, please double-check the 6-digit code',
        ),
      );
    }

    _partialSessions.remove(cookies['session_id']);
    // `Session.finalize` sets should_rotate, so a fresh id comes back with
    // the redirect to the web client.
    _setSessionCookie(request.response, _newSessionId());
    if (setsTrustedDeviceCookie) {
      request.response.headers.add(
        HttpHeaders.setCookieHeader,
        'td_id=trusted-forever; Path=/; HttpOnly',
      );
    }
    return _redirect(request.response, '/odoo', 303);
  }

  Future<void> _handleSessionInfo(
    HttpRequest request,
    Map<String, String> cookies,
  ) async {
    final authenticated = cookies['session_id'] == 'authenticated-session';
    final payload = authenticated
        ? {
            'jsonrpc': '2.0',
            'result': {
              'uid': 7,
              'username': 'picker@example.com',
              'db': 'testdb',
            },
          }
        : {
            'jsonrpc': '2.0',
            'error': {'message': 'Odoo Session Expired'},
          };

    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(payload));
    return request.response.close();
  }

  String _newSessionId() {
    final id = 'session-${++_sessionCounter}';
    issuedSessionIds.add(id);
    return id;
  }

  void _setSessionCookie(HttpResponse response, String sessionId) {
    response.headers.add(
      HttpHeaders.setCookieHeader,
      'session_id=$sessionId; Path=/; HttpOnly',
    );
  }

  Future<void> _redirect(HttpResponse response, String location, int status) {
    response.statusCode = status;
    response.headers.add(HttpHeaders.locationHeader, location);
    return response.close();
  }

  Future<void> _html(HttpResponse response, String html) {
    response.headers.contentType = ContentType.html;
    response.write(html);
    return response.close();
  }

  String _loginPage({String? error}) =>
      '''
<!DOCTYPE html><html><body>
  <form class="oe_login_form" action="/web/login" method="post">
    ${serveCsrfField ? '<input type="hidden" name="csrf_token" value="$csrfToken"/>' : ''}
    <input type="text" name="login" id="login" required="required"/>
    <input type="password" name="password" id="password" required="required"/>
    ${error == null ? '' : '<p class="alert alert-danger" role="alert">\n        $error\n      </p>'}
    <button type="submit" class="btn btn-primary">Log in</button>
    <input type="hidden" name="type" value="password"/>
  </form>
</body></html>''';

  String _totpPage({String? error}) =>
      '''
<!DOCTYPE html><html><body>
  <form method="POST" action="">
    <input type="hidden" name="csrf_token" value="$csrfToken"/>
    <input type="hidden" name="redirect" value=""/>
    <input id="totp_token" name="totp_token" class="form-control mb-2"/>
    ${error == null ? '' : '<p class="alert alert-danger" role="alert">\n      $error\n    </p>'}
    <input type="checkbox" name="remember" id="switch-remember" value="1"/>
    <button type="submit" class="btn btn-primary">Log in</button>
  </form>
</body></html>''';

  static Map<String, String> _decodeForm(String body) {
    if (body.isEmpty) return const {};
    return {
      for (final pair in body.split('&'))
        if (pair.contains('='))
          Uri.decodeQueryComponent(pair.split('=').first): Uri
              .decodeQueryComponent(pair.substring(pair.indexOf('=') + 1)),
    };
  }

  static Map<String, String> _decodeCookies(HttpRequest request) {
    return {for (final cookie in request.cookies) cookie.name: cookie.value};
  }
}
