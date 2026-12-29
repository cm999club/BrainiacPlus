import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/echo/echo_link.dart';
import 'package:brainiac_plus/core/echo/echo_models.dart';
import 'package:brainiac_plus/core/echo/echo_store.dart';
import 'package:brainiac_plus/core/echo/io/echo_discovery.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/features/connections/echo/echo_card.dart';
import 'package:brainiac_plus/features/connections/echo/echo_device_tile.dart';
import 'package:brainiac_plus/features/connections/echo/echo_guide.dart';
import 'package:brainiac_plus/features/connections/echo/echo_hub.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Brain implements EchoBrain {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A hub that shows [state] and writes down what the card asks.
class _Hub extends EchoHub {
  _Hub(List<EchoEntry> entries)
    : super(store: null, brain: _Brain(), find: () async => const []) {
    state = entries;
  }

  final asked = <String>[];

  @override
  void setVolume(String id, double volume) => asked.add('volume');
  @override
  void setMuted(String id, bool muted) => asked.add('muted $muted');
  @override
  void setWakeWords(String id, List<String> words) =>
      asked.add('words ${words.join(',')}');
  @override
  Future<bool> forget(String id) async {
    asked.add('forget');
    return false;
  }

  @override
  Future<int> announce(String text, {String? to}) async {
    asked.add('say $text${to == null ? '' : ' to $to'}');
    return 1;
  }
}

