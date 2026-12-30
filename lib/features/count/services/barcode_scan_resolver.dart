import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../core/odoo/barcode_nomenclature.dart';
import '../../../core/odoo/barcode_parser.dart';
import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/services/odoo_session_manager.dart';

/// Everything a single scan resolved to.
///
/// A classic barcode fills exactly one of the record slots. A GS1 barcode can
/// fill several at once — the usual pharmaceutical label carries a product, a
/// lot and an expiry date in one scan — which is the whole reason this type
/// exists instead of the caller switching on a single model name.
class ResolvedScan {
  /// The barcode exactly as the scanner reported it.
  final String raw;

  /// The barcode after alias rewriting, which is what was looked up.
  final String effective;

  /// True when the company's nomenclature is a GS1 one.
  final bool isGs1;

  /// Elements the nomenclature decoded, in barcode order.
  final List<ParsedBarcodeElement> elements;

  /// `product.product` record.
  final Map<String, dynamic>? product;

  /// `stock.location` record, from a `location` rule or a plain location scan.
  final Map<String, dynamic>? location;

  /// `stock.location` record from a `location_dest` GS1 rule specifically.
  final Map<String, dynamic>? locationDest;

  /// `stock.picking` record.
  final Map<String, dynamic>? picking;

  /// `stock.lot` record, when one already exists.
  final Map<String, dynamic>? lot;

  /// Lot/serial name to use when no [lot] record exists yet.
  final String? lotName;

  /// Package record (`stock.quant.package`, or `stock.package` on Odoo 19).
  final Map<String, dynamic>? package;

  /// Package name to create, when a package barcode named one that does not
  /// exist yet.
  final String? packageName;

  /// `stock.package.type` record.
  final Map<String, dynamic>? packageType;

  /// Packaging record (`product.packaging`, or `product.uom` on Odoo 19).
  final Map<String, dynamic>? packaging;

  /// Quantity carried by the barcode: a GS1 measure, a weighted-product
  /// payload, or the unit count a packaging barcode stands for.
  final double? quantity;

  /// UoM the [quantity] is expressed in, when the rule named one.
  final int? quantityUomId;

  final DateTime? expirationDate;
  final DateTime? useDate;
  final DateTime? packDate;

  /// Whether the barcode could not be looked up, as opposed to looked up and not
  /// found: the connection dropped, or the server answered with an error. Such a
  /// scan has no match, and says nothing about what the barcode is.
  final bool lookupFailed;

  /// Raw per-model payload from the barcode controller, kept so callers that
  /// still work off the untyped response can read it without a second round
  /// trip.
  final Map<String, List<Map<String, dynamic>>> records;

  const ResolvedScan({
    required this.raw,
    required this.effective,
    required this.isGs1,
    required this.elements,
    required this.records,
    this.product,
    this.location,
    this.locationDest,
    this.picking,
    this.lot,
    this.lotName,
    this.package,
    this.packageName,
    this.packageType,
    this.packaging,
    this.quantity,
    this.quantityUomId,
    this.expirationDate,
    this.useDate,
    this.packDate,
    this.lookupFailed = false,
  });

  /// Whether the scan resolved to anything actionable at all.
  bool get hasMatch =>
      product != null ||
      location != null ||
      locationDest != null ||
      picking != null ||
      lot != null ||
      lotName != null ||
      package != null ||
      packageName != null ||
      packageType != null ||
      packaging != null ||
      quantity != null;

  /// True when the scan carries more than a bare product — the case the
  /// single-model code path cannot express.
  bool get isComposite =>
      isGs1 &&
      [
        product != null,
        lot != null || lotName != null,
        quantity != null,
        package != null || packageName != null,
        expirationDate != null || useDate != null,
      ].where((present) => present).length >
          1;

  @override
  String toString() => 'ResolvedScan($raw -> product: ${product?['id']}, '
      'lot: ${lot?['id'] ?? lotName}, package: ${package?['id'] ?? packageName}, '
      'qty: $quantity)';
}

/// The values a scanned label supplies to a manual entry form.
///
/// A classic barcode fills only [searchTerm]; a GS1 label can also state the
/// quantity, the lot/serial and an expiry date, all in the same scan.
class ScannedEntryDefaults {
  /// The barcode to search products by — the resolved product's own barcode
  /// when the label named one, otherwise the raw scan.
  final String searchTerm;

  /// Quantity the label stated, or null when it stated none.
  final double? quantity;

  /// Lot or serial the label named, or null.
  final String? lotName;

  /// Expiry (AI 17) or best-before (AI 15) the label carried, or null.
  final DateTime? expirationDate;

  /// Whether the company's nomenclature decoded this as a GS1 label.
  final bool isGs1;

  const ScannedEntryDefaults({
    required this.searchTerm,
    this.quantity,
    this.lotName,
    this.expirationDate,
    this.isGs1 = false,
  });

  /// Whether the label filled in anything beyond the product itself.
  bool get hasExtras => quantity != null || (lotName?.isNotEmpty ?? false);

