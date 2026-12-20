import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:brainiac_plus/features/phone/phone_audio_sender.dart';
import 'package:brainiac_plus/features/phone/phone_channel.dart';
import 'package:brainiac_plus/features/phone/phone_mic_screen.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:brainiac_plus/features/phone/phone_screen_watch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'projects/phone_session_fakes.dart';

import '../../support/find_tooltip.dart';

class _Silent implements AudioSource {
  @override
  Stream<List<int>> get frames => const Stream.empty();
  @override
  bool get isOpen => false;
  @override
  String get label => 'muto';
  @override
  Future<bool> open() async => false;
  @override
  Future<void> close() async {}
}

class _Channel implements PhoneChannel {
  @override
  Future<String?> deviceName() async => null;
  @override
  Future<String?> takeLink() async => null;
  @override
  Stream<String> get links => const Stream.empty();
  @override
  Future<String?> scanQr() async => null;
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> stopSpeak() async {}
  @override
  Future<void> keepScreenOn(bool on) async {}
}

const _paired = {
  'host': '192.168.0.103',
  'port': 9465,
  'code': '',
  'name': 'Pixel di Genna',
  'deviceId': '7f3a9c1e',
  'token': 'tok',
  'tokenHosts': ['192.168.0.103:9465'],
  'fingerprint': 'fp',
  'candidates': <Object?>[],
};

