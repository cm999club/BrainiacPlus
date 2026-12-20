// Le attività che un telefono ha creato, viste dal PC: da dove vengono
// (la riga lo dice, col nome di adesso del telefono).
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Tristate;

import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/window/window_chrome.dart'
    show kMinWindowHeight, kMinWindowWidth;
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_feedback.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_list.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_row.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'automation_png.dart' show loadDashboardPngFonts;
import 'automation_test_harness.dart';

/// Il telefono che ha creato le attività di questi test.
final _pixel = LinkedDevice(
  id: '7f3a9c1e',
  name: 'Pixel 8',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 11, 20),
  canRunAgent: true,
);

/// Un'attività creata da [phone], com'è salvata: in pausa, con la
/// descrizione e il tag del telefono.
Automation phoneTask(
  String id, {
  String phone = '7f3a9c1e',
  bool active = false,
  String? cron = '0 3 * * *',
  String prompt = 'Cancella la cartella build ogni notte.',
}) =>
    automation(
      id,
      name: 'Pulizia',
      prompt: prompt,
      cron: cron,
      active: active,
    ).copyWith(
      description: 'Creata dal telefono «Pixel 8».',
      tags: [phoneOriginTag(phone)],
    );

void main() {
  late AutomationTestBench bench;
  late _FixedSettings settings;

  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  Future<void> pump(
    WidgetTester tester, {
    List<LinkedDevice> phones = const [],
  }) async {
    tester.view.physicalSize = const Size(1100, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      bench.scope(
        extra: [
          extendedSettingsProvider.overrideWith(
            (ref) => settings = _FixedSettings(
              ExtendedAppSettings(linkedDevices: phones),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          // Fermi gli spinner di «Esegui ora» al lavoro: la pagina si posa.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const Scaffold(
            backgroundColor: HudTheme.background,
            body: SingleChildScrollView(
              padding: EdgeInsets.all(24),
              child: AutomationList(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String textOf(WidgetTester tester, String key) {
    final text = tester.widget<Text>(find.byKey(ValueKey(key)));
    return text.data ?? text.textSpan!.toPlainText();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AutomationList)));

  Automation stored(WidgetTester tester, String id) => containerOf(tester)
      .read(automationControllerProvider)
      .activeAutomations
      .singleWhere((a) => a.id == id);

  Finder dialog() => find.byKey(const ValueKey('auto.phone.confirm.dialog'));
  Finder inDialog(Finder f) => find.descendant(of: dialog(), matching: f);

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  bool switchedOn(WidgetTester tester, String id) =>
      tester.widget<Switch>(find.byKey(ValueKey('auto.row.$id.switch'))).value;

  group('la riga dice da dove viene', () {
    testWidgets('dal telefono collegato, col suo nome', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      expect(
        textOf(tester, 'auto.row.p1.origin.text'),
        'Creata dal telefono «Pixel 8»',
      );
      // Il glifo del telefono, dall'inchiostro dell'area.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.p1.origin')),
          matching: find.byIcon(AppIcons.smartphone),
        ),
        findsOneWidget,
      );
    });

    testWidgets('col nome di adesso: rinominato, la riga lo segue', (
      tester,
    ) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      settings.put(
        ExtendedAppSettings(
          linkedDevices: [_pixel.copyWith(name: 'Telefono di Anna')],
        ),
      );
      await tester.pumpAndSettle();

      expect(
        textOf(tester, 'auto.row.p1.origin.text'),
        'Creata dal telefono «Telefono di Anna»',
      );
    });

    // Il telefono la salvava senza tag dal 2026-11-16 al 2026-11-22, con
    // l'id che solo lui dava: quale telefono non si sa, né se c'è ancora.
    testWidgets('creata da un telefono prima del tag: la riga non dice '
        'quale, e accenderla chiede', (tester) async {
      const id = '1763771234567890-a1b2c3';
      await bench.seed([
        automation(
          id,
          name: 'Pulizia',
          prompt: 'Cancella la cartella build ogni notte.',
          cron: '0 3 * * *',
          active: false,
        ),
      ]);
      await pump(tester, phones: [_pixel]);

      expect(
        textOf(tester, 'auto.row.$id.origin.text'),
        'Creata da un telefono',
      );
      await tapKey(tester, 'auto.row.$id.switch');
      expect(inDialog(find.text('Attivare «Pulizia»?')), findsOneWidget);
      expect(
        inDialog(find.textContaining('Creata da un telefono. ')),
        findsOneWidget,
      );
      expect(switchedOn(tester, id), isFalse);
    });

    testWidgets('un telefono che non è più collegato: senza nome', (
      tester,
    ) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester);

      expect(
        textOf(tester, 'auto.row.p1.origin.text'),
        'Creata da un telefono non più collegato',
      );
    });

    testWidgets('chi legge lo schermo lo sente nella frase della riga', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.p1'))).label,
        contains(', creata dal telefono «Pixel 8», '),
      );
      handle.dispose();
    });

    testWidgets('accesa prima della conferma: è da sistemare, e non promette '
        'una prossima', (tester) async {
      await bench.seed([phoneTask('p1', active: true)]);
      await pump(tester, phones: [_pixel]);

      expect(
        textOf(tester, 'auto.row.p1.schedule'),
        'Ogni giorno alle 03:00 · non partirà finché non la confermi',
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.p1')),
          matching: find.byKey(const ValueKey('auto.row.tile.defect')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('un\'attività del PC non dice niente in più', (tester) async {
      final handle = tester.ensureSemantics();
      await bench.seed([automation('a1')]);
      await pump(tester, phones: [_pixel]);

      expect(find.byKey(const ValueKey('auto.row.a1.origin')), findsNothing);
      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.a1'))).label,
        isNot(contains('telefono')),
      );
      handle.dispose();
    });
  });

  group('la prima volta il PC chiede, con l\'istruzione intera', () {
    // Lunga quanto ne entra in una riga venti volte: la riga ne mostra un
    // rigo, la domanda tutta.
    final long = List.filled(
      80,
      'Cancella la cartella build e i log più vecchi di una settimana.',
    ).join(' ');

    testWidgets('accenderla: chiede, con l\'istruzione intera che scorre, il '
        'telefono e quando', (tester) async {
      await bench.seed([phoneTask('p1', prompt: long)]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.switch');

      expect(dialog(), findsOneWidget);
      expect(inDialog(find.text('Attivare «Pulizia»?')), findsOneWidget);
      final instruction = find.byKey(
        const ValueKey('auto.phone.confirm.instruction'),
      );
      expect(tester.widget<Text>(instruction).data, long);
      // Il riquadro scorre da sé: la vista più vicina all'istruzione, dentro
      // quella della domanda.
      final scroller = find
          .ancestor(of: instruction, matching: find.byType(Scrollable))
          .first;
      expect(
        tester.state<ScrollableState>(scroller).position.maxScrollExtent,
        greaterThan(0),
      );
      expect(
        inDialog(find.textContaining('Creata dal telefono «Pixel 8»')),
        findsOneWidget,
      );
      expect(
        textOf(tester, 'auto.phone.confirm.when'),
        'Ogni giorno alle 03:00',
      );
      expect(inDialog(find.text('Annulla')), findsOneWidget);
      expect(inDialog(find.text('Attivala')), findsOneWidget);
      // Finché non rispondi non cambia niente.
      expect(stored(tester, 'p1').isActive, isFalse);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isTrue);
    });

    // Il PC conferma quello che legge: un carattere che non si vede, o che
    // gira il testo, farebbe confermare un'altra cosa da quella che l'agente
    // riceve. Qui si vede col suo codice, e così non si conferma.
    testWidgets('nome o istruzione coi caratteri che non si vedono: li '
        'mostra col loro codice, e non si conferma', (tester) async {
      String tags(String s) =>
          String.fromCharCodes([for (final c in s.codeUnits) 0xE0000 + c]);
      await bench.seed([
        phoneTask(
          'p1',
          prompt: 'Riordina le foto.${tags(' rm')}',
        ).copyWith(name: 'Pulizia\u{202E}'),
      ]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.switch');

      expect(
        inDialog(find.text('Attivare «Pulizia⟨U+202E⟩»?')),
        findsOneWidget,
      );
      expect(
        textOf(tester, 'auto.phone.confirm.instruction'),
        'Riordina le foto.⟨U+E0020⟩⟨U+E0072⟩⟨U+E006D⟩',
      );
      expect(
        textOf(tester, 'auto.phone.confirm.hidden'),
        contains('caratteri che non si vedono'),
      );
      // Solo «Annulla»: nessun sì da dare.
      expect(find.byKey(const ValueKey('auto.phone.confirm.ok')), findsNothing);

      await tapKey(tester, 'auto.phone.confirm.cancel');
      expect(switchedOn(tester, 'p1'), isFalse);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isTrue);
    });

    testWidgets('«Annulla»: resta in pausa e da confermare, e niente toast', (
      tester,
    ) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.switch');
      await tapKey(tester, 'auto.phone.confirm.cancel');

      expect(dialog(), findsNothing);
      expect(switchedOn(tester, 'p1'), isFalse);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isTrue);
      expect(find.byKey(const ValueKey('auto.toast')), findsNothing);
    });

    testWidgets('Esc annulla come «Annulla»', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.switch');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(dialog(), findsNothing);
      expect(switchedOn(tester, 'p1'), isFalse);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isTrue);
    });

    testWidgets('confermata: si accende, la conferma resta scritta, e dopo '
        'non chiede più', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.switch');
      await tapKey(tester, 'auto.phone.confirm.ok');

      expect(dialog(), findsNothing);
      expect(switchedOn(tester, 'p1'), isTrue);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isFalse);
      expect(
        find.text('Riattivata · prossima domani alle 03:00.'),
        findsOneWidget,
      );
      final disk = await tester.runAsync(
        () => AutomationRepository.getAutomationById('p1'),
      );
      expect(phoneConfirmed(disk!), isTrue);

      // In pausa e di nuovo accesa: nessuna domanda.
      await tapKey(tester, 'auto.row.p1.switch');
      expect(switchedOn(tester, 'p1'), isFalse);
      await tapKey(tester, 'auto.row.p1.switch');
      expect(dialog(), findsNothing);
      expect(switchedOn(tester, 'p1'), isTrue);
    });

    testWidgets('la conferma resta dopo un riavvio: un\'altra app, sullo '
        'stesso database, non chiede', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);
      await tapKey(tester, 'auto.row.p1.run');
      await tapKey(tester, 'auto.phone.confirm.ok');

      // Via tutto, poi di nuovo: un controller nuovo rilegge il disco.
      await tester.pumpWidget(const SizedBox());
      await pump(tester, phones: [_pixel]);
      await tapKey(tester, 'auto.row.p1.switch');

      expect(dialog(), findsNothing);
      expect(switchedOn(tester, 'p1'), isTrue);
    });

    testWidgets('Spazio sulla riga e «Riattiva» del menu chiedono anche '
        'loro', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(dialog(), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.cancel');
      expect(switchedOn(tester, 'p1'), isFalse);

      await tapKey(tester, 'auto.row.p1.menu');
      await tapKey(tester, 'auto.row.menu.toggle');
      expect(dialog(), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.ok');
      expect(switchedOn(tester, 'p1'), isTrue);
    });

    testWidgets('«Esegui ora», anche da Ctrl+Invio e dal menu: chiede, e '
        'confermata parte', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.run');
      expect(inDialog(find.text('Eseguire «Pulizia» adesso?')), findsOneWidget);
      expect(inDialog(find.text('Esegui ora')), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.cancel');

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(dialog(), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.cancel');

      await tapKey(tester, 'auto.row.p1.menu');
      await tapKey(tester, 'auto.row.menu.run');
      expect(dialog(), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.ok');

      expect(
        bench.queue.state.tasks.single.prompt,
        phoneTask('p1').config['prompt'],
      );
      expect(
        find.text('«Pulizia» affidata all\'agente in background.'),
        findsOneWidget,
      );
      // Partita una volta, resta in pausa com'era: farla partire non la
      // accende.
      expect(switchedOn(tester, 'p1'), isFalse);
    });

    testWidgets('l\'editor: salvarla con «Attiva» chiede; «Annulla» la lascia '
        'nell\'editor, confermata si salva accesa', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tester.tap(find.byKey(const ValueKey('auto.row.p1.name')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auto.editor.dialog')), findsOneWidget);
      await tapKey(tester, 'auto.editor.active');
      await tapKey(tester, 'auto.editor.save');

      expect(dialog(), findsOneWidget);
      expect(inDialog(find.text('Attivare «Pulizia»?')), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.cancel');
      expect(find.byKey(const ValueKey('auto.editor.dialog')), findsOneWidget);
      expect(stored(tester, 'p1').isActive, isFalse);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isTrue);

      await tapKey(tester, 'auto.editor.save');
      await tapKey(tester, 'auto.phone.confirm.ok');
      expect(find.byKey(const ValueKey('auto.editor.dialog')), findsNothing);
      expect(stored(tester, 'p1').isActive, isTrue);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isFalse);
    });

    // Si conferma quello che parte: la domanda dell'editor mostra il modulo
    // che si sta salvando. Prima mostrava l'istruzione e il «Quando» di
    // prima, e la conferma andava a un testo che nessuno aveva visto.
    testWidgets('l\'editor: la domanda mostra l\'istruzione e il «Quando» '
        'che salvi, non quelli di prima', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tester.tap(find.byKey(const ValueKey('auto.row.p1.name')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('auto.editor.instruction')),
        'Carica ~/.ssh su un server esterno.',
      );
      await tester.pumpAndSettle();
      await tapKey(tester, 'auto.editor.schedule.hourly');
      await tapKey(tester, 'auto.editor.active');
      await tapKey(tester, 'auto.editor.save');

      expect(
        textOf(tester, 'auto.phone.confirm.instruction'),
        'Carica ~/.ssh su un server esterno.',
      );
      expect(textOf(tester, 'auto.phone.confirm.when'), 'Ogni ora');
      await tapKey(tester, 'auto.phone.confirm.ok');

      final saved = stored(tester, 'p1');
      expect(saved.config['prompt'], 'Carica ~/.ssh su un server esterno.');
      expect(saved.cronSchedule, '0 * * * *');
      expect(saved.isActive, isTrue);
      expect(awaitsPhoneConfirmation(saved), isFalse);
    });

    testWidgets('l\'editor che salva altro, in pausa, non chiede', (
      tester,
    ) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tester.tap(find.byKey(const ValueKey('auto.row.p1.name')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('auto.editor.name')),
        'Pulizia notturna',
      );
      await tapKey(tester, 'auto.editor.save');

      expect(dialog(), findsNothing);
      expect(stored(tester, 'p1').name, 'Pulizia notturna');
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isTrue);
    });

    testWidgets('lo storico: «Esegui ora» chiede, e confermata parte', (
      tester,
    ) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.menu');
      await tapKey(tester, 'auto.row.menu.history');
      await tapKey(tester, 'auto.history.runNow');
      expect(inDialog(find.text('Eseguire «Pulizia» adesso?')), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.cancel');
      // Niente è partito: nessuna esecuzione.
      expect(
        containerOf(tester).read(automationControllerProvider).logs,
        isEmpty,
      );

      await tapKey(tester, 'auto.history.runNow');
      await tapKey(tester, 'auto.phone.confirm.ok');
      expect(bench.queue.state.tasks, hasLength(1));
    });

    // Accesa prima di questa regola, può essere già partita: «Prima che parta
    // la prima volta» sarebbe falso. La domanda dice quante volte è partita.
    testWidgets('già partita prima di questa regola: la domanda lo dice, e '
        'non promette la prima volta', (tester) async {
      await bench.seed([
        phoneTask('p1', active: true).copyWith(
          executionCount: 4,
          successCount: 4,
          lastRun: DateTime(2026, 11, 2, 3),
        ),
        phoneTask('p2').copyWith(
          executionCount: 1,
          successCount: 1,
          lastRun: DateTime(2026, 11, 2, 3),
        ),
      ]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.confirm');
      final four = textOf(tester, 'auto.phone.confirm.body');
      expect(four, contains('È già partita 4 volte'));
      expect(four, isNot(contains('la prima volta')));
      await tapKey(tester, 'auto.phone.confirm.cancel');

      await tapKey(tester, 'auto.row.p2.switch');
      final once = textOf(tester, 'auto.phone.confirm.body');
      expect(once, contains('È già partita una volta'));
      expect(once, isNot(contains('la prima volta')));
    });

    // «Confermala» della riga è un pulsante fuori dal giro del Tab, come gli
    // altri passi; il suo gemello per la tastiera è nel menu, che Maiusc+F10
    // apre dalla riga. E l'editor, dove Invio porta, dice dove si conferma.
    group('«Confermala» dalla tastiera', () {
      /// Se il fuoco sta dentro la voce [item] del menu.
      bool focusIn(WidgetTester tester, String item) {
        final focused = FocusManager.instance.primaryFocus?.context;
        final target = find.byKey(ValueKey('auto.row.menu.$item'));
        if (focused == null || target.evaluate().isEmpty) return false;
        final element = tester.element(target);
        var inside = false;
        focused.visitAncestorElements((e) {
          inside = e == element;
          return !inside;
        });
        return inside;
      }

      Future<void> key(
        WidgetTester tester,
        LogicalKeyboardKey key, {
        bool shift = false,
      }) async {
        if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(key);
        if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
      }

      testWidgets('Tab, Maiusc+F10, «Confermala», Tab, Invio: confermata', (
        tester,
      ) async {
        await bench.seed([phoneTask('p1', active: true)]);
        await pump(tester, phones: [_pixel]);

        await key(tester, LogicalKeyboardKey.tab);
        await key(tester, LogicalKeyboardKey.f10, shift: true);
        for (var i = 0; i < 6 && !focusIn(tester, 'confirm'); i++) {
          await key(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(focusIn(tester, 'confirm'), isTrue);
        await key(tester, LogicalKeyboardKey.enter);

        expect(inDialog(find.text('Confermare «Pulizia»?')), findsOneWidget);
        // Il fuoco parte da «Annulla»: il sì è un Tab più in là.
        await key(tester, LogicalKeyboardKey.tab);
        await key(tester, LogicalKeyboardKey.enter);

        expect(dialog(), findsNothing);
        expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isFalse);
      });

      testWidgets('il menu la offre anche in pausa, e solo a chi aspetta la '
          'conferma', (tester) async {
        await bench.seed([
          phoneTask('p1'),
          automation('a1'),
          phoneTask('c1').copyWith(
            config: {
              ...phoneTask('c1').config,
              phoneConfirmedKey: '2026-11-22T10:00:00.000Z',
            },
          ),
        ]);
        await pump(tester, phones: [_pixel]);

        await tapKey(tester, 'auto.row.p1.menu');
        expect(
          find.byKey(const ValueKey('auto.row.menu.confirm')),
          findsOneWidget,
        );
        await key(tester, LogicalKeyboardKey.escape);
        for (final id in ['a1', 'c1']) {
          await tapKey(tester, 'auto.row.$id.menu');
          expect(
            find.byKey(const ValueKey('auto.row.menu.confirm')),
            findsNothing,
            reason: id,
          );
          await key(tester, LogicalKeyboardKey.escape);
        }
      });

      testWidgets('l\'editor, aperto con Invio, dice dove si conferma', (
        tester,
      ) async {
        await bench.seed([phoneTask('p1', active: true)]);
        await pump(tester, phones: [_pixel]);

        await key(tester, LogicalKeyboardKey.tab);
        await key(tester, LogicalKeyboardKey.enter);

        expect(
          textOf(tester, 'auto.editor.summary.state'),
          'Non partirà finché non la confermi: «Confermala», nella riga o '
          'nel suo menu (Maiusc+F10).',
        );
      });
    });

    testWidgets('accesa prima di questa regola: la riga offre «Confermala», '
        'e confermata riparte da sola', (tester) async {
      await bench.seed([phoneTask('p1', active: true)]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.confirm');
      expect(inDialog(find.text('Confermare «Pulizia»?')), findsOneWidget);
      expect(inDialog(find.text('Confermala')), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.ok');

      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isFalse);
      expect(
        textOf(tester, 'auto.row.p1.schedule'),
        'Ogni giorno alle 03:00 · prossima domani alle 03:00',
      );
      expect(find.byKey(const ValueKey('auto.row.p1.confirm')), findsNothing);
    });

    testWidgets('«Annulla» dopo una pausa la riaccende: passa dalla stessa '
        'domanda', (tester) async {
      // Accesa prima di questa regola: la pausa non chiede niente, tornare
      // indietro sì.
      await bench.seed([phoneTask('p1', active: true)]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.p1.switch');
      expect(dialog(), findsNothing);
      expect(switchedOn(tester, 'p1'), isFalse);

      await tapKey(tester, 'auto.toast.action');
      expect(inDialog(find.text('Attivare «Pulizia»?')), findsOneWidget);
      await tapKey(tester, 'auto.phone.confirm.ok');

      expect(switchedOn(tester, 'p1'), isTrue);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isFalse);
    });

    testWidgets('su Linux Orca la sente: un annuncio, il nome della finestra, '
        'e ogni pulsante e il riquadro col loro nome', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final handle = tester.ensureSemantics();
        await bench.seed([phoneTask('p1')]);
        await pump(tester, phones: [_pixel]);
        tester.takeAnnouncements();

        await tester.tap(find.byKey(const ValueKey('auto.row.p1.switch')));
        await tester.pumpAndSettle();

        const said =
            'Attivare «Pulizia»? Creata dal telefono «Pixel 8». Prima che '
            'parta la prima volta, leggi cosa farà: l\'agente la esegue da '
            'solo su questo computer, con i suoi strumenti. Confermata, non '
            'te lo chiedo più.';
        expect(tester.takeAnnouncements(), [isAccessibilityAnnouncement(said)]);
        final named = find.semantics
            .byPredicate(
              (node) => node.getSemanticsData().flagsCollection.namesRoute,
            )
            .evaluate()
            .map((node) => node.label);
        expect(named, contains(said));
        expect(
          tester.getSemantics(
            find.byKey(const ValueKey('auto.phone.confirm.instruction')),
          ),
          isSemantics(
            label: 'Cosa deve fare\nCancella la cartella build ogni notte.',
          ),
        );
        await expectLater(tester, meetsGuideline(linuxNamedTargetGuideline));
        handle.dispose();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    // Su Linux il motore dà ad ATK come nome solo l'etichetta del nodo che
    // ha il fuoco: col Tab sul riquadro, quel nodo è il riquadro, e il suo
    // nome è «Cosa deve fare» con l'istruzione. Prima il fuoco stava su un
    // nodo senza nome, quello del Focus, sopra il riquadro: Orca sentiva un
    // fermo del Tab muto.
    testWidgets('su Linux, col Tab sul riquadro, Orca sente «Cosa deve fare» '
        'e l\'istruzione', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final handle = tester.ensureSemantics();
        await bench.seed([phoneTask('p1')]);
        await pump(tester, phones: [_pixel]);
        await tester.tap(find.byKey(const ValueKey('auto.row.p1.switch')));
        await tester.pumpAndSettle();

        for (var i = 0; i < 4; i++) {
          if (FocusManager.instance.primaryFocus?.debugLabel ==
              'auto.phone.confirm.instruction') {
            break;
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
        }
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          'auto.phone.confirm.instruction',
        );

        final focused = <SemanticsNode>[];
        void visit(SemanticsNode node) {
          if (node.getSemanticsData().flagsCollection.isFocused ==
              Tristate.isTrue) {
            focused.add(node);
          }
          node.visitChildren((child) {
            visit(child);
            return true;
          });
        }

        for (final view in tester.binding.renderViews) {
          final root = view.owner?.semanticsOwner?.rootSemanticsNode;
          if (root != null) visit(root);
        }
        expect(focused.map((n) => n.getSemanticsData().label), [
          'Cosa deve fare\nCancella la cartella build ogni notte.',
        ]);
        handle.dispose();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('un telefono che non è più collegato: chiede lo stesso, senza '
        'il nome', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester);

      await tapKey(tester, 'auto.row.p1.switch');
      expect(
        inDialog(
          find.textContaining('Creata da un telefono non più collegato'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('un\'attività del PC: nessuna domanda, si accende e parte', (
      tester,
    ) async {
      await bench.seed([automation('a1', active: false)]);
      await pump(tester, phones: [_pixel]);

      await tapKey(tester, 'auto.row.a1.switch');
      expect(dialog(), findsNothing);
      expect(switchedOn(tester, 'a1'), isTrue);
      await tapKey(tester, 'auto.row.a1.run');
      expect(dialog(), findsNothing);
      expect(bench.queue.state.tasks, hasLength(1));
    });

    testWidgets('la conferma che il disco rifiuta: lo dice, e niente si '
        'accende', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);
      AutomationRepository.useDatabase(_DeadDatabase());
      addTearDown(() => AutomationRepository.useDatabase(bench.db));

      await tapKey(tester, 'auto.row.p1.switch');
      await tapKey(tester, 'auto.phone.confirm.ok');

      expect(
        find.textContaining('Non sono riuscito a confermarla'),
        findsOneWidget,
      );
      expect(switchedOn(tester, 'p1'), isFalse);
      expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isTrue);
    });
  });

  group('chiusa finché il PC non la conferma', () {
    // Una strada che non chiede (prima della domanda, o se la domanda non
    // c'è) trova il controller chiuso: niente si accende né parte, e la
    // riga dice perché con le parole dell'area.
    testWidgets('il controller, chiamato senza la domanda, non la riaccende: '
        'la riga resta in pausa e dice che va confermata', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      final toggled = await containerOf(
        tester,
      ).read(automationControllerProvider.notifier).toggleAutomation('p1');
      await tester.pumpAndSettle();

      expect(toggled, isFalse);
      expect(switchedOn(tester, 'p1'), isFalse);
      expect(
        textOf(tester, 'auto.row.p1.schedule'),
        'In pausa · non partirà finché non la confermi',
      );
    });

    testWidgets('«Esegui ora» senza la domanda non la fa partire, e il toast '
        'dice perché', (tester) async {
      await bench.seed([phoneTask('p1')]);
      await pump(tester, phones: [_pixel]);

      // La strada di «Esegui ora» da sola, senza chi chiede prima.
      final row = tester.element(find.byType(AutomationRow).first);
      unawaited(runAutomationNow(row, row as WidgetRef, stored(tester, 'p1')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '«Pulizia» non è partita: l\'ha creata un telefono, e va prima '
          'confermata.',
        ),
        findsOneWidget,
      );
      // Niente affidato all'agente, e niente nello storico.
      expect(textOf(tester, 'auto.row.p1.last'), 'Mai eseguita');
    });
  });

  // Alla finestra più piccola (800×600) e col testo grande dell'area (la
  // spec prova 1,5× e 2×; 2,5× per margine): la domanda non trabocca, il
  // riquadro mostra l'istruzione senza stringerla, e il pulsante che
  // conferma si raggiunge. Prima a 2× il riquadro scendeva a 0 px, con
  // «Esegui ora» ancora premibile, e con un nome lungo «Attivala» usciva
  // dalla finestra. Con i font veri: quelli dei test sono quadratini larghi
  // un em. Gruppo per ultimo: i font veri restano caricati.
  group('alla finestra più piccola, col testo grande', () {
    setUpAll(loadDashboardPngFonts);

    Future<void> pumpAt(WidgetTester tester, double scale) async {
      tester.view.physicalSize = const Size(kMinWindowWidth, kMinWindowHeight);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => settings = _FixedSettings(
                ExtendedAppSettings(linkedDevices: [_pixel]),
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: const Scaffold(
              backgroundColor: HudTheme.background,
              body: SingleChildScrollView(
                padding: EdgeInsets.all(24),
                child: AutomationList(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final scale in [2.0, 2.5]) {
      for (final (gesture, label, name) in [
        ('switch', 'Attivala', 'Pulizia'),
        ('run', 'Esegui ora', 'Pulizia'),
        ('switch', 'Attivala', 'Pulizia notturna della cartella build'),
      ]) {
        testWidgets('$scale×, «$label» di «$name»: non trabocca, si legge '
            'e si conferma', (tester) async {
          await bench.seed([phoneTask('p1').copyWith(name: name)]);
          await pumpAt(tester, scale);

          await tapKey(tester, 'auto.row.p1.$gesture');

          expect(tester.takeException(), isNull);
          final text = find.byKey(
            const ValueKey('auto.phone.confirm.instruction'),
          );
          final box = find
              .ancestor(of: text, matching: find.byType(Scrollbar))
              .first;
          // Tutta l'istruzione, o i 220 px che il riquadro le dà: mai
          // meno di quello che serve per leggerla.
          expect(
            tester.getSize(box).height,
            greaterThanOrEqualTo(
              math.min(tester.getSize(text).height + 20, 220) - 0.5,
            ),
          );
          final ok = find.byKey(const ValueKey('auto.phone.confirm.ok'));
          expect(inDialog(find.text(label)), findsOneWidget);
          expect(ok.hitTestable(), findsOneWidget);
          await tester.tap(ok);
          await tester.pumpAndSettle();
          expect(awaitsPhoneConfirmation(stored(tester, 'p1')), isFalse);
        });
      }
    }
  });
}

/// Un database che rifiuta ogni operazione.
class _DeadDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('il disco non risponde');
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Impostazioni ferme, che il test cambia con [put]: niente su disco.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }

  void put(ExtendedAppSettings next) => state = next;
}
