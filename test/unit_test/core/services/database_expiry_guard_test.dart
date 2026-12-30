import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/services/database_expiry_guard.dart';

void main() {
  late DateTime clock;
  late int asked;
  late int signedOut;
  late bool signedIn;
  late bool expired;

  setUp(() {
    DatabaseExpiryGuard.reset();
    clock = DateTime.utc(2026, 10, 12, 12);
    asked = 0;
    signedOut = 0;
    signedIn = true;
    expired = false;
    DatabaseExpiryGuard.now = () => clock;
    DatabaseExpiryGuard.isSignedIn = () async => signedIn;
    DatabaseExpiryGuard.check = () async {
      asked++;
      return expired;
    };
    DatabaseExpiryGuard.signOut = () async => signedOut++;
  });

  tearDown(DatabaseExpiryGuard.reset);

  test('an expired database signs the user out', () async {
    expired = true;

    await DatabaseExpiryGuard.onAppResumed();

    expect(asked, 1);
    expect(signedOut, 1);
  });

  test('a valid database leaves the user signed in', () async {
    await DatabaseExpiryGuard.onAppResumed();

    expect(asked, 1);
    expect(signedOut, 0);
  });

  test('a check that cannot be made leaves the user signed in', () async {
    DatabaseExpiryGuard.check = () async {
      asked++;
      throw Exception('offline');
    };

    await DatabaseExpiryGuard.onAppResumed();

    expect(asked, 1);
    expect(signedOut, 0);
  });

  test('not knowing whether anybody is signed in leaves them signed in',
      () async {
    DatabaseExpiryGuard.isSignedIn = () async => throw Exception('no prefs');
    expired = true;

    await DatabaseExpiryGuard.onAppResumed();

    expect(asked, 0);
    expect(signedOut, 0);
  });

  test('does nothing when nobody is signed in', () async {
    signedIn = false;
    expired = true;

    await DatabaseExpiryGuard.onAppResumed();

    expect(asked, 0);
    expect(signedOut, 0);
  });

  test('being signed out does not use up the wait before the next check',
      () async {
    signedIn = false;
    await DatabaseExpiryGuard.onAppResumed();

    signedIn = true;
    await DatabaseExpiryGuard.onAppResumed();

    expect(asked, 1);
  });

  group('the 30 second wait', () {
    test('a second call within 30 s does not ask the server again', () async {
      await DatabaseExpiryGuard.onAppResumed();

      clock = clock.add(const Duration(seconds: 29));
      await DatabaseExpiryGuard.onAppResumed();
      await DatabaseExpiryGuard.onAppResumed();

      expect(asked, 1);
    });

    test('a call at 30 s does', () async {
      await DatabaseExpiryGuard.onAppResumed();

      clock = clock.add(const Duration(seconds: 30));
      await DatabaseExpiryGuard.onAppResumed();

      expect(asked, 2);
    });

    test('is measured from when the last check started', () async {
      // The first check takes 20 s to come back; the wait still runs from
      // when it began.
      DatabaseExpiryGuard.check = () async {
        asked++;
        clock = clock.add(const Duration(seconds: 20));
        return false;
      };
      await DatabaseExpiryGuard.onAppResumed();

      clock = clock.add(const Duration(seconds: 10));
      await DatabaseExpiryGuard.onAppResumed();

      expect(asked, 2);
    });

    test('a check that failed holds the next one back all the same', () async {
      DatabaseExpiryGuard.check = () async {
        asked++;
        throw Exception('offline');
      };
      await DatabaseExpiryGuard.onAppResumed();

      clock = clock.add(const Duration(seconds: 5));
      await DatabaseExpiryGuard.onAppResumed();

      expect(asked, 1);
    });

    test('ignoreRecentCheck skips it', () async {
      await DatabaseExpiryGuard.onAppResumed();
      await DatabaseExpiryGuard.onAppResumed(ignoreRecentCheck: true);

      expect(asked, 2);
    });

    test('ignoreRecentCheck still signs out when expired', () async {
      await DatabaseExpiryGuard.onAppResumed();

      expired = true;
      await DatabaseExpiryGuard.onAppResumed(ignoreRecentCheck: true);

      expect(signedOut, 1);
    });
  });

  test('a check already running is not started again', () async {
    final release = Completer<bool>();
    DatabaseExpiryGuard.check = () {
      asked++;
      return release.future;
    };

    final first = DatabaseExpiryGuard.onAppResumed();
    // Even with the wait skipped, one at a time.
    final second = DatabaseExpiryGuard.onAppResumed(ignoreRecentCheck: true);
    await second;

    expect(asked, 1);

    release.complete(true);
    await first;

    expect(asked, 1);
    expect(signedOut, 1);
  });

  test('a sign-out that throws does not leave the guard stuck', () async {
    expired = true;
    DatabaseExpiryGuard.signOut = () async {
      signedOut++;
      throw StateError('storage is gone');
    };

    await DatabaseExpiryGuard.onAppResumed();
    expect(signedOut, 1);

    // Not stuck "running": the next call gets as far as asking again.
    await DatabaseExpiryGuard.onAppResumed(ignoreRecentCheck: true);
    expect(asked, 2);
    expect(signedOut, 2);
  });

  test('reset forgets the last check', () async {
    await DatabaseExpiryGuard.onAppResumed();
    DatabaseExpiryGuard.reset();

    DatabaseExpiryGuard.isSignedIn = () async => true;
    DatabaseExpiryGuard.check = () async {
      asked++;
      return false;
    };
    await DatabaseExpiryGuard.onAppResumed();

    expect(asked, 2);
  });
}
