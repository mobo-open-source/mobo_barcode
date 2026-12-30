import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;
import 'package:odoo_rpc/odoo_rpc.dart';

import '../odoo/database_expiry.dart';
import '../services/connectivity_service.dart';
import 'app_exceptions.dart';

/// What the operator is told when a request fails for a reason every screen can
/// meet. Screens with something more specific to say pass their own wording to
/// [readableOdooError].
abstract final class ReadableErrorMessages {
  static const offline =
      "Couldn't reach the server. Check your connection and try again.";

  static const sessionExpired = 'Your session has expired. Please sign in again.';

  /// Two people writing the same record at once: Odoo's database refuses the
  /// second write rather than mixing the two.
  static const busy =
      'Someone else is changing this at the same time. Wait a moment and try '
      'again.';

  static const noPermission =
      "You don't have permission to do this. Ask your administrator to give "
      'you access to Inventory.';

  static const notFound =
      'This record could not be found. It may have been deleted.';

  /// The server answered with something that is not Odoo's data — a web page
  /// (a proxy's 502, a login redirect, a wrong address), which the JSON reader
  /// then chokes on: `FormatException: Unexpected character … <!DOCTYPE html>`.
  static const badResponse =
      "The server didn't send back a valid answer. Check the server address "
      'and try again.';

  static const generic = 'Something went wrong. Please try again.';
}

/// A short sentence for the operator about why a request failed.
///
/// Odoo refuses a request with an exception whose text is written for people —
/// "You cannot validate a transfer if no quantities are reserved nor done." —
/// but it arrives wrapped in the whole error map, traceback included:
/// `OdooException: {code: 200, message: Odoo Server Error, data: {name:
/// odoo.exceptions.UserError, …}}`. That sentence is pulled out and shown on its
/// own; the rest is never shown.
///
/// * a lost connection, or an expired session, is said as such;
/// * a web page (or any other non-JSON text) where Odoo's answer should be —
///   the `FormatException: … <!DOCTYPE html>` a proxy error page produces — is
///   [ReadableErrorMessages.badResponse];
/// * an access refusal, a record that is gone, and a concurrent update are said
///   in the same plain way whatever Odoo's wording — [noPermission] and
///   [notFound] let the screen name what it was doing;
/// * a refusal Odoo wrote for people ([_peopleExceptions]), or a message the app
///   itself raised, is passed on, tidied;
/// * anything else — a traceback, a `ValueError`, a bare "Odoo Server Error" —
///   is [generic]: it names nothing the operator could act on.
String readableOdooError(
  Object error, {
  String generic = ReadableErrorMessages.generic,
  String noPermission = ReadableErrorMessages.noPermission,
  String notFound = ReadableErrorMessages.notFound,
}) {
  if (error is NoInternetException ||
      error is ServerUnreachableException ||
      error is SocketException ||
      error is TimeoutException ||
      error is HandshakeException ||
      error is TlsException ||
      error is HttpException ||
      error is ClientException) {
    return ReadableErrorMessages.offline;
  }

  if (error is OdooSessionExpiredException) {
    return ReadableErrorMessages.sessionExpired;
  }

  // Exceptions the app wrote for people: their message is the sentence.
  if (error is DatabaseExpiredException) return DatabaseExpiredException.message;
  if (error is AppException && error.message.trim().isNotEmpty) {
    return _tidy(error.message);
  }

  if (_isNotAnAnswer(error)) return ReadableErrorMessages.badResponse;

  final text = odooErrorSentence(error);
  final lower = text.toLowerCase();

  if (lower.contains('not allowed to') ||
      lower.contains('accesserror') ||
      lower.contains('access denied') ||
      lower.contains('access rights')) {
    return noPermission;
  }

  if (lower.contains('does not exist or has been deleted') ||
      lower.contains('missingerror')) {
    return notFound;
  }

  if (lower.contains('concurrent update') ||
      lower.contains('could not serialize') ||
      lower.contains('concurrencyerror')) {
    return ReadableErrorMessages.busy;
  }

  // "Odoo Server Error" on its own is what Odoo calls a failure it has nothing
  // to say about — not a sentence for the operator.
  final technical = text.isEmpty ||
      text.length > 600 ||
      lower.contains('server error') ||
      lower.contains('traceback') ||
      lower.contains('file "') ||
      lower.contains('{') ||
      lower.contains("type '") ||
      lower.contains('is not a subtype') ||
      lower.contains('null check operator') ||
      lower.contains('nosuchmethoderror') ||
      lower.contains('instance of ') ||
      // A Dart class name — `PlatformException(…)`, `FileSystemException: …` —
      // is the app's wiring, not something to tell the operator.
      _dartTypeName.hasMatch(text) ||
      !_isForPeople(error);
  return technical ? generic : _tidy(text);
}

