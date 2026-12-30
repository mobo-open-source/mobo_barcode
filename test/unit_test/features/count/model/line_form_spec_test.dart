import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/odoo/odoo_compat.dart';
import 'package:mobo_barcode/features/count/model/line_form_spec.dart';

/// The fields of Odoo's barcode line form, per operation and release. Each
/// expectation is a rule read out of that release's `stock_barcode` view
/// (`invisible=`, `readonly=`, `groups=`) or `_compute_hide_lot_name`.
void main() {
  const everything = LineGroups.all;
  const nothing = LineGroups();

  LineFormSpec picking(
    int version, {
    String code = 'internal',
    LineGroups groups = everything,
    bool createLots = false,
    bool existingLots = true,
    String tracking = 'none',
    bool editing = false,
    bool hasMove = false,
    bool done = false,
    double reserved = 0,
    bool picked = false,
  }) => LineFormSpec.of(
    LineFormInput(
      compat: OdooCompat(version),
      operation: LineOperation.picking,
      pickingCode: code,
      groups: groups,
      createLots: createLots,
      existingLots: existingLots,
      tracking: tracking,
      editing: editing,
      hasMove: hasMove,
      done: done,
      reserved: reserved,
      picked: picked,
    ),
  );

  LineFormSpec order(
    int version, {
    bool byProduct = false,
    LineGroups groups = everything,
    bool createComponentsLots = false,
    String tracking = 'none',
    bool editing = false,
    double reserved = 0,
  }) => LineFormSpec.of(
    LineFormInput(
      compat: OdooCompat(version),
      operation: LineOperation.manufacturing,
      pickingCode: 'mrp_operation',
      byProduct: byProduct,
      groups: groups,
      createComponentsLots: createComponentsLots,
      tracking: tracking,
      editing: editing,
      reserved: reserved,
    ),
  );

  LineFormSpec count(
    int version, {
    LineGroups groups = everything,
    String tracking = 'none',
    bool editing = false,
    bool hasLot = false,
    bool hasPackage = false,
    double onHand = 0,
  }) => LineFormSpec.of(
    LineFormInput(
      compat: OdooCompat(version),
      operation: LineOperation.count,
      groups: groups,
      tracking: tracking,
      editing: editing,
      hasLot: hasLot,
      hasPackage: hasPackage,
      reserved: onHand,
    ),
  );

  const versions = [16, 17, 18, 19, 20];

  group('a transfer\'s line', () {
    group('the product', () {
      test('its reference and picture from 17, its barcode from 18', () {
        expect(picking(16).showReference, isFalse);
        expect(picking(16).showImage, isFalse);
        expect(picking(17).showReference, isTrue);
        expect(picking(17).showImage, isTrue);
        expect(picking(17).showBarcode, isFalse);
        for (final v in [18, 19, 20]) {
          expect(picking(v).showBarcode, isTrue, reason: 'Odoo $v');
        }
      });

      test('is chosen for a new line, kept for one that belongs to a move', () {
        for (final v in versions) {
          expect(picking(v).productEditable, isTrue, reason: 'Odoo $v');
          expect(picking(v, hasMove: true).productEditable, isFalse, reason: 'Odoo $v');
        }
      });

      test('is chosen for a new line even on a document that is done — Odoo answers if it will not have it', () {
        for (final v in versions) {
          expect(picking(v, done: true).productEditable, isTrue, reason: 'Odoo $v');
          expect(picking(v, done: true, hasMove: true).productEditable, isFalse, reason: 'Odoo $v');
        }
      });
    });

    group('the quantity', () {
      test('is "Quantity"', () {
        expect(picking(18).quantityLabel, 'Quantity');
      });

      test('the unit follows Units of Measure — and on 16 and 17 the line\'s state', () {
        // 18 and later: always, with the group.
        for (final v in [18, 19, 20]) {
          expect(picking(v).showUnit, isTrue, reason: 'Odoo $v');
          expect(picking(v, groups: nothing).showUnit, isFalse, reason: 'Odoo $v: no group');
        }
        // 17: only once the line is picked.
        expect(picking(17).showUnit, isFalse);
        expect(picking(17, picked: true).showUnit, isTrue);
        // 16: only while nothing is reserved for it.
        expect(picking(16).showUnit, isTrue);
        expect(picking(16, reserved: 5).showUnit, isFalse);
      });

      test('the digipad is hidden for a serial number — from 18, only if it is asked for', () {
        // 16 and 17: hidden for any serial-numbered product.
        for (final v in [16, 17]) {
          expect(picking(v, tracking: 'serial').showDigipad, isFalse, reason: 'Odoo $v');
          expect(picking(v, tracking: 'lot').showDigipad, isTrue, reason: 'Odoo $v');
        }
        // 18 and later: hidden when the serial number field is there.
        for (final v in [18, 19, 20]) {
          expect(picking(v, tracking: 'serial').showDigipad, isFalse, reason: 'Odoo $v');
          expect(picking(v, tracking: 'lot').showDigipad, isTrue, reason: 'Odoo $v');
          expect(
            picking(v, tracking: 'serial', groups: nothing).showDigipad,
            isTrue,
            reason: 'Odoo $v: no lot field, so nothing says one at a time',
          );
        }
      });

      test('fulfil is there for a line with something reserved', () {
        for (final v in versions) {
          expect(picking(v, reserved: 5).showFulfil, isTrue, reason: 'Odoo $v');
          expect(picking(v).showFulfil, isFalse, reason: 'Odoo $v');
        }
      });
    });

    group('the locations', () {
      test('both, with Storage Locations — a receipt has no source, a delivery no destination', () {
        for (final v in versions) {
          final internal = picking(v, code: 'internal');
          expect(internal.showSourceLocation, isTrue, reason: 'Odoo $v');
          expect(internal.showDestinationLocation, isTrue, reason: 'Odoo $v');

          final receipt = picking(v, code: 'incoming');
          expect(receipt.showSourceLocation, isFalse, reason: 'Odoo $v');
          expect(receipt.showDestinationLocation, isTrue, reason: 'Odoo $v');

          final delivery = picking(v, code: 'outgoing');
          expect(delivery.showSourceLocation, isTrue, reason: 'Odoo $v');
          expect(delivery.showDestinationLocation, isFalse, reason: 'Odoo $v');
        }
      });

      test('none without Storage Locations', () {
        for (final v in versions) {
          final spec = picking(v, groups: nothing);
          expect(spec.showSourceLocation, isFalse, reason: 'Odoo $v');
          expect(spec.showDestinationLocation, isFalse, reason: 'Odoo $v');
        }
      });

      test('are labelled as Odoo labels them', () {
        expect(picking(18).sourceLocationLabel, 'Source Location');
      });
    });

    group('packages and owner', () {
      test('the packages are for the Packages group', () {
        for (final v in versions) {
          expect(picking(v).showSourcePackage, isTrue, reason: 'Odoo $v');
          expect(picking(v).showResultPackage, isTrue, reason: 'Odoo $v');
          expect(picking(v, groups: nothing).showSourcePackage, isFalse, reason: 'Odoo $v');
          expect(picking(v, groups: nothing).showResultPackage, isFalse, reason: 'Odoo $v');
        }
      });

      test('the container package is from 19', () {
        for (final v in [16, 17, 18]) {
          expect(picking(v).showOutermostPackage, isFalse, reason: 'Odoo $v');
        }
        for (final v in [19, 20]) {
          expect(picking(v).showOutermostPackage, isTrue, reason: 'Odoo $v');
        }
      });

      test('the owner is for the Consignment group', () {
        for (final v in versions) {
          expect(picking(v).showOwner, isTrue, reason: 'Odoo $v');
          expect(picking(v, groups: nothing).showOwner, isFalse, reason: 'Odoo $v');
        }
      });
    });

    group('the lot', () {
      test('is only for a tracked product, with Lots & Serial Numbers', () {
        for (final v in versions) {
          expect(picking(v).lot, LotInput.none, reason: 'Odoo $v: not tracked');
          expect(picking(v, tracking: 'lot').lot, isNot(LotInput.none), reason: 'Odoo $v');
          expect(
            picking(v, tracking: 'lot', groups: nothing).lot,
            LotInput.none,
            reason: 'Odoo $v: no group',
          );
        }
      });

      test('is typed on a receipt that creates its lots', () {
        // `hide_lot_name = not use_create_lots or ...`; `hide_lot = not use_existing_lots ...`
        final spec = picking(18, code: 'incoming', tracking: 'lot', createLots: true, existingLots: false);

        expect(spec.lot, LotInput.text);
      });

      test('is chosen where only the existing ones are used', () {
        final spec = picking(18, code: 'outgoing', tracking: 'lot', createLots: false, existingLots: true);

        expect(spec.lot, LotInput.select);
      });

      test('is chosen or created where both are allowed', () {
        final spec = picking(18, code: 'incoming', tracking: 'serial', createLots: true, existingLots: true);

        expect(spec.lot, LotInput.selectOrCreate);
      });

      test('is not asked for where neither is allowed', () {
        final spec = picking(18, tracking: 'lot', createLots: false, existingLots: false);

        expect(spec.lot, LotInput.none);
      });
    });

    test('Quantity in Stock is not shown', () {
      for (final v in versions) {
        expect(picking(v).showStockQuants, isFalse, reason: 'Odoo $v');
      }
    });
  });

  group('an order\'s line', () {
    test('a component has a source location, a by-product a destination', () {
      for (final v in versions) {
        expect(order(v).showSourceLocation, isTrue, reason: 'Odoo $v');
        expect(order(v).showDestinationLocation, isFalse, reason: 'Odoo $v');
        expect(order(v, byProduct: true).showSourceLocation, isFalse, reason: 'Odoo $v');
        expect(order(v, byProduct: true).showDestinationLocation, isTrue, reason: 'Odoo $v');
      }
    });

    test('has no packages (`picking_code == mrp_operation`)', () {
      for (final v in versions) {
        expect(order(v).showSourcePackage, isFalse, reason: 'Odoo $v');
        expect(order(v).showResultPackage, isFalse, reason: 'Odoo $v');
        expect(order(v).showOutermostPackage, isFalse, reason: 'Odoo $v');
      }
    });

    test('keeps its owner', () {
      expect(order(18).showOwner, isTrue);
    });

    test('a component\'s lot is chosen — created where the order type creates them', () {
      expect(order(18, tracking: 'lot').lot, LotInput.select);
      expect(order(18, tracking: 'lot', createComponentsLots: true).lot, LotInput.selectOrCreate);
    });

    test('a by-product\'s lot can always be created', () {
      expect(order(18, byProduct: true, tracking: 'lot').lot, LotInput.selectOrCreate);
    });

    test('an untracked component has no lot', () {
      expect(order(18).lot, LotInput.none);
    });

    test('the same quantity rules as a transfer\'s', () {
      expect(order(16, tracking: 'serial').showDigipad, isFalse);
      expect(order(19, tracking: 'serial').showDigipad, isFalse);
      expect(order(19, reserved: 3).showFulfil, isTrue);
    });
  });

  group('an inventory count\'s line', () {
    test('counts a "Counted Quantity", in a "Location" and a "Package"', () {
      final spec = count(18);

      expect(spec.quantityLabel, 'Counted Quantity');
      expect(spec.sourceLocationLabel, 'Location');
      expect(spec.sourcePackageLabel, 'Package');
    });

    test('has one location and no destination', () {
      for (final v in versions) {
        expect(count(v).showSourceLocation, isTrue, reason: 'Odoo $v');
        expect(count(v).showDestinationLocation, isFalse, reason: 'Odoo $v');
        expect(count(v, groups: nothing).showSourceLocation, isFalse, reason: 'Odoo $v');
      }
    });

    test('has a package and an owner, and no destination package', () {
      for (final v in versions) {
        expect(count(v).showSourcePackage, isTrue, reason: 'Odoo $v');
        expect(count(v).showOwner, isTrue, reason: 'Odoo $v');
        expect(count(v).showResultPackage, isFalse, reason: 'Odoo $v');
        expect(count(v).showStockQuants, isFalse, reason: 'Odoo $v');
      }
    });

    test('the product is chosen for a new line, kept for one that exists', () {
      for (final v in versions) {
        expect(count(v).productEditable, isTrue, reason: 'Odoo $v');
        expect(count(v, editing: true).productEditable, isFalse, reason: 'Odoo $v');
      }
    });

    test('a line that exists keeps its location, package, lot and owner', () {
      for (final v in versions) {
        final spec = count(v, editing: true, hasLot: true, hasPackage: true, tracking: 'lot');
        expect(spec.sourceLocationEditable, isFalse, reason: 'Odoo $v');
        expect(spec.sourcePackageEditable, isFalse, reason: 'Odoo $v');
        expect(spec.lotEditable, isFalse, reason: 'Odoo $v');
        expect(spec.ownerEditable, isFalse, reason: 'Odoo $v');
      }
    });

    test('the unit is shown from 18; 16 and 17 keep the field invisible', () {
      expect(count(16).showUnit, isFalse);
      expect(count(17).showUnit, isFalse);
      for (final v in [18, 19, 20]) {
        expect(count(v).showUnit, isTrue, reason: 'Odoo $v');
      }
      expect(count(18, groups: nothing).showUnit, isFalse);
    });

    test('the lot: 16 and 17 for any product, 18 and later for a tracked one', () {
      for (final v in [16, 17]) {
        expect(count(v).lot, isNot(LotInput.none), reason: 'Odoo $v: any product');
      }
      for (final v in [18, 19, 20]) {
        expect(count(v).lot, LotInput.none, reason: 'Odoo $v: not tracked');
        expect(count(v, tracking: 'lot').lot, LotInput.selectOrCreate, reason: 'Odoo $v');
      }
    });

    test('a line that exists with no lot has no lot field', () {
      for (final v in versions) {
        expect(
          count(v, editing: true, tracking: 'lot').lot,
          LotInput.none,
          reason: 'Odoo $v',
        );
      }
    });

    test('a line that exists with no package hides it on 16 and 17', () {
      for (final v in [16, 17]) {
        expect(count(v, editing: true).showSourcePackage, isFalse, reason: 'Odoo $v');
      }
      for (final v in [18, 19, 20]) {
        expect(count(v, editing: true).showSourcePackage, isTrue, reason: 'Odoo $v');
      }
      expect(count(16, editing: true, hasPackage: true).showSourcePackage, isTrue);
    });

    test('the digipad: always from 18; not for a serial number on 16 and 17', () {
      for (final v in [16, 17]) {
        expect(count(v, tracking: 'serial').showDigipad, isFalse, reason: 'Odoo $v');
        expect(count(v, tracking: 'lot').showDigipad, isTrue, reason: 'Odoo $v');
      }
      for (final v in [18, 19, 20]) {
        expect(count(v, tracking: 'serial').showDigipad, isTrue, reason: 'Odoo $v');
      }
    });

    test('fulfil counts what is on hand', () {
      expect(count(18, onHand: 6).showFulfil, isTrue);
      expect(count(18).showFulfil, isFalse);
    });
  });

  group('a server whose groups could not be read', () {
    test('shows every block, rather than hiding what the operator needs', () {
      final spec = picking(18, tracking: 'lot');

      expect(spec.showSourceLocation, isTrue);
      expect(spec.showSourcePackage, isTrue);
      expect(spec.showOwner, isTrue);
      expect(spec.showUnit, isTrue);
      expect(spec.lot, isNot(LotInput.none));
    });
  });

  group('Odoo Community, which has no barcode form', () {
    OdooCompat community(int v) => OdooCompat(v, hasStockBarcode: false);

    LineFormSpec forCommunity(
      int v, {
      LineOperation operation = LineOperation.picking,
      String code = 'internal',
      String tracking = 'none',
      bool editing = false,
      LineGroups groups = everything,
      double reserved = 0,
    }) => LineFormSpec.of(
      LineFormInput(
        compat: community(v),
        operation: operation,
        pickingCode: operation == LineOperation.count ? null : code,
        tracking: tracking,
        editing: editing,
        groups: groups,
        reserved: reserved,
      ),
    );

    test('has no container package, on any release (a `stock_barcode` field)', () {
      for (final v in versions) {
        expect(forCommunity(v).showOutermostPackage, isFalse, reason: 'Odoo $v');
      }
      expect(const OdooCompat(19).hasOutermostPackage, isTrue);
      expect(community(19).hasOutermostPackage, isFalse);
    });

    test('still has the other package fields, with the group', () {
      for (final v in versions) {
        expect(forCommunity(v).showSourcePackage, isTrue, reason: 'Odoo $v');
        expect(forCommunity(v).showResultPackage, isTrue, reason: 'Odoo $v');
      }
    });

    test('shows the product\'s reference, barcode and picture from the product', () {
      for (final v in versions) {
        final spec = forCommunity(v);
        expect(spec.showReference, isTrue, reason: 'Odoo $v');
        expect(spec.showBarcode, isTrue, reason: 'Odoo $v');
        expect(spec.showImage, isTrue, reason: 'Odoo $v');
      }
    });

    test('shows the unit with Units of Measure, whatever the line\'s state', () {
      for (final v in versions) {
        expect(forCommunity(v, reserved: 5).showUnit, isTrue, reason: 'Odoo $v');
        expect(forCommunity(v, groups: nothing).showUnit, isFalse, reason: 'Odoo $v');
        expect(
          forCommunity(v, operation: LineOperation.count).showUnit,
          isTrue,
          reason: 'Odoo $v: a count too',
        );
      }
    });

    test('a count asks for a lot only for a tracked product', () {
      for (final v in versions) {
        expect(
          forCommunity(v, operation: LineOperation.count).lot,
          LotInput.none,
          reason: 'Odoo $v',
        );
        expect(
          forCommunity(v, operation: LineOperation.count, tracking: 'lot').lot,
          LotInput.selectOrCreate,
          reason: 'Odoo $v',
        );
      }
    });

    test('keeps the rules every edition has: locations, owner, the lot settings', () {
      for (final v in versions) {
        final receipt = forCommunity(v, code: 'incoming');
        expect(receipt.showSourceLocation, isFalse, reason: 'Odoo $v');
        expect(receipt.showDestinationLocation, isTrue, reason: 'Odoo $v');
        expect(forCommunity(v).showOwner, isTrue, reason: 'Odoo $v');
        expect(forCommunity(v, tracking: 'lot').lot, isNot(LotInput.none), reason: 'Odoo $v');
      }
    });

    test('the digipad is not hidden by the Enterprise form\'s version quirks', () {
      for (final v in [16, 17]) {
        // 16 and 17's barcode form hides it for a serial number; there is no such
        // form here, and a serial-numbered product with no lot field is one.
        expect(
          forCommunity(v, tracking: 'serial', groups: nothing).showDigipad,
          isTrue,
          reason: 'Odoo $v',
        );
      }
    });
  });
}
