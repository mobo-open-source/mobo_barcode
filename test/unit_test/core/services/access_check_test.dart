import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/services/barcode_access_service.dart';
import 'package:mobo_barcode/core/services/odoo_access.dart';
import 'package:mobo_barcode/core/services/odoo_session_manager.dart';

/// The Inventory access check, run against a stand-in for Odoo that behaves the
/// way each release really does. Odoo 16 and 17 declare `has_group` as
/// `@api.model` taking the group alone, so the Odoo 18 call `([uid], group)`
/// raises there; the check swallows errors to fail open, which is why no
/// account without Inventory access was ever refused on those releases while
/// portal users — caught by `res.users.share` instead — were.
void main() {
  /// A fake Odoo of version [major] for a user with the given facts.
  ///
  /// [groups] is what the user belongs to; [share] is `res.users.share`
  /// (null: the field cannot be read); [canReadPicking] answers the model
  /// permission call.
  OdooCall server({
    required int major,
    Set<String> groups = const {},
    bool? share = false,
    bool canReadPicking = true,
    List<Map<String, dynamic>>? log,
  }) {
    return (payload) async {
      log?.add(payload);
      final model = payload['model'];
      final method = payload['method'];
      final args = payload['args'] as List;

      if (model == 'res.users' && method == 'read') {
        if (share == null) throw Exception('AccessError: cannot read');
        return [
          {'id': 7, 'share': share},
        ];
      }

      if (model == 'res.users' && method == 'has_group') {
        // 18+: record method `([uid], group)`. 16/17: `@api.model`, `(group)`.
        final recordShape = args.length == 2;
        if (major >= 18 ? !recordShape : recordShape) {
          throw Exception('TypeError: has_group() wrong number of arguments');
        }
        final group = (recordShape ? args[1] : args[0]) as String;
        return groups.contains(group);
      }

      if (model == 'stock.picking' && method == 'has_access') {
        if (major < 18) throw Exception('The method does not exist');
        return canReadPicking;
      }
      if (model == 'stock.picking' && method == 'check_access_rights') {
        if (major >= 20) throw Exception('The method does not exist');
        return canReadPicking;
      }
      throw Exception('unexpected call $model.$method');
    };
  }

  final service = BarcodeAccessService();
  const internal = {'base.group_user'};
  const withInventory = {'base.group_user', 'stock.group_stock_user'};

  setUp(() {
    OdooAccess.callKw = (_) async => throw Exception('no server');
  });
  tearDown(() {
    OdooAccess.callKw = OdooSessionManager.callKwWithCompany;
  });

  for (final major in [16, 17, 18, 19, 20]) {
    group('on Odoo $major', () {
      test('an internal user with the Inventory role is let in', () async {
        OdooAccess.callKw = server(major: major, groups: withInventory);

        expect(await service.checkAccessFor(7, major: major), isNull);
      });

      test('an internal user with no Inventory role is refused for it',
          () async {
        OdooAccess.callKw = server(major: major, groups: internal);

        expect(
          await service.checkAccessFor(7, major: major),
          AccessDenial.noInventoryRole,
        );
      });

      test('a portal user is refused as one', () async {
        OdooAccess.callKw = server(major: major, share: true);

        expect(
          await service.checkAccessFor(7, major: major),
          AccessDenial.portalUser,
        );
      });

      test('a role the server will not honour is refused as no access',
          () async {
        OdooAccess.callKw = server(
          major: major,
          groups: withInventory,
          canReadPicking: false,
        );

        expect(
          await service.checkAccessFor(7, major: major),
          AccessDenial.noInventoryAccess,
        );
      });
    });
  }

  group('has_group, whichever way the release declares it', () {
    test('Odoo 17 is asked the way it understands, first', () async {
      final log = <Map<String, dynamic>>[];
      final call = server(major: 17, groups: withInventory, log: log);

      final answer = await OdooAccess.hasGroup(
        7,
        'stock.group_stock_user',
        major: 17,
        call: call,
      );

      expect(answer, isTrue);
      expect(log.single['args'], ['stock.group_stock_user']);
    });

    test('Odoo 18 and later are asked with the user id, first', () async {
      for (final major in [18, 19, 20]) {
        final log = <Map<String, dynamic>>[];
        final call = server(major: major, groups: withInventory, log: log);

        final answer = await OdooAccess.hasGroup(
          7,
          'stock.group_stock_user',
          major: major,
          call: call,
        );

        expect(answer, isTrue, reason: 'Odoo $major');
        expect(log.single['args'], [
          [7],
          'stock.group_stock_user',
        ], reason: 'Odoo $major');
      }
    });

    test('a server older than its version string says is still understood',
        () async {
      // Told it is 20, but it answers like 17: the other shape is tried.
      final call = server(major: 17, groups: internal);

      expect(
        await OdooAccess.hasGroup(7, 'stock.group_stock_user', major: 20, call: call),
        isFalse,
      );
    });

    test('a definite no is a no, not an error', () async {
      final call = server(major: 17, groups: internal);

      expect(
        await OdooAccess.hasGroup(7, 'stock.group_stock_user', major: 17, call: call),
        isFalse,
      );
    });

    test('a server that answers neither way gives no answer', () async {
      expect(
        await OdooAccess.hasGroup(
          7,
          'stock.group_stock_user',
          major: 17,
          call: (_) async => throw Exception('down'),
        ),
        isNull,
      );
    });

    test('an answer that is not true or false is not taken as one', () async {
      expect(
        await OdooAccess.hasGroup(
          7,
          'stock.group_stock_user',
          major: 18,
          call: (_) async => {'unexpected': 'shape'},
        ),
        isNull,
      );
    });
  });

  group('model access, whichever API the release has', () {
    test('Odoo 18 and later use has_access', () async {
      final log = <Map<String, dynamic>>[];

      final answer = await OdooAccess.canAccessModel(
        'stock.picking',
        major: 20,
        call: server(major: 20, log: log),
      );

      expect(answer, isTrue);
      expect(log.single['method'], 'has_access');
    });

    test('Odoo 17 uses check_access_rights without raising', () async {
      final log = <Map<String, dynamic>>[];

      final answer = await OdooAccess.canAccessModel(
        'stock.picking',
        major: 17,
        call: server(major: 17, log: log),
      );

      expect(answer, isTrue);
      expect(log.single['method'], 'check_access_rights');
      expect(log.single['kwargs'], {'raise_exception': false});
    });

    test('a refusal is reported as one', () async {
      expect(
        await OdooAccess.canAccessModel(
          'stock.picking',
          major: 20,
          call: server(major: 20, canReadPicking: false),
        ),
        isFalse,
      );
    });

    test('with neither API, an access error from a probe is a refusal',
        () async {
      Future<dynamic> call(Map<String, dynamic> payload) async {
        if (payload['method'] == 'search_count') {
          throw Exception('odoo.exceptions.AccessError: not allowed');
        }
        throw Exception('no such method');
      }

      expect(
        await OdooAccess.canAccessModel('stock.picking', major: 20, call: call),
        isFalse,
      );
    });

    test('with neither API, any other failure is no answer', () async {
      expect(
        await OdooAccess.canAccessModel(
          'stock.picking',
          major: 20,
          call: (_) async => throw Exception('connection reset'),
        ),
        isNull,
      );
    });
  });

  group('failing open', () {
    test('a server that cannot be asked at all lets the user in', () async {
      OdooAccess.callKw = (_) async => throw Exception('offline');

      expect(await service.checkAccessFor(7, major: 20), isNull);
    });

    test('an unreadable share field falls back to the group', () async {
      OdooAccess.callKw = server(major: 20, share: null, groups: internal);

      expect(
        await service.checkAccessFor(7, major: 20),
        AccessDenial.noInventoryRole,
      );
    });

    test('an unreadable share field and no base group is a portal user',
        () async {
      OdooAccess.callKw = server(major: 20, share: null);

      expect(
        await service.checkAccessFor(7, major: 20),
        AccessDenial.portalUser,
      );
    });

    test('a read share of false skips asking about the base group', () async {
      final log = <Map<String, dynamic>>[];
      OdooAccess.callKw = server(major: 20, groups: withInventory, log: log);

      await service.checkAccessFor(7, major: 20);

      final asked = log
          .where((c) => c['method'] == 'has_group')
          .map((c) => (c['args'] as List).last)
          .toList();
      expect(asked, ['stock.group_stock_user']);
    });
  });

  group('what each refusal says', () {
    test('every kind has its own heading and its own words', () {
      final titles = AccessDenial.values.map((d) => d.title).toSet();
      final messages = AccessDenial.values.map((d) => d.message).toSet();

      expect(titles, hasLength(AccessDenial.values.length));
      expect(messages, hasLength(AccessDenial.values.length));
    });

    test('the headings name the problem', () {
      expect(AccessDenial.portalUser.title, 'Access Denied — Portal User');
      expect(
        AccessDenial.noInventoryRole.title,
        'Access Denied — No Inventory Access',
      );
      expect(AccessDenial.noInventoryAccess.title, 'Access Denied');
    });

    test('a missing role tells the administrator what to set', () {
      expect(AccessDenial.noInventoryRole.message, contains('Inventory role'));
    });
  });
}
