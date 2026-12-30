import 'dart:convert';
import 'dart:typed_data';

Uint8List decodeBase64ToBytes(String data) {
  return base64Decode(data);
}

/// A binary field's content as base64 text, whichever way the server sent it.
///
/// Up to Odoo 19, `read` returns a binary field as a base64 string. Odoo 20
/// returns `{content, size, filename?}` instead — and for the `web_read` /
/// `web_save` calls, whose `load='web'` mode keeps the payload small, only
/// `{size, checksum}` with no content at all (the image is then fetched from
/// `/web/image`, or read again with a plain `read`).
///
/// Null for an unset field (`false`), a missing key, an empty string, or a map
/// without content.
String? binaryFieldBase64(Object? value) {
  final text = value is Map ? value['content'] : value;
  if (text is! String || text.isEmpty || text == 'false') return null;
  return text;
}
