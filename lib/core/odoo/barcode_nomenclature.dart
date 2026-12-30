import 'package:flutter/foundation.dart';

import '../services/odoo_session_manager.dart';

/// One `barcode.rule` row, as the Odoo web client reads it.
///
/// Field names are identical on Odoo 16 / 17 / 18 / 19 — only
/// [gs1ContentType], [gs1DecimalUsage] and [associatedUomId] depend on the
/// optional `barcodes_gs1_nomenclature` module being installed, and those are
/// left null when it is not.
class BarcodeRule {
  final int id;
  final String name;
  final int sequence;

  /// `alias`, `product`, `weight`, `quantity`, `lot`, `package`, `location`,
  /// `location_dest`, `use_date`, `expiration_date`, `pack_date`,
  /// `package_type`, … The set is extended by installed modules, so this is
  /// deliberately a plain string rather than an enum.
  final String type;

  /// `any`, `ean13`, `ean8`, `upca` or `gs1-128`.
  final String encoding;

  final String pattern;
  final String alias;

  /// `date`, `measure`, `identifier` or `alpha`; null outside GS1.
  final String? gs1ContentType;

  /// When true, the last digit of the Application Identifier says where the
  /// decimal point goes.
  final bool gs1DecimalUsage;

  /// UoM the rule's measure is expressed in, when it declares one.
  final int? associatedUomId;

  const BarcodeRule({
    required this.id,
    required this.name,
    required this.sequence,
    required this.type,
    required this.encoding,
    required this.pattern,
    required this.alias,
    this.gs1ContentType,
    this.gs1DecimalUsage = false,
    this.associatedUomId,
  });

  factory BarcodeRule.fromJson(Map<String, dynamic> json) {
    return BarcodeRule(
      id: _asInt(json['id']) ?? 0,
      name: _asString(json['name']) ?? '',
      sequence: _asInt(json['sequence']) ?? 0,
      type: _asString(json['type']) ?? 'product',
      encoding: _asString(json['encoding']) ?? 'any',
      pattern: _asString(json['pattern']) ?? '.*',
      alias: _asString(json['alias']) ?? '0',
      gs1ContentType: _asString(json['gs1_content_type']),
      gs1DecimalUsage: json['gs1_decimal_usage'] == true,
      associatedUomId: _asRelationId(json['associated_uom_id']),
    );
  }

  @override
  String toString() => 'BarcodeRule($name, $type, $encoding, $pattern)';
}

/// The `barcode.nomenclature` the active company uses, with its rules already
/// sorted by `sequence` the way the web client sorts them.
class BarcodeNomenclature {
  final int id;
  final String name;

  /// `none`, `ean2upc`, `upc2ean` or `always`.
  final String upcEanConv;

  /// True when this nomenclature follows the GS1 specification, in which case
  /// a single scan decomposes into several elements instead of one.
  final bool isGs1;

  /// Regex whose matches stand in for the FNC1 group separator. Null when the
  /// GS1 module is not installed.
  final String? gs1SeparatorFnc1;

  final List<BarcodeRule> rules;

  const BarcodeNomenclature({
    required this.id,
    required this.name,
    required this.upcEanConv,
    required this.isGs1,
    required this.gs1SeparatorFnc1,
    required this.rules,
  });

  @override
  String toString() =>
      'BarcodeNomenclature($name, gs1: $isGs1, rules: ${rules.length})';
}

/// Loads the active company's barcode nomenclature.
///
/// The nomenclature is a per-company configuration record that changes only
/// when an administrator edits it, so a successful read is cached for the
/// lifetime of the (server, database, user, company) tuple. Switching company or
/// account produces a different key and therefore a fresh read — the same rule
/// the version lookup follows, and for the same reason: a process-wide cache
/// would hand the new company the previous company's rules.
///
/// A *failed* read is not cached. It used to be, as "no nomenclature", for the
/// rest of the session: one dropped request while the first scan was loading
/// the rules left the app believing the company had no GS1 nomenclature, so
/// every GS1 label after it was looked up as a literal string, matched nothing,
/// and was reported as an invalid barcode until the app was restarted. A
/// company that really has none is remembered, but only briefly.
class BarcodeNomenclatureService {
  BarcodeNomenclatureService._();

  /// How long "this company has no nomenclature" is believed.
  static const Duration _absentTtl = Duration(seconds: 30);

  static final Map<String, BarcodeNomenclature> _cache = {};
  static final Map<String, DateTime> _absent = {};
  static final Map<String, Future<BarcodeNomenclature?>> _inFlight = {};

  /// Sends every RPC below; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// The company whose nomenclature is wanted; replaced in tests.
  @visibleForTesting
  static Future<int?> Function() activeCompanyId = _sessionCompanyId;

  /// Drops every cached nomenclature. Call after a login, logout or company
  /// change if the identity key alone would not have changed.
  static void invalidate() {
    _cache.clear();
    _absent.clear();
    _inFlight.clear();
  }

  /// The nomenclature configured on the active company, or null when the
  /// `barcodes` module is absent, no nomenclature is set, or it cannot be read.
  ///
  /// Never throws: a barcode still scans without a nomenclature, it is just
  /// matched literally, so a failure here must not break scanning.
  static Future<BarcodeNomenclature?> current() async {
    final key = await _identity();

    final cached = _cache[key];
    if (cached != null) return cached;

    final absentSince = _absent[key];
    if (absentSince != null &&
        DateTime.now().difference(absentSince) < _absentTtl) {
      return null;
    }

    final inFlight = _inFlight[key];
    if (inFlight != null) return inFlight;

    final future = _load().then<BarcodeNomenclature?>((value) {
      if (value != null) {
        _cache[key] = value;
        _absent.remove(key);
      } else {
        _absent[key] = DateTime.now();
      }
      return value;
    }).catchError((Object error) {
      // Not remembered: the next scan asks again.
      return null;
    }).whenComplete(() {
      // A block, not `=> remove(key)`: `remove` returns this very future, and
      // `whenComplete` waits on whatever its callback returns.
      _inFlight.remove(key);
    });

    _inFlight[key] = future;
    return future;
  }

