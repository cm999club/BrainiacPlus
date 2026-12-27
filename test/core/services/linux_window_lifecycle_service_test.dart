import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/core/app_update/app_update_controller.dart';
import 'package:brainiac_plus/core/app_update/io/app_updater.dart';
import 'package:brainiac_plus/core/app_update/main_news.dart';
import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/linux_window_lifecycle_service.dart';
import 'package:brainiac_plus/core/services/notification_service.dart'
    show navigatorKey;
import 'package:brainiac_plus/core/widgets/main_news_card.dart';
import 'package:brainiac_plus/core/window/close_app_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

// Il pattern di mock qui sotto (tester.binding.defaultBinaryMessenger.
// setMockMethodCallHandler) è quello già verificato in questo repo — vedi
// test/core/debug/error_overlay_test.dart («Copia» mette negli appunti),
// che lo usa su SystemChannels.platform con la stessa identica API.
void main() {
  const channel = MethodChannel('brainiac/window');

  // navigatorKey, non solo un MaterialApp qualunque: senza collegarlo qui
  // come fa main.dart, il context del test non avrebbe un Navigator —
  // esattamente il difetto che questo stesso lavoro ha trovato e corretto
  // (vedi il commento in linux_window_lifecycle_service.dart).
  Future<void> pumpAppWithNavigator(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: SizedBox()),
      ),
    );
    await tester.pump();
  }

  // Simula la chiamata che il lato nativo farebbe su closeRequested —
  // l'unico modo di innescare l'handler che service.start() registra,
  // senza toccare davvero GTK.
  //
  // MAI attenderla quando il dialogo dovrà comparire: il messenger di test
  // aspetta che l'handler (service._handle) finisca del tutto prima di far
  // tornare questa Future, e _handle resta sospeso dentro showDialog finché
  // qualcuno non tocca un pulsante — un `await` qui prima del tap è un
  // deadlock vero (verificato: il test resta appeso, non un timeout lento).
  // Per questo le chiamate sotto NON hanno `await` davanti.
  Future<void> simulateCloseRequested(WidgetTester tester) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('closeRequested')),
        (data) {},
      );

  testWidgets(
    'closeRequested mostra il dialogo; «Minimizza» richiama hideToTray',
    (tester) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      final service = LinuxWindowLifecycleService(channel: channel);
      await pumpAppWithNavigator(tester);
      service.start();

      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();

      expect(find.text('Minimizza nella tray'), findsOneWidget);
      expect(find.text('Esci davvero'), findsOneWidget);

      await tester.tap(find.text('Minimizza nella tray'));
      await tester.pumpAndSettle();

      expect(calls, ['hideToTray']);
    },
  );

  testWidgets('«Esci» della tray ferma i server dei progetti, poi esce', (
    tester,
  ) async {
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    LinuxWindowLifecycleService(
      channel: channel,
      beforeQuit: () => calls.add('stop'),
    ).start();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('quitRequested')),
      (_) {},
    );
    await tester.pump();
    expect(calls, ['stop', 'quit']);
  });

  testWidgets('«Esci davvero» richiama quit', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );

    final service = LinuxWindowLifecycleService(channel: channel);
    await pumpAppWithNavigator(tester);
    service.start();

    unawaited(simulateCloseRequested(tester));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Esci davvero'));
    await tester.pumpAndSettle();

    expect(calls, ['quit']);
  });

  testWidgets(
    'senza un context disponibile (nessuna UI a cui chiedere), chiama '
    'quit direttamente invece di restare bloccato senza risposta',
    (tester) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      // Nessun pumpWidget: navigatorKey.currentContext è null — qui _handle
      // non aspetta un dialogo (torna subito dopo quit), quindi attendere
      // la chiamata è sicuro e non è un deadlock come nei due test sopra.
      final service = LinuxWindowLifecycleService(channel: channel);
      service.start();

      await simulateCloseRequested(tester);

      expect(calls, ['quit']);
    },
  );

  group('a misclicked X can be undone', () {
    late List<String> calls;
    setUp(() => calls = []);

    Future<void> start(WidgetTester tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      LinuxWindowLifecycleService(channel: channel).start();
      await pumpAppWithNavigator(tester);
    }

    testWidgets('«Annulla» leaves the window alone', (tester) async {
      await start(tester);
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('Chiudere BrainiacPlus?'), findsNothing);
    });

    testWidgets('askToClose (Settings) asks the same question', (tester) async {
      final service = LinuxWindowLifecycleService(channel: channel);
      await pumpAppWithNavigator(tester);
      unawaited(service.askToClose());
      await tester.pumpAndSettle();
      expect(find.text('Chiudere BrainiacPlus?'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
    });

    testWidgets('Esc is «Annulla»', (tester) async {
      await start(tester);
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('Chiudere BrainiacPlus?'), findsNothing);
    });

    testWidgets('a second X while asking does not stack a second dialog', (
      tester,
    ) async {
      await start(tester);
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      expect(find.text('Chiudere BrainiacPlus?'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
    });
  });

  // Quitting drops whatever a page holds unsaved (the project page with a
  // panel being edited): «Esci davvero» asks those pages first, as every
  // jump of NavigationService does. «Minimizza nella tray» keeps the app
  // running, so it loses nothing and asks nobody.
  group('«Esci davvero» asks the pages with unsaved edits', () {
    late List<String> calls;
    late LeaveGuards guards;
    late int asked;
    late Future<bool> Function() answer;
    setUp(() {
      calls = [];
      asked = 0;
      answer = () async => false;
      guards = LeaveGuards()
        ..register(() {
          asked++;
          return answer();
        });
    });

    Future<void> start(WidgetTester tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      LinuxWindowLifecycleService(
        channel: channel,
        leaveGuards: guards,
      ).start();
      await pumpAppWithNavigator(tester);
    }

    Future<void> choose(WidgetTester tester, String choice) async {
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
    }

    testWidgets('a page that says no cancels the quit: no quit, nothing '
        'hidden', (tester) async {
      await start(tester);
      await choose(tester, 'Esci davvero');
      expect(asked, 1);
      expect(calls, isEmpty);
      expect(find.text('Chiudere BrainiacPlus?'), findsNothing);
    });

    testWidgets('a page that says yes lets it quit', (tester) async {
      answer = () async => true;
      await start(tester);
      await choose(tester, 'Esci davvero');
      expect(asked, 1);
      expect(calls, ['quit']);
    });

    testWidgets('«Minimizza nella tray» never asks the pages', (tester) async {
      await start(tester);
      await choose(tester, 'Minimizza nella tray');
      expect(asked, 0);
      expect(calls, ['hideToTray']);
    });

    testWidgets('«Annulla» never asks the pages', (tester) async {
      await start(tester);
      await choose(tester, 'Annulla');
      expect(asked, 0);
      expect(calls, isEmpty);
    });

    testWidgets('a second X while a page is asking does not open the close '
        'question over it', (tester) async {
      final pending = Completer<bool>();
      answer = () => pending.future;
      await start(tester);
      await choose(tester, 'Esci davvero');
      expect(asked, 1);

      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      expect(find.text('Chiudere BrainiacPlus?'), findsNothing);

      pending.complete(true);
      await tester.pumpAndSettle();
      expect(calls, ['quit']);
    });
  });

  group('with work in progress', () {
    final work = [
      const RunningWorkItem(label: 'Rifai il tema', state: 'in corso'),
      const RunningWorkItem(label: 'Scrivi i test', state: 'in coda'),
    ];

    Future<List<String>> openDialog(
      WidgetTester tester, {
      required List<RunningWorkItem> Function() runningWork,
      CloseReminderStore? reminders,
      String? tap,
    }) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final service = LinuxWindowLifecycleService(
        channel: channel,
        runningWork: runningWork,
        reminders: reminders,
        now: () => DateTime(2026, 11, 9, 14, 5),
      );
      await pumpAppWithNavigator(tester);
      service.start();
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      if (tap != null) {
        await tester.tap(find.text(tap));
        await tester.pumpAndSettle();
      }
      return calls;
    }

    testWidgets('the dialog lists it and names the consequence', (
      tester,
    ) async {
      await openDialog(tester, runningWork: () => work);
      expect(find.text('Rifai il tema'), findsOneWidget);
      expect(find.text('in corso · si interrompe'), findsOneWidget);
      expect(find.text('Scrivi i test'), findsOneWidget);
      expect(find.text('in coda · si interrompe'), findsOneWidget);
      expect(find.text('Esci e interrompi'), findsOneWidget);
      expect(find.text('Esci davvero'), findsNothing);
      // What a quit leaves behind: the reminder at the next launch.
      expect(
        find.text('Al prossimo avvio ti ricordo cosa si è interrotto.'),
        findsOneWidget,
      );
    });

    testWidgets('more than five jobs: five rows and a count', (tester) async {
      await openDialog(
        tester,
        runningWork: () => [
          for (var i = 1; i <= 7; i++)
            RunningWorkItem(label: 'Compito $i', state: 'in corso'),
        ],
      );
      expect(find.text('Compito 5'), findsOneWidget);
      expect(find.text('Compito 6'), findsNothing);
      expect(find.text('…e altri 2'), findsOneWidget);
    });

    testWidgets('nothing running: the dialog is the old one', (tester) async {
      await openDialog(tester, runningWork: () => const []);
      expect(find.textContaining('si interrompe'), findsNothing);
      expect(find.textContaining('Al prossimo avvio'), findsNothing);
      expect(find.text('Esci davvero'), findsOneWidget);
    });

    testWidgets('quitting remembers what it cut; hiding does not', (
      tester,
    ) async {
      final store = _MemoryStore();
      final calls = await openDialog(
        tester,
        runningWork: () => work,
        reminders: store,
        tap: 'Esci e interrompi',
      );
      expect(calls, ['quit']);
      expect(store.saved!.labels, ['Rifai il tema', 'Scrivi i test']);
      expect(store.saved!.at, DateTime(2026, 11, 9, 14, 5));
    });

    testWidgets('«Minimizza» leaves no reminder', (tester) async {
      final store = _MemoryStore();
      final calls = await openDialog(
        tester,
        runningWork: () => work,
        reminders: store,
        tap: 'Minimizza nella tray',
      );
      expect(calls, ['hideToTray']);
      expect(store.saved, isNull);
    });

    testWidgets('a broken source never blocks the dialog', (tester) async {
      await openDialog(tester, runningWork: () => throw StateError('no'));
      expect(find.text('Esci davvero'), findsOneWidget);
    });
  });

  // The device link lives inside this app: hidden in the tray the phone
  // still reaches the computer, after a quit it does not. Seen live: the
  // phone said «Non sono collegato al computer» and nothing on the PC had
  // warned about it.
  group('with a phone linked', () {
    const listening =
        'Si ferma: ascolta solo mentre l\'app è accesa, anche nascosta.';
    const onePhone = 'Telefono «Pixel di Genna»';
    const phoneCut =
        'Non raggiunge più questo computer finché non riapri BrainiacPlus.';
    const phonesCut =
        'Non raggiungono più questo computer finché non riapri BrainiacPlus.';
    const head = [
      'Chiudere BrainiacPlus?',
      'Nella tray resta accesa e non si ferma niente.',
      'SE ESCI',
      'Ascolto vocale',
      listening,
    ];
    // The test font is wider than any real one: the three buttons do not
    // fit in a row and stack, the tray on top (the row is tested apart).
    const buttons = ['Minimizza nella tray', 'Esci davvero', 'Annulla'];

    Future<List<String>> openDialog(
      WidgetTester tester, {
      List<String> Function()? linkedPhones,
      List<String> Function()? connectedClients,
      List<RunningWorkItem> Function()? runningWork,
      CloseReminderStore? reminders,
      Size? window,
      String? tap,
    }) async {
      if (window != null) {
        await tester.binding.setSurfaceSize(window);
        addTearDown(() => tester.binding.setSurfaceSize(null));
      }
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final service = LinuxWindowLifecycleService(
        channel: channel,
        linkedPhones: linkedPhones,
        connectedClients: connectedClients,
        runningWork: runningWork,
        reminders: reminders,
      );
      await pumpAppWithNavigator(tester);
      service.start();
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      if (tap != null) {
        await tester.tap(find.text(tap));
        await tester.pumpAndSettle();
      }
      return calls;
    }

    /// Every piece of text of the dialog, in the order it is built.
    List<String> dialogTexts(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(
        find.descendant(
          of: find.byType(CloseAppDialog),
          matching: find.byType(Text),
        ),
      ))
        t.data ?? t.textSpan!.toPlainText(),
    ];

    testWidgets('one phone: the dialog names it and says what a quit costs', (
      tester,
    ) async {
      await openDialog(tester, linkedPhones: () => ['Pixel di Genna']);
      expect(find.text(onePhone), findsOneWidget);
      expect(find.text(phoneCut), findsOneWidget);
    });

    testWidgets('gateway clients: the dialog names them, next to the phones', (
      tester,
    ) async {
      await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna'],
        connectedClients: () => ['Claude Code'],
      );
      expect(find.text(onePhone), findsOneWidget);
      expect(find.text('Claude Code'), findsOneWidget);
      expect(
        find.text('Collegato a BrainiacPlus: si scollega.'),
        findsOneWidget,
      );
    });

    testWidgets('two phones: the first name and «un altro»', (tester) async {
      await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna', 'iPhone di casa'],
      );
      expect(find.text('«Pixel di Genna» e un altro telefono'), findsOneWidget);
      expect(find.text(phonesCut), findsOneWidget);
      expect(find.textContaining('iPhone di casa'), findsNothing);
    });

    testWidgets('three or more: the first name and «e altri N»', (
      tester,
    ) async {
      await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna', 'iPhone di casa', 'Tablet'],
      );
      expect(find.text('«Pixel di Genna» e altri 2 telefoni'), findsOneWidget);
      expect(find.text(phonesCut), findsOneWidget);
    });

    testWidgets('a phone without a name is still a phone', (tester) async {
      await openDialog(tester, linkedPhones: () => ['  ']);
      expect(find.text('Il tuo telefono'), findsOneWidget);
      expect(find.text(phoneCut), findsOneWidget);
    });

    testWidgets('no phone linked: the dialog is exactly the one of before', (
      tester,
    ) async {
      await openDialog(tester, linkedPhones: () => const []);
      expect(dialogTexts(tester), [...head, ...buttons]);
    });

    testWidgets('nobody to ask about phones: the dialog of before', (
      tester,
    ) async {
      await openDialog(tester);
      expect(dialogTexts(tester), [...head, ...buttons]);
    });

    testWidgets('a source that throws counts as no phones', (tester) async {
      await openDialog(tester, linkedPhones: () => throw StateError('no'));
      expect(dialogTexts(tester), [...head, ...buttons]);
    });

    testWidgets('the phones are read when the X is clicked, not before', (
      tester,
    ) async {
      var phones = <String>[];
      var read = 0;
      final service = LinuxWindowLifecycleService(
        channel: channel,
        linkedPhones: () {
          read++;
          return phones;
        },
      );
      await pumpAppWithNavigator(tester);
      service.start();
      expect(read, 0);

      // Linked after the service was built: the X sees it all the same.
      phones = ['Pixel di Genna'];
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      expect(read, 1);
      expect(find.text(onePhone), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
    });

    testWidgets('it comes after the listening line and before the work in '
        'progress', (tester) async {
      await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna'],
        runningWork: () => const [
          RunningWorkItem(label: 'Rifai il tema', state: 'in corso'),
        ],
      );
      expect(dialogTexts(tester), [
        head[0],
        'Nella tray resta accesa e il lavoro va avanti.',
        ...head.skip(2),
        onePhone,
        phoneCut,
        'Rifai il tema',
        'in corso · si interrompe',
        'Al prossimo avvio ti ricordo cosa si è interrotto.',
        'Minimizza nella tray',
        'Esci e interrompi',
        'Annulla',
      ]);
      expect(
        tester.getTopLeft(find.text(listening)).dy,
        lessThan(tester.getTopLeft(find.text(onePhone)).dy),
      );
      expect(
        tester.getTopLeft(find.text(onePhone)).dy,
        lessThan(tester.getTopLeft(find.text('Rifai il tema')).dy),
      );
    });

    Color? quitFill(WidgetTester tester) => tester
        .widget<ButtonStyleButton>(find.byKey(CloseAppDialog.quitKey))
        .style!
        .backgroundColor!
        .resolve({});

    // A linked phone is not work in progress: it changes neither the name
    // nor the colour of the quit button.
    testWidgets('the quit button keeps its name and its colour', (
      tester,
    ) async {
      await openDialog(tester, linkedPhones: () => ['Pixel di Genna']);
      expect(find.text('Esci e interrompi'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(CloseAppDialog.quitKey),
          matching: find.text('Esci davvero'),
        ),
        findsOneWidget,
      );
      expect(quitFill(tester), Colors.transparent);
      // Three buttons that do not look alike: one filled, one outlined in
      // coral, one plain text.
      expect(find.byType(FilledButton), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(CloseAppDialog.hideKey),
          matching: find.text('Minimizza nella tray'),
        ),
        findsOneWidget,
      );
      expect(find.byType(OutlinedButton), findsOneWidget);
      expect(find.byKey(CloseAppDialog.cancelKey), findsOneWidget);
    });

    testWidgets('the tray button has the focus: Enter hides, never quits', (
      tester,
    ) async {
      final calls = await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna'],
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, ['hideToTray']);
    });

    testWidgets('with work in progress the quit button is still the red '
        '«Esci e interrompi»', (tester) async {
      await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna'],
        runningWork: () => const [
          RunningWorkItem(label: 'Rifai il tema', state: 'in corso'),
        ],
      );
      expect(
        find.descendant(
          of: find.byKey(CloseAppDialog.quitKey),
          matching: find.text('Esci e interrompi'),
        ),
        findsOneWidget,
      );
      expect(quitFill(tester), isNot(Colors.transparent));
      expect(quitFill(tester)!.a, greaterThan(0));
    });

    testWidgets('Esc is still «Annulla»', (tester) async {
      final calls = await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna'],
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('Chiudere BrainiacPlus?'), findsNothing);
    });

    testWidgets('a click outside is still «Annulla»', (tester) async {
      final calls = await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna'],
      );
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text('Chiudere BrainiacPlus?'), findsNothing);
    });

    testWidgets('quitting with only a phone linked leaves no reminder', (
      tester,
    ) async {
      final store = _MemoryStore();
      final calls = await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna'],
        reminders: store,
        tap: 'Esci davvero',
      );
      expect(calls, ['quit']);
      expect(store.saved, isNull);
    });

    testWidgets('«Minimizza nella tray» hides, as before', (tester) async {
      final calls = await openDialog(
        tester,
        linkedPhones: () => ['Pixel di Genna'],
        tap: 'Minimizza nella tray',
      );
      expect(calls, ['hideToTray']);
    });

    // Orca reads the dialog top to bottom: the paragraph is a text like the
    // others, in its place, and nothing announces it on its own.
    testWidgets('the row is plain text, read as one sentence, not a live '
        'region', (tester) async {
      final handle = tester.ensureSemantics();
      await openDialog(tester, linkedPhones: () => ['Pixel di Genna']);
      expect(
        tester.getSemantics(find.text(onePhone)),
        isSemantics(label: '$onePhone\n$phoneCut', isLiveRegion: false),
      );
      expect(
        find.descendant(
          of: find.byType(CloseAppDialog),
          matching: find.byWidgetPredicate(
            (w) => w is Semantics && (w.properties.liveRegion ?? false),
          ),
        ),
        findsNothing,
      );
      handle.dispose();
    });

    // The runner's smallest window is 800x600 (linux/runner): a phone on top
    // of a full list of work is taller than that, and the last sentence —
    // what each button does to the work — starts below the fold. On the
    // desktop a scroll view takes the keys only when it is the route's
    // primary one: PageDown has to reach it from wherever the focus is.
    group('a window too small for the text, on Linux', () {
      const closing = 'Al prossimo avvio ti ricordo cosa si è interrotto.';

      Future<ScrollPosition> openSmall(WidgetTester tester) async {
        await openDialog(
          tester,
          window: const Size(800, 600),
          linkedPhones: () => ['Pixel di Genna'],
          runningWork: () => [
            for (var i = 1; i <= 6; i++)
              RunningWorkItem(
                label: 'Compito $i: rifai il tema della plancia e i suoi test',
                state: 'in corso',
              ),
          ],
        );
        final position = tester
            .state<ScrollableState>(
              find.descendant(
                of: find.byType(CloseAppDialog),
                matching: find.byType(Scrollable),
              ),
            )
            .position;
        expect(position.maxScrollExtent, greaterThan(0));
        expect(position.pixels, 0);
        return position;
      }

      Future<void> pageDownToTheEnd(
        WidgetTester tester,
        ScrollPosition position,
      ) async {
        for (
          var i = 0;
          i < 10 && position.pixels < position.maxScrollExtent;
          i++
        ) {
          await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
          await tester.pumpAndSettle();
        }
      }

      void expectClosingLineOnScreen(WidgetTester tester) {
        final viewport = tester.getRect(
          find.descendant(
            of: find.byType(CloseAppDialog),
            matching: find.byType(Scrollable),
          ),
        );
        final line = tester.getRect(find.text(closing));
        expect(line.top, greaterThanOrEqualTo(viewport.top));
        expect(line.bottom, lessThanOrEqualTo(viewport.bottom));
      }

      testWidgets(
        'PageDown reaches the last sentence as soon as the dialog opens',
        (tester) async {
          final position = await openSmall(tester);
          await pageDownToTheEnd(tester, position);
          expect(position.pixels, position.maxScrollExtent);
          expectClosingLineOnScreen(tester);

          await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
          await tester.pumpAndSettle();
          expect(position.pixels, lessThan(position.maxScrollExtent));
        },
        variant: TargetPlatformVariant.only(TargetPlatform.linux),
      );

      testWidgets('and with the focus on a button, where Tab leaves it', (
        tester,
      ) async {
        final position = await openSmall(tester);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus!.context!
              .findAncestorWidgetOfExactType<CloseAppDialog>(),
          isNotNull,
        );
        await pageDownToTheEnd(tester, position);
        expect(position.pixels, position.maxScrollExtent);
        expectClosingLineOnScreen(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      testWidgets('the buttons stay where they are while the text scrolls', (
        tester,
      ) async {
        final position = await openSmall(tester);
        final before = tester.getRect(find.text('Minimizza nella tray'));
        await pageDownToTheEnd(tester, position);
        expect(position.pixels, position.maxScrollExtent);
        expect(tester.getRect(find.text('Minimizza nella tray')), before);
        expect(before.bottom, lessThanOrEqualTo(600));
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    });

    for (final width in [360.0, 420.0]) {
      testWidgets('a very long phone name is cut with an ellipsis and '
          'nothing overflows at ${width.round()} px', (tester) async {
        final long = 'Telefono${'issimo' * 40} di Genna';
        await openDialog(
          tester,
          window: Size(width, 800),
          linkedPhones: () => [long, 'iPhone di casa'],
          runningWork: () => const [
            RunningWorkItem(label: 'Rifai il tema', state: 'in corso'),
          ],
        );
        expect(tester.takeException(), isNull);
        expect(find.textContaining(long), findsNothing);
        final shown = linkedPhonesTitle([long, 'iPhone di casa'])!;
        expect(find.text(shown), findsOneWidget);
        expect(shown, contains('…» e un altro telefono'));

        // Inside the window, both sides.
        final dialog = tester.getRect(find.byType(CloseAppDialog));
        final paragraph = tester.getRect(find.text(shown));
        expect(paragraph.left, greaterThanOrEqualTo(dialog.left));
        expect(paragraph.right, lessThanOrEqualTo(width));
        for (final label in ['Annulla', 'Minimizza nella tray']) {
          final r = tester.getRect(find.text(label));
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(width));
          expect(r.bottom, lessThanOrEqualTo(800));
        }
      });
    }
  });

  group('linkedPhonesTitle', () {
    test('no phone, no row', () {
      expect(linkedPhonesTitle(const []), isNull);
    });

    test('a short name is shown whole', () {
      expect(linkedPhonesTitle(['Pixel 9']), contains('«Pixel 9»'));
    });

    test('a long name is cut at maxPhoneName with an ellipsis', () {
      final name = 'a' * (maxPhoneName + 10);
      final notice = linkedPhonesTitle([name])!;
      expect(notice, contains('«${'a' * (maxPhoneName - 1)}…»'));
      expect(notice, isNot(contains(name)));
    });

    test('the cut never splits an emoji in two', () {
      final name =
          '${'a' * (maxPhoneName - 2)}👨‍👩‍👧‍👦👨‍👩‍👧‍👦👨‍👩‍👧‍👦';
      final notice = linkedPhonesTitle([name])!;
      expect(notice, contains('«${'a' * (maxPhoneName - 2)}👨‍👩‍👧‍👦…»'));
    });

    test('the name is the first one that has one', () {
      expect(
        linkedPhonesTitle(['', 'Pixel 9']),
        '«Pixel 9» e un altro telefono',
      );
    });

    test('several phones and no name at all: the count', () {
      expect(linkedPhonesTitle(['', ' ', '']), '3 telefoni');
    });

    test('a name on several lines is one line', () {
      expect(
        linkedPhonesTitle(['Pixel\ndi  Genna']),
        contains('«Pixel di Genna»'),
      );
    });
  });
  group('with a new version', () {
    Future<(List<String>, _UpdBackend, AppUpdateController)> open(
      WidgetTester tester, {
      InstallKind kind = InstallKind.deb,
      LeaveGuards? guards,
      List<RunningWorkItem> Function()? runningWork,
      CloseReminderStore? reminders,
      List<Uri>? opened,
    }) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final backend = _UpdBackend();
      final updates = AppUpdateController(
        backend: backend,
        currentVersion: '2.1.0',
        kind: kind,
      );
      addTearDown(updates.dispose);
      await tester.runAsync(updates.check);
      final service = LinuxWindowLifecycleService(
        channel: channel,
        updates: updates,
        leaveGuards: guards,
        runningWork: runningWork,
        reminders: reminders,
        openUrl: (u) async => opened?.add(u),
      );
      await pumpAppWithNavigator(tester);
      service.start();
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      return (calls, backend, updates);
    }

    testWidgets('the card offers «Aggiorna e riavvia» with the version', (
      tester,
    ) async {
      await open(tester);
      expect(find.byKey(CloseAppDialog.updateCardKey), findsOneWidget);
      expect(find.text('BrainiacPlus 2.2.0 è disponibile'), findsOneWidget);
      expect(find.textContaining('Hai la 2.1.0'), findsOneWidget);
      expect(find.textContaining('password'), findsOneWidget);
      expect(find.text('SE ESCI O AGGIORNI'), findsOneWidget);
      expect(find.text('Aggiorna e riavvia'), findsOneWidget);
    });

    testWidgets('the tray keeps the focus: Enter never updates', (
      tester,
    ) async {
      final (calls, backend, _) = await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(calls, ['hideToTray']);
      expect(backend.steps, isEmpty);
    });

    testWidgets('a click installs, remembers what it cut, relaunches, quits', (
      tester,
    ) async {
      final store = _MemoryStore();
      final (calls, backend, updates) = await open(
        tester,
        runningWork: () => const [
          RunningWorkItem(label: 'Rifai il tema', state: 'in corso'),
        ],
        reminders: store,
      );
      await tester.tap(find.byKey(CloseAppDialog.updateKey));
      await tester.pumpAndSettle();
      expect(backend.steps, ['download', 'verify', 'install', 'relaunch']);
      expect(calls, ['quit']);
      expect(updates.value.phase, UpdatePhase.installed);
      expect(store.saved?.labels, ['Rifai il tema']);
      expect(find.byType(CloseAppDialog), findsNothing);
    });

    testWidgets('a page that says no stops the update before it starts', (
      tester,
    ) async {
      final guards = LeaveGuards()..register(() async => false);
      final (calls, backend, _) = await open(tester, guards: guards);
      await tester.tap(find.byKey(CloseAppDialog.updateKey));
      await tester.pumpAndSettle();
      expect(backend.steps, isEmpty);
      expect(calls, isEmpty);
      expect(find.byType(CloseAppDialog), findsOneWidget);
    });

    testWidgets('while it installs nothing else can be pressed', (
      tester,
    ) async {
      final (calls, backend, updates) = await open(tester);
      backend.gate = Completer<void>();
      await tester.tap(find.byKey(CloseAppDialog.updateKey));
      await tester.pump();
      expect(updates.value.phase, UpdatePhase.downloading);
      expect(find.textContaining('Scarico la 2.2.0'), findsOneWidget);
      for (final key in [
        CloseAppDialog.quitKey,
        CloseAppDialog.hideKey,
        CloseAppDialog.cancelKey,
      ]) {
        expect(
          tester.widget<ButtonStyleButton>(find.byKey(key)).onPressed,
          isNull,
        );
      }
      // Esc does not close it either.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(CloseAppDialog), findsOneWidget);
      // «Ferma» does.
      await tester.tap(find.text('Ferma'));
      backend.gate!.complete();
      await tester.pumpAndSettle();
      expect(updates.value.phase, UpdatePhase.available);
      expect(calls, isEmpty);
    });

    testWidgets('a failure stays in the card with «Riprova»', (tester) async {
      final (calls, backend, _) = await open(tester);
      backend.failure = const UpdateFailure('Il pacchetto non torna.');
      await tester.tap(find.byKey(CloseAppDialog.updateKey));
      await tester.pumpAndSettle();
      expect(find.text('Il pacchetto non torna.'), findsOneWidget);
      expect(find.text('Riprova'), findsOneWidget);
      expect(calls, isEmpty);
    });

    testWidgets('a copy that updates by hand gets the release page', (
      tester,
    ) async {
      final opened = <Uri>[];
      await open(tester, kind: InstallKind.manual, opened: opened);
      expect(find.text('Aggiorna e riavvia'), findsNothing);
      expect(find.text('SE ESCI'), findsOneWidget);
      await tester.tap(find.text('Apri la pagina della release'));
      await tester.pumpAndSettle();
      expect(opened.single.path, endsWith('/releases/tag/v2.2.0'));
    });

    testWidgets('nothing new: no card', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final updates = AppUpdateController(
        backend: _UpdBackend()..latestRelease = const AppRelease('v2.1.0'),
        currentVersion: '2.1.0',
        kind: InstallKind.deb,
      );
      addTearDown(updates.dispose);
      await tester.runAsync(updates.check);
      LinuxWindowLifecycleService(channel: channel, updates: updates).start();
      await pumpAppWithNavigator(tester);
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      expect(find.byKey(CloseAppDialog.updateCardKey), findsNothing);
    });

    testWidgets('opening the dialog looks again: a release out since the last '
        'check is offered', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      var clock = DateTime(2026, 12, 22, 14);
      final backend = _UpdBackend()..latestRelease = const AppRelease('v2.1.0');
      final updates = AppUpdateController(
        backend: backend,
        currentVersion: '2.1.0',
        kind: InstallKind.userTarball,
        now: () => clock,
      );
      addTearDown(updates.dispose);
      await tester.runAsync(updates.check);
      backend
        ..latestRelease = const AppRelease('v2.2.0')
        ..news = const MainNews(
          base: 'v2.2.0',
          commits: 2,
          pulls: [MergedPull(19, 'old Echo speakers')],
        );
      clock = clock.add(const Duration(hours: 1));
      final opened = <Uri>[];
      var beta = 0;
      LinuxWindowLifecycleService(
        channel: channel,
        updates: updates,
        openUrl: (u) async => opened.add(u),
        chooseBeta: () async => beta++,
      ).start();
      await pumpAppWithNavigator(tester);
      unawaited(simulateCloseRequested(tester));
      await tester.pumpAndSettle();
      expect(find.text('BrainiacPlus 2.2.0 è disponibile'), findsOneWidget);
      expect(find.text('#19 · old Echo speakers'), findsOneWidget);
      await tester.ensureVisible(find.byKey(MainNewsCard.betaKey));
      await tester.tap(find.text('Vedi su GitHub'));
      await tester.tap(find.byKey(MainNewsCard.betaKey));
      expect(opened.single.path, endsWith('/compare/v2.2.0...main'));
      expect(beta, 1);
    });
  });
}