void main() {
  late FakeSessionClient client;

  // Il guard della faccia su Android passa dal canale «SensitiveContent»: qui
  // risponde «non supportato», come sul desktop, così la faccia è al primo
  // fotogramma.
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          SystemChannels.sensitiveContent,
          (call) async =>
              call.method == 'SensitiveContent.isSupported' ? false : null,
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.sensitiveContent, null);
  });

  Future<void> pump(
    WidgetTester tester, {
    bool paired = false,
    bool startInVoice = true,
  }) async {
    SharedPreferences.setMockInitialValues({
      if (paired) 'phone_pairing': jsonEncode(_paired),
    });
    tester.view.physicalSize = const Size(1080, 2412);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    client = FakeSessionClient();
    client.handlers['projects.list'] = (_) async => {
      'projects': [
        {'path': '/work/rete7', 'name': 'rete7', 'kind': 'flutter'},
      ],
    };
    await tester.pumpWidget(
      ProviderScope(
        overrides: [phoneSessionClientProvider.overrideWithValue(client)],
        child: MaterialApp(
          home: PhoneMicScreen(
            startInVoice: startInVoice,
            channel: _Channel(),
            sender: PhoneAudioSender(
              source: _Silent(),
              connect: (_, _) async => throw const SocketException('test'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  group('niente plancia dal telefono', () {
    testWidgets('nessun pulsante della plancia nella barra', (tester) async {
      await pump(tester);
      expect(find.byIcon(Icons.dashboard_outlined), findsNothing);
      expect(findTooltip('Apri comunque la plancia'), findsNothing);
      expect(find.byType(AppBar), findsOneWidget);
      // L'unico pulsante in testata è la schermatura in proiezione: nessuna
      // via verso la plancia, in nessuna forma.
      final actions =
          tester.widget<AppBar>(find.byType(AppBar)).actions ?? const [];
      // La vista conversazione aggiunge il ritorno alla Home, e l'occhio
      // dice quando il computer guarda lo schermo: ma nessuna plancia.
      final buttons = actions.whereType<IconButton>().toList();
      expect(
        actions.where((a) => a is! IconButton && a is! PhoneScreenWatchBadge),
        isEmpty,
      );
      expect(
        buttons.any((a) => a.key == const ValueKey('phone.privacy.toggle')),
        isTrue,
      );
      expect(
        buttons
            .where((a) => a.key != const ValueKey('phone.voice.home'))
            .length,
        1,
      );
    });

    test('nessun file del telefono porta alle rotte della plancia', () {
      final offenders = <String>[];
      for (final f in Directory(
        'lib/features/phone',
      ).listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final text = f.readAsStringSync();
        if (text.contains('AppRoutes') ||
            text.contains('dashboard_screen') ||
            text.contains('pushNamed')) {
          offenders.add(f.path);
        }
      }
      expect(offenders, isEmpty);
    });
  });

  testWidgets('il titolo della barra è chiaro sul fondo scuro', (tester) async {
    await pump(tester);
    final color = tester
        .widget<AppBar>(find.byType(AppBar))
        .titleTextStyle
        ?.color;
    expect(color, isNotNull);
    expect(color!.computeLuminance(), greaterThan(0.8));
  });

  group('schede', () {
    testWidgets('Voce · Progetti, e si parte dalla Voce', (tester) async {
      await pump(tester);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Home'), findsWidgets);
      expect(find.text('Progetti'), findsOneWidget);
      expect(find.text('Scansiona il QR del desktop'), findsOneWidget);
    });

    testWidgets('Progetti senza collegamento rimanda alla Voce', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('Progetti'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Collega il telefono'), findsOneWidget);
      expect(client.connectCalls, 0);
      await tester.tap(find.byKey(const ValueKey('phone.projects.openVoice')));
      await tester.pumpAndSettle();
      expect(find.text('Scansiona il QR del desktop'), findsOneWidget);
    });

    testWidgets('avvio a freddo su Home: un telefono abbinato mostra il '
        'collegamento in vista, sessione aperta', (tester) async {
      await pump(tester, paired: true, startInVoice: false);
      expect(client.connectCalls, 1);
      expect(find.byKey(const ValueKey('phone.link.hero')), findsOneWidget);
    });

    testWidgets('Progetti con il collegamento: apre la sessione e mostra '
        'i progetti', (tester) async {
      await pump(tester, paired: true);
      expect(
        client.connectCalls,
        1,
        reason: 'il primo avvio apre la sessione da sé',
      );
      await tester.tap(find.text('Progetti'));
      await tester.pumpAndSettle();
      expect(client.connectCalls, 1, reason: 'una sola apertura, non due');
      expect(find.text('rete7'), findsOneWidget);
      // Tornando alla Home il microfono è nel suo pulsante, niente si perde.
      await tester.tap(find.text('Home').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('phone.home.mic')), findsOneWidget);
    });
  });

  testWidgets('collegato dopo aver aperto Progetti: tornando alla scheda il '
      'telefono risulta collegato, senza riavviare', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Progetti'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Collega il telefono'), findsOneWidget);

    // Il collegamento si fa dalla Voce e si ricorda.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('phone_pairing', jsonEncode(_paired));
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Progetti'));
    await tester.pumpAndSettle();

    expect(client.connectCalls, 1);
    expect(find.text('rete7'), findsOneWidget);
    expect(find.textContaining('Collega il telefono'), findsNothing);
  });

  group('la Voce una volta collegato', () {
    testWidgets('senza collegamento: scansione in primo piano, campi sotto', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('Scansiona il QR del desktop'), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(3));
    });

    testWidgets('collegato: una carta con il computer e un solo tasto, i '
        'campi sono fuori mano', (tester) async {
      await pump(tester, paired: true);
      expect(find.textContaining('192.168.0.103'), findsWidgets);
      expect(find.textContaining('Pixel di Genna'), findsWidgets);
      expect(find.text('Trasmetti al desktop'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Scansiona il QR del desktop'), findsNothing);
    });

    testWidgets('«Cambia collegamento» riporta i campi e la scansione', (
      tester,
    ) async {
      await pump(tester, paired: true);
      // Il QR nuovo sta nella scheda: la pagina è più lunga.
      await tester.ensureVisible(
        find.byKey(const ValueKey('phone.voice.edit')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('phone.voice.edit')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(3));
      expect(find.text('Scansiona il QR del desktop'), findsOneWidget);
    });
  });

  testWidgets('Home: il microfono è un pulsante che apre la sua finestra; '
      'Apri la conversazione porta alla vista voce', (tester) async {
    await pump(tester, startInVoice: false);
    expect(find.byKey(const ValueKey('phone.home.mic')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.home.mic')));
    await tester.pumpAndSettle();
    expect(find.text('Fermo. Tocca per parlare.'), findsOneWidget);
    expect(find.byKey(const ValueKey('phone.mic.toggle')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.mic.openVoice')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.voice.home')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.voice.home')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('phone.home.mic')), findsOneWidget);
  });

  testWidgets('la finestra del microfono cambia le risposte vocali da lì', (
    tester,
  ) async {
    await pump(tester, startInVoice: false);
    await tester.tap(find.byKey(const ValueKey('phone.home.mic')));
    await tester.pumpAndSettle();
    expect(find.text('Risposte vocali: attive'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone.mic.speakToggle')));
    await tester.pumpAndSettle();
    expect(find.text('Risposte vocali: spente'), findsOneWidget);
  });

  testWidgets(
    'tornando su Attività dal cambio di scheda si rilegge l\'elenco',
    (tester) async {
      await pump(tester, paired: true);
      client.handlers['automations.list'] = (_) async => {
        'canCreate': true,
        'automations': <Object?>[],
      };
      final tabBar = find.byType(NavigationBar);
      Finder dest(String label) =>
          find.descendant(of: tabBar, matching: find.text(label));
      int listed() =>
          client.calls.where((c) => c.$1 == 'automations.list').length;

      await tester.tap(dest('Attività'));
      await tester.pumpAndSettle();
      expect(listed(), 1);

      await tester.tap(dest('Home'));
      await tester.pumpAndSettle();
      await tester.tap(dest('Attività'));
      await tester.pumpAndSettle();

      expect(listed(), 2);
    },
  );

  testWidgets('tornata in primo piano, un collegamento caduto riparte subito', (
    tester,
  ) async {
    await pump(tester, paired: true);
    await tester.pumpAndSettle();
    client.setUp(false);
    await tester.pumpAndSettle();
    final before = client.connectCalls;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(client.connectCalls, greaterThan(before));
  });

  testWidgets('tornata in primo piano con il collegamento già su: niente '
      'riconnessione, che chiuderebbe la sessione', (tester) async {
    await pump(tester, paired: true);
    await tester.pumpAndSettle();
    final before = client.connectCalls;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(client.connectCalls, before);
  });
}
