// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/models/appsession.dart';
import 'package:mobo_barcode/core/security/server_trust.dart';
import 'package:mobo_barcode/core/services/odoo_server_database.dart';
import 'package:mobo_barcode/core/services/session_service.dart';
import 'package:mobo_barcode/core/services/session_store.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Session ids live in secure storage, and ids an older version left in
/// SharedPreferences are moved there without signing anyone out.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const server = 'https://odoo.test';

  OdooSession session(String id, {int userId = 7}) => OdooSession(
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

  /// The active session as version 1.0.1 saved it.
  Map<String, Object> oldPreferences(String id) => {
    'isLoggedIn': true,
    'sessionId': id,
    'odoo_session_json': jsonEncode(session(id).toJson()),
    'userLogin': 'user7',
    'userId': 7,
    'database': 'db',
    'serverUrl': server,
  };

  Map<String, dynamic> oldAccount(String id, int userId) => {
    'id': '$userId',
    'userId': '$userId',
    'url': server,
    'serverUrl': server,
    'database': 'db',
    'username': 'user$userId',
    'sessionId': id,
    'session': jsonEncode(session(id, userId: userId).toJson()),
  };

  Future<String> allPreferences() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getKeys().map((k) => '$k=${prefs.get(k)}').join('\n');
  }

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
  });

  test('a user signed in on an older version stays signed in', () async {
    SharedPreferences.setMockInitialValues(oldPreferences('old-sid'));
    FlutterSecureStorage.setMockInitialValues({
      'session_password_username_user7': 'secret',
    });

    for (var start = 0; start < 2; start++) {
      final restored = await AppSessionData.fromPrefs();
      expect(restored!.sessionId, 'old-sid');
      expect(restored.odooSession.userName, 'User 7');
      expect(await allPreferences(), isNot(contains('old-sid')));
    }
  });

  test('a new session never reaches SharedPreferences with its id', () async {
    final data = AppSessionData(
      odooSession: session('new-sid'),
      password: 'secret',
      serverUrl: server,
      database: 'db',
    );
    await data.saveToPrefs();

    expect(await allPreferences(), isNot(contains('new-sid')));
    expect((await AppSessionData.fromPrefs())!.sessionId, 'new-sid');
  });

  test('saved accounts of an older version keep their sessions', () async {
    SharedPreferences.setMockInitialValues({
      'stored_accounts': [
        jsonEncode(oldAccount('sid-a', 7)),
        jsonEncode(oldAccount('sid-b', 8)),
      ],
    });

    await SessionService.instance.initialize();

    final accounts = SessionService.instance.storedAccounts;
    expect(accounts.map((a) => a['sessionId']), ['sid-a', 'sid-b']);
    expect(await allPreferences(), isNot(contains('sid-')));
    final rebuilt = SessionService.instance.buildSessionFromStoredAccount(
      accounts.last,
      '',
    );
    expect(rebuilt!.sessionId, 'sid-b');
    expect(rebuilt.odooSession.userName, 'User 8');

    expect(await SessionService.instance.removeAccount(accounts.last), isTrue);
    final left = await const FlutterSecureStorage().readAll();
    expect(left.values, contains('sid-a'));
    expect(left.values, isNot(contains('sid-b')));
  });

  test('ids that cannot be moved yet stay, rather than being lost', () async {
    SharedPreferences.setMockInitialValues({
      'stored_accounts': [jsonEncode(oldAccount('sid-a', 7))],
    });
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    FlutterSecureStoragePlatform.instance = MethodChannelFlutterSecureStorage();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'unavailable'),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await SessionService.instance.initialize();

    expect(
      SessionService.instance.storedAccounts.single['sessionId'],
      'sid-a',
    );
    expect(await allPreferences(), contains('sid-a'));
  });

  test('two replacements in a row end on the newest id', () async {
    await SessionStore.saveCurrent('one');

    await Future.wait([
      SessionStore.replaceCurrent('one', 'two'),
      SessionStore.replaceCurrent('two', 'three'),
      SessionStore.replaceCurrent('one', 'stale'),
    ]);

    expect(await SessionStore.current(), 'three');
  });

  test('wiping the preferences keeps the approved certificates', () async {
    SharedPreferences.setMockInitialValues({
      ServerTrust.prefsKey: '{"odoo.test:443":["AA"]}',
      'theme': 'dark',
    });
    final prefs = await SharedPreferences.getInstance();

    await OdooServerDatabase.clearPreferencesKeepingDatabases(prefs);

    expect(prefs.getString(ServerTrust.prefsKey), contains('odoo.test:443'));
    expect(prefs.getString('theme'), isNull);
  });
}
