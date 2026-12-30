import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/models/appsession.dart';
import 'package:mobo_barcode/core/services/connectivity_service.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/core/services/session_service.dart';
import 'package:mobo_barcode/core/services/session_store.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A session Odoo has ended (Devices → Log out, a password change, `db_name`
/// moved to another database) is never silently restored with the saved
/// password; an unreachable server never signs anyone out; logout ends the
/// sessions it forgets on the server.
///
/// Runs against a small fake Odoo on a loopback socket.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every real HTTP request with 400; this suite
  // talks to its own local server.
  HttpOverrides.global = null;

  late _FakeOdoo odoo;

  // New ones for each test: Odoo never gives out an id twice, and the app
  // remembers for as long as it runs which id replaced which.
  var testNumber = 0;
  late String sid;
  late String rotatedSid;

  final secure = <String, String>{};
  const secureChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const connectivityChannel =
      MethodChannel('dev.fluttercommunity.plus/connectivity');

  OdooSession odooSession(String id, {int userId = 7}) => OdooSession(
        id: id,
        userId: userId,
        partnerId: 3,
        companyId: 1,
        allowedCompanies: const [],
        userLogin: 'user$userId',
        userName: 'User $userId',
        userLang: 'en_US',
        userTz: 'UTC',
        isSystem: false,
        dbName: 'db',
        serverVersion: '19.0',
      );

  /// Signs in as user 7 with session [id], the way the 2FA flow saves one.
  Future<void> signIn(String id) async {
    final session = odooSession(id);
    final client = OdooClient(odoo.url, sessionId: session);
    await OdooSessionManager.saveSessionFromExistingSession(
      client,
      session,
      odoo.url,
      'secret',
    );
  }

  setUp(() async {
    testNumber++;
    sid = 'sid-$testNumber';
    rotatedSid = 'sid-$testNumber-rotated';
    SharedPreferences.setMockInitialValues({});
    secure.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(secureChannel, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'write':
          secure['${args['key']}'] = '${args['value']}';
        case 'read':
          return secure['${args['key']}'];
        case 'delete':
          secure.remove('${args['key']}');
        case 'deleteAll':
          secure.clear();
        case 'readAll':
          return Map<String, String>.of(secure);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(
      connectivityChannel,
      (call) async => ['wifi'],
    );
    odoo = await _FakeOdoo.start();
  });

  tearDown(() async {
    await OdooSessionManager.logout(endedByServer: true);
    SessionService.instance.storedAccounts.clear();
    SessionService.instance.clearSession();
    await odoo.close();
  });

  group('checkSession asks Odoo who the session belongs to', () {
    Future<SessionState> check({int userId = 7}) async =>
        (await OdooSessionManager.checkSession(
          serverUrl: odoo.url,
          sessionId: sid,
          userId: userId,
        ))
            .state;

    test('the signed-in user: alive', () async {
      odoo.sessions[sid] = 7;
      expect(await check(), SessionState.alive);
    });

    test('no uid (logged out in Devices): ended', () async {
      expect(await check(), SessionState.ended);
    });

    test('another user: ended', () async {
      odoo.sessions[sid] = 2;
      expect(await check(), SessionState.ended);
    });

    test('a 404 page (db_name moved the server elsewhere): ended', () async {
      odoo.htmlNotFound = true;
      expect(await check(), SessionState.ended);
    });

    test('a proxy 502: unreachable, not ended', () async {
      odoo.status = 502;
      expect(await check(), SessionState.unreachable);
    });

    test('nothing listening: unreachable, not ended', () async {
      final url = odoo.url;
      await odoo.close();
      final result = await OdooSessionManager.checkSession(
        serverUrl: url,
        sessionId: sid,
        userId: 7,
      );
      expect(result.state, SessionState.unreachable);
    });

    test('a 404 page while the database server is down: unreachable', () async {
      odoo.htmlNotFound = true;
      odoo.healthy = false;
      expect(await check(), SessionState.unreachable);
    });

    test('the check itself does not make Odoo rotate the id', () async {
      odoo.sessions[sid] = 7;
      odoo.rotateTo = rotatedSid;
      final result = await OdooSessionManager.checkSession(
        serverUrl: odoo.url,
        sessionId: sid,
        userId: 7,
      );
      expect(result.state, SessionState.alive);
      expect(result.sessionId, sid);
      expect(odoo.sessions, isNot(contains(rotatedSid)));
    });

    test('an id Odoo has rotated is asked for under the new one', () async {
      await signIn(sid);
      odoo.sessions[sid] = 7;
      odoo.rotateTo = rotatedSid;
      await OdooSessionManager.safeCallKwWithoutCompany({
        'model': 'res.partner',
        'method': 'search_read',
        'args': [],
        'kwargs': {},
      });
      odoo.sessions.remove(sid);

      final result = await OdooSessionManager.checkSession(
        serverUrl: odoo.url,
        sessionId: sid,
        userId: 7,
      );
      expect(result.state, SessionState.alive);
      expect(result.sessionId, rotatedSid);
    });
  });

  group('a call that fails like a dead session', () {
    Future<dynamic> read() => OdooSessionManager.safeCallKwWithoutCompany({
          'model': 'res.partner',
          'method': 'search_read',
          'args': [],
          'kwargs': {},
        });

    test('session ended in Odoo: signed out, never signed in again', () async {
      await signIn(sid);
      // Not in odoo.sessions: Odoo has forgotten it.

      await expectLater(read(), throwsA(isA<OdooSessionExpiredException>()));

      expect(await OdooSessionManager.getCurrentSession(), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('isLoggedIn'), isNull);
      expect(odoo.paths, isNot(contains('/web/session/authenticate')));
      // The server already ended it; nothing to destroy.
      expect(odoo.destroyed, isEmpty);
    });

    test('db_name changed (HTML 404 everywhere): signed out', () async {
      await signIn(sid);
      odoo.sessions[sid] = 7;
      odoo.htmlNotFound = true;

      await expectLater(read(), throwsA(isA<OdooSessionExpiredException>()));
      expect(await OdooSessionManager.getCurrentSession(), isNull);
    });

    test('session still alive: retried once, and the answer returned',
        () async {
      await signIn(sid);
      odoo.sessions[sid] = 7;
      odoo.failNextCalls = 1;

      expect(await read(), [
        {'id': 1},
      ]);
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);
      expect(odoo.paths.where((p) => p == '/web/dataset/call_kw').length, 2);
    });

    test('alive but failing twice: an ordinary error, still signed in',
        () async {
      await signIn(sid);
      odoo.sessions[sid] = 7;
      odoo.failNextCalls = 2;

      await expectLater(read(), throwsA(isA<OdooSessionExpiredException>()));
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);
      expect(odoo.paths.where((p) => p == '/web/dataset/call_kw').length, 2);
    });

    test('server down: the error is a network one, still signed in', () async {
      await signIn(sid);
      await odoo.close();

      await expectLater(read(), throwsA(anything));
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('isLoggedIn'), isTrue);
    });

    test('ten failures at once: Odoo asked once, signed out once', () async {
      await signIn(sid);

      await Future.wait([
        for (var i = 0; i < 10; i++)
          read().then((_) {}, onError: (_) {}),
      ]);

      expect(
        odoo.paths.where((p) => p == '/web/session/get_session_info').length,
        1,
      );
      expect(await OdooSessionManager.getCurrentSession(), isNull);
    });
  });

  test('a rotated session id is saved without signing in again', () async {
    await signIn(sid);
    odoo.sessions[sid] = 7;
    odoo.rotateTo = rotatedSid;

    await OdooSessionManager.safeCallKwWithoutCompany({
      'model': 'res.partner',
      'method': 'search_read',
      'args': [],
      'kwargs': {},
    });

    expect(await SessionStore.current(), rotatedSid);
    expect((await OdooSessionManager.getCurrentSession())!.sessionId, rotatedSid);
  });

  test('verifySession on resume signs out an ended session', () async {
    await signIn(sid);
    await OdooSessionManager.verifySession();
    expect(await OdooSessionManager.getCurrentSession(), isNull);
  });

  test('verifySession with the server down keeps the session', () async {
    await signIn(sid);
    await odoo.close();
    await OdooSessionManager.verifySession();
    expect(await OdooSessionManager.getCurrentSession(), isNotNull);
  });

  group('logout ends sessions on the server', () {
    test('the current session, under the id it has now', () async {
      await signIn(sid);
      odoo.sessions[sid] = 7;
      odoo.rotateTo = rotatedSid;
      await OdooSessionManager.safeCallKwWithoutCompany({
        'model': 'res.partner',
        'method': 'search_read',
        'args': [],
        'kwargs': {},
      });

      await OdooSessionManager.logout();
      await odoo.waitForDestroy(1);

      expect(odoo.destroyed, [rotatedSid]);
    });

    test('and every saved account the logout forgets', () async {
      final service = SessionService.instance;
      final other = AppSessionData(
        odooSession: odooSession('sid-other', userId: 9),
        password: '',
        serverUrl: odoo.url,
        database: 'db',
      );
      await signIn(sid);
      await service.storeAccount(other, '', markAsCurrent: false);
      final current = (await OdooSessionManager.getCurrentSession())!;
      await service.storeAccount(current, '');
      service.updateSession(current);

      await service.logout();
      await odoo.waitForDestroy(2);

      expect(odoo.destroyed, unorderedEquals([sid, 'sid-other']));
      expect(service.storedAccounts, isEmpty);
    });

    test('Remove account ends that account\'s session', () async {
      final service = SessionService.instance;
      final other = AppSessionData(
        odooSession: odooSession('sid-other', userId: 9),
        password: '',
        serverUrl: odoo.url,
        database: 'db',
      );
      await signIn(sid);
      await service.storeAccount(other, '', markAsCurrent: false);
      final current = (await OdooSessionManager.getCurrentSession())!;
      await service.storeAccount(current, '');
      service.updateSession(current);

      final account = service.storedAccounts
          .firstWhere((a) => a['userId'] == '9');
      expect(await service.removeAccount(account), isTrue);
      await odoo.waitForDestroy(1);

      expect(odoo.destroyed, ['sid-other']);
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);
    });

    test('the forced sign-out after Odoo ended it destroys nothing', () async {
      await signIn(sid);
      await OdooSessionManager.expireSession();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(odoo.destroyed, isEmpty);
    });
  });

  group('a server on the local network needs no internet', () {
    test('IP addresses and local names', () {
      for (final host in [
        '192.168.1.10',
        '10.0.2.2',
        '172.16.0.5',
        '127.0.0.1',
        '[::1]',
        'localhost',
        'odoo',
        'odoo.local',
        'erp.lan',
      ]) {
        expect(ConnectivityService.isLocalHost(host), isTrue, reason: host);
      }
    });

    test('public names still need DNS', () {
      for (final host in ['demo.odoo.com', 'erp.example.com']) {
        expect(ConnectivityService.isLocalHost(host), isFalse, reason: host);
      }
    });

    test('sign-in checks pass for http://<LAN IP> with no internet', () async {
      // `example.com` cannot be resolved here in a sandbox either way; the
      // LAN server must not depend on it.
      await ConnectivityService.instance
          .ensureInternetOrThrow(serverUrl: 'http://192.168.1.10:8069');
      await ConnectivityService.instance
          .ensureServerReachable('http://192.168.1.10:8069');
    });
  });
}

