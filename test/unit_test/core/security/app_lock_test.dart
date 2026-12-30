import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:mobo_barcode/core/security/app_lock.dart';
import 'package:mobo_barcode/core/services/biometric_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockLocalAuth extends Mock implements LocalAuthentication {}

/// With App Lock on, coming back to the app asks for the biometrics or the
/// device password, as opening it does.
void main() {
  late _MockLocalAuth auth;
  late AppLock lock;
  late DateTime now;

  setUpAll(() => registerFallbackValue(const AuthenticationOptions()));

  void prompt(Future<bool> Function() answer) => when(
    () => auth.authenticate(
      localizedReason: any(named: 'localizedReason'),
      options: any(named: 'options'),
    ),
  ).thenAnswer((_) => answer());

  int prompts() => verify(
    () => auth.authenticate(
      localizedReason: any(named: 'localizedReason'),
      options: any(named: 'options'),
    ),
  ).callCount;

  void neverPrompted() => verifyNever(
    () => auth.authenticate(
      localizedReason: any(named: 'localizedReason'),
      options: any(named: 'options'),
    ),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'isLoggedIn': true,
      'biometric_enabled': true,
    });
    auth = _MockLocalAuth();
    when(auth.isDeviceSupported).thenAnswer((_) async => true);
    prompt(() async => true);
    now = DateTime(2026);
    BiometricService.debugLocalAuth = auth;
    lock = AppLock(now: () => now);
  });

  Future<void> leave(WidgetTester tester) async {
    lock.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump();
  }

  Future<void> comeBack(WidgetTester tester) async {
    lock.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
  }

  Future<void> open(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      builder: (_, child) => AppLockGate(lock: lock, child: child!),
      home: const Scaffold(body: TextField()),
    ),
  );

  testWidgets('coming back covers the app until the prompt passes', (
    tester,
  ) async {
    final answer = Completer<bool>();
    prompt(() => answer.future);
    await open(tester);
    await tester.enterText(find.byType(TextField), 'half typed');

    await leave(tester);
    expect(lock.isLocked, isTrue);
    expect(find.text('App locked'), findsOneWidget);

    await comeBack(tester);
    expect(find.text('App locked'), findsOneWidget);

    answer.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('App locked'), findsNothing);
    expect(find.text('half typed'), findsOneWidget);
  });

  testWidgets('a failed prompt stays locked, and can be tried again', (
    tester,
  ) async {
    prompt(() async => false);
    await open(tester);
    await leave(tester);
    await comeBack(tester);

    expect(lock.isLocked, isTrue);
    expect(find.textContaining('not recognised'), findsOneWidget);
    expect(await lock.didPopRoute(), isTrue, reason: 'Back does nothing');

    prompt(() async => true);
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(lock.isLocked, isFalse);
    expect(await lock.didPopRoute(), isFalse);
  });

  testWidgets('what is under the cover cannot be tapped', (tester) async {
    prompt(() async => false);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => AppLockGate(lock: lock, child: child!),
        home: Scaffold(
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
          ),
        ),
      ),
    );
    await tester.tapAt(const Offset(20, 20));
    expect(taps, 1);

    await leave(tester);
    await tester.tapAt(const Offset(20, 20));
    expect(taps, 1);
  });

  for (final (name, prefs) in [
    ('App Lock is off', {'isLoggedIn': true, 'biometric_enabled': false}),
    ('nobody is signed in', {'biometric_enabled': true}),
  ]) {
    testWidgets('no lock while $name', (tester) async {
      SharedPreferences.setMockInitialValues(prefs);
      await leave(tester);
      await comeBack(tester);

      expect(lock.isLocked, isFalse);
      neverPrompted();
    });
  }

  testWidgets('the device password screen is not leaving the app', (
    tester,
  ) async {
    final answer = Completer<bool>();
    prompt(() => answer.future);
    await leave(tester);
    await comeBack(tester);

    // The prompt opens its own screen, then closes it again.
    await leave(tester);
    answer.complete(true);
    await tester.pump();
    await comeBack(tester);

    expect(lock.isLocked, isFalse);
    expect(prompts(), 1);
  });

  testWidgets('nor is it while the app is being opened', (tester) async {
    // The cold start asks before this lock has covered anything.
    final answer = Completer<bool>();
    prompt(() => answer.future);
    final opening = BiometricService.unlock();
    await tester.pump();

    await leave(tester);
    answer.complete(true);
    await opening;
    await comeBack(tester);

    expect(lock.isLocked, isFalse);
    expect(prompts(), 1);
  });

  testWidgets('the lock screen at the start is not covered by a second one', (
    tester,
  ) async {
    AppLock.isOpening = true;
    addTearDown(() => AppLock.isOpening = false);

    await leave(tester);
    await comeBack(tester);

    expect(lock.isLocked, isFalse);
    neverPrompted();
  });

  testWidgets('a phone whose screen lock was removed is let in, and the app '
      'lock is switched off', (tester) async {
    await leave(tester);
    when(auth.isDeviceSupported).thenAnswer((_) async => false);
    await comeBack(tester);

    expect(lock.isLocked, isFalse);
    expect(await BiometricService.isBiometricEnabled(), isFalse);
  });

  testWidgets('a check that breaks keeps the app locked', (tester) async {
    await leave(tester);
    when(auth.isDeviceSupported).thenThrow(PlatformException(code: 'broken'));
    await comeBack(tester);

    expect(lock.isLocked, isTrue);
    expect(await BiometricService.isBiometricEnabled(), isTrue);
  });

  testWidgets('neither is the camera or a file picker', (tester) async {
    final photo = Completer<String>();
    final picked = AppLock.errand(() => photo.future);
    await leave(tester);
    now = now.add(const Duration(minutes: 1));
    photo.complete('photo');
    await comeBack(tester);

    expect(await picked, 'photo');
    expect(lock.isLocked, isFalse);
    neverPrompted();

    // The next time the user leaves counts again.
    prompt(() async => false);
    await leave(tester);
    expect(lock.isLocked, isTrue);
  });

  testWidgets('unless it was left open for long', (tester) async {
    prompt(() async => false);
    final photo = Completer<String>();
    unawaited(AppLock.errand(() => photo.future));
    await leave(tester);
    now = now.add(const Duration(minutes: 3));
    await comeBack(tester);

    expect(lock.isLocked, isTrue);
    photo.complete('');
    await tester.pump();
  });
}