final _dartTypeName = RegExp(r'\b[A-Z]\w*(Exception|Error)\b');

/// Whether [error] is a reply that was never Odoo's data: an HTML page where
/// JSON should be, or JSON that stops or starts wrong. The error arrives as a
/// `FormatException` — or, when a provider kept only its text, as the text of one.
bool _isNotAnAnswer(Object error) {
  final lower =
      (error is OdooException ? error.message : error.toString()).toLowerCase();
  if (lower.contains('<!doctype') || lower.contains('<html')) return true;
  // A FormatException the app itself hit — parsing a number, a date — is not
  // the server's doing; it is left to be said in general words.
  return (error is FormatException ||
          lower.trimLeft().startsWith('formatexception')) &&
      lower.contains('unexpected');
}

/// The exceptions Odoo raises to tell a person what to do differently. Any other
/// class — `ValueError`, `KeyError`, a database error — is a fault, and its text
/// means nothing to the operator.
const _peopleExceptions = {
  'UserError',
  'ValidationError',
  'AccessError',
  'MissingError',
  'RedirectWarning',
  'Warning',
};

/// Whether [error] is one Odoo wrote for people, or carries no Odoo class at all
/// (an error the app raised itself, in words).
bool _isForPeople(Object error) {
  // A Dart fault — a failed cast, a missing method, a bad format — is a bug,
  // not a sentence. `StateError` stays: the app raises it to say something.
  if (error is FormatException ||
      (error is Error && error is! StateError)) {
    return false;
  }
  final text = error is OdooException ? error.message : error.toString();
  final named = RegExp(r'data:\s*\{name:\s*([\w.]+)').firstMatch(text);
  if (named == null) return true;
  return _peopleExceptions.contains(named.group(1)!.split('.').last);
}

/// The sentence Odoo's error carries, without the map around it.
///
/// A failed call arrives as `OdooException` whose message is the whole error
/// map — `{code: 200, message: Odoo Server Error, data: {name: …UserError,
/// debug: Traceback…, message: the sentence, arguments: […], context: {}}}`
/// — so the sentence is what follows the last `message:`, up to the next key.
/// Which key that is depends on the Odoo version (`arguments` in some, `debug`
/// in others), so the earliest of them ends it.
String odooErrorSentence(Object error) {
  var text = error is OdooException ? error.message : error.toString();

  final start = text.lastIndexOf('message:');
  if (start != -1) {
    text = text.substring(start + 'message:'.length);
    final ends = [
      for (final key in const [', arguments:', ', debug:', ', context:'])
        text.indexOf(key),
    ].where((end) => end != -1);
    if (ends.isNotEmpty) {
      text = text.substring(0, ends.reduce((a, b) => a < b ? a : b));
    }
  }

  return text
      .replaceFirst(
        RegExp(r'^\s*(OdooException|Exception|Bad state|StateError|FormatException): '),
        '',
      )
      .replaceAll(RegExp(r'[\s,}]+$'), '')
      .trim();
}

/// The longest a sentence is shown at: about five lines of a notification.
const _longest = 240;

/// Odoo's own sentence as one line: its line breaks become spaces, the
/// "(Record: stock.picking(5,), User: 2)" it can end with — which names rows and
/// users, not what to do — is dropped, and one too long for a notification is cut
/// at a word, with "…".
String _tidy(String sentence) {
  var tidy = sentence
      .replaceAll(RegExp(r'\(Records?:.*?User: \d+\)'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (tidy.isEmpty) return ReadableErrorMessages.generic;
  if (tidy.length > _longest) {
    final cut = tidy.lastIndexOf(' ', _longest);
    tidy = '${tidy.substring(0, cut > 0 ? cut : _longest).trimRight()}…';
  }
  return tidy;
}