void main() {
  late Directory home;
  late List<FoundEcho> network;
  final opened = <Uri>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('echo_card');
    network = [];
    opened.clear();
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<void> pump(
    WidgetTester tester, {
    bool ears = true,
    double width = 900,
    EchoHub? hub,
    HostOs os = HostOs.linux,
  }) async {
    tester.view.physicalSize = Size(width, 4200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          echoHomeProvider.overrideWithValue(home.path),
          echoFinderProvider.overrideWithValue(() async => network),
          echoVoiceReadyProvider.overrideWithValue((ears: ears, voice: true)),
          hostOsProvider.overrideWithValue(os),
          if (hub != null) echoHubProvider.overrideWith((ref) => hub),
          githubOpenUrlProvider.overrideWithValue((url) async {
            opened.add(url);
            return true;
          }),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: EchoCard())),
        ),
      ),
    );
  }

  Finder byKey(String key) => find.byKey(ValueKey(key));

  testWidgets('without an Echo every model is there to choose', (tester) async {
    await pump(tester);
    for (final m in kEchoModels) {
      expect(byKey('echo.model.${m.codename}'), findsOneWidget);
    }
    expect(find.textContaining('RS03QR ·'), findsOneWidget);
    expect(byKey('echo.not.C78MP8'), findsOneWidget);
    expect(byKey('echo.say'), findsNothing);
    expect(byKey('echo.noears'), findsNothing);
    await tester.tap(byKey('echo.open.guide'));
    expect(opened.single.host, 'github.com');
    // Nothing on disk, nothing open: a person without an Echo pays nothing.
    expect(home.listSync(), isEmpty);
  });

  testWidgets('the code under the Echo says which it is', (tester) async {
    await pump(tester);
    await tester.enterText(byKey('echo.code'), 'c78 mp8');
    await tester.pump();
    expect(find.textContaining('non c\'è ancora un modo'), findsOneWidget);
    expect(byKey('echo.code.open'), findsNothing);
    await tester.enterText(byKey('echo.code'), 'd9n29t');
    await tester.pump();
    await tester.tap(byKey('echo.code.open'));
    await tester.pumpAndSettle();
    expect(find.text('Prepara il tuo Echo Dot 3'), findsOneWidget);
    expect(byKey('echo.guide.risk'), findsOneWidget);
  });

  testWidgets('a guide goes step by step and remembers', (tester) async {
    await pump(tester, width: 420);
    await tester.tap(byKey('echo.model.donut'));
    await tester.pumpAndSettle();
    for (final step in [EchoStep.code, EchoStep.alone, EchoStep.pc]) {
      await tester.tap(byKey('echo.tick.${step.name}'));
      await tester.pumpAndSettle();
    }
    // The wires, each to its pad, and the red one to none.
    expect(find.text('TM3'), findsOneWidget);
    expect(find.text('TM4'), findsOneWidget);
    expect(find.text('TM5'), findsOneWidget);
    expect(find.textContaining('A niente'), findsOneWidget);
    expect(byKey('echo.open.holder'), findsOneWidget);
    await tester.tap(byKey('echo.step.setup'));
    await tester.pumpAndSettle();
    expect(find.text('scripts/setup.sh donut'), findsOneWidget);
    await tester.tap(byKey('echo.guide.back'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 passi su 8'), findsOneWidget);
    expect(
      (await SharedPreferences.getInstance()).getString(kEchoProgressPref),
      '{"donut":["code","alone","pc"]}',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the last step looks for the Echo', (tester) async {
    await pump(tester);
    await tester.tap(byKey('echo.model.laser'));
    await tester.pumpAndSettle();
    // No guided setup for this one: no command that would not work.
    expect(byKey('echo.step.setup'), findsNothing);
    await tester.tap(byKey('echo.step.link'));
    await tester.pumpAndSettle();
    await tester.tap(byKey('echo.guide.find'));
    await tester.pumpAndSettle();
    expect(byKey('echo.none'), findsOneWidget);
  });

  for (final (os, words, windows) in [
    (HostOs.linux, 'puoi usare questo', false),
    (HostOs.macos, 'Questo è un Mac', false),
    (HostOs.windows, 'Questo è Windows', true),
  ]) {
    testWidgets('on ${os.name} the guide says what this computer can do', (
      tester,
    ) async {
      await pump(tester, os: os);
      await tester.tap(byKey('echo.model.biscuit'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('echo.step.pc'));
      await tester.pumpAndSettle();
      expect(find.textContaining(words), findsOneWidget);
      expect(
        byKey('echo.open.windows'),
        windows ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('a computer that cannot listen says it', (tester) async {
    await pump(tester, ears: false);
    expect(byKey('echo.noears'), findsOneWidget);
  });

  testWidgets('an address outside the home is refused', (tester) async {
    await pump(tester);
    await tester.enterText(byKey('echo.address'), 'example.com');
    await tester.tap(byKey('echo.link'));
    await tester.pump();
    expect(find.textContaining('.local'), findsOneWidget);
  });

  testWidgets('the network is searched on request', (tester) async {
    await pump(tester);
    await tester.tap(byKey('echo.find'));
    await tester.pump();
    await tester.pump();
    expect(byKey('echo.none'), findsOneWidget);
    network = [
      (
        name: 'Echo cucina',
        node: 'echo-cucina',
        host: '192.168.1.40',
        port: 26053,
        hasKey: true,
      ),
    ];
    await tester.tap(byKey('echo.find'));
    await tester.pump();
    await tester.pump();
    expect(byKey('echo.found.192.168.1.40'), findsOneWidget);
    expect(find.textContaining('ha già una chiave'), findsOneWidget);
  });

  testWidgets('narrow, a linked Echo fits and can be renamed', (tester) async {
    // A closed port of this machine: the link fails at once.
    await tester.runAsync(
      () => EchoStore(home.path).write([
        EchoDevice(
          name: 'Cucina',
          host: '127.0.0.1',
          port: 1,
          key: Uint8List(32),
          model: 'Echo Dot 2',
        ),
      ]),
    );
    await pump(tester, width: 420);
    final id = EchoStore(home.path).read().single.id;
    expect(find.text('Cucina'), findsOneWidget);
    expect(byKey('echo.volume.$id'), findsNothing);
    await tester.tap(byKey('echo.rename.$id'));
    await tester.pump();
    await tester.enterText(byKey('echo.name.$id'), 'Salotto');
    await tester.runAsync(() async {
      await tester.tap(byKey('echo.rename.$id'));
      for (var i = 0; i < 50; i++) {
        if (EchoStore(home.path).read().single.name == 'Salotto') break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pump();
    expect(EchoStore(home.path).read().single.name, 'Salotto');
    expect(find.text('Salotto'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an Echo online is driven from its tile', (tester) async {
    final device = EchoDevice(
      name: 'Cucina',
      host: '192.168.1.40',
      port: 26053,
      key: Uint8List(32),
      model: 'Echo Dot 2',
    );
    final id = device.id;
    final hub = _Hub([
      EchoEntry(
        device,
        link: EchoLinkState.online,
        status: const EchoStatus(
          volume: 0.4,
          muted: false,
          wakeWords: [(id: 'a', name: 'Alexa'), (id: 'b', name: 'Computer')],
          activeWakeWords: ['a'],
        ),
      ),
    ]);
    await pump(tester, width: 420, hub: hub);
    expect(tester.takeException(), isNull);
    await tester.tap(byKey('echo.volume.$id'));
    await tester.tap(byKey('echo.mic.$id'));
    await tester.tap(byKey('echo.wake.$id.b'));
    await tester.tap(byKey('echo.web.$id'));
    await tester.enterText(byKey('echo.say'), 'a tavola');
    await tester.tap(byKey('echo.say.go'));
    await tester.pumpAndSettle();
    expect(opened.single, Uri.parse('http://192.168.1.40:28931/'));
    expect(byKey('echo.said'), findsOneWidget);
    // Forgetting asks first, and says when the Echo keeps the key.
    await tester.tap(byKey('echo.forget.$id'));
    await tester.pumpAndSettle();
    expect(hub.asked, ['volume', 'muted true', 'words b', 'say a tavola']);
    await tester.tap(byKey('echo.forget.go'));
    await tester.pumpAndSettle();
    expect(hub.asked.last, 'forget');
    expect(byKey('echo.note'), findsOneWidget);
  });

  testWidgets('an announcement goes to one room or to all', (tester) async {
    EchoEntry echo(String name, String host, int n) => EchoEntry(
      EchoDevice(
        name: name,
        host: host,
        port: 26053,
        key: Uint8List(32)..[0] = n,
      ),
      link: EchoLinkState.online,
    );
    final kitchen = echo('Cucina', '192.168.1.40', 1);
    final hub = _Hub([kitchen, echo('Salotto', '192.168.1.41', 2)]);
    await pump(tester, hub: hub);
    Future<void> say(String text) async {
      await tester.enterText(byKey('echo.say'), text);
      await tester.tap(byKey('echo.say.go'));
      await tester.pumpAndSettle();
    }

    await say('a tavola');
    await tester.tap(byKey('echo.say.to.${kitchen.device.id}'));
    await tester.pumpAndSettle();
    await say('spegni il forno');
    expect(hub.asked, [
      'say a tavola',
      'say spegni il forno to ${kitchen.device.id}',
    ]);
  });

  test('an Echo always has a wake word, and never too many', () {
    expect(pickWakeWords(['alexa'], 'alexa', false, 2), ['alexa']);
    expect(pickWakeWords(['alexa'], 'echo', true, 2), ['alexa', 'echo']);
    expect(pickWakeWords(['alexa', 'echo'], 'computer', true, 2), [
      'echo',
      'computer',
    ]);
    expect(pickWakeWords(['alexa'], 'echo', true, 1), ['echo']);
  });
}
