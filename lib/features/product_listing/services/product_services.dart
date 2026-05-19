


import 'package:mobo_barcode/core/services/odoo_session_manager.dart';
import 'package:mobo_barcode/features/product_listing/model/stock_quant.dart';

/// Service class for fetching stock quant (product inventory) data from Odoo.
class ProductServices{

  Future getProductDetails({
    String search = '',
    List<dynamic> filter = const [],
    required int limit,
    required int id,
    required int offset,
  }) async {


    final session = await OdooSessionManager.getCurrentSession();
    final uid  = session!.userId;
    final List domain = [
      ['product_id', '=', id],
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
            'image_1920',
          ]
        ],
        'kwargs': {
          'limit': limit,
          'offset': offset,
        },
      });


      final res = result as List;
      final product = res.map((s) => StockQuant.fromJson(s)).toList();

      return product;

    } catch (e) {
      rethrow;
    }
  }

  Future getProductDetailsCount({
    String search = '',
    List<dynamic> filter = const [],
    required int id,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();
    final uid  = session!.userId;

    final List domain = [
      ['product_id', '=', id],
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
