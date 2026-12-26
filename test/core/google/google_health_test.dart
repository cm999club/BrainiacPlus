import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/google/google_health.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _id = '123456789012-abcdefghijklmnop.apps.googleusercontent.com';

void main() {
  late Directory home;
  final now = DateTime(2026, 12, 26, 12);

  setUp(() {
    home = Directory.systemTemp.createTempSync('ggl_health');
    final store = GoogleStore(home.path);
    store.credentialsDir.createSync(recursive: true);
    store.clientFile.writeAsStringSync(
      '${const GoogleOAuthClient(_id, 'GOCSPX-test-0000').toFileJson()}\n',
    );
    File(
      '${store.credentialsDir.path}/person@example.com.json',
    ).writeAsStringSync(jsonEncode({'refresh_token': 'refresh-value'}));
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<GoogleHealth> run(
    Future<http.Response> Function(http.Request) answer, {
    Set<GoogleService> services = const {GoogleService.gmail},
  }) => GoogleHealthCheck(
    home: home.path,
    client: MockClient(answer),
    now: () => now,
  ).run(services);

  http.Response token([Map<String, Object> more = const {}]) =>
      http.Response(jsonEncode({'access_token': 'access-value', ...more}), 200);

  test('each service says how it stands', () async {
    final asked = <Uri>[];
    final health = await run((r) async {
      if (r.url.path == '/token') {
        expect(r.url.host, 'oauth2.googleapis.com');
        expect(r.bodyFields['refresh_token'], 'refresh-value');
        return token({'refresh_token_expires_in': 86400});
      }
      asked.add(r.url);
      expect(r.headers['authorization'], 'Bearer access-value');
      return switch (r.url.host) {
        'gmail.googleapis.com' => http.Response('{}', 200),
        // A document that is not there: the API is on.
        'docs.googleapis.com' => http.Response('{}', 404),
        'sheets.googleapis.com' => http.Response(
          '{"error":{"details":[{"reason":"SERVICE_DISABLED"}]}}',
          403,
        ),
        'tasks.googleapis.com' => http.Response(
          '{"error":{"details":[{"reason":"ACCESS_TOKEN_SCOPE_INSUFFICIENT"}]}}',
          403,
        ),
        _ => http.Response('busy', 429),
      };
    }, services: GoogleService.defaults);
    expect(health.access, GoogleAccess.ok);
    expect(health.endsAt, now.add(const Duration(days: 1)));
    expect(health.services[GoogleService.gmail], GoogleServiceHealth.ok);
    expect(health.services[GoogleService.docs], GoogleServiceHealth.ok);
    expect(health.apiOff, [GoogleService.sheets]);
    expect(health.noPermission, [GoogleService.tasks]);
    expect(
      health.services[GoogleService.contacts],
      GoogleServiceHealth.unknown,
    );
    expect(health.needsAttention, isTrue);
    expect(asked, hasLength(GoogleService.defaults.length));
  });

  test('the token only goes to Google, over https', () {
    for (final s in GoogleService.values) {
      final url = googleProbeUrl(s);
      expect(url.scheme, 'https');
      expect(url.host, endsWith('.googleapis.com'));
    }
  });

  test('ended access, unknown client, no network', () async {
    Future<GoogleAccess> of(String error, int code) async => (await run(
      (_) async => http.Response(jsonEncode({'error': error}), code),
    )).access;
    expect(await of('invalid_grant', 400), GoogleAccess.expired);
    expect(await of('invalid_client', 401), GoogleAccess.clientRejected);
    expect(await of('internal', 500), GoogleAccess.offline);
    expect(
      (await run((_) async => throw http.ClientException('no'))).access,
      GoogleAccess.offline,
    );
  });

  test(
    'without a token to renew the access is over, nothing is sent',
    () async {
      GoogleStore(home.path).signOut();
      final health = await run((_) async => fail('no request'));
      expect(health.access, GoogleAccess.expired);
    },
  );
}
