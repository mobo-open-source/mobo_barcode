/// A small in-memory Odoo for running the app's scan code without a server.
///
/// It answers the RPCs the scan logic makes — `search_read`, `search`,
/// `search_count`, `read`, `write`, `create`, `fields_get`, `has_group` — over
/// plain tables. Many2one fields are stored as bare ids and come back as
/// `[id, name]`, as Odoo sends them; a domain leaf may reach through a many2one
/// with a dotted path (`picking_id.batch_id`).
class FakeOdoo {
  FakeOdoo({
    required this.tables,
    this.relations = const {},
    this.hasGroups = const {},
    this.methods = const {},
  });

  /// `model -> rows`.
  final Map<String, List<Map<String, dynamic>>> tables;

  /// `model.field -> comodel` for every many2one the code touches.
  final Map<String, String> relations;

  /// Groups the user is in, by xml id; any other answers false.
  final Set<String> hasGroups;

  /// Server methods the tables cannot answer on their own — `model.method` to
  /// what it does with the call's `args` and `kwargs`, e.g. an `action_confirm`
  /// that creates the reservation lines.
  final Map<String, dynamic Function(List args, Map<String, dynamic> kwargs)>
  methods;

  /// Every call received, in order.
  final List<Map<String, dynamic>> calls = [];

  int _nextId = 1000;

  Future<dynamic> call(Map<String, dynamic> payload) async {
    calls.add(payload);
    final model = payload['model'] as String;
    final method = payload['method'] as String;
    final args = (payload['args'] as List?) ?? const [];
    final kwargs = (payload['kwargs'] as Map?)?.cast<String, dynamic>() ?? {};

    switch (method) {
      case 'search_read':
        final rows = _search(
          model,
          args.isEmpty ? [] : args[0] as List,
          kwargs,
        );
        return [for (final row in rows) _format(model, row, kwargs['fields'])];
      case 'search':
        return [
          for (final row in _search(model, args[0] as List, kwargs)) row['id'],
        ];
      case 'search_count':
        return _search(model, args[0] as List, {}).length;
      case 'read':
        final ids = (args[0] as List).cast<int>();
        final fields = args.length > 1 ? args[1] : kwargs['fields'];
        return [
          for (final row in _rows(model))
            if (ids.contains(row['id'])) _format(model, row, fields),
        ];
      case 'write':
        final ids = (args[0] as List).cast<int>();
        final values = (args[1] as Map).cast<String, dynamic>();
        for (final row in _rows(model)) {
          if (!ids.contains(row['id'])) continue;
          values.forEach((field, value) {
            row[field] = _applyCommands(row[field], value);
          });
        }
        return true;
      case 'create':
        // Several values at once, as `create([vals, vals])` does: the ids come
        // back as a list. One value, as a map or in a list, answers its id.
        if (args[0] is List && (args[0] as List).length > 1) {
          return [
            for (final values in (args[0] as List).cast<Map>())
              _create(model, values.cast<String, dynamic>()),
          ];
        }
        return _create(
          model,
          ((args[0] is List ? (args[0] as List).first : args[0]) as Map)
              .cast<String, dynamic>(),
        );
      case 'fields_get':
        final sample = _rows(model).isEmpty
            ? <String, dynamic>{}
            : _rows(model).first;
        return {
          for (final key in sample.keys) key: {'type': 'char'},
        };
      case 'has_group':
        return hasGroups.contains(args.last);
    }
    final custom = methods['$model.$method'];
    if (custom != null) return custom(args, kwargs);
    throw UnsupportedError('FakeOdoo: $model.$method');
  }

  int _create(String model, Map<String, dynamic> values) {
    final row = {'id': _nextId++, ...values};
    _rows(model).add(row);
    return row['id'] as int;
  }

  /// A many2many write: `[[6, 0, ids]]` replaces, `[[4, id]]` adds one. Any
  /// other value is stored as given.
  Object? _applyCommands(Object? current, Object? value) {
    if (value is! List ||
        value.isEmpty ||
        value.any((c) => c is! List || c.isEmpty || (c[0] != 6 && c[0] != 4))) {
      return value;
    }
    var ids = current is List ? [...current] : <dynamic>[];
    for (final command in value.cast<List>()) {
      if (command[0] == 6) ids = [...(command[2] as List)];
      if (command[0] == 4) ids = [...ids, command[1]];
    }
    return ids;
  }

  List<Map<String, dynamic>> _rows(String model) =>
      tables.putIfAbsent(model, () => []);

  List<Map<String, dynamic>> _search(
    String model,
    List domain,
    Map<String, dynamic> kwargs,
  ) {
    var rows = [
      for (final row in _rows(model))
        if (_matches(model, row, domain)) row,
    ];
    final order = kwargs['order'] as String?;
    if (order != null && order.startsWith('id')) {
      rows = [...rows]
        ..sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
    }
    final limit = kwargs['limit'] as int?;
    return limit == null ? rows : rows.take(limit).toList();
  }

  /// Prefix-notation domain: `'|'`, `'&'`, `'!'` and `[field, op, value]`.
  bool _matches(String model, Map<String, dynamic> row, List domain) {
    var index = 0;
    bool term() {
      final item = domain[index++];
      if (item == '|') {
        final left = term();
        final right = term();
        return left || right;
      }
      if (item == '&') {
        final left = term();
        final right = term();
        return left && right;
      }
      if (item == '!') return !term();
      return _leaf(model, row, item as List);
    }

    var result = true;
    while (index < domain.length) {
      result = term() && result;
    }
    return result;
  }

  bool _leaf(String model, Map<String, dynamic> row, List leaf) {
    final path = (leaf[0] as String).split('.');
    Object? value = row;
    var current = model;
    for (var i = 0; i < path.length; i++) {
      final field = path[i];
      final holder = value is Map ? value : null;
      value = holder?[field];
      if (i < path.length - 1) {
        final comodel = relations['$current.$field'];
        if (comodel == null || value is! int) {
          value = null;
          break;
        }
        value = _rows(comodel).firstWhere(
          (r) => r['id'] == value,
          orElse: () => <String, dynamic>{},
        );
        current = comodel;
      }
    }

    final wanted = leaf[2];
    switch (leaf[1]) {
      case '=':
        // An empty one2many is `False` to a domain.
        final empty =
            value == null || value == false || (value is List && value.isEmpty);
        return empty && wanted == false ? true : value == wanted;
      case '!=':
        return value != wanted;
      case 'in':
        return (wanted as List).contains(value);
      case 'not in':
        return !(wanted as List).contains(value);
      case 'ilike':
        return value is String &&
            value.toLowerCase().contains('$wanted'.toLowerCase());
      case '>':
        return value is num && value > (wanted as num);
      case '>=':
        return value is num && value >= (wanted as num);
      case '<=':
        return value is num && value <= (wanted as num);
    }
    throw UnsupportedError('FakeOdoo: operator ${leaf[1]}');
  }

  Map<String, dynamic> _format(
    String model,
    Map<String, dynamic> row,
    Object? fields,
  ) {
    final wanted = fields is List ? fields.cast<String>() : row.keys.toList();
    final out = <String, dynamic>{'id': row['id']};
    for (final field in wanted) {
      if (!row.containsKey(field)) continue;
      final comodel = relations['$model.$field'];
      final value = row[field];
      if (comodel != null && value is int) {
        final target = _rows(comodel).firstWhere(
          (r) => r['id'] == value,
          orElse: () => <String, dynamic>{},
        );
        out[field] = [
          value,
          target['display_name'] ?? target['name'] ?? '$value',
        ];
      } else {
        out[field] = value;
      }
    }
    return out;
  }
}