class _MemoryStore implements CloseReminderStore {
  CloseReminder? saved;

  @override
  Future<void> save(CloseReminder reminder) async => saved = reminder;

  @override
  Future<CloseReminder?> take() async => saved;
}

class _UpdBackend implements UpdateBackend {
  AppRelease? latestRelease = const AppRelease('v2.2.0');
  final steps = <String>[];
  Completer<void>? gate;
  UpdateFailure? failure;
  MainNews? news;
  final bases = <List<String>>[];

  @override
  Future<MainNews?> mainNews(List<String> bases) async {
    this.bases.add(bases);
    return news;
  }

  @override
  Future<AppRelease?> latest(UpdateChannel channel) async => latestRelease;

  @override
  Future<File> download(
    AppRelease release, {
    void Function(double? progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    onProgress?.call(0.4);
    if (gate != null) await gate!.future;
    if (isCancelled?.call() ?? false) {
      throw const UpdateFailure('fermato', cancelled: true);
    }
    if (failure != null) throw failure!;
    steps.add('download');
    return File('/tmp/none');
  }

  @override
  Future<void> verify(AppRelease release, File file) async =>
      steps.add('verify');

  @override
  Future<void> install(AppRelease release, File file) async =>
      steps.add('install');

  @override
  Future<void> relaunchAfterExit() async => steps.add('relaunch');
}