  static Future<String> _identity() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      final companyId = session?.companyId ??
          await OdooSessionManager.getSelectedCompanyId();
      return '${session?.serverUrl}|${session?.database}'
          '|${session?.odooSession.userId}|$companyId';
    } catch (_) {
      return 'unknown';
    }
  }

  static Future<BarcodeNomenclature?> _load() async {
    final nomenclatureId = await _activeNomenclatureId();
    if (nomenclatureId == null) return null;

    final available = await _availableFields();
    final nomenclatureFields = <String>[
      'name',
      'upc_ean_conv',
      if (available.nomenclature.contains('is_gs1_nomenclature'))
        'is_gs1_nomenclature',
      if (available.nomenclature.contains('gs1_separator_fnc1'))
        'gs1_separator_fnc1',
    ];

    final read = await callKw({
      'model': 'barcode.nomenclature',
      'method': 'read',
      'args': [
        [nomenclatureId],
        nomenclatureFields,
      ],
      'kwargs': const {},
    });

    if (read is! List || read.isEmpty) return null;
    final head = Map<String, dynamic>.from(read.first as Map);

    final ruleFields = <String>[
      'name',
      'sequence',
      'type',
      'encoding',
      'pattern',
      'alias',
      if (available.rule.contains('gs1_content_type')) 'gs1_content_type',
      if (available.rule.contains('gs1_decimal_usage')) 'gs1_decimal_usage',
      if (available.rule.contains('associated_uom_id')) 'associated_uom_id',
    ];

    final rulesRaw = await callKw({
      'model': 'barcode.rule',
      'method': 'search_read',
      'args': [
        [
          ['barcode_nomenclature_id', '=', nomenclatureId],
        ],
      ],
      'kwargs': {
        'fields': ruleFields,
        'order': 'sequence asc, id asc',
      },
    });

    final rules = <BarcodeRule>[];
    if (rulesRaw is List) {
      for (final row in rulesRaw) {
        if (row is Map) {
          rules.add(BarcodeRule.fromJson(Map<String, dynamic>.from(row)));
        }
      }
    }
    // `order` already sorts server-side, but the web client sorts again on the
    // client and rule matching is order-sensitive, so do not rely on it.
    rules.sort((a, b) => a.sequence.compareTo(b.sequence));

    return BarcodeNomenclature(
      id: nomenclatureId,
      name: _asString(head['name']) ?? '',
      upcEanConv: _asString(head['upc_ean_conv']) ?? 'always',
      isGs1: head['is_gs1_nomenclature'] == true,
      gs1SeparatorFnc1: _asString(head['gs1_separator_fnc1']),
      rules: rules,
    );
  }

  static Future<int?> _sessionCompanyId() async {
    final session = await OdooSessionManager.getCurrentSession();
    return session?.companyId ?? await OdooSessionManager.getSelectedCompanyId();
  }

  /// The `nomenclature_id` of the active company, or null when unset.
  static Future<int?> _activeNomenclatureId() async {
    final companyId = await activeCompanyId();
    if (companyId == null) return null;

    final read = await callKw({
      'model': 'res.company',
      'method': 'read',
      'args': [
        [companyId],
        ['nomenclature_id'],
      ],
      'kwargs': const {},
    });

    if (read is! List || read.isEmpty) return null;
    return _asRelationId((read.first as Map)['nomenclature_id']);
  }

  /// Which optional fields this server actually exposes.
  ///
  /// `barcodes_gs1_nomenclature` is a separate module: asking for its fields on
  /// a database without it raises, so the field list is built from what the
  /// server reports rather than from the version number. `fields_get` itself
  /// needs no access rights and works whether or not that module is installed,
  /// so when it fails the server was not reached — and that is a failure to
  /// load, not "only the base fields exist": reading the rules without
  /// `gs1_content_type` makes every GS1 rule an alphanumeric one, and reading
  /// the nomenclature without `is_gs1_nomenclature` makes it a classic one.
  static Future<_AvailableFields> _availableFields() async {
    Future<Set<String>> fieldsOf(String model) async {
      final result = await callKw({
        'model': model,
        'method': 'fields_get',
        'args': [
          <String>[],
          ['type'],
        ],
        'kwargs': const {},
      });
      if (result is! Map) {
        throw StateError('fields_get on $model answered with no fields');
      }
      return result.keys.map((k) => '$k').toSet();
    }

    final results = await Future.wait([
      fieldsOf('barcode.nomenclature'),
      fieldsOf('barcode.rule'),
    ]);
    return _AvailableFields(results[0], results[1]);
  }
}

/// The nomenclature and rule fields the connected Odoo version has.
class _AvailableFields {
  final Set<String> nomenclature;
  final Set<String> rule;
  const _AvailableFields(this.nomenclature, this.rule);
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is double) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

String? _asString(dynamic value) {
  if (value is String && value.isNotEmpty) return value;
  return null;
}

/// Reads a many2one that may arrive as `[id, name]`, as a bare id (Odoo's
/// `read(..., load=False)`), or as `false`.
int? _asRelationId(dynamic value) {
  if (value is List && value.isNotEmpty) return _asInt(value.first);
  if (value is bool) return null;
  return _asInt(value);
}
