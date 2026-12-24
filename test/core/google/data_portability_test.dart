import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/google/data_portability.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _client = GoogleOAuthClient(
  '1234-abc.apps.googleusercontent.com',
  'segreto-di-prova',
);

void main() {
  late Directory home;
  late GoogleStore store;
  late List<http.Request> sent;
  var now = DateTime(2026, 12, 24, 10);

  setUp(() async {
    home = Directory.systemTemp.createTempSync('portability');
    store = GoogleStore(home.path);
    sent = [];
    now = DateTime(2026, 12, 24, 10);
    await store.writeClient(_client);
  });
  tearDown(() => home.deleteSync(recursive: true));

  /// The browser that comes back with [query], after a stranger's request.
  Future<bool> Function(Uri) browser(Map<String, String> query) => (url) async {
    final back = Uri.parse(url.queryParameters['redirect_uri']!);
    unawaited(() async {
      final client = HttpClient();
      Future<int> get(Map<String, String> q) async {
        final r = await (await client.getUrl(
          back.replace(queryParameters: q),
        )).close();
        await r.drain<void>();
        return r.statusCode;
      }

      expect(await get({'code': 'rubato', 'state': 'altro'}), 404);
      expect(
        await get({...query, 'state': url.queryParameters['state']!}),
        200,
      );
      client.close();
    }());
    expect(url.host, 'accounts.google.com');
    expect(back.host, '127.0.0.1');
    expect(url.queryParameters['scope'], kPlaySubscriptionsScope);
    expect(url.queryParameters['include_granted_scopes'], 'false');
    expect(url.queryParameters['code_challenge_method'], 'S256');
    return true;
  };

  DataPortability api(
    FutureOr<http.Response> Function(http.Request r) answer, {
    Map<String, String> back = const {'code': 'codice'},
    Duration limit = const Duration(seconds: 5),
  }) => DataPortability(
    home: home.path,
    openUrl: browser(back),
    now: () => now,
    signInLimit: limit,
    client: MockClient((r) async {
      sent.add(r);
      return answer(r);
    }),
  );

  http.Response json(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status);

  test(
    'signs in, asks, waits, downloads and gives the permission back',
    () async {
      var ready = false;
      final p = api((r) {
        if (r.url.path == '/token') {
          return json({
            'access_token': 'accesso-${sent.length}',
            if (r.bodyFields['grant_type'] == 'authorization_code')
              'refresh_token': 'rinnovo-lungo',
            'expires_in': 3600,
          });
        }
        if (r.url.host == 'storage.googleapis.com') {
          return http.Response('[]', 200);
        }
        if (r.url.path.endsWith(':initiate')) {
          return json({'archiveJobId': 'job-1'});
        }
        if (r.url.path.endsWith('/portabilityArchiveState')) {
          return json(
            ready
                ? {
                    'state': 'COMPLETE',
                    'urls': ['https://storage.googleapis.com/x.zip?firma=1'],
                  }
                : {'state': 'IN_PROGRESS'},
          );
        }
        return json({});
      });
      await p.start(page: 'Fatto');
      expect(p.waiting, isTrue);
      expect(sent.first.bodyFields['code'], 'codice');
      expect(jsonDecode(sent[1].body), {
        'resources': ['play.subscriptions'],
      });
      expect(store.knownSecrets(), containsAll(['accesso-1', 'rinnovo-lungo']));
      expect(await p.check(), isNull);

      // An hour later the permission is renewed first.
      now = now.add(const Duration(hours: 2));
      ready = true;
      expect((await p.check())!.single, utf8.encode('[]'));
      final storage = sent.singleWhere(
        (r) => r.url.host == 'storage.googleapis.com',
      );
      expect(storage.headers, isNot(contains('authorization')));
      expect(sent.last.url.path, '/v1/authorization:reset');
      expect(p.waiting, isFalse);
      expect(store.readPortability(), isNull);
    },
  );

  Matcher fails(PortabilityProblem p) => throwsA(
    isA<PortabilityException>().having((e) => e.problem, 'problem', p),
  );

  test('a no in the browser, and nobody at the browser', () async {
    await expectLater(
      api((_) => json({}), back: {'error': 'access_denied'}).start(page: ''),
      fails(PortabilityProblem.refused),
    );
    final p = DataPortability(
      home: home.path,
      openUrl: (_) async => true,
      signInLimit: const Duration(milliseconds: 50),
      client: MockClient((_) async => json({})),
    );
    await expectLater(p.start(page: ''), fails(PortabilityProblem.refused));
  });

  test('the API that is off is told apart', () async {
    final p = api(
      (r) => r.url.path == '/token'
          ? json({'access_token': 'a', 'expires_in': 3600})
          : json({
              'error': {
                'message': 'Data Portability API has not been used in project',
              },
            }, 403),
    );
    await expectLater(p.start(page: ''), fails(PortabilityProblem.apiOff));
    expect(p.waiting, isFalse);
  });

  test('without a client there is nothing to open', () async {
    store.dir.deleteSync(recursive: true);
    await expectLater(
      api((_) => json({})).start(page: ''),
      fails(PortabilityProblem.noClient),
    );
  });

  test('downloads only from Google', () async {
    await store.writePortability({
      'access': 'a',
      'until': now.add(const Duration(hours: 1)).toIso8601String(),
      'job': 'j',
    });
    final p = api(
      (_) => json({
        'state': 'COMPLETE',
        'urls': ['https://esempio.test/x.zip'],
      }),
    );
    await expectLater(p.check(), fails(PortabilityProblem.failed));
  });
}
