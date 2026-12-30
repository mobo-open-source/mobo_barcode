import 'dart:convert';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Strips NUL and other non-printable control characters from a raw scan.
///
/// A 2D symbology decoded in "byte mode" can hand back a string containing
/// control bytes — most dangerously `\x00`, which Postgres refuses to store
/// in a text column under any circumstances, so an unsanitised value reaches
/// the server and blows up with "A string literal cannot contain NUL (0x00)
/// characters" instead of failing to match anything. The GS1 group separator
/// (U+001D, `kFnc1Char` in `barcode_parser.dart`) is kept, since it is a
/// meaningful field delimiter inside a GS1-128 payload, not scanner noise.
String sanitizeBarcodeValue(String raw) {
  final buffer = StringBuffer();
  for (final rune in raw.runes) {
    if (rune == 0x1D) {
      buffer.writeCharCode(rune);
      continue;
    }
    final isControl = rune < 0x20 || rune == 0x7F;
    if (!isControl) buffer.writeCharCode(rune);
  }
  return buffer.toString().trim();
}

/// Extracts the raw string from a [Barcode] across iOS and Android.
///
/// On iOS (Apple Vision), `rawValue` can be `null` if the decoded payload
/// contains trailing NUL bytes or binary byte-mode encodings. In such cases,
/// `displayValue` or decoding the bytes directly provides the string.
String? extractBarcodeValue(Barcode barcode) {
  if (barcode.rawValue != null && barcode.rawValue!.isNotEmpty) {
    return barcode.rawValue;
  }
  if (barcode.displayValue != null && barcode.displayValue!.isNotEmpty) {
    return barcode.displayValue;
  }
  final bytes = switch (barcode.rawDecodedBytes) {
    DecodedBarcodeBytes(:final bytes) => bytes,
    DecodedVisionBarcodeBytes(:final bytes, :final rawBytes) =>
      bytes ?? rawBytes,
    null => null,
  };
  if (bytes == null || bytes.isEmpty) return null;
  return utf8.decode(bytes, allowMalformed: true);
}

/// Every distinct, non-empty barcode value in [capture], in detection order.
///
/// A single [BarcodeCapture] can report more than one code — several labels
/// visible in frame at once, or the same label picked up twice by the
/// detector — so callers must not assume there is exactly one and read only
/// `capture.barcodes.first`; doing that silently drops every other code in
/// the frame.
List<String> uniqueBarcodeValues(BarcodeCapture capture) {
  final seen = <String>{};
  final values = <String>[];
  for (final barcode in capture.barcodes) {
    final raw = extractBarcodeValue(barcode);
    if (raw == null || raw.isEmpty) continue;
    final value = sanitizeBarcodeValue(raw);
    if (value.isEmpty) continue;
    if (seen.add(value)) values.add(value);
  }
  return values;
}

/// Drops re-detections of a code that is simply still in front of the camera.
///
/// The camera reports a held code again every `detectionTimeoutMs`, so without
/// this a single QR/barcode is counted repeatedly. Every detection refreshes
/// the code's "last seen" time; a value is accepted only when it has not been
/// seen for [gap], i.e. the user moved it away (or scanned something else) and
/// brought it back. Scanning two identical items one after another still
/// counts twice, as long as the first leaves the frame in between.
class BarcodeRepeatFilter {
  BarcodeRepeatFilter({this.gap = const Duration(milliseconds: 1200)});

  final Duration gap;
  final Map<String, DateTime> _lastSeen = {};

  List<String> accept(List<String> values) {
    final now = DateTime.now();
    final accepted = <String>[];
    for (final value in values) {
      final last = _lastSeen[value];
      if (last == null || now.difference(last) > gap) accepted.add(value);
      _lastSeen[value] = now;
    }
    _lastSeen.removeWhere((_, seen) => now.difference(seen) > gap * 4);
    return accepted;
  }

  void reset() => _lastSeen.clear();
}
