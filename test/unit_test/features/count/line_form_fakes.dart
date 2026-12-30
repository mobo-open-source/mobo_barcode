import 'dart:async';

import 'package:mobo_barcode/features/count/model/inventory_item_model.dart';
import 'package:mobo_barcode/features/count/model/line_form_data.dart';
import 'package:mobo_barcode/features/count/model/line_form_spec.dart';
import 'package:mobo_barcode/features/count/providers/count_provider.dart';
import 'package:mobo_barcode/features/count/services/count_inventory_service.dart';
import 'package:mobo_barcode/features/count/services/line_form_service.dart';

import 'services/mock_count_services.dart';

/// Stand-ins for the line form's two collaborators: what Odoo would answer, and
/// what the provider would be asked to save or delete. Shared by the controller
/// and the sheet tests.
class FakeLineService extends LineFormService {
  LineGroups groups = LineGroups.all;
  LineContext context = const LineContext(code: 'internal');
  LineValues values = const LineValues();
  List<StockQuant> quants = [];
  List<LineProduct> products = [];
  Object? contextFailure;

  /// Holds the stock list back until it is completed.
  Completer<void>? quantsGate;

  @override
  Future<LineGroups> fetchGroups({operations}) async => groups;

  @override
  Future<LineContext> fetchPickingContext({required int pickingId, bool isBatch = false}) async {
    if (contextFailure != null) throw contextFailure!;
    return context;
  }

  @override
  Future<LineContext> fetchOrderContext(int productionId) async {
    if (contextFailure != null) throw contextFailure!;
    return context;
  }

  @override
  Future<LineValues> fetchMoveLineValues(int moveLineId) async => values;

  /// What Odoo answers when asked whether serial numbers can be assigned to a move.
  SerialAssignment serialAssignment = SerialAssignment.none;

  /// The moves it was asked about.
  final serialAssignmentAsked = <int>[];

  @override
  Future<SerialAssignment> fetchSerialAssignment(int moveId) async {
    serialAssignmentAsked.add(moveId);
    return serialAssignment;
  }

  @override
  Future<LineValues> fetchQuantValues(int quantId) async => values;

  @override
  Future<LineProduct?> fetchProduct(int id) async => products.where((p) => p.id == id).firstOrNull;

  @override
  Future<List<LineProduct>> searchProducts(String query, {int? excludeId}) async => [
    for (final p in products)
      if (p.id != excludeId && (query.isEmpty || p.displayName.toLowerCase().contains(query.toLowerCase()))) p,
  ];

  @override
  Future<List<StockQuant>> fetchStockQuants({required int productId, int? parentLocationId, int? companyId}) async {
    await quantsGate?.future;
    return quants;
  }
}

class FakeLineProvider extends CountProvider {
  FakeLineProvider() : super(MockCountServices());

  final calls = <String, Map<String, Object?>>{};

  /// When set, a picking save waits for it — so a test can look at the form
  /// while Odoo is still answering.
  Completer<void>? saveGate;
  ({int pickingId, int locationId, int locationDestId})? target =
      (pickingId: 7, locationId: 4, locationDestId: 9);
  double onHand = 5;
  Object? failure;
  int nextLot = 900;

  @override
  Future<({int pickingId, int locationId, int locationDestId})?> addTargetFor(int productId) async => target;

  @override
  Future<Map<String, dynamic>> getQuantDetails({required int productId, int? locationId, required int companyId}) async => {
    'quantity': onHand,
    'location_id': [8, 'WH/Stock'],
  };

  @override
  Future<int?> findOrCreateLot({required int productId, required String name, int? companyId}) async {
    calls['findOrCreateLot'] = {'productId': productId, 'name': name};
    return nextLot;
  }

  @override
  Future<void> addPickingProduct({
    required int pickingId,
    required int productId,
    required int locationId,
    required int locationDestId,
    required double qtyDone,
    required int companyId,
    String? lotName,
    int? lotId,
    String? lotNameOnLine,
    int? packageId,
    int? resultPackageId,
    int? outermostPackageId,
    int? ownerId,
    int? uomId,
  }) async {
    await saveGate?.future;
    if (failure != null) throw failure!;
    calls['addPickingProduct'] = {
      'pickingId': pickingId,
      'productId': productId,
      'locationId': locationId,
      'locationDestId': locationDestId,
      'qtyDone': qtyDone,
      'lotName': lotName,
      'lotId': lotId,
      'lotNameOnLine': lotNameOnLine,
      'packageId': packageId,
      'resultPackageId': resultPackageId,
      'outermostPackageId': outermostPackageId,
      'ownerId': ownerId,
      'uomId': uomId,
    };
  }

