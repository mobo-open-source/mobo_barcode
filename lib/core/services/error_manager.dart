import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'connectivity_service.dart';

/// Analyses raw exceptions and returns structured [ErrorInfo] for use in
/// error-state widgets.
///
/// Most providers keep a failed load as `e.toString()` rather than the
/// exception itself, so every check here works on the text as well as on the
/// type. The order is deliberate: the specific Odoo failures (access, session,
/// missing app) are tested before the network ones, because a Python
/// traceback for an `AccessError` is long enough to contain almost any word.
class ErrorManager {
  /// Inspects [error] and returns the most appropriate [ErrorInfo].
  static ErrorInfo analyzeError(Object error) {
    final text = error.toString();
    final lower = text.toLowerCase();

    if (error is NoInternetException ||
        lower.contains('nointernetexception') ||
        lower.contains('network is unreachable') ||
        lower.contains('no internet')) {
      return ErrorInfo(
        type: ErrorType.network,
        title: "You're offline",
        message: 'Check your Wi-Fi or mobile data, then tap Retry.',
        icon: Icons.wifi_off_rounded,
        color: Colors.blue.shade700,
      );
    }

    if (_isAuthError(lower)) {
      return ErrorInfo(
        type: ErrorType.authentication,
        title: 'Session expired',
        message: 'Please sign in again to continue.',
        icon: CupertinoIcons.lock,
        color: Colors.red.shade700,
      );
    }

    if (_isAccessError(lower)) {
      return ErrorInfo(
        type: ErrorType.permission,
        title: 'Access denied',
        message:
            "You don't have permission to view this. Ask your administrator "
            'for access.',
        icon: Icons.block_rounded,
        color: Colors.red.shade700,
      );
    }

    if (_isModuleError(lower)) {
      return _createModuleError(text);
    }

    if (error is TimeoutException || _isTimeout(lower)) {
      return ErrorInfo(
        type: ErrorType.network,
        title: 'Server is taking too long',
        message:
            'The connection is slow or the server is busy. Tap Retry to try '
            'again.',
        icon: Icons.hourglass_empty_rounded,
        color: Colors.orange.shade700,
      );
    }

    if (_isServerFault(lower)) {
      return ErrorInfo(
        type: ErrorType.server,
        title: 'Server error',
        message:
            'The server ran into a problem. Tap Retry — if it keeps '
            'happening, tell your administrator.',
        icon: Icons.error_outline_rounded,
        color: Colors.red.shade700,
      );
    }

    if (error is ServerUnreachableException ||
        error is SocketException ||
        _isUnreachable(lower)) {
      return ErrorInfo(
        type: ErrorType.network,
        title: "Can't reach the server",
        message:
            'Check that the server address is right and the server is up, '
            'then tap Retry.',
        icon: Icons.cloud_off_rounded,
        color: Colors.orange.shade700,
      );
    }

    return ErrorInfo(
      type: ErrorType.general,
      title: 'Something went wrong',
      message: "We couldn't load this. Tap Retry to refresh.",
      icon: Icons.error_outline_rounded,
      color: Colors.red.shade700,
    );
  }

  static bool _isTimeout(String lower) =>
      lower.contains('timeoutexception') ||
      lower.contains('timed out') ||
      lower.contains('timeout');

