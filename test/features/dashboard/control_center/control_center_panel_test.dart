import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_app.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_panel.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:brainiac_plus/features/dashboard/screens/panel_window.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/find_tooltip.dart';
import 'control_center_fixtures.dart';

class _Calls {
  int closed = 0;
  int openedApp = 0;
  int quit = 0;
  final routes = <String>[];
  final projects = <String>[];
  final cancelled = <String>[];
}

Future<_Calls> _pump(
  WidgetTester tester,
  ControlPulse? pulse, {
  Size size = kControlCenterWindowSize,
  Locale locale = const Locale('it'),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final calls = _Calls();
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: ControlCenterPanel(
        pulse: pulse,
        now: () => fixtureNow,
        onClose: () => calls.closed++,
        onOpenApp: () => calls.openedApp++,
        onOpenRoute: calls.routes.add,
        onOpenProject: calls.projects.add,
        onCancelTask: calls.cancelled.add,
        onQuit: () => calls.quit++,
      ),
    ),
  );
  await tester.pump();
  return calls;
}

void main() {
  testWidgets('shows the machine: the three numbers, their state in a word '
      'and a fact each', (tester) async {
    await _pump(tester, busyPulse());

    expect(find.text('CPU'), findsOneWidget);
    expect(find.text('RAM'), findsOneWidget);
    expect(find.text('GPU'), findsOneWidget);
    expect(find.text('23%', findRichText: true), findsOneWidget);
    expect(find.text('62%', findRichText: true), findsOneWidget);
    expect(find.text('91%', findRichText: true), findsOneWidget);
    expect(find.text('54 °C'), findsOneWidget);
    expect(find.text('39,6 GB / 64 GB'), findsOneWidget);
    // The GPU's memory as two mini bars, the borrowed RAM apart.
    expect(find.byKey(const ValueKey('cc.gpu.pools')), findsOneWidget);
    expect(find.text('VRAM'), findsOneWidget);
    expect(find.text('Prestito'), findsOneWidget);
    expect(find.text('67%'), findsOneWidget);
    expect(find.text('812 GB liberi di 2 TB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a GPU that does not say reads «—», never a zero', (
    tester,
  ) async {
    await _pump(tester, quietPulse());

    expect(find.text('—', findRichText: true), findsWidgets);
    expect(find.text('0%', findRichText: true), findsNothing);
  });

  testWidgets('the engine, its model and the speed of the answer in the '
      'header', (tester) async {
    await _pump(tester, busyPulse());

    expect(find.text('Centro di controllo'), findsOneWidget);
    expect(find.text('Qwen · qwen3.8-27b'), findsOneWidget);
    expect(find.text('41 tok/s'), findsOneWidget);
    // Someone is waiting for an answer: that wins over «Al lavoro».
    expect(find.text('Serve te'), findsOneWidget);
  });

  testWidgets('lists the agents with their project, state and a way to '
      'stop them', (tester) async {
    final calls = await _pump(tester, busyPulse());

    expect(find.text('Aggiungi il gamepad al menu principale'), findsOneWidget);
    expect(
      find.text('rete7 · in corso · 12 passi · 12 min fa'),
      findsOneWidget,
    );
    expect(
      find.text('Autopilota · segmento 2 di 8 · 12 di 90 min'),
      findsOneWidget,
    );
    expect(find.text('rete7 · in coda'), findsOneWidget);
    expect(find.text('Risposta della chat'), findsOneWidget);

    await tester.tap(
      findTooltip('Ferma «Aggiungi il gamepad al menu principale»'),
    );
    expect(calls.cancelled, ['bgtask:1']);

    // The one waiting for an answer is answered in the app, not stopped
    // from here.
    expect(
      findTooltip('Ferma «Approva il piano di migrazione del database»'),
      findsNothing,
    );
  });

  testWidgets('a tap on a task opens the runs in the app', (tester) async {
    final calls = await _pump(tester, busyPulse());

    await tester.tap(find.text('Aggiungi il gamepad al menu principale'));
    expect(calls.routes, [AppRoutes.agentRuns]);
  });

  testWidgets('the projects at work open in the app', (tester) async {
    final calls = await _pump(tester, busyPulse());

    await tester.scrollUntilVisible(find.text('PROGETTI AL LAVORO'), 120);
    final chip = findTooltip('Apri il progetto rete7');
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    expect(calls.projects, ['/home/c/progetti/rete7']);
  });

  testWidgets('what ended a moment ago, and who is connected', (tester) async {
    await _pump(tester, busyPulse());

    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump();
    expect(find.text('Riordina le dipendenze del gateway'), findsOneWidget);
    expect(find.text('BrainiacPlus · finito · 8 min fa'), findsOneWidget);
    expect(find.text('Pixel di Salvo'), findsOneWidget);
    expect(find.text('Claude Code'), findsOneWidget);
  });

  testWidgets('a gauge opens its page of the machine', (tester) async {
    final calls = await _pump(tester, busyPulse());

    await tester.tap(find.text('GPU'));
    await tester.tap(find.text('RAM'));
    await tester.tap(find.text('812 GB liberi di 2 TB'));
    expect(calls.routes, [
      AppRoutes.gpuDetail,
      AppRoutes.ramDetail,
      AppRoutes.diskDetail,
    ]);
  });

  testWidgets('with nothing going on it says so, and «Esci» quits at once', (
    tester,
  ) async {
    final calls = await _pump(tester, quietPulse());

    expect(find.text('Tutto tranquillo'), findsOneWidget);
    expect(find.text('Nessun agente al lavoro'), findsOneWidget);
    expect(find.text('PROGETTI AL LAVORO'), findsNothing);
    expect(find.text('COLLEGATI'), findsNothing);

    await tester.tap(find.text('Esci'));
    expect(calls.quit, 1);
  });

  testWidgets('«Esci» with work going on says what it cuts and asks again', (
    tester,
  ) async {
    final calls = await _pump(tester, busyPulse());

    await tester.tap(find.text('Esci'));
    await tester.pump();
    expect(calls.quit, 0);
    expect(find.text('Uscendo interrompi 3 lavori in corso.'), findsOneWidget);

    await tester.tap(find.text('Annulla'));
    await tester.pump();
    expect(find.text('Apri BrainiacPlus'), findsOneWidget);
    expect(calls.quit, 0);

    await tester.tap(find.text('Esci'));
    await tester.pump();
    await tester.tap(find.text('Esci e interrompi'));
    expect(calls.quit, 1);
  });

  testWidgets('the footer opens the app and the agents; the X closes', (
    tester,
  ) async {
    final calls = await _pump(tester, quietPulse());

    await tester.tap(find.text('Apri BrainiacPlus'));
    await tester.tap(find.text('Agenti'));
    await tester.tap(findTooltip('Chiudi'));
    expect(calls.openedApp, 1);
    expect(calls.routes, [AppRoutes.agentRuns]);
    expect(calls.closed, 1);
  });

  testWidgets('before the app has spoken it says it is connecting', (
    tester,
  ) async {
    await _pump(tester, null);

    expect(find.text('In collegamento con BrainiacPlus…'), findsOneWidget);
    expect(find.text('Apri BrainiacPlus'), findsOneWidget);
  });

  testWidgets('fits a short screen and a longer language without overflow', (
    tester,
  ) async {
    await _pump(
      tester,
      busyPulse(),
      size: const Size(452, 520),
      locale: const Locale('pt'),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Central de controle'), findsOneWidget);

    await tester.tap(find.text('Sair'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('ControlCenterApp', () {
    const channel = MethodChannel('test/control_center_app');
    late List<MethodCall> sent;

    setUp(() {
      sent = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            sent.add(call);
            return null;
          });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Future<void> fromRunner(
      WidgetTester tester,
      String method, [
      Object? arguments,
    ]) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, arguments),
        ),
        (_) {},
      );
      await tester.pump();
    }

    Future<void> pumpApp(WidgetTester tester) async {
      tester.view.physicalSize = kControlCenterWindowSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const ControlCenterApp(channel: channel));
      await tester.pump();
    }

    testWidgets('draws the pulse the app sends, in the app\'s language', (
      tester,
    ) async {
      await pumpApp(tester);
      // Nothing from the app yet: it waits, in the system's language.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await fromRunner(tester, ControlCenterWire.pulse, busyPulse().toJson());
      expect(find.text('Qwen · qwen3.8-27b'), findsOneWidget);
      expect(find.text('Centro di controllo'), findsOneWidget);

      await fromRunner(tester, ControlCenterWire.pulse, {
        ...busyPulse().toJson(),
        'language': 'en',
      });
      await tester.pump();
      expect(find.text('Control center'), findsOneWidget);
      expect(find.text('Open BrainiacPlus'), findsOneWidget);
    });

    testWidgets('hidden, the panel is taken down; shown, it comes back with '
        'what it knew', (tester) async {
      await pumpApp(tester);
      await fromRunner(tester, ControlCenterWire.pulse, busyPulse().toJson());

      await fromRunner(tester, ControlCenterWire.closed);
      expect(find.byType(ControlCenterPanel), findsNothing);

      await fromRunner(tester, ControlCenterWire.shown);
      expect(find.text('Qwen · qwen3.8-27b'), findsOneWidget);
    });

    testWidgets('its buttons become requests: to the runner for the windows, '
        'to the app for the rest', (tester) async {
      await pumpApp(tester);
      await fromRunner(tester, ControlCenterWire.pulse, busyPulse().toJson());

      await tester.tap(
        findTooltip('Ferma «Aggiungi il gamepad al menu principale»'),
      );
      await tester.tap(find.text('GPU'));
      await tester.tap(find.text('Apri BrainiacPlus'));
      await tester.tap(findTooltip('Chiudi'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(
        [for (final c in sent) '${c.method} ${c.arguments}'],
        [
          'action {name: cancelTask, id: bgtask:1}',
          'action {name: openRoute, route: ${AppRoutes.gpuDetail}}',
          'showMain null',
          'showMain null',
          'hide null',
          'hide null',
        ],
      );
    });

    testWidgets('the window the runner starts with {"panel":"control"} is '
        'this one', (tester) async {
      tester.view.physicalSize = kControlCenterWindowSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        PanelWindowApp.fromArgument('{"panel":"control"}'),
      );
      await tester.pump();

      expect(find.byType(ControlCenterApp), findsOneWidget);
      expect(find.textContaining('non sa cosa mostrare'), findsNothing);
    });
  });
}
