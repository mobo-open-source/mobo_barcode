import 'barcode_nomenclature.dart';

/// The GS1 group separator (FNC1), as Odoo encodes it.
const String kFnc1Char = '\u001D';

/// Raised when a GS1 barcode cannot be decomposed by the configured rules.
class Gs1BarcodeError implements Exception {
  final String message;
  const Gs1BarcodeError(this.message);
  @override
  String toString() => message;
}

/// One element decoded out of a barcode.
///
/// A classic nomenclature yields exactly one of these per scan; a GS1
/// nomenclature yields one per Application Identifier found in the barcode.
class ParsedBarcodeElement {
  /// The matched rule's `type`: `product`, `lot`, `package`, `quantity`,
  /// `location`, `location_dest`, `use_date`, `expiration_date`, `pack_date`,
  /// `package_type`, `alias`, `weight`, or `error` when nothing matched.
  final String type;

  /// The barcode fragment this element was decoded from.
  final String code;

  /// The barcode with any encoded numeric part zeroed out — the value that is
  /// actually stored on the product record.
  final String baseCode;

  /// Rule encoding (`ean13`, `gs1-128`, …), empty when unmatched.
  final String encoding;

  /// Decoded value: a `double` for measures and weights, a `String` for
  /// identifiers and names, a `DateTime` for dates.
  final Object? value;

  /// GS1 Application Identifier, when the element came from a GS1 rule.
  final String? ai;

  /// The rule that produced this element, when one matched.
  final BarcodeRule? rule;

  const ParsedBarcodeElement({
    required this.type,
    required this.code,
    required this.baseCode,
    this.encoding = '',
    this.value,
    this.ai,
    this.rule,
  });

  /// The element's value as a number, or null when it does not carry one.
  double? get numericValue {
    final v = value;
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }

  /// The element's value as text.
  String get stringValue {
    final v = value;
    if (v == null) return code;
    if (v is String) return v;
    if (v is double && v == v.roundToDouble()) return v.toInt().toString();
    return '$v';
  }

  @override
  String toString() => 'ParsedBarcodeElement($type, $code, value: $value)';
}

/// Dart port of Odoo's `BarcodeParser` (`barcodes/static/src/js/`), including
/// the GS1 decomposition added by `barcodes_gs1_nomenclature`.
///
/// The algorithms are kept deliberately close to the JavaScript original —
/// including its quirks — so that a barcode the Odoo web client accepts is
/// accepted here too, and one it rejects is rejected the same way. The parsing
/// logic is identical across Odoo 16 / 17 / 18 / 19; only where the decoded
/// elements are then applied differs, and that lives in the caller.
class BarcodeParser {
  final BarcodeNomenclature? nomenclature;

  late final RegExp? _gs1SeparatorRegex;

  BarcodeParser({this.nomenclature}) {
    final separator = nomenclature?.gs1SeparatorFnc1;
    // `.^` can never match, which is what the web client uses as its
    // "no separator configured" placeholder.
    _gs1SeparatorRegex = _safeRegExp(
      (separator == null || separator.isEmpty) ? r'.^' : separator,
      fallback: r'.^',
    );
  }

  /// True when the connected company uses a GS1 nomenclature.
  bool get isGs1 => nomenclature?.isGs1 == true;

  // ------------------------------------------------------------- check digit

  /// GS1 check digit for a fixed-length numeric barcode.
  ///
  /// Also valid for EAN-8, EAN-13 and UPC-A once sanitised.
  int getBarcodeCheckDigit(String numericBarcode) {
    if (numericBarcode.isEmpty) return 0;
    // Reversed so each digit lands in the right place whatever the length,
    // then the check digit itself is dropped — it must not weigh in its own
    // computation.
    final code = numericBarcode.split('').reversed.toList()..removeAt(0);

    var oddSum = 0;
    var evenSum = 0;
    for (var i = 0; i < code.length; i++) {
      final digit = int.tryParse(code[i]) ?? 0;
      if (i % 2 == 0) {
        evenSum += digit;
      } else {
        oddSum += digit;
      }
    }
    final total = evenSum * 3 + oddSum;
    return (10 - total % 10) % 10;
  }

  /// Whether [barcode] is valid under [encoding] (`any`, `ean8`, `ean13`,
  /// `upca`).
  bool checkEncoding(String barcode, String encoding) {
    if (encoding == 'any') return true;
    const sizes = {'ean8': 8, 'ean13': 13, 'upca': 12};
    final expected = sizes[encoding];
    if (expected == null) return false;
    if (barcode.length != expected) return false;
    if (!RegExp(r'^\d+$').hasMatch(barcode)) return false;
    return getBarcodeCheckDigit(barcode) ==
        int.tryParse(barcode[barcode.length - 1]);
  }