  static bool _isUnreachable(String lower) =>
      lower.contains('serverunreachableexception') ||
      lower.contains('socketexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('connection refused') ||
      lower.contains('connection reset') ||
      lower.contains('connection closed') ||
      lower.contains('clientexception') ||
      lower.contains('handshakeexception');

  /// The server answered, but with a failure of its own: a 5xx, or a 404 for
  /// something the app expects to exist (a werkzeug `NotFound`). Tested before
  /// [_isUnreachable] because the http package reports a 502 as a
  /// `ClientException`, which would otherwise read as "can't connect".
  static bool _isServerFault(String lower) =>
      lower.contains('internal server error') ||
      lower.contains('bad gateway') ||
      lower.contains('service unavailable') ||
      lower.contains('gateway timeout') ||
      lower.contains('werkzeug.exceptions.notfound') ||
      lower.contains('404 not found') ||
      RegExp(r'(status( ?code)?|http)\D{0,3}5\d\d').hasMatch(lower);

  /// A `KeyError` on a model name, or Odoo's own "model not found" wording —
  /// the two ways a server missing an app answers a call for its models.
  ///
  /// Kept to explicit phrases: a bare "model" + "does not exist" would also
  /// match `MissingError: Record does not exist`, whose traceback runs through
  /// `odoo/models.py`.
  static bool _isModuleError(String lower) =>
      RegExp(r"keyerror: '[a-z0-9_.]+'").hasMatch(lower) ||
      RegExp(r'''(model|object) ['"]?[a-z0-9_.]+['"]? (does not|doesn't) exist''')
          .hasMatch(lower) ||
      (lower.contains('data model') && lower.contains('not available')) ||
      lower.contains('model not found') ||
      lower.contains('unknown model') ||
      lower.contains('missing module') ||
      lower.contains('required app') ||
      lower.contains('required module') ||
      (lower.contains('module') && lower.contains('not installed')) ||
      (lower.contains('app') && lower.contains('not installed'));

  static bool _isAuthError(String lower) =>
      lower.contains('session expired') ||
      lower.contains('sessionexpired') ||
      lower.contains('unauthorized') ||
      lower.contains('authentication') ||
      (lower.contains('session') && lower.contains('invalid')) ||
      (lower.contains('uid') && lower.contains('context'));

  static bool _isAccessError(String lower) =>
      lower.contains('access denied') ||
      lower.contains('accesserror') ||
      lower.contains('not allowed to access') ||
      (lower.contains('permission') && lower.contains('denied'));

  static ErrorInfo _createModuleError(String errorString) {
    String? modelName;
    String? moduleName;

    final keyErrorMatch =
        RegExp(r"KeyError: '([a-zA-Z0-9_.]+)'").firstMatch(errorString);
    if (keyErrorMatch != null) {
      modelName = keyErrorMatch.group(1);
    }

    if (modelName == null) {
      final modelMatch =
          RegExp(r'"([a-zA-Z0-9_.]+)" data model').firstMatch(errorString);
      if (modelMatch != null) {
        modelName = modelMatch.group(1);
      }
    }

    if (modelName == null) {
      final stockMatch =
          RegExp(r'(stock\.[a-zA-Z0-9_.]+)').firstMatch(errorString);
      if (stockMatch != null) {
        modelName = stockMatch.group(1);
      }
    }

    if (modelName == null) {
      final productMatch =
          RegExp(r'(product\.[a-zA-Z0-9_.]+)').firstMatch(errorString);
      if (productMatch != null) {
        modelName = productMatch.group(1);
      }
    }

    if (modelName != null) {
      moduleName = _getModuleNameFromModel(modelName);
    } else {
      final lowerError = errorString.toLowerCase();
      if (lowerError.contains('stock') ||
          lowerError.contains('inventory') ||
          lowerError.contains('warehouse')) {
        moduleName = 'Inventory';
        modelName = 'stock';
      } else if (lowerError.contains('product')) {
        moduleName = 'Product';
        modelName = 'product';
      }
    }

    final knownModule = moduleName != null && moduleName != 'Unknown Module';

    return ErrorInfo(
      type: ErrorType.moduleNotInstalled,
      title: 'App not installed',
      message: knownModule
          ? 'This needs the "$moduleName" app, which isn\'t installed on '
              'your Odoo server. Ask your administrator to install it.'
          : 'This needs an app that isn\'t installed on your Odoo server. '
              'Ask your administrator to install it.',
      icon: Icons.extension_off_rounded,
      color: Colors.orange.shade700,
      moduleName: moduleName ?? 'Required Module',
      modelName: modelName,
    );
  }

  static String _getModuleNameFromModel(String model) {
    final lowerModel = model.toLowerCase();
    if (lowerModel.startsWith('stock.') || lowerModel == 'stock') {
      return 'Inventory';
    }
    if (lowerModel.startsWith('product.') || lowerModel == 'product') {
      return 'Product';
    }
    if (lowerModel.startsWith('mrp.')) return 'Manufacturing';
    if (lowerModel.startsWith('sale.')) return 'Sales';
    if (lowerModel.startsWith('purchase.')) return 'Purchase';
    if (lowerModel.startsWith('account.')) return 'Accounting';
    if (lowerModel.startsWith('hr.')) return 'HR';
    if (lowerModel == 'res.partner') return 'Contacts';
    return 'Unknown Module';
  }
}

/// Structured error information returned by [ErrorManager.analyzeError].
class ErrorInfo {
  /// Categorised error type.
  final ErrorType type;

  /// Short title for display in error widgets.
  final String title;

  /// One-or-two-sentence, user-facing explanation and next step.
  final String message;

  /// Icon representing the error category.
  final IconData icon;

  /// Colour associated with the error category.
  final Color color;

  /// Odoo module name, populated for [ErrorType.moduleNotInstalled] errors.
  final String? moduleName;

  /// Odoo model name, populated for [ErrorType.moduleNotInstalled] errors.
  final String? modelName;

  const ErrorInfo({
    required this.type,
    required this.title,
    required this.message,
    required this.icon,
    required this.color,
    this.moduleName,
    this.modelName,
  });
}

/// Categorises the nature of an application error.
enum ErrorType {
  moduleNotInstalled,
  network,
  server,
  authentication,
  permission,
  noData,
  general,
}
