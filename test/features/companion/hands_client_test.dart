import 'dart:convert';

import 'package:brainiac_plus/features/companion/hands/hands_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/hands');
  final asked = <Map<String, Object?>>[];
  Object? Function(Map<String, Object?>)? reply;

  setUp(() {
    asked.clear();
    reply = (_) => jsonEncode({'ok': true});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final req = (jsonDecode(call.arguments as String) as Map)
              .cast<String, Object?>();
          expect(
            call.method,
            req['op'] == 'verdict'
                ? HandsClient.verdictMethod
                : HandsClient.method,
          );
          asked.add(req);
          return reply!(req);
        });
  });

  test('sends one JSON request and reads the answer', () async {
    final hands = HandsClient(channel: channel);
    final answer = await hands.call('click', {'x': 10, 'y': 20});
    expect(asked.single, {'op': 'click', 'x': 10, 'y': 20});
    expect(answer['ok'], isTrue);
  });

  test('an error of the extension becomes a HandsError', () async {
    reply = (_) => jsonEncode({'error': 'No window 7.'});
    final hands = HandsClient(channel: channel);
    expect(
      () => hands.call('focus', {'id': 7}),
      throwsA(
        isA<HandsError>().having((e) => e.message, 'message', 'No window 7.'),
      ),
    );
  });

  test('no extension: says how to get it', () async {
    reply = (_) => throw PlatformException(code: 'absent');
    final hands = HandsClient(channel: channel);
    expect(
      () => hands.call('windows'),
      throwsA(
        isA<HandsError>().having(
          (e) => e.message,
          'message',
          contains('Estensioni'),
        ),
      ),
    );
  });

  test('what was pressed on the Core is told also after «Ferma»', () async {
    reply = (r) => r['op'] == 'verdict'
        ? jsonEncode({'request': r['request'], 'yes': true})
        : jsonEncode({'ok': true});
    final hands = HandsClient(channel: channel)..pause();
    expect(await hands.verdict('w'), {'request': 'w', 'yes': true});
    reply = (_) => jsonEncode({'error': 'Nothing was pressed.'});
    expect(await hands.verdict('w'), isNull);
    reply = (_) => throw PlatformException(code: 'absent');
    expect(await hands.verdict('w'), isNull);
  });

  test('after pause it refuses for a while, then works again', () async {
    var now = DateTime(2026, 12, 16, 20);
    final hands = HandsClient(channel: channel, now: () => now);
    hands.pause();
    await Future<void>.delayed(Duration.zero);
    // The extension was told to let go.
    expect(asked.single['op'], 'release');
    expect(hands.paused, isTrue);
    await expectLater(
      hands.call('type', {'text': 'x'}),
      throwsA(isA<HandsError>()),
    );
    now = now.add(kHandsPause);
    expect(hands.paused, isFalse);
    await hands.call('type', {'text': 'x'});
    expect(asked.last['op'], 'type');
  });
}
