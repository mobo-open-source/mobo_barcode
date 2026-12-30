import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/utils/field_validators.dart';

void main() {
  group('FieldValidators.required', () {
    test('refuses empty, null and whitespace-only values', () {
      expect(FieldValidators.required(null, 'Email'), 'Email is required');
      expect(FieldValidators.required('', 'Email'), 'Email is required');
      expect(FieldValidators.required('   ', 'Email'), 'Email is required');
    });

    test('accepts any value with something in it', () {
      expect(FieldValidators.required('a', 'Full Name'), isNull);
      expect(FieldValidators.required('  Anagha  ', 'Full Name'), isNull);
    });
  });

  group('FieldValidators.email', () {
    test('an empty email passes the format check — requiring it is up to the '
        'caller', () {
      expect(FieldValidators.email(null), isNull);
      expect(FieldValidators.email(''), isNull);
      expect(FieldValidators.email('   '), isNull);
    });

    test('accepts ordinary addresses', () {
      for (final address in [
        'name@example.com',
        'first.last@example.co.uk',
        'a@b.io',
        'user123@sub.domain.example.org',
        'UPPER@EXAMPLE.COM',
        'with-hyphen@my-company.com',
        'under_score@example.com',
      ]) {
        expect(FieldValidators.email(address), isNull, reason: address);
      }
    });

    test('accepts the addresses the old check refused', () {
      for (final address in [
        'name+tag@example.com', // plus-addressing
        'o\'brien@example.com',
        'a&b@example.com',
        'user@studio.photography', // top-level domain longer than 4
        'user@example.technology',
        'user@xn--bcher-kva.example', // punycode domain label
        'user@münchen.xn--p1ai'.replaceAll('ü', 'u'),
      ]) {
        expect(FieldValidators.email(address), isNull, reason: address);
      }
    });

    test('ignores spaces around the address', () {
      expect(FieldValidators.email('  name@example.com  '), isNull);
    });

    test('refuses an address with no @', () {
      expect(FieldValidators.email('name.example.com'), contains('@'));
    });

    test('refuses more than one @', () {
      expect(FieldValidators.email('a@b@example.com'), contains('only one @'));
    });

    test('refuses spaces inside the address', () {
      expect(FieldValidators.email('na me@example.com'), contains('spaces'));
      expect(FieldValidators.email('name@exa mple.com'), contains('spaces'));
    });

    test('refuses a missing part on either side of the @', () {
      expect(FieldValidators.email('@example.com'), contains('before the @'));
      expect(FieldValidators.email('name@'), contains('after the @'));
    });

    test('refuses a domain with no dot', () {
      expect(FieldValidators.email('name@localhost'), contains('dot'));
      expect(FieldValidators.email('name@example'), contains('dot'));
    });

    test('refuses dots in the wrong place', () {
      for (final address in [
        '.name@example.com',
        'name.@example.com',
        'na..me@example.com',
        'name@.example.com',
        'name@example..com',
        'name@example.com.',
      ]) {
        expect(FieldValidators.email(address), isNotNull, reason: address);
      }
    });

    test('refuses a domain label starting or ending with a hyphen', () {
      expect(FieldValidators.email('name@-example.com'), isNotNull);
      expect(FieldValidators.email('name@example-.com'), isNotNull);
    });

    test('refuses a top-level domain that is not letters', () {
      expect(FieldValidators.email('name@example.c'), isNotNull);
      expect(FieldValidators.email('name@example.123'), isNotNull);
      expect(FieldValidators.email('name@example.c0m'), isNotNull);
    });

    test('refuses characters an address cannot hold', () {
      for (final address in [
        'na<me@example.com',
        'na(me@example.com',
        'na,me@example.com',
        'na;me@example.com',
        'na"me@example.com',
        'name@exam_ple.com',
        'name@exam!ple.com',
      ]) {
        expect(FieldValidators.email(address), isNotNull, reason: address);
      }
    });

    test('refuses two addresses in one box', () {
      expect(FieldValidators.email('a@example.com,b@example.com'), isNotNull);
      expect(FieldValidators.email('a@example.com b@example.com'), isNotNull);
    });

    test('refuses an address that is too long', () {
      final local = 'a' * 65;
      expect(FieldValidators.email('$local@example.com'), contains('too long'));
      final longDomain = '${'a' * 63}.${'b' * 63}.${'c' * 63}.${'d' * 63}.com';
      expect(FieldValidators.email('x@$longDomain'), contains('too long'));
    });

    test('refuses a domain label over 63 characters', () {
      expect(FieldValidators.email('x@${'a' * 64}.com'), isNotNull);
    });
  });

  group('FieldValidators.phone', () {
    test('an empty number is fine — the field is optional', () {
      expect(FieldValidators.phone(null), isNull);
      expect(FieldValidators.phone(''), isNull);
      expect(FieldValidators.phone('  '), isNull);
    });

    test('accepts the usual written forms', () {
      for (final number in [
        '+91 98765 43210',
        '+919876543210',
        '9876543210',
        '(555) 123-4567',
        '555-123-4567',
        '555.123.4567',
        '+1 (555) 123-4567',
        '+44 20 7946 0958',
        '0044 20 7946 0958',
        '+971 4 123 4567',
        '1234567',
      ]) {
        expect(FieldValidators.phone(number), isNull, reason: number);
      }
    });

    test('accepts an extension', () {
      expect(FieldValidators.phone('+1 555 123 4567 x89'), isNull);
      expect(FieldValidators.phone('555-123-4567 X1234'), isNull);
      expect(FieldValidators.phone('555-123-4567x1'), isNull);
    });

    test('ignores spaces around the number', () {
      expect(FieldValidators.phone('  +91 98765 43210  '), isNull);
    });

    test('accepts the shortest and longest allowed', () {
      expect(FieldValidators.phone('1' * FieldValidators.minPhoneDigits), isNull);
      expect(
        FieldValidators.phone('+${'1' * FieldValidators.maxPhoneDigits}'),
        isNull,
      );
    });

    test('refuses a number that is too short', () {
      expect(FieldValidators.phone('123456'), contains('too short'));
      expect(FieldValidators.phone('12'), contains('too short'));
      expect(FieldValidators.phone('+1'), contains('too short'));
    });

    test('refuses a number that is too long', () {
      expect(
        FieldValidators.phone('1' * (FieldValidators.maxPhoneDigits + 1)),
        contains('too long'),
      );
    });

    test('refuses letters', () {
      for (final number in [
        'abcdefghij',
        '555-CALL-NOW',
        '98765 4321O', // letter O for zero
        'call me',
        '555 123 4567 ext 89', // only "x" marks an extension
      ]) {
        expect(FieldValidators.phone(number), contains('only digits'),
            reason: number);
      }
    });

    test('refuses punctuation a phone number does not use', () {
      for (final number in ['555#123#4567', '555/123/4567', '555,123,4567', '555;123;4567']) {
        expect(FieldValidators.phone(number), isNotNull, reason: number);
      }
    });

    test('allows + only once, and only at the start', () {
      expect(FieldValidators.phone('91+9876543210'), contains('start'));
      expect(FieldValidators.phone('+91 +9876543210'), contains('once'));
      expect(FieldValidators.phone('++919876543210'), contains('once'));
      expect(FieldValidators.phone('555+1234567'), contains('start'));
    });

    test('refuses unbalanced or nested brackets', () {
      for (final number in [
        '(555 123-4567',
        '555) 123-4567',
        '((555) 123-4567',
        '(5(55)) 123-4567',
        ')555(123-4567',
      ]) {
        expect(FieldValidators.phone(number), contains('brackets'),
            reason: number);
      }
    });

    test('refuses a number with no digits', () {
      expect(FieldValidators.phone('---'), isNotNull);
      expect(FieldValidators.phone('()'), isNotNull);
      expect(FieldValidators.phone('+'), isNotNull);
    });

    test('digits in an extension do not count toward the number', () {
      // Six real digits plus a long extension is still too short.
      expect(FieldValidators.phone('123456 x123456'), contains('too short'));
    });
  });
}
