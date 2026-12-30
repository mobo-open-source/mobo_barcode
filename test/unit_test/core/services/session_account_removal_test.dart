import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/models/appsession.dart';
import 'package:mobo_barcode/core/services/session_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// Removing an account from the switcher has to remove *that* account, for
/// good. It used to find it by user id alone — Odoo's administrator is user 2 on
/// every server — so Delete on one admin could remove a different admin (often
/// the signed-in one, which is not even in the list) and leave the tapped tile
/// where it was.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppSessionData session({
    int userId = 2,
    String serverUrl = 'https://one.example.com',
    String database = 'db1',
    String login = 'admin',
  }) =>
      AppSessionData(
        odooSession: OdooSession(
          id: 'sid-$userId-$serverUrl',
          userId: userId,
          partnerId: 3,
          companyId: 1,
          allowedCompanies: const [],
          userLogin: login,
          userName: 'Name of $login',
          userLang: 'en_US',
          userTz: 'UTC',
          isSystem: false,
          dbName: database,
          serverVersion: '20.0',
        ),
        password: '',
        serverUrl: serverUrl,
        database: database,
      );

  final service = SessionService.instance;

  Map<String, dynamic> stored(AppSessionData s) => service.storedAccounts
      .firstWhere((a) => a['serverUrl'] == s.serverUrl && a['userId'] == '${s.userId}' && a['database'] == s.database);

  bool isStored(AppSessionData s) => service.storedAccounts.any(
        (a) =>
            a['serverUrl'] == s.serverUrl &&
            a['userId'] == '${s.userId}' &&
            a['database'] == s.database,
      );

  Future<List<String>> onDisk() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList('stored_accounts') ?? const [];
  }

  // Secure storage, faked: what is saved, and what was deleted.
  final secure = <String, String>{};
  final deleted = <String>[];
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    service.storedAccounts.clear();
    service.clearSession();
    secure.clear();
    deleted.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      final args = (call.arguments as Map?) ?? const {};
      switch (call.method) {
        case 'write':
          secure['${args['key']}'] = '${args['value']}';
          return null;
        case 'read':
          return secure['${args['key']}'];
        case 'delete':
          deleted.add('${args['key']}');
          secure.remove('${args['key']}');
          return null;
        case 'readAll':
          return Map<String, String>.of(secure);
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  // The signed-in admin, and the same user id on another server.
  final current = session();
  final other = session(serverUrl: 'https://two.example.com', database: 'db2');

  Future<void> seedTwoAdmins() async {
    await service.storeAccount(other, '', markAsCurrent: false);
    await service.storeAccount(current, '');
    service.updateSession(current);
  }

  group('the account that was tapped is the one removed', () {
    test('the other server\'s admin goes, and the signed-in admin stays',
        () async {
      await seedTwoAdmins();

      final removed = await service.removeAccount(stored(other));

      expect(removed, isTrue);
      expect(isStored(other), isFalse);
      expect(isStored(current), isTrue);
    });

    test('whichever order they are in', () async {
      // Signed-in admin first: the old lookup by user id found it, not the tile.
      await service.storeAccount(other, '', markAsCurrent: false);
      await service.storeAccount(current, '');
      service.updateSession(current);
      expect(service.storedAccounts.first['serverUrl'], current.serverUrl);

      await service.removeAccount(stored(other));

      expect(isStored(other), isFalse);
      expect(isStored(current), isTrue);
    });

    test('the same user in another database is a different account', () async {
      final otherDb = session(database: 'db2');
      await service.storeAccount(otherDb, '', markAsCurrent: false);
      await service.storeAccount(current, '');
      service.updateSession(current);

      await service.removeAccount(stored(otherDb));

      expect(isStored(otherDb), isFalse);
      expect(isStored(current), isTrue);
    });

    test('a different user on the same server and database stays', () async {
      final colleague = session(userId: 5, login: 'colleague');
      final mine = session(userId: 6, login: 'me');
      await service.storeAccount(colleague, '', markAsCurrent: false);
      await service.storeAccount(mine, '');
      service.updateSession(mine);

      await service.removeAccount(stored(colleague));

      expect(isStored(colleague), isFalse);
      expect(isStored(mine), isTrue);
    });

    test('it does not matter that the list changed after the tile was drawn',
        () async {
      await seedTwoAdmins();
      final tapped = stored(other);

      // Saving the signed-in account inserts at the front, shifting every
      // position — which broke removal by index.
      await service.storeAccount(session(userId: 9, login: 'newcomer'), '',
          markAsCurrent: false);

      await service.removeAccount(tapped);

      expect(isStored(other), isFalse);
      expect(isStored(current), isTrue);
      expect(
        service.storedAccounts.any((a) => a['userId'] == '9'),
        isTrue,
        reason: 'the newcomer, which was not tapped, is untouched',
      );
    });
  });

  group('the server is recognised however it was written down', () {
    test('a trailing slash and spaces make no difference', () async {
      await seedTwoAdmins();
      final tapped = Map<String, dynamic>.from(stored(other))
        ..['serverUrl'] = '  https://two.example.com/ ';

      expect(await service.removeAccount(tapped), isTrue);

      expect(isStored(other), isFalse);
    });

    test('an older record that only has url is still found', () async {
      await seedTwoAdmins();
      final tapped = {
        'userId': '2',
        'url': 'https://two.example.com',
        'database': 'db2',
      };

      expect(await service.removeAccount(tapped), isTrue);

      expect(isStored(other), isFalse);
    });

    test('duplicates of the account all go', () async {
      await seedTwoAdmins();
      service.storedAccounts.add(Map<String, dynamic>.from(stored(other)));
      expect(
        service.storedAccounts.where((a) => a['database'] == 'db2'),
        hasLength(2),
      );

      await service.removeAccount(stored(other));

      expect(service.storedAccounts.where((a) => a['database'] == 'db2'), isEmpty);
    });
  });

  group('it is really gone, not just from the screen', () {
    test('the list saved on the device no longer has it', () async {
      await seedTwoAdmins();

      await service.removeAccount(stored(other));

      final saved = await onDisk();
      expect(saved.any((json) => json.contains('two.example.com')), isFalse);
      expect(saved.any((json) => json.contains('one.example.com')), isTrue);
    });

    test('and it stays gone after a restart', () async {
      await seedTwoAdmins();
      await service.removeAccount(stored(other));

      // A restart: nothing in memory, the list is read back from the device.
      service.storedAccounts.clear();
      final prefs = await SharedPreferences.getInstance();
      final reloaded = (prefs.getStringList('stored_accounts') ?? const [])
          .where((json) => json.contains('two.example.com'));

      expect(reloaded, isEmpty);
    });

    test('an account that was already gone counts as removed', () async {
      await seedTwoAdmins();
      final tapped = Map<String, dynamic>.from(stored(other));
      await service.removeAccount(tapped);

      expect(await service.removeAccount(tapped), isTrue);
    });

    test('listeners are told so the list redraws', () async {
      await seedTwoAdmins();
      var notified = 0;
      void listener() => notified++;
      service.addListener(listener);
      addTearDown(() => service.removeListener(listener));

      await service.removeAccount(stored(other));

      expect(notified, 1);
    });
  });

  group('the signed-in account', () {
    test('cannot be removed, so it never only looks removed', () async {
      await seedTwoAdmins();

      final removed = await service.removeAccount(stored(current));

      expect(removed, isFalse);
      expect(isStored(current), isTrue);
    });

    test('is recognised however its server was written', () async {
      await seedTwoAdmins();
      final padded = Map<String, dynamic>.from(stored(current))
        ..['serverUrl'] = 'https://one.example.com/';

      expect(service.isCurrentAccount(padded), isTrue);
      expect(await service.removeAccount(padded), isFalse);
    });

    test('is not mistaken for the same user on another server', () async {
      await seedTwoAdmins();

      expect(service.isCurrentAccount(stored(other)), isFalse);
    });

    test('nothing is current when nobody is signed in', () async {
      await service.storeAccount(other, '', markAsCurrent: false);

      expect(service.isCurrentAccount(stored(other)), isFalse);
    });
  });

  group('when saving fails', () {
    test('the account stays listed, and the failure is reported', () async {
      await seedTwoAdmins();
      SharedPreferencesStorePlatform.instance = _RefusesWrites();
      SharedPreferences.resetStatic();
      addTearDown(() {
        SharedPreferences.setMockInitialValues({});
      });

      final removed = await service.removeAccount(stored(other));

      expect(removed, isFalse);
      expect(isStored(other), isTrue,
          reason: 'it must not disappear from the screen and come back later');
    });

    test('the password is kept, because the account was not removed',
        () async {
      await seedTwoAdmins();
      secure[AppSessionData.passwordKey(
        serverUrl: other.serverUrl,
        database: other.database,
        userLogin: 'admin',
      )] = 'secret';
      SharedPreferencesStorePlatform.instance = _RefusesWrites();
      SharedPreferences.resetStatic();
      addTearDown(() => SharedPreferences.setMockInitialValues({}));

      await service.removeAccount(stored(other));

      expect(deleted, isEmpty);
    });
  });

  group('the saved password goes with the account', () {
    String scopedKey(AppSessionData s) => AppSessionData.passwordKey(
          serverUrl: s.serverUrl,
          database: s.database,
          userLogin: s.odooSession.userLogin,
        );

    test('the account\'s own password key is deleted', () async {
      await seedTwoAdmins();
      secure[scopedKey(other)] = 'secret';

      await service.removeAccount(stored(other));

      expect(deleted, contains(scopedKey(other)));
      expect(secure.containsKey(scopedKey(other)), isFalse);
    });

    test('and never the signed-in account\'s', () async {
      await seedTwoAdmins();
      secure[scopedKey(current)] = 'keep me';

      await service.removeAccount(stored(other));

      expect(deleted, isNot(contains(scopedKey(current))));
      expect(secure[scopedKey(current)], 'keep me');
    });

    test('older keys shared with an account still saved are kept', () async {
      // Same login, same database name, different server: the older
      // `password_<login>_<db>` key is the same for both.
      final twin = session(serverUrl: 'https://three.example.com', database: 'db1');
      await service.storeAccount(twin, '', markAsCurrent: false);
      await service.storeAccount(current, '');
      service.updateSession(current);
      secure['password_admin_db1'] = 'shared';
      secure['password_2_db1'] = 'shared';

      await service.removeAccount(stored(twin));

      expect(deleted, isNot(contains('password_admin_db1')));
      expect(deleted, isNot(contains('password_2_db1')));
    });

    test('older keys nobody else uses are deleted too', () async {
      await seedTwoAdmins();
      secure['password_admin_db2'] = 'only mine';

      await service.removeAccount(stored(other));

      expect(deleted, contains('password_admin_db2'));
    });

    test('a failure to delete a password does not undo the removal', () async {
      await seedTwoAdmins();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'unavailable'),
      );

      final removed = await service.removeAccount(stored(other));

      expect(removed, isTrue);
      expect(isStored(other), isFalse);
    });
  });
}

/// A device store that refuses every write, as a full disk or a locked file
/// does.
class _RefusesWrites extends InMemorySharedPreferencesStore {
  _RefusesWrites() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}
