import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/features/phone/phone_haptics.dart';
import 'package:brainiac_plus/features/phone/phone_pairing_store.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'projects/phone_session_fakes.dart';

const _pairedH = SavedPairing(
  host: '192.168.0.103',
  port: 9465,
  name: 'Pixel',
  deviceId: '7f3a9c1e',
  token: 'tok',
  tokenHosts: ['192.168.0.103:9465'],
  fingerprint: 'fp',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('un tocco leggero chiede un riscontro tattile leggero', () async {
    await phoneTapFeedback();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'HapticFeedback.vibrate');
    expect(calls.single.arguments, 'HapticFeedbackType.lightImpact');
  });

  test('se il sistema non ha vibrazione, non lancia e non fa nulla', () async {
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      throw PlatformException(code: 'unavailable', message: 'nessun motore');
    });

    await expectLater(phoneTapFeedback(), completes);
    expect(calls, hasLength(1));
  });

  testWidgets('B1: l\'invio vibra una volta; a campo vuoto non vibra', (
    tester,
  ) async {
    final client = FakeSessionClient();
    client.handlers['chat.read'] = (_) async => {'messages': [], 'more': false};
    client.handlers['focus.get'] = (_) async => {
      'project': null,
      'busy': false,
    };
    client.handlers['chat.send'] = (_) async => {'ok': true};
    SharedPreferences.setMockInitialValues({
      'phone_pairing': jsonEncode({
        'host': '192.168.0.103',
        'port': 9465,
        'name': 'Pixel',
        'deviceId': '7f3a9c1e',
        'token': 'tok',
        'tokenHosts': ['192.168.0.103:9465'],
        'fingerprint': 'fp',
      }),
    });
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          phoneSessionClientProvider.overrideWithValue(client),
          phonePairingStoreProvider.overrideWithValue(FakeStore(_pairedH)),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) {
              unawaited(ref.read(phoneLinkProvider.notifier).refresh());
              return const PhoneChatView(
                project: '/work/rete7',
                projectName: 'rete7',
                sessionId: 'b',
                title: 'Chat',
                follow: false,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final vibrations = <MethodCall>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') vibrations.add(call);
      return null;
    });

    // A campo vuoto: nessun invio, nessuna vibrazione.
    await tester.tap(find.byKey(const ValueKey('phone.chat.send')));
    await tester.pumpAndSettle();
    expect(vibrations, isEmpty);

    await tester.enterText(
      find.byKey(const ValueKey('phone.chat.input')),
      'Ciao',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('phone.chat.send')));
    await tester.pumpAndSettle();

    expect(vibrations, hasLength(1));
    expect(vibrations.single.arguments, 'HapticFeedbackType.lightImpact');
  });
}