  /// A short "Qty 12 · Lot ABC123" line naming what the scan filled in, or
  /// null when it only identified a product and there is nothing to report.
  String? get filledSummary {
    final parts = <String>[
      if (quantity != null) 'Qty ${_formatQty(quantity!)}',
      if (lotName?.isNotEmpty ?? false) 'Lot $lotName',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  static String _formatQty(double value) =>
      value == value.roundToDouble() ? '${value.toInt()}' : '$value';
}

/// Turns a raw scan into a [ResolvedScan] by running it through the company's
/// barcode nomenclature and then looking the decoded pieces up on the server.
///
/// The lookup runs through Enterprise `stock_barcode`'s controller when that
/// module is installed and through plain per-model searches when it is not
/// (see [_fetchRecords]), so scanning works on Community too.
///
/// This mirrors `barcode_model.js`'s `_parseBarcode` / `_processGs1Data`, and
/// papers over the two ways Odoo's barcode controller has changed:
///
/// * Odoo 16 to 18 declare `get_specific_barcode_data(barcode, model_name)`
///   with `model_name` as a **required** positional argument. Passing a real
///   model name there restricts the search to that one model, which is why a
///   package or location scan could never be recognised while the app sent
///   `product.product`. Passing `false` searches every model, which is what a
///   scan that does not yet know what it is needs.
/// * Odoo 19 rewrote the endpoint to take `**kwargs` and ignores `model_name`
///   entirely, always searching every model. Sending `model_name` there is
///   harmless, so one call shape works on all four releases.
class BarcodeScanResolver {
  BarcodeScanResolver._();

  static const String _endpoint = '/stock_barcode/get_specific_barcode_data';

  /// Sends the Community lookups' `search_read` calls; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// Sends the Enterprise controller call; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(
    String path,
    String method,
    Map<String, dynamic> args,
  ) callRpc = OdooSessionManager.safeCallRPC;

  /// [_resolveClassic], reachable from tests.
  @visibleForTesting
  static Future<ResolvedScan> resolveClassic(
    String barcode, {
    required OdooCompat compat,
    bool isGs1 = false,
  }) =>
      _resolveClassic(
        raw: barcode,
        effective: barcode,
        elements: const [],
        compat: compat,
        isGs1: isGs1,
      );

  /// Pause before a lookup that failed on the network is tried once more.
  @visibleForTesting
  static Duration retryDelay = const Duration(milliseconds: 250);

  static final RegExp _digitsOnly = RegExp(r'^\d+$');

  /// [_fetchFromModels], reachable from tests.
  @visibleForTesting
  static Future<Map<String, List<Map<String, dynamic>>>> fetchFromModels(
    String barcode, {
    required Object? modelName,
    required OdooCompat compat,
    required bool isGs1,
    Map<String, dynamic>? domainsByModel,
  }) =>
      _fetchFromModels(
        barcode,
        modelName: modelName,
        compat: compat,
        isGs1: isGs1,
        domainsByModel: domainsByModel,
      );

  /// Resolves [barcode] against the connected server.
  ///
  /// Never throws: an unrecognised barcode comes back as a [ResolvedScan] with
  /// no match, which the caller reports as "not identified" rather than as a
  /// crash, and one that could not be looked up as [ResolvedScan.lookupFailed].
  ///
  /// [compat] and [nomenclature] are read from the connected server unless
  /// given — which only tests do.
  static Future<ResolvedScan> resolve(
    String barcode, {
    OdooCompat? compat,
    BarcodeNomenclature? nomenclature,
  }) async {
    compat ??= await OdooCompat.current();
    nomenclature ??= await BarcodeNomenclatureService.current();
    final parser = BarcodeParser(nomenclature: nomenclature);

    var effective = barcode;
    var elements = parser.parse(effective);

    // An alias rule rewrites the barcode; the rewritten value is what gets
    // looked up. Applied once — Odoo's own client does not chain aliases.
    if (elements.length == 1 && elements.first.type == 'alias') {
      effective = elements.first.code;
      elements = parser.parse(effective);
    }

    try {
      return await _lookUp(
        barcode: barcode,
        effective: effective,
        elements: elements,
        isGs1: parser.isGs1,
        compat: compat,
      );
    } on _LookupFailed {
      return ResolvedScan(
        raw: barcode,
        effective: effective,
        isGs1: parser.isGs1,
        elements: elements,
        records: const {},
        lookupFailed: true,
      );
    }
  }

  /// Finds the records [effective] names, as a GS1 label when [isGs1] and it
  /// parses as one, else as a plain barcode.
  static Future<ResolvedScan> _lookUp({
    required String barcode,
    required String effective,
    required List<ParsedBarcodeElement> elements,
    required bool isGs1,
    required OdooCompat compat,
  }) async {
    if (isGs1 && elements.any((element) => element.type != 'error')) {
      final resolved = await _resolveGs1(
        raw: barcode,
        effective: effective,
        elements: elements,
        compat: compat,
      );
      if (resolved.hasMatch) return resolved;
      // A GS1 database still holds plain barcodes (and Odoo command codes),
      // so fall through to the literal lookup rather than giving up.
    }

    return _resolveClassic(
      raw: barcode,
      effective: effective,
      elements: elements,
      compat: compat,
      isGs1: isGs1,
    );
  }

  // ------------------------------------------------------------------ classic

  static Future<ResolvedScan> _resolveClassic({
    required String raw,
    required String effective,
    required List<ParsedBarcodeElement> elements,
    required OdooCompat compat,
    required bool isGs1,
  }) async {
    final parsed = elements.length == 1 ? elements.first : null;

    // A weighted-product rule encodes the quantity inside the barcode; the
    // product itself is registered under the zeroed-out base code.
    var lookup = effective;
    double? quantity;
    if (parsed != null && parsed.type == 'weight') {
      quantity = parsed.numericValue;
      lookup = parsed.baseCode;
    } else if (parsed != null &&
        parsed.type == 'product' &&
        parsed.code != effective) {
      // Converted between UPC-A and EAN-13, so look up the converted form.
      lookup = parsed.code;
    }

    final records = await _fetchRecords(
      lookup,
      modelName: false,
      compat: compat,
      isGs1: isGs1,
    );

    final packagingRows = records[compat.packagingModel];
    final packagingProductIds = {
      for (final row in packagingRows ?? const <Map<String, dynamic>>[])
        _relationId(row['product_id']),
    }.whereType<int>().toSet();

    // The barcode controller sends back the product of every lot and packaging
    // it matched, next to the match itself. Taking the first product row
    // regardless therefore made a bare lot barcode look like a product scan the
    // moment two products shared that lot name — the first lot's product was
    // "the product", the lots no longer agreed with it, and the lot was
    // thrown away below. Odoo's client does not do this: its cache finds a
    // product only under the product's own barcode. A product is the scan's
    // product when its barcode names the scan, or else when it is what a matched
    // packaging stands for — and then the packaging says how many it holds.
    final productRows =
        records['product.product'] ?? const <Map<String, dynamic>>[];
    final named = productRows
        .where((row) => _namesBarcode(row, lookup, isGs1: isGs1))
        .firstOrNull;
    final product =
        named ??
        productRows
            .where((row) => packagingProductIds.contains(_asInt(row['id'])))
            .firstOrNull;
    final resolvedPackaging = named == null ? _first(packagingRows) : null;

    double? packagingQty;
    if (resolvedPackaging != null) {
      packagingQty = await _packagingQuantity(
        packaging: resolvedPackaging,
        records: records,
        compat: compat,
      );
    }

    // One barcode can be both a product's and an unrelated lot's — the two
    // models have separate uniqueness constraints. Reporting a lot that
    // belongs to a different product would make the caller act on the lot's
    // product instead of the scanned one, so only a lot of the scanned product
    // is kept. Without a scanned product the lots are all equally candidates,
    // and every one of them stays in [ResolvedScan.records] for the caller to
    // choose from.
    final lotRows = records['stock.lot'];
    Map<String, dynamic>? lot;
    if (lotRows != null && lotRows.isNotEmpty) {
      if (product == null) {
        lot = lotRows.first;
      } else {
        final productId = _asInt(product['id']);
        lot = lotRows.where((row) {
          final lotProductId = _relationId(row['product_id']);
          return lotProductId == null || lotProductId == productId;
        }).firstOrNull;
      }
    }

    return ResolvedScan(
      raw: raw,
      effective: lookup,
      isGs1: isGs1,
      elements: elements,
      records: records,
      product: product,
      location: _first(records['stock.location']),
      picking: _first(records['stock.picking']),
      lot: lot,
      package: _first(records[compat.packageDataKey]) ??
          // Defensive: read whichever key this server used, so an unexpected
          // release still resolves packages instead of silently ignoring them.
          _first(records['stock.quant.package']) ??
          _first(records['stock.package']),
      packageType: _first(records['stock.package.type']),
      packaging: resolvedPackaging,
      quantity: quantity ?? packagingQty,
    );
  }

  // ---------------------------------------------------------------------- GS1

  static Future<ResolvedScan> _resolveGs1({
    required String raw,
    required String effective,
    required List<ParsedBarcodeElement> elements,
    required OdooCompat compat,
  }) async {
    Map<String, dynamic>? product;
    Map<String, dynamic>? location;
    Map<String, dynamic>? locationDest;
    Map<String, dynamic>? lot;
    Map<String, dynamic>? package;
    Map<String, dynamic>? packageType;
    Map<String, dynamic>? packaging;
    String? lotName;
    String? packageName;
    double? quantity;
    double? packagingQty;
    int? quantityUomId;
    DateTime? expirationDate;
    DateTime? useDate;
    DateTime? packDate;

    final merged = <String, List<Map<String, dynamic>>>{};

    void absorb(Map<String, List<Map<String, dynamic>>> records) {
      records.forEach((model, rows) {
        merged.putIfAbsent(model, () => []).addAll(rows);
      });
    }

    Future<void> resolveProduct(String barcodeValue) async {
      if (product != null) return;
      final records = await _fetchRecords(
        barcodeValue,
        modelName: 'product.product',
        compat: compat,
        isGs1: true,
      );
      absorb(records);
      // From Odoo 19 the controller searches every model whatever it is asked
      // for, so this can also be the product of a packaging that matched.
      product = records['product.product']
          ?.where((row) => _namesBarcode(row, barcodeValue, isGs1: true))
          .firstOrNull;
      if (product == null) {
        // GS1 assigns products and packagings barcodes from the same range,
        // so a GTIN that matches no product may still name one.
        final packagingRecords = await _fetchRecords(
          barcodeValue,
          modelName: compat.packagingModel,
          compat: compat,
          isGs1: true,
        );
        absorb(packagingRecords);
        packaging ??= _first(packagingRecords[compat.packagingModel]);
        if (packaging != null) {
          packagingQty ??= await _packagingQuantity(
            packaging: packaging!,
            records: packagingRecords,
            compat: compat,
          );
          final productId = _relationId(packaging!['product_id']);
          final productRows = packagingRecords['product.product'];
          product =
              productRows
                  ?.where((row) => _asInt(row['id']) == productId)
                  .firstOrNull ??
              _first(productRows);
        }
      }
    }

    // A GS1 label's elements are decoded in the order they appear on the
    // physical barcode, which is not guaranteed to put the product (AI 01/02)
    // before the lot (AI 10/21) — resolving the product first, regardless of
    // where it falls in the scan, is what lets the lot lookup below be scoped
    // to it.
    for (final element in elements) {
      if (element.type == 'product') {
        await resolveProduct(element.stringValue);
      }
    }

    for (final element in elements) {
      switch (element.type) {
        case 'product':
          await resolveProduct(element.stringValue);
          break;

        case 'lot':
          // `stock.lot._barcode_field` is `name`, and lot names are unique per
          // product, not globally — a batch number like "2024001" reused
          // across two different products would otherwise resolve to
          // whichever one the search happens to return first. Scoping to the
          // product decoded from the same label (when there is one) is what
          // the enterprise barcode client does via its own selected-line
          // filter; this does the equivalent using the label's own GTIN.
          final records = await _fetchRecords(
            element.stringValue,
            modelName: 'stock.lot',
            compat: compat,
            isGs1: true,
            domainsByModel: product != null
                ? {
                    'stock.lot': [
                      ['product_id', '=', product!['id']],
                    ],
                  }
                : null,
          );
          absorb(records);
          lot ??= _first(records['stock.lot']);
          lotName ??= element.stringValue;
          break;

        case 'package':
          final records = await _fetchRecords(
            element.stringValue,
            modelName: compat.packageModel,
            compat: compat,
            isGs1: true,
          );
          absorb(records);
          package ??= _first(records[compat.packageDataKey]) ??
              _first(records['stock.quant.package']) ??
              _first(records['stock.package']);
          // Kept even when the package exists: `_putInPack` uses it to name a
          // package that has to be created.
          packageName ??= element.stringValue;
          break;

        case 'package_type':
          // `stock.package.type` only joined the barcode controller's model
          // list in Odoo 19; asking 16 to 18 for it raises, so this one model
          // is read directly. `stock.package.type.barcode` exists on all four.
          packageType ??= await _searchByBarcode(
            model: 'stock.package.type',
            barcode: element.stringValue,
            fields: const ['id', 'name', 'barcode'],
          );
          break;

        case 'location':
          final records = await _fetchRecords(
            element.stringValue,
            modelName: 'stock.location',
            compat: compat,
            isGs1: true,
          );
          absorb(records);
          location ??= _first(records['stock.location']);
          break;

        case 'location_dest':
          final records = await _fetchRecords(
            element.stringValue,
            modelName: 'stock.location',
            compat: compat,
            isGs1: true,
          );
          absorb(records);
          locationDest ??= _first(records['stock.location']);
          break;

        case 'quantity':
          final value = element.numericValue;
          if (value != null && value > 0) {
            quantity ??= value;
            quantityUomId ??= element.rule?.associatedUomId;
          }
          break;

        case 'expiration_date':
          expirationDate ??= _asDate(element.value);
          break;
        case 'use_date':
          useDate ??= _asDate(element.value);
          break;
        case 'pack_date':
          packDate ??= _asDate(element.value);
          break;
      }
    }

    // A packaging barcode says how many units one of it holds, so an explicit
    // count in the same label counts packagings, not units.
    final resolvedPackagingQty = packagingQty;
    if (resolvedPackagingQty != null) {
      quantity = (quantity ?? 1) * resolvedPackagingQty;
    }

    // A GS1 lot element on an untracked product is noise, and writing it would
    // make Odoo reject the move line.
    final resolvedProduct = product;
    if (resolvedProduct != null &&
        OdooCompat.normalizeTracking(resolvedProduct['tracking']) == 'none') {
      lot = null;
      lotName = null;
    }

    final resolvedQuantity = quantity;
    if (resolvedQuantity != null && quantityUomId != null && resolvedProduct != null) {
      quantity = await _toProductUom(
        quantity: resolvedQuantity,
        fromUomId: quantityUomId,
        product: resolvedProduct,
        compat: compat,
      );
    }

    return ResolvedScan(
      raw: raw,
      effective: effective,
      isGs1: true,
      elements: elements,
      records: merged,
      product: product,
      location: location,
      locationDest: locationDest,
      lot: lot,
      lotName: lotName,
      package: package,
      packageName: packageName,
      packageType: packageType,
      packaging: packaging,
      quantity: quantity,
      quantityUomId: quantityUomId,
      expirationDate: expirationDate,
      useDate: useDate,
      packDate: packDate,
    );
  }

  /// Everything a scanned label should pre-fill on a manual "add product"
  /// form, resolved in a single pass.
  ///
  /// [resolveProductSearchTerm] answers only "which product?", which is all a
  /// plain barcode carries. A GS1 label also states how many and which batch,
  /// and a form that asks the operator to key those in by hand after scanning
  /// them is asking them to copy what the label already said.
  static Future<ScannedEntryDefaults> resolveForManualEntry(
    String scanned,
  ) async {
    try {
      final scan = await resolve(scanned);
      final barcode = scan.product?['barcode'];
      return ScannedEntryDefaults(
        searchTerm: (barcode is String && barcode.isNotEmpty)
            ? barcode
            : scanned,
        // Only a quantity the label actually stated. `resolve` returns null
        // rather than 1 when there is no count in the barcode, and defaulting
        // that to 1 here would overwrite a quantity the operator had already
        // typed with a number the label never carried.
        quantity: scan.quantity,
        lotName: scan.lot?['name']?.toString() ?? scan.lotName,
        expirationDate: scan.expirationDate ?? scan.useDate,
        isGs1: scan.isGs1,
      );
    } catch (_) {
      // A scan that cannot be resolved still searches literally, exactly as
      // it did before the nomenclature was consulted.
      return ScannedEntryDefaults(searchTerm: scanned);
    }
  }

  /// Resolves [scanned] to the literal barcode `product.product` is actually
  /// stored under, for callers that then run their own plain `ilike` search
  /// (e.g. the "scan to add a product" flows, which reuse the same search as
  /// their free-text field).
  ///
  /// A GS1 label carries far more than the product's own barcode — an
  /// Application Identifier prefix, and typically a lot number or quantity
  /// concatenated onto the same string — so handing it straight to a plain
  /// text search never matches anything. This runs it through the company's
  /// nomenclature exactly as live scanning does and hands back just the
  /// resolved product's barcode; callers fall back to the raw scanned text
  /// when nothing resolves, so a classic barcode or a non-GS1 database is
  /// unaffected.
  static Future<String> resolveProductSearchTerm(String scanned) async {
    try {
      final scan = await resolve(scanned);
      final barcode = scan.product?['barcode'];
      if (barcode is String && barcode.isNotEmpty) return barcode;
    } catch (_) {
      // Falls through to the raw scan below.
    }
    return scanned;
  }

  // ----------------------------------------------------------------- plumbing

  /// Looks [barcode] up on the server, through the Enterprise barcode
  /// controller when `stock_barcode` is installed and through plain model
  /// searches when it is not. Both return the same per-model payload, so
  /// nothing after this point knows which edition answered.
  ///
  /// [modelName] restricts the search to one model; pass `false` to search
  /// every model. Throws [_LookupFailed] when the server could not be asked:
  /// "nothing found" would let the scan be taken for a new lot.
  static Future<Map<String, List<Map<String, dynamic>>>> _fetchRecords(
    String barcode, {
    required Object? modelName,
    required OdooCompat compat,
    required bool isGs1,
    Map<String, dynamic>? domainsByModel,
  }) async {
    if (barcode.isEmpty) return {};
    final records = compat.hasStockBarcode
        ? await _fetchFromController(
            barcode,
            modelName: modelName,
            domainsByModel: domainsByModel,
          )
        : await _fetchFromModels(
            barcode,
            modelName: modelName,
            compat: compat,
            isGs1: isGs1,
            domainsByModel: domainsByModel,
          );
    return isGs1
        ? narrowToScannedBarcode(records, barcode: barcode, compat: compat)
        : records;
  }

  /// Keeps only the records a digits-only GS1 scan really names.
  ///
  /// In a GS1 database the barcode controller (and the Community lookup that
  /// stands in for it) matches a digits-only scan with `ilike` on its
  /// zero-stripped value, so that a GTIN-14 finds a product stored as EAN-13.
  /// That also matches every record whose barcode merely *contains* those
  /// digits — a location `WH-12-A` for the scan `0000000012`, or a lot `2024`
  /// for the lot `20240117` — and taking the first row of such a result is how
  /// a scan lands on the wrong location or batch.
  ///
  /// Odoo's own client never has that problem: its barcode cache is keyed by
  /// each record's exact barcode, and by that barcode zero-padded to the
  /// length GS1 gives its kind (`lazy_barcode_cache.js`: products and
  /// packagings 14, locations 13, packages 18). This applies the same test to
  /// what the server returned — an exact match, or for those kinds the same
  /// number once padded — so the first row is always a real match. Lots and
  /// package types have no padded form and match exactly only.
  ///
  /// Records the lookup returned only because a match refers to them (the
  /// product of a matched lot or packaging) are kept. A scan that is not
  /// digits-only was matched exactly already and is returned untouched.
  @visibleForTesting
  static Map<String, List<Map<String, dynamic>>> narrowToScannedBarcode(
    Map<String, List<Map<String, dynamic>>> records, {
    required String barcode,
    required OdooCompat compat,
  }) {
    if (!_digitsOnly.hasMatch(barcode)) return records;

    final lookups = _lookupsFor(compat);
    final scanned = BigInt.parse(barcode);

    bool isMatch(String model, Map<String, dynamic> row) {
      final field = lookups[model]!.field;
      // Not in the payload at all: there is nothing to judge it by.
      if (!row.containsKey(field)) return true;
      final stored = row[field];
      // Odoo sends `false` for an empty char field.
      if (stored is! String) return false;
      if (stored == barcode) return true;
      return _gs1Length(model, compat) != null &&
          _digitsOnly.hasMatch(stored) &&
          BigInt.parse(stored) == scanned;
    }

    final narrowed = <String, List<Map<String, dynamic>>>{};
    for (final entry in records.entries) {
      if (!lookups.containsKey(entry.key)) {
        narrowed[entry.key] = entry.value;
      } else if (entry.key != 'product.product') {
        final kept = entry.value.where((row) => isMatch(entry.key, row)).toList();
        if (kept.isNotEmpty) narrowed[entry.key] = kept;
      }
    }

    final products = records['product.product'];
    if (products != null) {
      final carried = {
        for (final model in ['stock.lot', compat.packagingModel])
          for (final row in narrowed[model] ?? const <Map<String, dynamic>>[])
            _relationId(row['product_id']),
      }.whereType<int>().toSet();
      final direct =
          products.where((row) => isMatch('product.product', row)).toList();
      final directIds = {for (final row in direct) _asInt(row['id'])};
      final related = products.where((row) {
        final id = _asInt(row['id']);
        return !directIds.contains(id) && carried.contains(id);
      });
      final kept = [...direct, ...related];
      if (kept.isNotEmpty) narrowed['product.product'] = kept;
    }
    return narrowed;
  }

  /// The length GS1 pads [model]'s barcode to inside a label, or null when the
  /// kind has no padded form.
  static int? _gs1Length(String model, OdooCompat compat) {
    if (model == 'product.product' || model == compat.packagingModel) return 14;
    if (model == 'stock.location') return 13;
    if (model == compat.packageModel) return 18;
    return null;
  }

  /// Runs [call], and once more after [retryDelay] when it failed for want of
  /// a network rather than because the server refused it.
  ///
  /// A phone that dropped a packet for a moment would otherwise report the
  /// barcode as not looked up, and the operator has to scan it again. A
  /// server answer (access error, bad value) would fail the same way twice, so
  /// only connectivity failures are retried.
  static Future<T> _withRetry<T>(Future<T> Function() call) async {
    try {
      return await call();
    } catch (error) {
      if (!_isTransient(error)) rethrow;
      await Future<void>.delayed(retryDelay);
      return call();
    }
  }

  static bool _isTransient(Object error) =>
      error is NoInternetException ||
      error is ServerUnreachableException ||
      error is TimeoutException ||
      error is SocketException;

  /// Enterprise path: one call to `/stock_barcode/get_specific_barcode_data`.
  ///
  /// [modelName] restricts the search on Odoo 16 to 18 and is ignored on 19.
  static Future<Map<String, List<Map<String, dynamic>>>> _fetchFromController(
    String barcode, {
    required Object? modelName,
    Map<String, dynamic>? domainsByModel,
  }) async {
    try {
      final response = await _withRetry(
        () => callRpc(_endpoint, 'call', {
          'barcode': barcode,
          // Required positional on 16/17/18, ignored on 19 and 20.
          'model_name': modelName ?? false,
          'domains_by_model': ?domainsByModel,
        }),
      );
      if (response is! Map) return {};

      final result = <String, List<Map<String, dynamic>>>{};
      response.forEach((key, value) {
        if (value is List) {
          result['$key'] = value
              .whereType<Map>()
              .map((row) => Map<String, dynamic>.from(row))
              .toList();
        }
      });
      return result;
    } catch (_) {
      throw const _LookupFailed();
    }
  }

  /// Community path: the per-model search the Enterprise controller does on
  /// the server, issued instead as ordinary `search_read` calls — in parallel,
  /// so a scan costs one round trip's latency rather than one per model.
  ///
  /// Which field a model is matched on (`_barcode_field`) is defined by
  /// `stock_barcode` itself and does not exist on Community, so the mapping
  /// lives in [_lookupsFor]. `stock.picking` is left out of it: it is matched
  /// by the controller, but no scan flow reads it, so [ResolvedScan.picking]
  /// stays null here.
  ///
  /// The controller's search rules are kept: a GS1 database matches a
  /// digits-only barcode by its leading-zero-stripped value with `ilike`
  /// (GTIN-14 against a stored EAN-13) and returns every match, and releases
  /// before 19 take one match per model otherwise.
  static Future<Map<String, List<Map<String, dynamic>>>> _fetchFromModels(
    String barcode, {
    required Object? modelName,
    required OdooCompat compat,
    required bool isGs1,
    Map<String, dynamic>? domainsByModel,
  }) async {
    final lookups = _lookupsFor(compat);
    final models = modelName is String ? [modelName] : lookups.keys.toList();

    var operator = '=';
    var value = barcode;
    if (isGs1 && _digitsOnly.hasMatch(barcode)) {
      value = BigInt.parse(barcode).toString();
      operator = 'ilike';
    }
    final int? limit = (isGs1 || compat.returnsEveryMatch) ? null : 1;

    final found = await Future.wait(
      models.where(lookups.containsKey).map((model) async {
        final extra = domainsByModel?[model];
        final rows = await _searchRows(
          model: model,
          domain: [
            [lookups[model]!.field, operator, value],
            if (extra is List) ...extra,
          ],
          fields: lookups[model]!.fields,
          limit: limit,
        );
        return MapEntry(model, rows);
      }),
    );

    final result = <String, List<Map<String, dynamic>>>{
      for (final entry in found)
        if (entry.value.isNotEmpty) entry.key: entry.value,
    };

    // The controller returns the product a packaging belongs to alongside it —
    // the resolver reads the product from there, not from the packaging.
    final packagings = result[compat.packagingModel];
    if (packagings != null) {
      final have = {
        for (final row in result['product.product'] ??
            const <Map<String, dynamic>>[])
          _asInt(row['id']),
      };
      final missing = {
        for (final row in packagings) _relationId(row['product_id']),
      }.whereType<int>().where((id) => !have.contains(id)).toList();
      if (missing.isNotEmpty) {
        final products = await _searchRows(
          model: 'product.product',
          domain: [
            ['id', 'in', missing],
          ],
          fields: lookups['product.product']!.fields,
        );
        if (products.isNotEmpty) {
          result['product.product'] = [
            ...?result['product.product'],
            ...products,
          ];
        }
      }
    }
    return result;
  }

  /// `search_read` that hands many2one values back as bare ids, the shape
  /// `read(load=False)` gives on the Enterprise path, so one reader serves both.
  ///
  /// A model the server refuses to search (not installed, no access) has no
  /// match and leaves the others to answer. Without a connection there is no
  /// answer at all: [_LookupFailed].
  static Future<List<Map<String, dynamic>>> _searchRows({
    required String model,
    required List<dynamic> domain,
    required List<String> fields,
    int? limit,
  }) async {
    try {
      final rows = await _withRetry(
        () => callKw({
          'model': model,
          'method': 'search_read',
          'args': [domain],
          'kwargs': {
            'fields': fields,
            'limit': ?limit,
            'context': {'display_default_code': false},
          },
        }),
      );
      if (rows is! List) return const [];
      return [
        for (final row in rows.whereType<Map>())
          {
            for (final entry in row.entries)
              '${entry.key}': _bareRelation(entry.value),
          },
      ];
    } catch (error) {
      if (_isTransient(error)) throw const _LookupFailed();
      return const [];
    }
  }

  /// Models a barcode can name, the field each is matched on, and the fields
  /// the scan flows read from the match. Mirrors `_barcode_field` and
  /// `_get_fields_stock_barcode` of Enterprise `stock_barcode` on each release.
  static Map<String, _BarcodeLookup> _lookupsFor(OdooCompat compat) => {
        'stock.location': const _BarcodeLookup(
          'barcode',
          ['barcode', 'display_name', 'name', 'parent_path', 'usage'],
        ),
        'product.product': _BarcodeLookup('barcode', [
          'barcode',
          'default_code',
          'categ_id',
          'code',
          'display_name',
          'tracking',
          'uom_id',
          compat.usesIsStorable ? 'is_storable' : 'detailed_type',
        ]),
        compat.packagingModel: _BarcodeLookup(
          'barcode',
          compat.packagingCarriesQty
              ? ['barcode', 'product_id', 'qty', 'name']
              : ['barcode', 'product_id', 'uom_id'],
        ),
        'stock.lot': const _BarcodeLookup('name', ['name', 'ref', 'product_id']),
        compat.packageModel: const _BarcodeLookup(
          'name',
          ['name', 'location_id', 'package_type_id'],
        ),
        // Only 19 matches package types from the controller; see
        // [_resolveGs1], which reads them directly on 16 to 18.
        if (compat.major >= 19)
          'stock.package.type':
              const _BarcodeLookup('barcode', ['barcode', 'name']),
      };

  /// `[id, name]` becomes `id`; anything else passes through. A many2many or
  /// one2many is a list of ints, so the pair shape is unique to many2one.
  static Object? _bareRelation(Object? value) =>
      (value is List && value.length == 2 && value[0] is int && value[1] is String)
          ? value[0]
          : value;

  /// Reads one record of [model] whose `barcode` equals [barcode].
  ///
  /// Used for the models the barcode controller does not cover on every
  /// release. Returns null — never throws — when the model is absent or the
  /// search fails.
  static Future<Map<String, dynamic>?> _searchByBarcode({
    required String model,
    required String barcode,
    required List<String> fields,
  }) async {
    if (barcode.isEmpty) return null;
    try {
      final rows = await callKw({
        'model': model,
        'method': 'search_read',
        'args': [
          [
            ['barcode', '=', barcode],
          ],
        ],
        'kwargs': {
          'fields': fields,
          'limit': 1,
        },
      });
      if (rows is List && rows.isNotEmpty) {
        return Map<String, dynamic>.from(rows.first as Map);
      }
    } catch (_) {
      // Only a detail of the match; the scan itself is already resolved.
    }
    return null;
  }

  /// How many product units a packaging barcode stands for.
  ///
  /// Up to Odoo 18 `product.packaging` carries the count in `qty`. Odoo 19
  /// replaced it with `product.uom`, which names a UoM instead, so the count
  /// has to be derived from the ratio between that UoM and the product's.
  static Future<double?> _packagingQuantity({
    required Map<String, dynamic> packaging,
    required Map<String, List<Map<String, dynamic>>> records,
    required OdooCompat compat,
  }) async {
    if (compat.packagingCarriesQty) {
      final qty = _asDouble(packaging['qty']);
      return (qty != null && qty > 0) ? qty : null;
    }

    final packagingUomId = _relationId(packaging['uom_id']);
    final productId = _relationId(packaging['product_id']);
    if (packagingUomId == null || productId == null) return null;

    final product = records['product.product']?.firstWhere(
          (row) => _asInt(row['id']) == productId,
          orElse: () => const {},
        ) ??
        const {};
    final productUomId = _relationId(product['uom_id']);
    if (productUomId == null || productUomId == packagingUomId) return null;

    final factors = await _uomFactors([packagingUomId, productUomId]);
    final from = factors[packagingUomId];
    final to = factors[productUomId];
    if (from == null || to == null) return null;

    final qty = compat.convertUomQty(1, from, to);
    return qty > 0 ? qty : null;
  }

  /// Converts [quantity] from [fromUomId] into the product's own UoM.
  static Future<double> _toProductUom({
    required double quantity,
    required int fromUomId,
    required Map<String, dynamic> product,
    required OdooCompat compat,
  }) async {
    final productUomId = _relationId(product['uom_id']);
    if (productUomId == null || productUomId == fromUomId) return quantity;

    final factors = await _uomFactors([fromUomId, productUomId]);
    final from = factors[fromUomId];
    final to = factors[productUomId];
    if (from == null || to == null) return quantity;

    return compat.convertUomQty(quantity, from, to);
  }

  static Future<Map<int, double>> _uomFactors(List<int> ids) async {
    final unique = ids.toSet().toList();
    if (unique.isEmpty) return {};
    try {
      final rows = await callKw({
        'model': 'uom.uom',
        'method': 'read',
        'args': [
          unique,
          ['factor'],
        ],
        'kwargs': const {},
      });
      if (rows is! List) return {};
      final result = <int, double>{};
      for (final row in rows) {
        if (row is! Map) continue;
        final id = _asInt(row['id']);
        final factor = _asDouble(row['factor']);
        if (id != null && factor != null && factor != 0) result[id] = factor;
      }
      return result;
    } catch (error) {
      // Without the factors a box would count as one piece.
      if (_isTransient(error)) throw const _LookupFailed();
      return {};
    }
  }

  static Map<String, dynamic>? _first(List<Map<String, dynamic>>? rows) =>
      (rows == null || rows.isEmpty) ? null : rows.first;

  /// Whether [row] — a `product.product` record — carries [barcode] as its own
  /// barcode, as opposed to having come back because something else refers to
  /// it. A row without a barcode field gives nothing to tell by and counts as
  /// named, as it always did.
  static bool _namesBarcode(
    Map<String, dynamic> row,
    String barcode, {
    required bool isGs1,
  }) {
    if (!row.containsKey('barcode')) return true;
    final stored = row['barcode'];
    if (stored is! String) return false;
    if (stored == barcode) return true;
    // A GS1 lookup matches a GTIN-14 to a stored EAN-13 (see
    // [narrowToScannedBarcode]); the same number is the same product.
    return isGs1 &&
        _digitsOnly.hasMatch(stored) &&
        _digitsOnly.hasMatch(barcode) &&
        BigInt.parse(stored) == BigInt.parse(barcode);
  }

  static DateTime? _asDate(Object? value) =>
      value is DateTime ? value : null;
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is double) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

double? _asDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

/// Reads a many2one that may arrive as `[id, name]`, as a bare id (Odoo's
/// `read(..., load=False)`, which the barcode controller uses), or as `false`.
int? _relationId(dynamic value) {
  if (value is List && value.isNotEmpty) return _asInt(value.first);
  if (value is bool) return null;
  return _asInt(value);
}

/// Thrown inside [BarcodeScanResolver] when a barcode could not be looked up.
class _LookupFailed implements Exception {
  const _LookupFailed();
}

/// Which field a model's barcode lives in, and which fields to read from the
/// records it matches.
class _BarcodeLookup {
  const _BarcodeLookup(this.field, this.fields);

  final String field;
  final List<String> fields;
}
