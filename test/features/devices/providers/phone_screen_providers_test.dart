import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/features/devices/providers/phone_screen_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final png = base64Encode([137, 80, 78, 71]);

  test('a picture arrives with its size and time', () async {
    final asked = <(String, Map<String, Object?>)>[];
    final c = PhoneScreenController((m, p) async {
      asked.add((m, p));
      return {'png': png, 'width': 480, 'height': 1040};
    }, clock: () => DateTime(2026, 12, 3, 21, 4, 7));
    await c.refresh();
    expect(asked.single.$1, 'phone.screen');
    expect(asked.single.$2['width'], kPhoneScreenWidth);
    expect(c.state.png, [137, 80, 78, 71]);
    expect((c.state.width, c.state.height), (480, 1040));
    expect(c.state.at, DateTime(2026, 12, 3, 21, 4, 7));
    expect(c.state.problem, isNull);
    c.dispose();
  });

  test('a failure keeps the last picture and says why', () async {
    var fail = false;
    final c = PhoneScreenController((m, p) async {
      if (fail) throw const SessionRequestError('offline', 'x');
      return {'png': png, 'width': 1, 'height': 2};
    });
    await c.refresh();
    fail = true;
    await c.refresh();
    expect(c.state.png, isNotNull);
    expect(c.state.problem, PhoneScreenProblem.offline);
    c.dispose();
  });

  test('live asks on a timer; an old phone stops it', () async {
    void Function()? tick;
    var calls = 0;
    var old = false;
    final c = PhoneScreenController(
      (m, p) async {
        calls++;
        if (old) throw const SessionRequestError('unknownMethod', 'x');
        return {'png': png};
      },
      every: (d, f) {
        expect(d, kPhoneScreenLiveEvery);
        tick = f;
        return Timer(const Duration(days: 1), () {});
      },
    );
    c.setLive(true);
    await pumpEventQueue();
    expect(c.state.live, isTrue);
    tick!();
    await pumpEventQueue();
    expect(calls, 2);
    old = true;
    tick!();
    await pumpEventQueue();
    expect(c.state.problem, PhoneScreenProblem.unsupported);
    expect(c.state.live, isFalse);
    c.dispose();
  });

  test('the codes a phone gives become problems', () {
    expect(
      problemOf(const SessionRequestError('timeout', '')),
      PhoneScreenProblem.timeout,
    );
    expect(
      problemOf(const SessionRequestError('noScreen', '')),
      PhoneScreenProblem.unsupported,
    );
    expect(problemOf(StateError('x')), PhoneScreenProblem.failed);
  });

  test('PhoneFacts reads phone.info, the maker only once', () {
    final f = PhoneFacts.fromJson({
      'platform': 'android',
      'osVersion': 'x',
      'files': 3,
      'details': {'manufacturer': 'google', 'model': 'Pixel 8', 'sdk': ''},
    });
    expect(f.files, 3);
    expect(f.model, 'Google Pixel 8');
    expect(f.details.containsKey('sdk'), isFalse);
    expect(
      PhoneFacts.fromJson({
        'details': {'manufacturer': 'Samsung', 'model': 'samsung SM-S921B'},
      }).model,
      'samsung SM-S921B',
    );
    expect(const PhoneFacts().model, isNull);
  });
}
