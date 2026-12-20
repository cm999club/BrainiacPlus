import 'dart:convert';

import 'package:brainiac_plus/core/services/github/github_device_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const code = {
    'device_code': 'dev123',
    'user_code': 'ABCD-1234',
    'verification_uri': 'https://github.com/login/device',
    'expires_in': 900,
    'interval': 5,
  };

  /// A flow whose token endpoint answers [answers] in turn; records every
  /// request and every sleep. Time moves by the sleeps.
  ({GithubDeviceFlow flow, List<http.Request> requests, List<Duration> sleeps})
  make(List<Object> answers, {Map<String, Object?> start = code}) {
    final requests = <http.Request>[];
    final sleeps = <Duration>[];
    var now = DateTime.utc(2026, 11, 24);
    var i = 0;
    final client = MockClient((req) async {
      requests.add(req);
      if (req.url.path == '/login/device/code') {
        return http.Response(jsonEncode(start), 200);
      }
      if (req.url.path == '/user') {
        return req.headers['Authorization'] == 'Bearer ghu_ok'
            ? http.Response('{"login":"cm999club"}', 200)
            : http.Response('{}', 401);
      }
      final a = answers[i < answers.length ? i : answers.length - 1];
      i++;
      if (a is Exception) throw a;
      return http.Response(jsonEncode(a), 200);
    });
    final flow = GithubDeviceFlow(
      clientId: 'Iv23test',
      client: client,
      sleep: (d) async {
        sleeps.add(d);
        now = now.add(d);
      },
      now: () => now,
    );
    return (flow: flow, requests: requests, sleeps: sleeps);
  }

  test('start sends only the client id and reads the code', () async {
    final m = make(const []);
    final c = await m.flow.start();
    expect(c.userCode, 'ABCD-1234');
    expect(c.verificationUri, 'https://github.com/login/device');
    expect(c.interval, const Duration(seconds: 5));
    expect(m.requests.single.bodyFields, {'client_id': 'Iv23test'});
    expect(m.requests.single.headers['Accept'], 'application/json');
  });

  test('start refuses a code page outside github.com', () async {
    final m = make(
      const [],
      start: {...code, 'verification_uri': 'https://evil.example/login'},
    );
    expect(m.flow.start(), throwsA(isA<DeviceFlowStartFailed>()));
  });

  test('start explains a disabled device flow', () async {
    final m = make(const [], start: {'error': 'device_flow_disabled'});
    await expectLater(
      m.flow.start(),
      throwsA(
        isA<DeviceFlowStartFailed>().having(
          (e) => e.message,
          'message',
          contains('Device Flow'),
        ),
      ),
    );
  });

  test('pending, slow_down, then granted', () async {
    final m = make([
      {'error': 'authorization_pending'},
      {'error': 'slow_down', 'interval': 10},
      http.ClientException('net'),
      {'access_token': 'ghu_ok', 'token_type': 'bearer'},
    ]);
    final c = await m.flow.start();
    final out = await m.flow.waitForToken(c);
    expect(out, isA<DeviceFlowGranted>());
    out as DeviceFlowGranted;
    expect(out.token, 'ghu_ok');
    expect(out.expiresAt, isNull);
    expect(m.sleeps, const [
      Duration(seconds: 5),
      Duration(seconds: 5),
      Duration(seconds: 10),
      Duration(seconds: 10),
    ]);
    final poll = m.requests[1].bodyFields;
    expect(poll, {
      'client_id': 'Iv23test',
      'device_code': 'dev123',
      'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
    });
    expect(await m.flow.loginOf('ghu_ok'), 'cm999club');
    expect(await m.flow.loginOf('ghu_bad'), isNull);
  });

  test('a token with expires_in carries its expiry', () async {
    final m = make([
      {'access_token': 'ghu_ok', 'expires_in': 28800},
    ]);
    final out =
        await m.flow.waitForToken(await m.flow.start()) as DeviceFlowGranted;
    expect(out.expiresAt, DateTime.utc(2026, 11, 24, 8, 0, 5));
  });

  test('denied, expired, unknown error', () async {
    for (final (answer, type) in [
      ({'error': 'access_denied'}, DeviceFlowDenied),
      ({'error': 'expired_token'}, DeviceFlowExpired),
      ({'error': 'incorrect_client_credentials'}, DeviceFlowFailed),
    ]) {
      final m = make([answer]);
      final out = await m.flow.waitForToken(await m.flow.start());
      expect(out.runtimeType, type);
    }
  });

  test('the code expiring while pending ends the wait', () async {
    final m = make(
      [
        {'error': 'authorization_pending'},
      ],
      start: {...code, 'expires_in': 12},
    );
    final out = await m.flow.waitForToken(await m.flow.start());
    expect(out, isA<DeviceFlowExpired>());
  });

  test('cancelled stops before the next poll', () async {
    final m = make([
      {'error': 'authorization_pending'},
    ]);
    var polls = 0;
    final out = await m.flow.waitForToken(
      await m.flow.start(),
      cancelled: () => ++polls > 2,
    );
    expect(out, isA<DeviceFlowCancelled>());
  });
}
