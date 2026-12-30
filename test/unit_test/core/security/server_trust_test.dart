import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_barcode/core/security/server_trust.dart';
import 'package:mobo_barcode/core/security/untrusted_certificate_dialog.dart';
import 'package:mobo_barcode/features/login/services/totp_http_login_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Against a real TLS server with a self-signed certificate, made with the
/// `openssl` command so that no private key is kept in the repository.
void main() {
  late Directory dir;
  late HttpServer server;
  late int requests;
  var asked = <UntrustedCertificate>[];

  Future<SecurityContext> certificate(String name) async {
    final result = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2', //
      '-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost',
      '-keyout', '${dir.path}/$name.key', '-out', '${dir.path}/$name.crt',
    ]);
    if (result.exitCode != 0) fail('openssl: ${result.stderr}');
    return SecurityContext()
      ..useCertificateChain('${dir.path}/$name.crt')
      ..usePrivateKey('${dir.path}/$name.key');
  }

  Future<HttpServer> serve(SecurityContext context, {int port = 0}) async {
    final server = await HttpServer.bindSecure('localhost', port, context);
    server.listen((request) async {
      requests++;
      await request.drain<void>();
      request.response.write(
        jsonEncode({
          'result': ['demo'],
        }),
      );
      await request.response.close();
    }, onError: (_) {});
    return server;
  }

  void answer(bool approve) => ServerTrust.onUntrusted = (certificate) async {
    asked.add(certificate);
    return approve;
  };

  /// Looks up the databases of the server on [port], as the sign-in does.
  Future<List<String>> connect([int? port]) {
    final uri = Uri.parse('https://localhost:${port ?? server.port}/');
    return ServerTrust.withApproval(uri, () async {
      final client = HttpClient();
      try {
        final response = await (await client.postUrl(uri)).close();
        final body = jsonDecode(await response.transform(utf8.decoder).join());
        return ((body as Map)['result'] as List).cast<String>();
      } finally {
        client.close(force: true);
      }
    });
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('server_trust_');
    asked = [];
    requests = 0;
    server = await serve(await certificate('first'));
    await ServerTrust.install();
  });

  tearDown(() async {
    HttpOverrides.global = null;
    ServerTrust.onUntrusted = null;
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('refused when nobody can be asked', () async {
    await expectLater(connect(), throwsA(isA<HandshakeException>()));
    expect(requests, 0);
  });

  test('refused when the user declines, and asked again next time', () async {
    answer(false);

    await expectLater(connect(), throwsA(isA<UntrustedCertificateException>()));
    await expectLater(connect(), throwsA(isA<UntrustedCertificateException>()));

    expect(requests, 0);
    expect(asked, hasLength(2));
  });

  test('approving connects at once, and is remembered', () async {
    answer(true);

    expect(await connect(), ['demo']);
    await ServerTrust.load();
    expect(await connect(), ['demo']);

    expect(asked, hasLength(1));
    expect(asked.single.server, 'localhost:${server.port}');
    expect(asked.single.isReplacement, isFalse);
  });

  test('another certificate on an approved server is not accepted', () async {
    answer(true);
    await connect();
    final port = server.port;
    await server.close(force: true);
    server = await serve(await certificate('second'), port: port);
    answer(false);

    await expectLater(connect(), throwsA(isA<UntrustedCertificateException>()));

    expect(asked.last.isReplacement, isTrue);
    expect(requests, 1);
  });

  test('an approval does not carry over to another server', () async {
    answer(true);
    await connect();
    final other = await serve(await certificate('first'));
    addTearDown(() => other.close(force: true));
    answer(false);

    await expectLater(
      connect(other.port),
      throwsA(isA<UntrustedCertificateException>()),
    );
  });

  test('withdrawing an approval refuses the server again', () async {
    answer(true);
    await connect();
    await ServerTrust.forget('localhost:${server.port}');
    answer(false);

    await expectLater(connect(), throwsA(isA<UntrustedCertificateException>()));
  });

  test('the two-factor sign-in sends nothing to an unapproved server', () async {
    final client = OdooTotpHttpClient(
      serverUrl: 'https://localhost:${server.port}',
      database: 'demo',
    );
    addTearDown(client.close);

    await expectLater(
      client.begin(login: 'admin', password: 'secret'),
      throwsA(isA<HandshakeException>()),
    );
    expect(requests, 0);
  });

  testWidgets('the dialog shows the fingerprint and defaults to no', (
    tester,
  ) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<bool>(
              context: context,
              builder: (_) => const UntrustedCertificateDialog(
                certificate: UntrustedCertificate(
                  server: 'odoo.test:443',
                  fingerprint: 'AA:BB',
                  isReplacement: false,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('AA:BB'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });
}