/// The routes the session code uses, answered like Odoo 19.
class _FakeOdoo {
  _FakeOdoo._(this._server) {
    _server.listen(_handle);
  }

  static Future<_FakeOdoo> start() async =>
      _FakeOdoo._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  bool _closed = false;

  String get url => 'http://127.0.0.1:${_server.port}';

  /// Live session ids and their user.
  final Map<String, int> sessions = {};

  /// Every path requested, in order.
  final List<String> paths = [];

  /// Session ids `/web/session/destroy` was called with.
  final List<String> destroyed = [];

  /// Answer every route with a 404 HTML page, as Odoo does for a database it
  /// no longer serves.
  bool htmlNotFound = false;

  /// Whether `/web/health` says the server and its database are up.
  bool healthy = true;

  /// Answer every route with this status (a proxy error page).
  int? status;

  /// Answer this many `call_kw` with the session-expired fault.
  int failNextCalls = 0;

  /// Rotate the session to this id in the next answer's cookie, unless the
  /// request asks not to.
  String? rotateTo;

  Future<void> waitForDestroy(int count) async {
    for (var i = 0; i < 100 && destroyed.length < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    paths.add(path);
    await utf8.decoder.bind(request).join();
    final sid = request.cookies
        .where((c) => c.name == 'session_id')
        .map((c) => c.value)
        .firstOrNull;
    final response = request.response;

    if (status != null) {
      response.statusCode = status!;
      response.headers.contentType = ContentType.html;
      response.write('<html><body>Bad gateway</body></html>');
      await response.close();
      return;
    }
    if (path == '/web/health') {
      response.statusCode = healthy ? 200 : 500;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({if (healthy) 'status': 'pass'}));
      await response.close();
      return;
    }
    if (htmlNotFound) {
      response.statusCode = 404;
      response.headers.contentType = ContentType.html;
      response.write('<!DOCTYPE html><html><body>Not Found</body></html>');
      await response.close();
      return;
    }

    final rotated = rotateTo;
    final mayRotate =
        request.headers.value('X-Odoo-Skip-Session-Rotation-Interval') == null;
    if (rotated != null &&
        mayRotate &&
        sid != null &&
        sessions.containsKey(sid)) {
      sessions[rotated] = sessions[sid]!;
      response.headers.add('set-cookie', 'session_id=$rotated; Path=/');
      rotateTo = null;
    }

    Object? body;
    switch (path) {
      case '/web/session/get_session_info':
        final uid = sessions[sid];
        body = {
          'jsonrpc': '2.0',
          'result': uid == null ? {'uid': null} : {'uid': uid, 'db': 'db'},
        };
      case '/web/session/destroy':
        if (sid != null) destroyed.add(sid);
        sessions.remove(sid);
        body = {'jsonrpc': '2.0', 'result': null};
      case '/web/dataset/call_kw':
        if (failNextCalls > 0 || !sessions.containsKey(sid)) {
          if (failNextCalls > 0) failNextCalls--;
          body = {
            'jsonrpc': '2.0',
            'error': {
              'code': 100,
              'message': 'Odoo Session Expired',
              'data': {'name': 'odoo.http.SessionExpiredException'},
            },
          };
        } else {
          body = {
            'jsonrpc': '2.0',
            'result': [
              {'id': 1},
            ],
          };
        }
      default:
        response.statusCode = 404;
    }
    response.headers.contentType = ContentType.json;
    if (body != null) response.write(jsonEncode(body));
    await response.close();
  }
}
