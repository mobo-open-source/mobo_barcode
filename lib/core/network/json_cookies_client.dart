import 'package:http/http.dart' as http;

/// Drops the cookies of answers that are not Odoo's JSON, for the client
/// `odoo_rpc` sends its calls through.
///
/// `odoo_rpc` takes any `session_id` cookie for the user's new session. A
/// proxy's error page or a Wi-Fi login page can set one of its own, and the
/// app would then lose the real one.
class JsonCookiesClient extends http.BaseClient {
  JsonCookiesClient([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    final headers = response.headers;
    if (headers.containsKey('set-cookie') &&
        !(headers['content-type'] ?? '').contains('json')) {
      headers.remove('set-cookie');
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
