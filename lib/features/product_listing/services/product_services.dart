


import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';
import '../../../core/utils/base64_utils.dart';

/// Service class for fetching stock quant (product inventory) data from Odoo.
class ProductServices{

  /// Reads `image_1920` from `product.product` for [productId].
  ///
  /// `stock.quant` has no image field on any Odoo version (16-19), so the image
  /// cannot be selected alongside the quants and is fetched separately.
  /// Returns `null` when the product has no image or the read fails — a missing
  /// image must never break the listing.
  Future<String?> _fetchProductImage(int productId) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'product.product',
        'method': 'read',
        'args': [
          [productId],
          ['image_1920'],
        ],
        'kwargs': {},
      });

      final rows = result as List;
      if (rows.isEmpty) return null;
      return binaryFieldBase64((rows.first as Map)['image_1920']);
    } catch (_) {
      return null;
    }
  }

  Future getProductDetails({
    String search = '',
    List<dynamic> filter = const [],
    required int limit,
    required int id,
    required int offset,
    int? lotId,
  }) async {


    final session = await OdooSessionManager.getCurrentSession();
    final uid  = session!.userId;
    final List domain = [
      ['product_id', '=', id],
      // A scanned lot narrows the product's stock to that lot's lines.
      if (lotId != null) ['lot_id', '=', lotId],
    ];

    if (search.isNotEmpty) {
      domain.add([
        'product_id', 'ilike', search
      ]);
    }

    if(filter.isNotEmpty){
      if(filter.contains('My count')){
        domain.add([
          'user_id','=',uid
        ]);
      }
      if(filter.contains('Internal Location')){
        domain.addAll([
            ['location_id.usage', '=', 'internal'],
            ['location_id.warehouse_id', '!=', false]
       ] );
      }

      if(filter.contains('Transit Location')){
        domain.add([
          'location_id.usage', '=', 'transit'
        ]);
      }
      if(filter.contains('To Count')){
        domain.add([
          'inventory_date', '<=', 'today'
        ]);
      }

      if(filter.contains("To Apply")){
        domain.add([
          'inventory_quantity_set', '=', true
        ]);
      }
      if(filter.contains("Conflict")){
        domain.add([
          'is_outdated', '=', true
        ]);
      }
      if(filter.contains("Negative Stock")){
        domain.add([
          'quantity', '<', 0
        ]);
      }


    }

    try {

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': "search_read",
        'args': [
          domain,
          [
            'id',
            'product_id',
            'quantity',
            'location_id',
            'available_quantity',
            'lot_id',
            'package_id',
          ]
        ],
        'kwargs': {
          'limit': limit,
          'offset': offset,
        },
      });


      final res = result as List;

      // Every quant here belongs to the same product (the domain pins
      // product_id), so one extra read covers the whole page.
      final image = await _fetchProductImage(id);
      final product = res
          .map((s) => StockQuant.fromJson({
                ...(s as Map<String, dynamic>),
                'image_1920': image,
              }))
          .toList();

      return product;

    } catch (e) {
      rethrow;
    }
  }

  Future getProductDetailsCount({
    String search = '',
    List<dynamic> filter = const [],
    required int id,
    int? lotId,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();
    final uid  = session!.userId;

    final List domain = [
      ['product_id', '=', id],
      // A scanned lot narrows the product's stock to that lot's lines.
      if (lotId != null) ['lot_id', '=', lotId],
    ];

    if (search.isNotEmpty) {
      domain.add([
        'product_id', 'ilike', search
      ]);
    }
    if(filter.isNotEmpty){
      if(filter.contains('My count')){
        domain.add([
          'user_id','=',uid
        ]);
      }
      if(filter.contains('Internal Location')){
        domain.addAll([
          ['location_id.usage', '=', 'internal'],
          ['location_id.warehouse_id', '!=', false]
        ] );
      }

      if(filter.contains('Transit Location')){
        domain.add([
          'location_id.usage', '=', 'transit'
        ]);
      }
      if(filter.contains('To Count')){
        domain.add([
          'inventory_date', '<=', 'today'
        ]);
      }

      if(filter.contains("To Apply")){
        domain.add([
          'inventory_quantity_set', '=', true
        ]);
      }
      if(filter.contains("Conflict")){
        domain.add([
          'is_outdated', '=', true
        ]);
      }
      if(filter.contains("Negative Stock")){
        domain.add([
          'quantity', '<', 0
        ]);
      }


    }

    try {
      final count = await OdooSessionManager.callKwWithCompany({
        'model': 'stock.quant',
        'method': "search_count",
        'args': [
          domain,
        ],
        'kwargs': {
        },
      });
      return count as int;


    } catch (e) {
      rethrow;
    }
  }


}
