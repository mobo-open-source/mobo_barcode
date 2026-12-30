import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/features/profile/providers/profile_provider.dart';
import 'package:mobo_barcode/core/models/appsession.dart';
import 'package:mobo_barcode/core/services/session_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The account switcher lists accounts from a copy stored when the account was
/// added. A profile edit made later must reach that copy, or switching to
/// another account shows the edited one with its old name and picture.
void main() {
  AppSessionData session({
    int userId = 7,
    String serverUrl = 'https://odoo.example.com',
    String database = 'db1',
  }) =>
      AppSessionData(
        odooSession: OdooSession(
          id: 'sid-$userId',
          userId: userId,
          partnerId: 3,
          companyId: 1,
          allowedCompanies: const [],
          userLogin: 'anagha',
          userName: 'Anagha',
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

  Map<String, dynamic> stored(AppSessionData s) =>
      service.storedAccounts.firstWhere(
        (a) =>
            a['id'] == s.userId.toString() &&
            a['url'] == s.serverUrl &&
            a['database'] == s.database,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    service.storedAccounts.clear();
    // No password: storing one goes to the platform's secure storage.
    await service.storeAccount(session(), '');
  });

  test('a changed name reaches the saved account', () async {
    await service.updateAccountProfile(session(), name: 'Anagha K');

    expect(stored(session())['userName'], 'Anagha K');
    expect(stored(session())['name'], 'Anagha K');
  });

  test('a new photo reaches the saved account', () async {
    await service.updateAccountProfile(
      session(),
      imageBase64: 'NEWPHOTO',
      updateImage: true,
    );

    expect(stored(session())['imageBase64'], 'NEWPHOTO');
  });

  test('a removed photo clears it', () async {
    await service.updateAccountProfile(
      session(),
      imageBase64: 'PHOTO',
      updateImage: true,
    );

    await service.updateAccountProfile(session(), updateImage: true);

    expect(stored(session())['imageBase64'], isNull);
  });

  test('a read that did not ask for the photo leaves it alone', () async {
    await service.updateAccountProfile(
      session(),
      imageBase64: 'PHOTO',
      updateImage: true,
    );

    await service.updateAccountProfile(session(), name: 'Anagha K');

    expect(stored(session())['imageBase64'], 'PHOTO');
  });

  test('an empty or missing name is ignored', () async {
    await service.updateAccountProfile(session(), name: 'Anagha K');

    await service.updateAccountProfile(session(), name: '');
    await service.updateAccountProfile(session());

    expect(stored(session())['userName'], 'Anagha K');
  });

  test('the change is saved, so it survives a restart', () async {
    await service.updateAccountProfile(session(), name: 'Anagha K');

    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList('stored_accounts') ?? const [];
    expect(saved.single, contains('Anagha K'));
  });

  test('listeners are told, so an open account list refreshes', () async {
    var notified = 0;
    void listener() => notified++;
    service.addListener(listener);
    addTearDown(() => service.removeListener(listener));

    await service.updateAccountProfile(session(), name: 'Anagha K');

    expect(notified, 1);
  });

  test('nothing is saved or announced when nothing changed', () async {
    await service.updateAccountProfile(session(), name: 'Anagha K');
    var notified = 0;
    void listener() => notified++;
    service.addListener(listener);
    addTearDown(() => service.removeListener(listener));

    await service.updateAccountProfile(
      session(),
      name: 'Anagha K',
      imageBase64: null,
      updateImage: false,
    );

    expect(notified, 0);
  });

  test('only the account that was edited changes', () async {
    await service.storeAccount(session(userId: 8), '', markAsCurrent: false);

    await service.updateAccountProfile(session(userId: 7), name: 'Edited');

    expect(stored(session(userId: 7))['userName'], 'Edited');
    expect(stored(session(userId: 8))['userName'], isNot('Edited'));
  });

  test('the same user on another server or database is a different account',
      () async {
    final other = session(serverUrl: 'https://other.example.com');
    await service.storeAccount(other, '', markAsCurrent: false);
    final otherDb = session(database: 'db2');
    await service.storeAccount(otherDb, '', markAsCurrent: false);

    await service.updateAccountProfile(session(), name: 'Edited');

    expect(stored(session())['userName'], 'Edited');
    expect(stored(other)['userName'], isNot('Edited'));
    expect(stored(otherDb)['userName'], isNot('Edited'));
  });

  test('an account that was never stored is a no-op, not an error', () async {
    await service.updateAccountProfile(session(userId: 99), name: 'Nobody');

    expect(
      service.storedAccounts.where((a) => a['userName'] == 'Nobody'),
      isEmpty,
    );
  });

  group('what a profile read tells the saved account', () {
    final provider = ProfileProvider();

    test('the name and the photo are both brought over', () async {
      await provider.syncStoredAccount(session(), {
        'name': 'Anagha K',
        'image_1920': 'PHOTO',
      });

      expect(stored(session())['userName'], 'Anagha K');
      expect(stored(session())['imageBase64'], 'PHOTO');
    });

    test('Odoo saying the photo is false removes it', () async {
      await provider.syncStoredAccount(session(), {
        'name': 'Anagha',
        'image_1920': 'PHOTO',
      });

      await provider.syncStoredAccount(session(), {
        'name': 'Anagha',
        'image_1920': false,
      });

      expect(stored(session())['imageBase64'], isNull);
    });

    test('a read without the photo field leaves the saved photo alone',
        () async {
      await provider.syncStoredAccount(session(), {
        'name': 'Anagha',
        'image_1920': 'PHOTO',
      });

      // The short fallback field list carries no image.
      await provider.syncStoredAccount(session(), {'name': 'Anagha K'});

      expect(stored(session())['imageBase64'], 'PHOTO');
      expect(stored(session())['userName'], 'Anagha K');
    });

    test('Odoo 20\'s image map is read for its content', () async {
      await provider.syncStoredAccount(session(), {
        'name': 'Anagha',
        'image_1920': {'content': 'PHOTO20', 'size': 7},
      });

      expect(stored(session())['imageBase64'], 'PHOTO20');
    });

    test('a profile whose name is not text does not break the sync', () async {
      await provider.syncStoredAccount(session(), {'name': false});

      expect(stored(session())['userName'], isNot(false));
    });
  });
}