  @override
  Future addComponents({
    required int productionId,
    required double quantity,
    required int productId,
    required int locationId,
    String lotName = '',
    int? lotId,
    int? ownerId,
    int? destinationLocationId,
    bool byProduct = false,
  }) async {
    calls['addComponents'] = {
      'byProduct': byProduct,
      'productionId': productionId,
      'quantity': quantity,
      'productId': productId,
      'locationId': locationId,
      'lotName': lotName,
      'lotId': lotId,
      'ownerId': ownerId,
      'destinationLocationId': destinationLocationId,
    };
  }

  @override
  Future<int> addPickingSerials({
    required int pickingId,
    required int productId,
    required int locationId,
    required int locationDestId,
    required int companyId,
    required String firstSerial,
    required int count,
    int? packageId,
    int? resultPackageId,
    int? outermostPackageId,
    int? ownerId,
    int? uomId,
  }) async {
    await saveGate?.future;
    if (failure != null) throw failure!;
    calls['addPickingSerials'] = {
      'pickingId': pickingId,
      'productId': productId,
      'locationId': locationId,
      'locationDestId': locationDestId,
      'companyId': companyId,
      'firstSerial': firstSerial,
      'count': count,
      'packageId': packageId,
      'resultPackageId': resultPackageId,
      'outermostPackageId': outermostPackageId,
      'ownerId': ownerId,
      'uomId': uomId,
    };
    return count;
  }

  @override
  Future<int> assignSerialNumbers({
    required InventoryItem item,
    required String firstSerial,
    required int count,
    LineFieldChanges? changes,
  }) async {
    await saveGate?.future;
    if (failure != null) throw failure!;
    calls['assignSerialNumbers'] = {
      'itemId': item.id,
      'moveId': item.moveId,
      'firstSerial': firstSerial,
      'count': count,
      // What else was changed in the form, by field; null when nothing was.
      'changes': changes == null
          ? null
          : {
              if (changes.source != null) 'source': changes.source!.value,
              if (changes.destination != null) 'destination': changes.destination!.value,
              if (changes.package != null) 'package': changes.package!.value,
              if (changes.resultPackage != null) 'resultPackage': changes.resultPackage!.value,
              if (changes.outermostPackage != null) 'outermostPackage': changes.outermostPackage!.value,
              if (changes.owner != null) 'owner': changes.owner!.value,
              if (changes.unit != null) 'unit': changes.unit!.value,
            },
    };
    return count;
  }

  @override
  Future addProductManufacture({required int moveId, required int productId, required double quantity}) async {
    calls['addProductManufacture'] = {'moveId': moveId, 'productId': productId, 'quantity': quantity};
  }

  @override
  Future<void> addInventoryCount({
    required int productId,
    int? locationId,
    required double quantity,
    int? lotId,
    required int companyId,
    int? packageId,
    int? ownerId,
  }) async {
    calls['addInventoryCount'] = {
      'productId': productId,
      'locationId': locationId,
      'quantity': quantity,
      'lotId': lotId,
      'packageId': packageId,
      'ownerId': ownerId,
    };
  }

  @override
  Future<void> updateInventoryQuantity({
    required InventoryItem item,
    required double quantity,
    required int companyId,
    String? serialNumber,
  }) async {
    calls['updateInventoryQuantity'] = {'id': item.id, 'quantity': quantity, 'serialNumber': serialNumber};
  }

  @override
  Future<void> updateTransferLine({
    required InventoryItem item,
    double? quantity,
    required int companyId,
    LineChange<int>? source,
    LineChange<int>? destination,
    LineChange<int>? package,
    LineChange<int>? resultPackage,
    LineChange<int>? outermostPackage,
    LineChange<int>? owner,
    LineChange<int>? lot,
    LineChange<String>? lotName,
    LineChange<int>? unit,
  }) async {
    if (failure != null) throw failure!;
    calls['updateTransferLine'] = {
      'quantity': quantity,
      'source': source,
      'destination': destination,
      'package': package,
      'resultPackage': resultPackage,
      'outermostPackage': outermostPackage,
      'owner': owner,
      'lot': lot,
      'lotName': lotName,
      'unit': unit,
    };
  }
}

