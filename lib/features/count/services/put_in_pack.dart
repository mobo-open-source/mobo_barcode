import 'package:flutter/foundation.dart';

import '../../../core/odoo/odoo_compat.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/exceptions/readable_error.dart';

/// What a Put in Pack came to.
class PutInPackResult {
  /// Whether something was put in a pack.
  final bool packed;

  /// What to tell the operator.
  final String message;

  const PutInPackResult({required this.packed, required this.message});

  @override
  String toString() => 'PutInPackResult(packed: $packed, $message)';
}

/// Puts the processed lines of a transfer or batch in a pack, the way Odoo's
/// own barcode client does on 16 through 20.
///
/// The client's `_putInPack` saves the lines and calls `action_put_in_pack` on
/// the transfer — on the batch for a batch — with `barcode_view` in the context
/// (and `avoid_putaway_rules` from 19). What comes back decides what happens
/// next:
///
///  * the package, or its ids: the lines are packed;
///  * `None`/`false`: there was nothing to pack (20 answers that way, where 16
///    to 19 raise "There is nothing eligible to put in a pack");
///  * an action: either a wizard that still has to be answered, or the package
///    label to print, which only follows a pack that was made.
///
/// The wizards are the destination chooser (`stock.package.destination`, every
/// release, when the lines are going to different locations), the delivery
/// package chooser (`choose.delivery.package`, 16 to 18, for a transfer with a
/// carrier) and the Put in Pack dialog (`stock.put.in.pack`, 19 and 20, when the
/// operation type asks for a package type). Odoo's client shows each as a
/// dialog. Here they are answered as they stand — the destination the lines
/// already have, the package type the product's own packaging names, no
/// weight — which is what pressing their confirm button without touching
/// anything does.
class PutInPack {
  PutInPack._();

  /// Sends every RPC; replaced in tests.
  @visibleForTesting
  static Future<dynamic> Function(Map<String, dynamic> payload) callKw =
      OdooSessionManager.callKwWithCompany;

  /// A wizard can raise another (a destination, then a package type); this is
  /// as long as that chain is followed.
  static const int _maxSteps = 4;

  /// The wizard models that can be answered as they stand, and the method that
  /// confirms each.
  static const Map<String, String> _wizards = {
    'stock.package.destination': 'action_done',
    'choose.delivery.package': 'action_put_in_pack',
    'stock.put.in.pack': 'action_put_in_pack',
  };

  /// Puts the processed lines of transfer (or batch, when [isBatch]) [id] in a
  /// pack. Never throws: a refusal from the server comes back as a result with
  /// its message.
  ///
  /// With a [packageName] the new package is called that — what scanning a
  /// package barcode that matches no package does. From 19 the name is an
  /// argument of `action_put_in_pack`; before, the client passes it as the
  /// `default_name` of the context, which the package is created with.
  static Future<PutInPackResult> run({
    required int id,
    required bool isBatch,
    required OdooCompat compat,
    String? packageName,
  }) async {
    try {
      final named = packageName != null && packageName.isNotEmpty;
      final context = <String, dynamic>{
        'barcode_view': true,
        // Sent by the client from 19; ignored before.
        if (compat.major >= 19) 'avoid_putaway_rules': true,
        if (named && compat.major < 19) 'default_name': packageName,
      };

      dynamic result = await callKw({
        'model': isBatch ? 'stock.picking.batch' : 'stock.picking',
        'method': 'action_put_in_pack',
        'args': [
          [id],
        ],
        'kwargs': {
          if (named && compat.major >= 19) 'package_name': packageName,
          'context': context,
        },
      });

      for (var step = 0; step < _maxSteps; step++) {
        // A wizard that was answered has nothing more to say.
        if (result == null || result == false || result == true) {
          return step == 0
              ? const PutInPackResult(
                  packed: false,
                  message:
                      'Nothing to put in a pack. Scan the products first, '
                      'or they are already in a pack.',
                )
              : await _packed(compat, null);
        }

        if (result is List || result is int) {
          final ids = result is List ? result : [result];
          return _packed(compat, ids.isEmpty ? null : ids.first);
        }

        if (result is Map) {
          final type = result['type'];
          if (type != 'ir.actions.act_window') {
            // The package label to print, or the like — it follows a pack that
            // was made.
            return _packed(compat, null);
          }
          final model = result['res_model'];
          if (model is! String || !_wizards.containsKey(model)) {
            final name = result['name'];
            return PutInPackResult(
              packed: false,
              message:
                  'Put in pack needs an answer this app cannot give '
                  '(${name is String && name.isNotEmpty ? name : model}). '
                  'Finish it in Odoo.',
            );
          }
          result = await _answer(result, model);
          continue;
        }

        break;
      }

      return const PutInPackResult(
        packed: false,
        message: 'Put in pack could not be completed.',
      );
    } catch (error) {
      return PutInPackResult(packed: false, message: _messageOf(error));
    }
  }

  /// Confirms the wizard [action] opens, as it stands, and returns what that
  /// answers.
  static Future<dynamic> _answer(Map action, String model) async {
    final context = <String, dynamic>{
      if (action['context'] is Map)
        for (final entry in (action['context'] as Map).entries)
          '${entry.key}': entry.value,
    };

    var wizardId = action['res_id'];
    if (wizardId is! int) {
      // The wizard is not made yet: its fields start from the `default_*` keys
      // of the action's context, as they do when the dialog opens.
      final created = await callKw({
        'model': model,
        'method': 'create',
        'args': [<String, dynamic>{}],
        'kwargs': {'context': context},
      });
      wizardId = created is List ? created.first : created;
    }

    return callKw({
      'model': model,
      'method': _wizards[model],
      'args': [
        [wizardId],
      ],
      'kwargs': {'context': context},
    });
  }

  /// The success answer, naming the package when it can be read.
  static Future<PutInPackResult> _packed(
    OdooCompat compat,
    Object? packageId,
  ) async {
    String? name;
    if (packageId is int) {
      try {
        final rows = await callKw({
          'model': compat.packageModel,
          'method': 'read',
          'args': [
            [packageId],
            ['name'],
          ],
          'kwargs': const {},
        });
        if (rows is List && rows.isNotEmpty && rows.first is Map) {
          final value = (rows.first as Map)['name'];
          if (value is String && value.isNotEmpty) name = value;
        }
      } catch (_) {
        // The package is made; only its name is missing.
      }
    }
    return PutInPackResult(
      packed: true,
      message: name == null ? 'Put in pack' : 'Put in pack $name',
    );
  }

  /// The server's own sentence for a refusal — "There is nothing eligible to
  /// put in a pack…" — not the exception's wrapper around it.
  static String _messageOf(Object error) => readableOdooError(
    error,
    generic: "Couldn't put these items in a package. Please try again.",
  );
}