  /// Left-pads an EAN-13 prefix with zeroes and recomputes its check digit.
  String sanitizeEan(String ean) {
    var value = _substr(ean, 0, 13);
    value = '0' * (13 - value.length) + value;
    return _substr(value, 0, 12) + getBarcodeCheckDigit(value).toString();
  }

  /// Left-pads a UPC-A prefix with zeroes and recomputes its check digit.
  String sanitizeUpc(String upc) => _substr(sanitizeEan(upc), 1, 12);

  // ---------------------------------------------------------- pattern match

  /// Matches [barcode] against a nomenclature [pattern], extracting the
  /// optional `{N…D…}` numeric payload.
  BarcodePatternMatch matchPattern(String barcode, String pattern, String encoding) {
    // The JavaScript original escapes a single backslash and then performs
    // three replacements that are no-ops in JS string literals ('\{' is '{').
    // Reproduced as-is so both implementations agree on the resulting
    // base code.
    final working = barcode.replaceFirst(r'\', r'\\');

    final numericalContent = RegExp(r'[{][N]*[D]*[}]').firstMatch(pattern);
    var basePattern = pattern;
    var value = 0.0;
    var baseCode = working;

    if (numericalContent != null) {
      final numStart = numericalContent.start;
      final numLength = numericalContent[0]!.length;
      final valueString = _substr(working, numStart, numLength - 2);

      final wholePartMatch =
          RegExp(r'[{][N]*[D}]').firstMatch(numericalContent[0]!);
      final decimalPartMatch =
          RegExp(r'[{N][D]*[}]').firstMatch(numericalContent[0]!);

      var wholePart = wholePartMatch == null
          ? ''
          : _substr(valueString, 0,
              wholePartMatch.start + wholePartMatch[0]!.length - 2);
      final decimalDigits = decimalPartMatch == null
          ? ''
          : _substr(valueString, decimalPartMatch.start,
              decimalPartMatch[0]!.length - 1);
      if (wholePart.isEmpty) wholePart = '0';

      value = (int.tryParse(wholePart) ?? 0).toDouble() +
          (double.tryParse('0.$decimalDigits') ?? 0.0);

      // Blank out the numeric payload in both barcode and pattern.
      final zeroes = '0' * (numLength - 2);
      baseCode = _substr(working, 0, numStart) +
          zeroes +
          _substr(working, numStart + numLength - 2);
      basePattern = _substr(pattern, 0, numStart) +
          zeroes +
          _substr(pattern, numStart + numLength);

      baseCode = baseCode.replaceFirst(r'\\', r'\');

      final chars = baseCode.split('');
      void setCheckDigit(int index) {
        if (index < chars.length) {
          chars[index] = getBarcodeCheckDigit(baseCode).toString();
        }
      }

      if (encoding == 'ean13') {
        setCheckDigit(12);
      } else if (encoding == 'ean8') {
        setCheckDigit(7);
      } else if (encoding == 'upca') {
        setCheckDigit(11);
      }
      baseCode = chars.join();
    }

    basePattern = basePattern
        .split('|')
        .map((part) => part.startsWith('^') ? part : '^$part')
        .join('|');

    final regex = _safeRegExp(basePattern);
    return BarcodePatternMatch(
      value: value,
      baseCode: baseCode,
      matched: regex != null && regex.hasMatch(baseCode),
    );
  }

  // -------------------------------------------------------------- entrypoint

  /// Decodes [barcode] into its elements.
  ///
  /// Returns a single-element list for a classic nomenclature and one element
  /// per Application Identifier for a GS1 one. Never throws: a GS1 barcode the
  /// rules cannot decompose comes back as a single `error` element so the
  /// caller can still fall back to a literal lookup.
  List<ParsedBarcodeElement> parse(String barcode) {
    if (barcode.isEmpty) return const [];
    final nom = nomenclature;
    if (nom == null) return [_unmatched(barcode)];

    if (nom.isGs1) {
      try {
        final elements = gs1DecomposeExtended(barcode);
        if (elements.isEmpty) return [_unmatched(barcode)];
        return elements;
      } catch (_) {
        // A GS1 database still holds plain product barcodes; the caller falls
        // back to a literal lookup when nothing was decoded.
        return [_unmatched(barcode)];
      }
    }
    return [parseBarcodeNomenclature(barcode)];
  }

  ParsedBarcodeElement _unmatched(String barcode) => ParsedBarcodeElement(
        type: 'error',
        code: barcode,
        baseCode: barcode,
      );

  /// Classic (non-GS1) nomenclature matching, mirroring
  /// `BarcodeParser.parseBarcodeNomenclature`.
  ParsedBarcodeElement parseBarcodeNomenclature(String barcode) {
    final nom = nomenclature;
    if (nom == null) return _unmatched(barcode);

    for (final rule in nom.rules) {
      var candidate = barcode;

      if (rule.encoding == 'ean13' &&
          checkEncoding(barcode, 'upca') &&
          const ['upc2ean', 'always'].contains(nom.upcEanConv)) {
        candidate = '0$candidate';
      } else if (rule.encoding == 'upca' &&
          checkEncoding(barcode, 'ean13') &&
          barcode.startsWith('0') &&
          const ['ean2upc', 'always'].contains(nom.upcEanConv)) {
        candidate = _substr(candidate, 1, 12);
      }

      if (!checkEncoding(candidate, rule.encoding)) continue;

      final match = matchPattern(candidate, rule.pattern, rule.encoding);
      if (!match.matched) continue;

      if (rule.type == 'alias') {
        // An alias rewrites the barcode; the web client then keeps scanning
        // the remaining rules with the rewritten value, which is what the
        // caller does with an `alias` element.
        return ParsedBarcodeElement(
          type: 'alias',
          code: rule.alias,
          baseCode: rule.alias,
          rule: rule,
        );
      }

      return ParsedBarcodeElement(
        type: rule.type,
        code: candidate,
        baseCode: rule.encoding == 'ean13'
            ? sanitizeEan(match.baseCode)
            : match.baseCode,
        encoding: rule.encoding,
        value: match.value,
        rule: rule,
      );
    }
    return _unmatched(barcode);
  }

  // --------------------------------------------------------------------- GS1

  /// Splits a GS1-128 barcode into its Application Identifier elements.
  List<ParsedBarcodeElement> gs1DecomposeExtended(String barcode) {
    final nom = nomenclature;
    if (nom == null) return const [];

    final rules =
        nom.rules.where((rule) => rule.encoding == 'gs1-128').toList();
    if (rules.isEmpty) {
      throw const Gs1BarcodeError(
        'No GS1 rule is configured for this nomenclature.',
      );
    }

    const separatorReg = '(?:$kFnc1Char+)?';
    var remaining =
        _cleanBarcode(_convertGs1Separators(_prepareGs1Input(barcode)));
    final results = <ParsedBarcodeElement>[];

    while (remaining.isNotEmpty) {
      final lengthBefore = remaining.length;
      for (final rule in rules) {
        final regex = _safeRegExp('^${rule.pattern}$separatorReg');
        if (regex == null) continue;
        final match = regex.firstMatch(remaining);
        if (match == null || match.groupCount < 2) continue;

        results.add(_parseGs1RulePattern(match, rule));
        remaining = remaining.substring(match.start + match[0]!.length);
        if (remaining.isEmpty) return results;
      }
      if (lengthBefore == remaining.length) {
        throw const Gs1BarcodeError(
          "This barcode can't be partially or fully parsed.",
        );
      }
    }
    return results;
  }

  ParsedBarcodeElement _parseGs1RulePattern(
    RegExpMatch match,
    BarcodeRule rule,
  ) {
    final ai = match.group(1) ?? '';
    final raw = match.group(2) ?? '';
    Object? value;

    switch (rule.gs1ContentType) {
      case 'measure':
        var decimalPosition = 0;
        if (rule.gs1DecimalUsage && ai.isNotEmpty) {
          decimalPosition = int.tryParse(ai[ai.length - 1]) ?? 0;
        }
        if (decimalPosition > 0 && raw.length > decimalPosition) {
          final integral = raw.substring(0, raw.length - decimalPosition);
          final decimal = raw.substring(raw.length - decimalPosition);
          value = double.tryParse('$integral.$decimal') ?? 0.0;
        } else {
          value = double.tryParse(raw) ?? 0.0;
        }
        break;
      case 'identifier':
        if (raw.length > 18) {
          throw const Gs1BarcodeError(
            'Invalid barcode: the identifier is too long',
          );
        }
        final padded = '0' * (18 - raw.length) + raw;
        final expected = getBarcodeCheckDigit(padded);
        final actual = raw.isEmpty ? null : int.tryParse(raw[raw.length - 1]);
        if (actual != expected) {
          throw const Gs1BarcodeError(
            'Invalid barcode: the check digit is incorrect',
          );
        }
        value = raw;
        break;
      case 'date':
        if (raw.length != 6) {
          throw const Gs1BarcodeError(
            "Invalid barcode: can't be formatted as a date",
          );
        }
        value = gs1DateToDate(raw);
        break;
      default:
        value = raw;
    }

    return ParsedBarcodeElement(
      type: rule.type,
      code: raw,
      baseCode: raw,
      encoding: rule.encoding,
      value: value,
      ai: ai,
      rule: rule,
    );
  }

  /// Converts a `YYMMDD` GS1 date into a [DateTime].
  ///
  /// Follows GS1 General Specifications §7.12 for choosing the century, and
  /// treats a `00` day as "last day of the month".
  DateTime gs1DateToDate(String gs1Date) {
    final now = DateTime.now();
    final shortYear = int.tryParse(gs1Date.substring(0, 2)) ?? 0;
    final subtractYear = shortYear - (now.year % 100);
    var century = now.year ~/ 100;
    if (subtractYear >= 51 && subtractYear <= 99) {
      century--;
    } else if (subtractYear >= -99 && subtractYear <= -50) {
      century++;
    }
    final year = century * 100 + shortYear;
    final month = int.tryParse(gs1Date.substring(2, 4)) ?? 1;
    final day = int.tryParse(gs1Date.substring(4, 6)) ?? 0;

    if (day == 0) {
      // Day 0 of the following month is the last day of this one.
      return DateTime(year, month + 1, 0);
    }
    return DateTime(year, month, day);
  }

  String _cleanBarcode(String barcode) =>
      barcode.startsWith(kFnc1Char) ? barcode.substring(1) : barcode;

  /// Symbology identifiers a scanner may put in front of a GS1 payload —
  /// `]C1` GS1-128, `]e0` GS1 DataBar, `]d2` GS1 DataMatrix, `]Q3` GS1 QR,
  /// `]J1` GS1 DotCode. The server's own parser removes them (see
  /// `gs1_decompose_extended` in `barcodes_gs1_nomenclature`), so a label that
  /// reaches Odoo this way decodes there and has to decode here.
  static const _symbologyIdentifiers = [']C1', ']e0', ']d2', ']Q3', ']J1'];

  static final RegExp _bracketedStart = RegExp(r'^\s*\(\d+\)');
  static final RegExp _bracketedAi = RegExp(r'\s*\((\d+)\)\s*');

  /// Brings the forms a GS1 label arrives in to the one the rules read: the AIs
  /// run together, a group separator after each variable-length value.
  ///
  /// Besides the symbology identifier, that is the human-readable form with
  /// each AI in brackets — `(01)09501101530003(10)LOT1` — which some scanners
  /// and QR readers hand over instead of the encoded one. Odoo's barcode client
  /// converts it the same way before parsing (`cleanBarcode` in `stock_barcode`),
  /// and without it the whole label fails to decompose and is looked up as a
  /// literal string that no record has. Only a label that *starts* with a
  /// bracketed AI is converted, so brackets inside a lot name are left alone.
  String _prepareGs1Input(String barcode) {
    var value = barcode;
    for (final identifier in _symbologyIdentifiers) {
      if (value.startsWith(identifier)) {
        value = value.substring(identifier.length);
        break;
      }
    }
    if (_bracketedStart.hasMatch(value)) {
      value = value
          .trim()
          .replaceAllMapped(_bracketedAi, (match) => '$kFnc1Char${match[1]}');
    }
    return value;
  }

  /// Replaces every configured separator with the canonical FNC1 character.
  String _convertGs1Separators(String barcode) {
    final regex = _gs1SeparatorRegex;
    if (regex == null) return barcode;
    return barcode.replaceAll(regex, kFnc1Char);
  }

  /// Compiles [pattern], returning [fallback] (or null) instead of throwing.
  ///
  /// Rule patterns are administrator-editable free text; Odoo validates them
  /// server-side with Python's `re`, but a pattern that engine accepts can
  /// still be rejected here, and a scan must not crash because of it.
  static RegExp? _safeRegExp(String pattern, {String? fallback}) {
    try {
      return RegExp(pattern);
    } catch (_) {
      if (fallback == null) return null;
      try {
        return RegExp(fallback);
      } catch (_) {
        return null;
      }
    }
  }
}

/// Outcome of matching a barcode against one nomenclature rule pattern.
class BarcodePatternMatch {
  /// Numeric payload the pattern's `{N…D…}` placeholder captured, 0 when the
  /// pattern encodes none.
  final double value;

  /// The barcode with that payload replaced by zeroes.
  final String baseCode;

  /// Whether the pattern matched at all.
  final bool matched;

  const BarcodePatternMatch({
    required this.value,
    required this.baseCode,
    required this.matched,
  });
}

/// JavaScript's `String.prototype.substr`, which clamps instead of throwing.
String _substr(String value, int start, [int? length]) {
  var begin = start;
  if (begin < 0) begin = value.length + begin;
  if (begin < 0) begin = 0;
  if (begin >= value.length) return '';
  if (length == null) return value.substring(begin);
  if (length <= 0) return '';
  final end = begin + length;
  return value.substring(begin, end > value.length ? value.length : end);
}
