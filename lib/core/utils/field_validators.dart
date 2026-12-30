/// Validation for values a user types in, written as plain functions so each
/// rule can be tested without a widget.
///
/// Each returns `null` when the value is acceptable and otherwise the message
/// to show. An empty value is acceptable to the format checks: whether a field
/// is required is the caller's decision, made by running [required] first.
class FieldValidators {
  FieldValidators._();

  // ------------------------------------------------------------ required

  /// Refuses a [value] that is empty or only whitespace, naming the field
  /// ([label]) in the message.
  static String? required(String? value, String label) =>
      (value ?? '').trim().isEmpty ? '$label is required' : null;

  // --------------------------------------------------------------- email

  /// The characters RFC 5322 allows in the part of an address before the `@`,
  /// unquoted. `+` is among them, which is what makes `name+tag@example.com`
  /// valid.
  static final RegExp _emailLocalChars = RegExp(
    r"^[A-Za-z0-9!#$%&'*+/=?^_`{|}~.-]+$",
  );

  /// One label of the domain: letters, digits and hyphens, not starting or
  /// ending with a hyphen, at most 63 long.
  static final RegExp _domainLabel = RegExp(
    r'^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$',
  );

  /// The last label of the domain: letters only, or a punycode label for an
  /// internationalised domain (`xn--…`). Not capped at four characters — real
  /// top-level domains run to `.photography` and longer.
  static final RegExp _topLevelDomain = RegExp(
    r'^(?:[A-Za-z]{2,63}|xn--[A-Za-z0-9-]{1,59})$',
  );

  /// Checks [value] as one email address.
  ///
  /// Practical rather than exhaustive: it accepts every address an ordinary
  /// mail server delivers to and refuses the typing mistakes — a missing `@`
  /// or dot, spaces, a doubled dot, two addresses in one box.
  static String? email(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;

    if (RegExp(r'\s').hasMatch(text)) return 'Email cannot contain spaces';

    final at = text.indexOf('@');
    if (at == -1) return 'Email must contain an @, like name@example.com';
    if (at != text.lastIndexOf('@')) return 'Email can contain only one @';
    if (text.length > 254) return 'Email is too long';

    final local = text.substring(0, at);
    final domain = text.substring(at + 1);

    if (local.isEmpty) return 'Enter the part before the @';
    if (local.length > 64) return 'The part before the @ is too long';
    if (!_emailLocalChars.hasMatch(local) ||
        local.startsWith('.') ||
        local.endsWith('.') ||
        local.contains('..')) {
      return 'Please enter a valid email address';
    }

    if (domain.isEmpty) return 'Enter the domain after the @, like example.com';
    final labels = domain.split('.');
    if (labels.length < 2) {
      return 'The domain must include a dot, like example.com';
    }
    if (!labels.every(_domainLabel.hasMatch) ||
        !_topLevelDomain.hasMatch(labels.last)) {
      return 'Please enter a valid email address';
    }
    return null;
  }

  // --------------------------------------------------------------- phone

  /// What may appear in a phone number besides digits.
  static final RegExp _phoneChars = RegExp(r'^[0-9+\-().\s]+$');

  /// An extension at the end: `x`, then up to six digits.
  static final RegExp _phoneExtension = RegExp(r'\s*[xX]\s*(\d{1,6})$');

  /// The fewest and most digits a phone number can have. 15 is the ITU-T E.164
  /// limit including the country code; 7 is the shortest number worth
  /// accepting in a profile.
  static const int minPhoneDigits = 7;
  static const int maxPhoneDigits = 15;

  /// Checks [value] as a phone or mobile number, in any of the usual written
  /// forms: `+91 98765 43210`, `(555) 123-4567`, `555.123.4567`,
  /// `+1 555 123 4567 x89`.
  ///
  /// It checks that the text can be a phone number — allowed characters, a `+`
  /// only once and only at the start, balanced brackets, a digit count in
  /// range — not that the number is in service or belongs to a country's
  /// numbering plan, which only a carrier lookup could say.
  static String? phone(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;

    var number = text;
    final extension = _phoneExtension.firstMatch(text);
    if (extension != null) number = text.substring(0, extension.start);

    if (!_phoneChars.hasMatch(number)) {
      return 'Phone number can contain only digits, spaces and + - ( ) .';
    }

    final plus = number.indexOf('+');
    if (plus != -1 && (plus != number.indexOf(RegExp(r'\S')) ||
        plus != number.lastIndexOf('+'))) {
      return "Use '+' only once, at the start of the number";
    }

    var open = 0;
    for (final char in number.split('')) {
      if (char == '(') {
        open++;
        if (open > 1) return 'Check the brackets in the phone number';
      } else if (char == ')') {
        open--;
        if (open < 0) return 'Check the brackets in the phone number';
      }
    }
    if (open != 0) return 'Check the brackets in the phone number';

    final digits = number.replaceAll(RegExp(r'\D'), '').length;
    if (digits < minPhoneDigits) {
      return 'Phone number is too short (at least $minPhoneDigits digits)';
    }
    if (digits > maxPhoneDigits) {
      return 'Phone number is too long (at most $maxPhoneDigits digits)';
    }
    return null;
  }
}
