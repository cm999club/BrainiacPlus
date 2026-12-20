import 'dart:async';

import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_list.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_row.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'automation_test_harness.dart';

/// I tasti della lista, come li sente Orca su Linux la prima volta che una
/// riga prende il fuoco dalla tastiera: le stesse parole del suggerimento
/// della riga, nell'ordine della legenda, con Inizio e Fine.
const _keysSpoken =
    'Le tue automazioni: frecce per scegliere, Inizio e Fine per la prima e '
    'l\'ultima, Invio modifica, Ctrl+Invio esegui ora, Spazio pausa o '
    'riattiva, Canc elimina (chiede prima), Ctrl+H storico, Maiusc+F10 altre '
    'azioni.';

/// Quello che chi legge lo schermo sente di ogni riga oltre alla sua frase,
/// dove il suggerimento arriva: la stessa frase, con la maiuscola.
const _rowHint =
    'Frecce per scegliere, Inizio e Fine per la prima e l\'ultima, Invio '
    'modifica, Ctrl+Invio esegui ora, Spazio pausa o riattiva, Canc elimina '
    '(chiede prima), Ctrl+H storico, Maiusc+F10 altre azioni.';

void main() {
  late AutomationTestBench bench;
  late _Recorder actions;

  setUp(() async {
    bench = await AutomationTestBench.open();
    actions = _Recorder();
  });
  tearDown(() => bench.close());

  /// La lista sul banco, in una pagina che scorre, con un pulsante dopo: è
  /// lì che il Tab deve arrivare uscendo dalla lista.
  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1100, 1600),
    bool reduceMotion = false,
    bool settle = true,
    double textScale = 1,
    ExtendedAppSettings settings = const ExtendedAppSettings(),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      bench.scope(
        extra: [
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(settings),
          ),
          automationRowActionsProvider.overrideWithValue(actions),
          automationEditorOpenerProvider.overrideWithValue(actions.editor),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduceMotion,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          home: Scaffold(
            backgroundColor: HudTheme.background,
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AutomationList(),
                  const SizedBox(height: 24),
                  TextButton(
                    key: const ValueKey('dopo'),
                    onPressed: () {},
                    child: const Text('dopo'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AutomationList)));

  /// Chi ha il fuoco: l'etichetta del nodo che la lista dà a ogni riga.
  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<void> key(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool control = false,
    bool shift = false,
  }) async {
    if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  double topOf(WidgetTester tester, String key) =>
      tester.getTopLeft(find.byKey(ValueKey(key))).dy;

  /// La riga [id] sta tutta dentro una vista alta [height].
  void expectInView(WidgetTester tester, String id, double height) {
    final rect = tester.getRect(find.byKey(ValueKey('auto.row.$id')));
    expect(rect.top, greaterThanOrEqualTo(0), reason: '$id: $rect');
    expect(rect.bottom, lessThanOrEqualTo(height), reason: '$id: $rect');
  }

  /// La riga sotto il punto [at], o null.
  String? rowAt(WidgetTester tester, Offset at) {
    final rows = find.byWidgetPredicate(
      (w) =>
          w is AutomationRow &&
          (w.key! as ValueKey<String>).value.startsWith('auto.row.'),
    );
    for (final e in rows.evaluate()) {
      final box = e.renderObject! as RenderBox;
      if ((box.localToGlobal(Offset.zero) & box.size).contains(at)) {
        return (e.widget.key! as ValueKey<String>).value;
      }
    }
    return null;
  }

  /// Otto righe pianificate, una al minuto dopo le 08:00: in una vista
  /// alta 600 non ci stanno.
  Future<void> seedEight({List<AutomationLog> logs = const []}) => bench.seed([
    for (var i = 0; i < 8; i++)
      automation('r$i', name: 'Riga $i', cron: '${i + 1} 8 * * *'),
  ], logs: logs);

  /// Il compito [id] è fallito dopo essere partito.
  BackgroundTask failedTask(String id) => BackgroundTask(
    id: id,
    prompt: 'x',
    projectPath: null,
    planMode: false,
    status: TaskStatus.failed,
    createdAt: AutomationTestBench.now,
    startedAt: AutomationTestBench.now,
    error: 'boom',
  );

  /// Il database torna, nuovo, con [automations] dentro.
  Future<void> reopenWith(List<Automation> automations) async {
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(db.close);
    await AutomationRepository.createTables(db);
    AutomationRepository.useDatabase(db);
    for (final a in automations) {
      await AutomationRepository.insertAutomation(a);
    }
  }

  /// Un mouse fermo in [at], tolto a fine test.
  Future<TestGesture> mouseAt(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at);
    addTearDown(mouse.removePointer);
    await tester.pump();
    return mouse;
  }

  group('i gruppi', () {
    testWidgets('da sistemare, attive, solo a mano, in pausa: nell\'ordine, '
        'col conto solo dove serve', (tester) async {
      await bench.seed(
        [
          automation('pausa', name: 'Zeta', active: false),
          automation('mano', name: 'Alfa', cron: null),
          automation('attiva', name: 'Beta'),
          automation('rotta', name: 'Gamma', prompt: null),
          automation('fallita', name: 'Delta'),
        ],
        logs: [runLog('fallita', error: 'boom')],
      );
      await pump(tester);

      expect(find.text('Da sistemare (2)'), findsOneWidget);
      expect(find.text('Attive'), findsOneWidget);
      expect(find.text('Solo a mano'), findsWidgets);
      expect(find.text('In pausa'), findsWidgets);

      final order = [
        'auto.list.group.needsFix',
        'auto.row.fallita',
        'auto.row.rotta',
        'auto.list.group.active',
        'auto.row.attiva',
        'auto.list.group.manual',
        'auto.row.mano',
        'auto.list.group.paused',
        'auto.row.pausa',
      ];
      final tops = [for (final k in order) topOf(tester, k)];
      expect(tops, orderedEquals([...tops]..sort()), reason: '$order');
    });

    testWidgets('un gruppo vuoto non si disegna', (tester) async {
      await bench.seed([automation('a1'), automation('a2', name: 'Altra')]);
      await pump(tester);

      expect(find.byKey(const ValueKey('auto.list.group.active')), findsOne);
      for (final group in ['needsFix', 'manual', 'paused']) {
        expect(
          find.byKey(ValueKey('auto.list.group.$group')),
          findsNothing,
          reason: group,
        );
      }
    });

    testWidgets('i titoli sono intestazioni per chi legge lo schermo', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await bench.seed([automation('a1')]);
      await pump(tester);

      expect(
        tester.getSemantics(find.text('Attive')),
        isSemantics(label: 'Attive', isHeader: true),
      );
      handle.dispose();
    });
  });

  group('gli stati della lista', () {
    testWidgets('il primo caricamento lo dice, poi le righe', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester, settle: false);

      expect(find.text('Leggo le automazioni…'), findsOneWidget);

      await tester.pumpAndSettle();
      expect(find.text('Leggo le automazioni…'), findsNothing);
      expect(find.byKey(const ValueKey('auto.row.a1')), findsOneWidget);
    });

    testWidgets('vuota: lo dice, e «Nuova automazione» apre l\'editor', (
      tester,
    ) async {
      await pump(tester);

      expect(
        find.text(
          'Nessuna automazione ancora: creane una, o parti da un modello.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('auto.list.create')));
      await tester.pump();
      expect(actions.calls, ['nuova']);
    });

    testWidgets('vuota: «Nuova automazione» è un secondario, bianco su un '
        'filo, e alto 40 anche col tema compatto di Linux: il corallo resta '
        'al primario della pagina', (tester) async {
      _compactTheme();
      await pump(tester);

      final create = find.byKey(const ValueKey('auto.list.create'));
      final style = tester.widget<ButtonStyleButton>(create).style!;
      final ink = style.foregroundColor!.resolve(const {})!;
      expect((ink.r, ink.g, ink.b), (1.0, 1.0, 1.0));
      final side = style.side!.resolve(const {})!;
      expect((side.color.r, side.color.g, side.color.b), (1.0, 1.0, 1.0));
      expect(tester.getSize(create).height, greaterThanOrEqualTo(40));
    });

    testWidgets('il database non si legge: il motivo in parole, «Riprova», '
        'che rilegge, e il testo grezzo sotto «Dettagli tecnici»', (
      tester,
    ) async {
      await bench.db.close();
      await pump(tester);

      // Il motivo detto a una persona, non «DatabaseException(…)».
      expect(
        find.text('Non riesco a leggere le automazioni: il database è chiuso.'),
        findsOneWidget,
      );
      expect(find.textContaining('Nessuna automazione'), findsNothing);
      expect(find.textContaining('DatabaseException'), findsNothing);
      // Il fuoco di «Dettagli tecnici» è quello dell'area, con l'anello:
      // prima il velo di Material, che sulla notte quasi non si vede.
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.byKey(const ValueKey('auto.list.error.details')),
            )
            .style!
            .side
            ?.resolve({WidgetState.focused}),
        const BorderSide(color: HudTheme.violetSoft, width: 2),
      );

      await tester.tap(find.byKey(const ValueKey('auto.list.error.details')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.list.error.technical')),
          matching: find.textContaining('database_closed'),
        ),
        findsOneWidget,
      );

      // Il database torna: «Riprova» lo rilegge.
      await reopenWith([automation('a1')]);

      await tester.tap(find.byKey(const ValueKey('auto.list.retry')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Non riesco a leggere'), findsNothing);
      expect(find.byKey(const ValueKey('auto.row.a1')), findsOneWidget);
    });

    testWidgets(
      'su Linux «Dettagli tecnici» dice nel nome se sono aperti o chiusi',
      (tester) async {
        // Il motore di Flutter su Linux non passa ad ATK lo stato «espanso»:
        // Orca non sapeva se il testo grezzo si vedeva.
        final semantics = tester.ensureSemantics();
        await bench.db.close();
        await pump(tester);
        final details = find.byKey(const ValueKey('auto.list.error.details'));

        // Il nodo del pulsante, fuso con quello che ha dentro.
        String said() => tester.getSemantics(details).getSemanticsData().label;

        expect(said(), 'Dettagli tecnici, chiusi');
        await tester.tap(details);
        await tester.pumpAndSettle();
        expect(said(), 'Dettagli tecnici, aperti');
        // Lo stato «espanso» non c'è anche lui: si direbbe due volte.
        expect(
          tester
              .getSemantics(details)
              .getSemanticsData()
              .flagsCollection
              .isExpanded
              .toBoolOrNull(),
          isNull,
        );
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'dove lo stato «espanso» arriva, il nome resta «Dettagli tecnici»: '
      'lo stato si dice una volta',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await bench.db.close();
        await pump(tester);
        final details = find.byKey(const ValueKey('auto.list.error.details'));

        expect(
          tester.getSemantics(details),
          isSemantics(
            label: 'Dettagli tecnici',
            hasExpandedState: true,
            isExpanded: false,
            isButton: true,
          ),
        );
        await tester.tap(details);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(details).getSemanticsData().label,
          'Dettagli tecnici',
        );
        expect(
          tester
              .getSemantics(details)
              .getSemanticsData()
              .flagsCollection
              .isExpanded
              .toBoolOrNull(),
          isTrue,
        );
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets('col risparmio energia «Riprovo…» ha l\'anello fermo, come '
        'col movimento ridotto', (tester) async {
      await bench.db.close();
      await pump(
        tester,
        settings: const ExtendedAppSettings(powerSaveEnabled: true),
      );
      // Il database non risponde più: la rilettura resta in volo, e
      // «Riprovo…» resta lì da guardare.
      AutomationRepository.useDatabase(_SilentDatabase());
      addTearDown(() => AutomationRepository.useDatabase(bench.db));

      await tester.tap(find.byKey(const ValueKey('auto.list.retry')));
      await tester.pump();
      await tester.pump();

      expect(find.text('Riprovo…'), findsOneWidget);
      final ring = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: find.byKey(const ValueKey('auto.list.retry')),
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(ring.value, 0.75);
    });

    testWidgets('una scrittura rifiutata non è una lettura: la lista vuota '
        'resta vuota', (tester) async {
      await pump(tester);
      expect(find.byKey(const ValueKey('auto.list.empty')), findsOneWidget);

      // L'editor crea, e il database rifiuta: lo dice l'editor. Prima la
      // lista diceva «Non riesco a leggere le automazioni».
      await bench.db.close();
      final ok = await containerOf(tester)
          .read(automationControllerProvider.notifier)
          .createAutomation(automation('x1'));
      await tester.pumpAndSettle();

      expect(ok, isFalse);
      expect(find.byKey(const ValueKey('auto.list.empty')), findsOneWidget);
      expect(find.textContaining('Non riesco a leggere'), findsNothing);
    });
  });

  group('il fuoco non cade nel vuoto', () {
    testWidgets('eliminata l\'ultima riga da tastiera, il fuoco va a «Nuova '
        'automazione»', (tester) async {
      await bench.seed([automation('a1', name: 'Alfa')]);
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.row.a1');
      await key(tester, LogicalKeyboardKey.delete);
      // «Tienila» ha il fuoco: Tab porta a «Elimina», Invio conferma.
      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.enter);

      expect(find.byKey(const ValueKey('auto.row.a1')), findsNothing);
      expect(focused(), 'auto.list.create');
    });

    testWidgets('«Riprova» da tastiera: riletta la lista, il fuoco va alla '
        'prima riga', (tester) async {
      await bench.db.close();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.list.retry');

      await reopenWith([automation('a1')]);
      await key(tester, LogicalKeyboardKey.enter);

      expect(find.byKey(const ValueKey('auto.row.a1')), findsOneWidget);
      expect(focused(), 'auto.row.a1');
    });

    testWidgets('«Riprova» che non riesce: il riquadro resta, e il fuoco '
        'sul pulsante', (tester) async {
      await bench.db.close();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.enter);

      expect(find.byKey(const ValueKey('auto.list.error')), findsOneWidget);
      expect(focused(), 'auto.list.retry');
    });

    testWidgets('creata da tastiera dalla lista vuota, la riga nuova prende '
        'il fuoco del pulsante', (tester) async {
      await pump(tester);
      final created = automation('n1', name: 'Nuova');
      actions.creating = () async {
        await containerOf(
          tester,
        ).read(automationControllerProvider.notifier).createAutomation(created);
        return created;
      };

      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.list.create');
      await key(tester, LogicalKeyboardKey.enter);

      expect(actions.calls, ['nuova']);
      expect(find.byKey(const ValueKey('auto.row.n1')), findsOneWidget);
      expect(focused(), 'auto.row.n1');
    });
  });

  group('la tastiera', () {
    Future<void> seedThree() => bench.seed([
      automation('a1', name: 'Alfa'),
      automation('a2', name: 'Beta', cron: '0 9 * * *'),
      automation('m1', name: 'Gamma', cron: null),
    ]);

    testWidgets('la lista è un fermo solo di Tab', (tester) async {
      await seedThree();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.row.a1');

      // Il Tab dopo esce dalla lista, non va alla seconda riga.
      await key(tester, LogicalKeyboardKey.tab);
      expect(
        Focus.of(tester.element(find.text('dopo'))).hasPrimaryFocus,
        isTrue,
      );

      // E Maiusc+Tab ci rientra, sulla stessa riga.
      await key(tester, LogicalKeyboardKey.tab, shift: true);
      expect(focused(), 'auto.row.a1');
    });

    testWidgets('le frecce spostano il fuoco fra le righe, anche da un '
        'gruppo all\'altro; Inizio e Fine agli estremi', (tester) async {
      await seedThree();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'auto.row.a2');
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'auto.row.m1', reason: 'da «Attive» a «Solo a mano»');
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'auto.row.m1', reason: 'l\'ultima resta l\'ultima');
      await key(tester, LogicalKeyboardKey.home);
      expect(focused(), 'auto.row.a1');
      await key(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(), 'auto.row.a1');
      await key(tester, LogicalKeyboardKey.end);
      expect(focused(), 'auto.row.m1');

      // Uscendo e rientrando col Tab si torna dove si era.
      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.tab, shift: true);
      expect(focused(), 'auto.row.m1');
    });

    testWidgets('Invio modifica, Ctrl+H apre lo storico, Maiusc+F10 il menu', (
      tester,
    ) async {
      await seedThree();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.keyH, control: true);
      expect(actions.calls, ['modifica a1 instruction', 'storico a1']);

      await key(tester, LogicalKeyboardKey.f10, shift: true);
      expect(find.byKey(const ValueKey('auto.row.menu.duplicate')), findsOne);
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.duplicate')));
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'duplica a1');
    });

    testWidgets('Invio del tastierino modifica come Invio, e il tasto Menu '
        'apre ⋯ come Maiusc+F10', (tester) async {
      await seedThree();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.numpadEnter);
      expect(actions.calls, ['modifica a1 instruction']);

      await key(tester, LogicalKeyboardKey.contextMenu);
      expect(find.byKey(const ValueKey('auto.row.menu.duplicate')), findsOne);
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.duplicate')));
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'duplica a1');
    });

    testWidgets('Ctrl+Invio del tastierino la esegue, come Ctrl+Invio', (
      tester,
    ) async {
      await seedThree();
      await pump(tester, reduceMotion: true);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.numpadEnter, control: true);

      expect(
        find.text('«Alfa» affidata all\'agente in background.'),
        findsOneWidget,
      );
      expect(bench.queue.state.tasks, hasLength(1));
      expect(actions.calls, isEmpty, reason: 'non apre anche l\'editor');
    });

    testWidgets('Spazio tenuto giù mette in pausa una volta sola: la '
        'ripetizione del tasto non accende e spegne a raffica', (tester) async {
      await seedThree();
      await pump(tester);
      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.row.a1');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      final alfa = containerOf(tester)
          .read(automationControllerProvider)
          .activeAutomations
          .firstWhere((a) => a.id == 'a1');
      expect(alfa.isActive, isFalse, reason: 'una volta: in pausa');
      expect(
        find.text('In pausa: non parte da sola finché non la riattivi.'),
        findsOneWidget,
      );
    });

    testWidgets('una pianificazione rotta si apre sul «Quando»', (
      tester,
    ) async {
      await bench.seed([automation('x1', cron: 'quando mi va')]);
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.enter);
      expect(actions.calls, ['modifica x1 schedule']);
    });

    testWidgets('Ctrl+Invio la esegue', (tester) async {
      await seedThree();
      await pump(tester, reduceMotion: true);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.enter, control: true);

      expect(
        find.text('«Alfa» affidata all\'agente in background.'),
        findsOneWidget,
      );
      expect(bench.queue.state.tasks, hasLength(1));
    });

    testWidgets('Ctrl+Invio senza istruzione: il motivo, e «Modifica»', (
      tester,
    ) async {
      await bench.seed([automation('d1', prompt: null)]);
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.enter, control: true);

      expect(find.text(kNoInstructionReason), findsOneWidget);
      expect(
        containerOf(tester).read(backgroundAgentQueueProvider).tasks,
        isEmpty,
        reason: 'niente in coda: non c\'era niente da affidare',
      );
      await tester.tap(find.text('Modifica'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['modifica d1 instruction']);
    });

    /// Quello che chi legge lo schermo sente del toast: la sua etichetta.
    String? toastSaid(WidgetTester tester) => tester
        .getSemantics(
          find
              .descendant(
                of: find.byKey(const ValueKey('auto.toast')),
                matching: find.byType(Text),
              )
              .first,
        )
        .label;

    testWidgets('Spazio mette in pausa e riattiva, e il fuoco segue la riga '
        'nel suo nuovo gruppo; lo si sente una volta, dal toast, col nome', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await seedThree();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.space);

      // Dove il sistema legge le regioni vive (qui, come su Android) la
      // dice la SnackBar: nessun annuncio in più. Prima la riga diceva
      // «Alfa: in pausa.» e la SnackBar ripeteva il suo testo.
      expect(tester.takeAnnouncements(), isEmpty);
      expect(
        toastSaid(tester),
        'Alfa: in pausa: non parte da sola finché non la riattivi.',
      );
      expect(
        find.text('In pausa: non parte da sola finché non la riattivi.'),
        findsOneWidget,
      );
      expect(
        topOf(tester, 'auto.row.a1'),
        greaterThan(topOf(tester, 'auto.list.group.paused')),
      );
      expect(focused(), 'auto.row.a1');

      await key(tester, LogicalKeyboardKey.space);
      expect(tester.takeAnnouncements(), isEmpty);
      expect(toastSaid(tester), 'Alfa: riattivata, prossima oggi alle 08:00.');
      expect(
        find.text('Riattivata · prossima oggi alle 08:00.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('auto.list.group.paused')),
        findsNothing,
      );
      semantics.dispose();
    });

    testWidgets(
      'su Linux le regioni vive non arrivano al lettore: Spazio lo fa '
      'annunciare al toast, una volta',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await seedThree();
        await pump(tester);

        await key(tester, LogicalKeyboardKey.tab);
        // Entrando, i tasti della lista (il loro test è qui sotto).
        expect(tester.takeAnnouncements(), hasLength(1));
        await key(tester, LogicalKeyboardKey.space);

        // Uno, col nome davanti; dopo, quello che il toast aggiunge sulla
        // sua azione è suo (automation_feedback_test).
        final said = tester.takeAnnouncements();
        expect(said, hasLength(1));
        expect(
          said.single.message,
          startsWith(
            'Alfa: in pausa: non parte da sola finché non la riattivi.',
          ),
        );
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'su Linux i tasti della lista si dicono la prima volta che una riga '
      'prende il fuoco dalla tastiera, e poi mai più',
      (tester) async {
        // Prima stavano solo nel suggerimento della riga, che su Linux non
        // arriva a Orca: frecce, Spazio e Canc non li diceva niente.
        final semantics = tester.ensureSemantics();
        await seedThree();
        await pump(tester);

        await key(tester, LogicalKeyboardKey.tab);
        expect(focused(), 'auto.row.a1');
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(_keysSpoken),
        ]);

        // Le righe dopo, l'uscita e il rientro: niente di nuovo da dire.
        await key(tester, LogicalKeyboardKey.arrowDown);
        await key(tester, LogicalKeyboardKey.end);
        await key(tester, LogicalKeyboardKey.tab);
        await key(tester, LogicalKeyboardKey.tab, shift: true);
        expect(focused(), 'auto.row.m1');
        expect(tester.takeAnnouncements(), isEmpty);
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets(
      'su Linux un clic che dà il fuoco a una riga non li dice: il tasto '
      'dopo sì, una volta',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await seedThree();
        await pump(tester);

        await tester.tap(
          find.byKey(const ValueKey('auto.row.a2.name')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(focused(), 'auto.row.a2');
        expect(tester.takeAnnouncements(), isEmpty);

        await key(tester, LogicalKeyboardKey.arrowDown);
        expect(focused(), 'auto.row.m1');
        expect(tester.takeAnnouncements(), [
          isAccessibilityAnnouncement(_keysSpoken),
        ]);
        semantics.dispose();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
    );

    testWidgets('dove il suggerimento della riga arriva al lettore, la lista '
        'non annuncia niente', (tester) async {
      final semantics = tester.ensureSemantics();
      await seedThree();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.row.a1');
      expect(tester.takeAnnouncements(), isEmpty);
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('Canc chiede; Esc tiene; confermata, il fuoco passa alla '
        'riga che prende il suo posto', (tester) async {
      await seedThree();
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.delete);
      expect(find.text('Eliminare «Alfa»?'), findsOneWidget);
      await key(tester, LogicalKeyboardKey.escape);
      expect(find.byKey(const ValueKey('auto.delete.dialog')), findsNothing);
      expect(find.byKey(const ValueKey('auto.row.a1')), findsOneWidget);
      expect(focused(), 'auto.row.a1');

      await key(tester, LogicalKeyboardKey.delete);
      await tester.tap(find.byKey(const ValueKey('auto.delete.confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.row.a1')), findsNothing);
      expect(find.text('Automazione «Alfa» eliminata.'), findsOneWidget);
      expect(focused(), 'auto.row.a2');
      // E da lì la tastiera continua.
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'auto.row.m1');
    });
  });

  group('la legenda dei tasti', () {
    const legend = ValueKey('auto.list.keys');

    Future<void> seedTwo() => bench.seed([
      automation('a1', name: 'Alfa'),
      automation('m1', name: 'Gamma', cron: null),
    ]);

    /// Se la legenda si vede. Il suo posto c'è sempre: comparendo non
    /// sposta niente sotto la lista.
    bool shown(WidgetTester tester) => tester
        .widget<Visibility>(
          find
              .ancestor(
                of: find.byKey(legend),
                matching: find.byType(Visibility),
              )
              .first,
        )
        .visible;

    /// La parola di Spazio nella legenda, quella che si vede.
    String spaceWord(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const ValueKey('auto.list.keys.space')))
        .data!;

    testWidgets('compare con la tastiera su una riga, sotto l\'ultima; un '
        'clic la toglie', (tester) async {
      await seedTwo();
      await pump(tester);
      // Il puntatore o niente: non si vede.
      expect(shown(tester), isFalse);

      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'auto.row.m1');
      expect(shown(tester), isTrue);
      // Un rigo, 12 px sotto l'ultima riga.
      expect(
        topOf(tester, 'auto.list.keys') -
            tester.getBottomLeft(find.byKey(const ValueKey('auto.row.m1'))).dy,
        12,
      );

      // Un clic: la riga tiene il fuoco, la legenda se ne va.
      await tester.tap(
        find.byKey(const ValueKey('auto.row.a1.name')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(focused(), 'auto.row.a1');
      expect(shown(tester), isFalse);

      // Il tasto dopo la riporta.
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(shown(tester), isTrue);
    });

    testWidgets('comparendo, sparendo o cambiando parola non sposta niente '
        'sotto la lista', (tester) async {
      // Prima, comparendo, spingeva giù di 32 px quello che stava sotto.
      await bench.seed([
        automation('a1', name: 'Alfa'),
        automation('p1', name: 'Zeta', active: false),
      ]);
      await pump(tester);
      final rest = topOf(tester, 'dopo');

      await key(tester, LogicalKeyboardKey.tab);
      expect(shown(tester), isTrue);
      expect(spaceWord(tester), 'pausa');
      expect(topOf(tester, 'dopo'), rest);

      await key(tester, LogicalKeyboardKey.end);
      expect(focused(), 'auto.row.p1');
      expect(spaceWord(tester), 'riattiva');
      expect(topOf(tester, 'dopo'), rest);

      await tester.tap(
        find.byKey(const ValueKey('auto.row.a1.name')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(shown(tester), isFalse);
      expect(topOf(tester, 'dopo'), rest);
    });

    testWidgets('Spazio dice «riattiva» su una riga in pausa, «pausa» sulle '
        'altre, e segue la riga quando Spazio la cambia', (tester) async {
      await bench.seed([
        automation('a1', name: 'Alfa'),
        automation('p1', name: 'Zeta', active: false),
      ]);
      await pump(tester);

      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.row.a1');
      expect(spaceWord(tester), 'pausa');
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'auto.row.p1');
      expect(spaceWord(tester), 'riattiva');

      // Riattivata, la stessa riga dice di nuovo «pausa».
      await key(tester, LogicalKeyboardKey.space);
      expect(focused(), 'auto.row.p1');
      expect(spaceWord(tester), 'pausa');
    });

    testWidgets('dice i tasti delle righe, coi chip, Canc compreso; chi '
        'legge lo schermo li sente dal suggerimento della riga', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await seedTwo();
      await pump(tester);
      await key(tester, LogicalKeyboardKey.tab);

      final chips = [
        for (final chip in tester.widgetList<AutomationKeyChip>(
          find.descendant(
            of: find.byKey(legend),
            matching: find.byType(AutomationKeyChip),
          ),
        ))
          chip.keys,
      ];
      // Tutti i tasti della riga, quelli del suggerimento, dell'annuncio su
      // Linux e dei chip del menu: prima Ctrl+H c'era dappertutto tranne
      // qui.
      expect(chips, [
        '↑↓',
        'Invio',
        'Ctrl+Invio',
        'Spazio',
        'Canc',
        'Ctrl+H',
        'Maiusc+F10',
      ]);
      // Il gesto con il nome del pulsante e del menu, «Esegui ora»: prima
      // era «esegue», accanto a «scegli». «elimina…» coi puntini della voce
      // del menu: chiede prima.
      for (final word in [
        'scegli',
        'modifica',
        'esegui ora',
        'pausa',
        'elimina…',
        'storico',
        'altre azioni',
      ]) {
        final text = find.descendant(
          of: find.byKey(legend),
          matching: find.text(word),
        );
        expect(text, findsOneWidget, reason: word);
        final style = tester.widget<Text>(text).style!;
        expect(style.color, AutomationInk.faint, reason: word);
        expect(style.fontSize, 12.5, reason: word);
      }
      expect(find.bySemanticsLabel('scegli'), findsNothing);
      // E il suggerimento della riga col fuoco dice gli stessi tasti, con le
      // stesse parole e nello stesso ordine (più Inizio e Fine).
      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.a1'))).hint,
        _rowHint,
      );
      semantics.dispose();
    });

    testWidgets('smontata sotto un FocusManager nuovo, con la legenda in '
        'vista, non chiede di ridisegnarsi', (tester) async {
      // Dopo un test fallito il banco lascia l'albero com'è e cambia
      // FocusManager, e il test dopo smonta quella lista. Prima il dispose
      // rileggeva `lastInputWasKeyboard`: col FocusManager nuovo il valore
      // si azzerava, e l'avviso arrivava alla lista già smontata, che
      // provava a togliere la legenda. Il test dopo falliva per lei.
      await seedTwo();
      await pump(tester);
      await key(tester, LogicalKeyboardKey.tab);
      expect(shown(tester), isTrue);

      final owner = tester.binding.buildOwner!;
      final before = owner.focusManager;
      final fresh = FocusManager();
      addTearDown(() {
        owner.focusManager = before;
        fresh.dispose();
      });
      owner.focusManager = fresh;
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('fuori dalla lista non c\'è: il Tab che esce la toglie', (
      tester,
    ) async {
      await seedTwo();
      await pump(tester);
      await key(tester, LogicalKeyboardKey.tab);
      expect(shown(tester), isTrue);

      await key(tester, LogicalKeyboardKey.tab);
      expect(
        Focus.of(tester.element(find.text('dopo'))).hasPrimaryFocus,
        isTrue,
      );
      expect(shown(tester), isFalse);
    });
  });

  group('il fuoco resta in vista quando la riga cambia posto', () {
    testWidgets('Spazio in una vista corta: la riga scende fra «In pausa» '
        'e la vista la segue', (tester) async {
      await seedEight();
      await pump(tester, size: const Size(1100, 600));

      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.row.r0');
      await key(tester, LogicalKeyboardKey.space);

      expect(focused(), 'auto.row.r0');
      expect(
        topOf(tester, 'auto.row.r0'),
        greaterThan(topOf(tester, 'auto.list.group.paused')),
      );
      expectInView(tester, 'r0', 600);
    });

    testWidgets('il compito della riga col fuoco fallisce: sale fra «Da '
        'sistemare», e la vista la segue', (tester) async {
      await seedEight(logs: [runLog('r7', taskId: 'bgtask:1')]);
      await pump(tester, size: const Size(1100, 600));
      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.end);
      expect(focused(), 'auto.row.r7');

      bench.queue.put([failedTask('bgtask:1')]);
      await tester.pumpAndSettle();

      expect(focused(), 'auto.row.r7');
      expect(
        topOf(tester, 'auto.row.r7'),
        lessThan(topOf(tester, 'auto.list.group.active')),
      );
      expectInView(tester, 'r7', 600);
    });

    testWidgets('la riga col fuoco non si sposta: se hai fatto scorrere la '
        'pagina, la pagina resta dov\'è', (tester) async {
      await seedEight(logs: [runLog('r5', taskId: 'bgtask:1')]);
      await pump(tester, size: const Size(1100, 600));
      await key(tester, LogicalKeyboardKey.tab);
      expect(focused(), 'auto.row.r0');

      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      scroll.jumpTo(400);
      await tester.pump();

      // Cambia un'altra riga, al suo posto: niente da inseguire.
      bench.queue.put([
        BackgroundTask(
          id: 'bgtask:1',
          prompt: 'x',
          projectPath: null,
          planMode: false,
          status: TaskStatus.completed,
          createdAt: AutomationTestBench.now,
          startedAt: AutomationTestBench.now,
        ),
      ]);
      await tester.pumpAndSettle();

      expect(scroll.pixels, 400);
      expect(focused(), 'auto.row.r0');
    });

    testWidgets('la riga col fuoco si sposta mentre guardi altrove (hai '
        'fatto scorrere la pagina): la pagina non torna indietro', (
      tester,
    ) async {
      await seedEight(logs: [runLog('r6', taskId: 'bgtask:1')]);
      await pump(tester, size: const Size(1100, 600));
      await key(tester, LogicalKeyboardKey.tab);
      await key(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(), 'auto.row.r1');

      final scroll = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      scroll.jumpTo(scroll.maxScrollExtent);
      await tester.pump();
      final away = scroll.pixels;
      final before = tester.getRect(find.byKey(const ValueKey('auto.row.r1')));
      expect(before.bottom, lessThan(0), reason: 'la riga è fuori dalla vista');

      // Il compito di un'altra fallisce: quella sale fra «Da sistemare», e
      // la riga col fuoco scende di un posto. Si è spostata, ma non la
      // stavi guardando.
      bench.queue.put([failedTask('bgtask:1')]);
      await tester.pumpAndSettle();

      expect(topOf(tester, 'auto.row.r1'), greaterThan(before.top));
      expect(scroll.pixels, away);
      expect(focused(), 'auto.row.r1');
    });
  });

  group('niente si sposta sotto il puntatore', () {
    Future<void> seedThreeActive() => bench.seed(
      [
        automation('a1', name: 'Alfa'),
        automation('a2', name: 'Beta', cron: '0 9 * * *'),
        automation('a3', name: 'Gamma', cron: '0 10 * * *'),
      ],
      logs: [runLog('a2', taskId: 'bgtask:1')],
    );

    testWidgets('un clic sull\'interruttore: sotto il puntatore resta la '
        'stessa riga; uscito il puntatore, la lista si riordina', (
      tester,
    ) async {
      await seedThreeActive();
      await pump(tester);

      final at = tester.getCenter(
        find.byKey(const ValueKey('auto.row.a1.switch')),
      );
      // Entra e clicca nello stesso fotogramma, senza un disegno in mezzo:
      // l'ordine da fermare è quello di prima del clic.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.down(at);
      await mouse.up();
      await tester.pumpAndSettle();

      expect(
        find.text('In pausa: non parte da sola finché non la riattivi.'),
        findsOneWidget,
      );
      expect(rowAt(tester, at), 'auto.row.a1');
      expect(
        tester
            .widget<Switch>(find.byKey(const ValueKey('auto.row.a1.switch')))
            .value,
        isFalse,
      );
      // Ferma al suo posto, ma dice in parole che ora è in pausa: il titolo
      // sopra non è più il suo.
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('auto.row.a1.state')))
            .data,
        'In pausa',
      );
      expect(
        find.byKey(const ValueKey('auto.list.group.paused')),
        findsNothing,
      );

      // Il puntatore esce: la lista si rimette in ordine.
      await mouse.moveTo(const Offset(4, 4));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('auto.list.group.paused')),
        findsOneWidget,
      );
      expect(
        topOf(tester, 'auto.row.a1'),
        greaterThan(topOf(tester, 'auto.list.group.paused')),
      );
    });

    testWidgets('un compito che fallisce col puntatore sopra: la riga lo '
        'dice al suo posto, e sale fra «Da sistemare» quando il puntatore '
        'esce', (tester) async {
      await seedThreeActive();
      await pump(tester);
      final at = tester.getCenter(find.byKey(const ValueKey('auto.row.a3')));
      final mouse = await mouseAt(tester, at);

      bench.queue.put([failedTask('bgtask:1')]);
      await tester.pumpAndSettle();

      expect(rowAt(tester, at), 'auto.row.a3');
      expect(
        topOf(tester, 'auto.row.a2'),
        lessThan(topOf(tester, 'auto.row.a3')),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.a2')),
          matching: find.byKey(const ValueKey('auto.row.tile.failed')),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('auto.list.group.needsFix')),
        findsNothing,
      );

      await mouse.moveTo(const Offset(4, 4));
      await tester.pumpAndSettle();

      expect(
        topOf(tester, 'auto.row.a2'),
        lessThan(topOf(tester, 'auto.list.group.active')),
      );
    });
  });

  group('la riga appena creata', () {
    testWidgets('si illumina una volta, poi la lista spegne la luce', (
      tester,
    ) async {
      await bench.seed([automation('a1'), automation('a2', name: 'Altra')]);
      await pump(tester);

      containerOf(tester).read(automationHighlightProvider.notifier).state =
          'a2';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_lit(tester, 'a2'), isTrue);
      expect(_lit(tester, 'a1'), isFalse);

      await tester.pump(const Duration(milliseconds: 800));
      expect(containerOf(tester).read(automationHighlightProvider), 'a2');

      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump();
      expect(containerOf(tester).read(automationHighlightProvider), isNull);
      expect(_lit(tester, 'a2'), isFalse);
    });

    testWidgets('col movimento ridotto la luce è ferma, e dura lo stesso', (
      tester,
    ) async {
      await bench.seed([automation('a1')]);
      await pump(tester, reduceMotion: true);

      containerOf(tester).read(automationHighlightProvider.notifier).state =
          'a1';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1400));
      // Ferma: ancora accesa del tutto, non a metà di una dissolvenza.
      expect(_border(tester, 'a1'), HudTheme.accent);
      expect(containerOf(tester).read(automationHighlightProvider), 'a1');

      await tester.pump(const Duration(milliseconds: 300));
      expect(containerOf(tester).read(automationHighlightProvider), isNull);
      expect(_lit(tester, 'a1'), isFalse);
    });

    testWidgets('col risparmio energia la luce è ferma anche lei, e dura lo '
        'stesso', (tester) async {
      // Il movimento si spegne anche col «Risparmio energia» dell'app, non
      // solo con la richiesta del sistema.
      await bench.seed([automation('a1')]);
      await pump(
        tester,
        settings: const ExtendedAppSettings(powerSaveEnabled: true),
      );

      containerOf(tester).read(automationHighlightProvider.notifier).state =
          'a1';
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1400));
      expect(_border(tester, 'a1'), HudTheme.accent);
      expect(containerOf(tester).read(automationHighlightProvider), 'a1');

      await tester.pump(const Duration(milliseconds: 300));
      expect(containerOf(tester).read(automationHighlightProvider), isNull);
      expect(_lit(tester, 'a1'), isFalse);
    });

    testWidgets('fuori dalla vista, viene portata in vista', (tester) async {
      await bench.seed([
        for (var i = 0; i < 9; i++) automation('r$i', name: 'Riga $i'),
      ]);
      await pump(tester, size: const Size(1100, 600));
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('auto.row.r8'))).dy,
        greaterThan(600),
      );

      containerOf(tester).read(automationHighlightProvider.notifier).state =
          'r8';
      await tester.pump();
      await tester.pump();

      final rect = tester.getRect(find.byKey(const ValueKey('auto.row.r8')));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(600));
      await tester.pump(const Duration(seconds: 2));
    });
  });

  group('larghezze', () {
    for (final width in [560.0, 400.0]) {
      testWidgets('a ${width.toInt()} px i controlli vanno sotto il testo, '
          'senza strabordare', (tester) async {
        await bench.seed(
          [
            automation(
              'a1',
              name:
                  'Un controllo con un nome davvero molto lungo che non sta '
                  'su una riga',
              prompt:
                  'guarda tutti i progetti, uno per uno, e dimmi quali hanno '
                  'i test rossi e perché, senza toccare niente',
            ),
            automation('d1', name: 'Rotta', prompt: null),
          ],
          logs: [runLog('a1', error: 'boom')],
        );
        await pump(tester, size: Size(width, 1200));

        expect(tester.takeException(), isNull);
        final row = tester.getRect(find.byKey(const ValueKey('auto.row.a1')));
        final run = tester.getRect(
          find.byKey(const ValueKey('auto.row.a1.run')),
        );
        final name = tester.getRect(
          find.byKey(const ValueKey('auto.row.a1.name')),
        );
        expect(run.top, greaterThan(name.bottom), reason: 'sotto il testo');
        expect(run.right, lessThanOrEqualTo(row.right));
        // I bersagli restano grandi abbastanza.
        expect(run.height, greaterThanOrEqualTo(40));
        final menu = tester.getSize(
          find.byKey(const ValueKey('auto.row.a1.menu')),
        );
        expect(menu.width, greaterThanOrEqualTo(40));
        expect(menu.height, greaterThanOrEqualTo(40));
        // Il passo che non ci sta accanto all'ultima esecuzione va sotto, e
        // resta nella riga; il suo bersaglio prende anche i 10 px sotto le
        // sue parole.
        final step = find.byKey(const ValueKey('auto.row.d1.fix'));
        final fix = tester.getRect(step);
        final last = tester.getRect(
          find.byKey(const ValueKey('auto.row.d1.last')),
        );
        final rotta = tester.getRect(find.byKey(const ValueKey('auto.row.d1')));
        expect(fix.top, greaterThanOrEqualTo(last.bottom), reason: 'sotto');
        expect(fix.right, lessThanOrEqualTo(rotta.right));
        final below = fix.bottomCenter + const Offset(0, 10);
        expect(
          tester
              .hitTestOnBinding(below)
              .path
              .any((e) => identical(e.target, tester.renderObject(step))),
          isTrue,
        );
      });
    }

    testWidgets('col testo ingrandito i controlli vanno sotto prima: a 1100 '
        'px e 2× il testo ha la sua colonna, e niente straborda', (
      tester,
    ) async {
      await bench.seed(
        [
          automation('a1', name: 'Riepilogo serale', cron: '0 20 * * *'),
          automation('d1', name: 'Pulizia', prompt: null),
        ],
        logs: [runLog('a1', error: 'boom')],
      );
      await pump(tester, size: const Size(1100, 1600), textScale: 2);

      expect(tester.takeException(), isNull);
      final run = tester.getRect(find.byKey(const ValueKey('auto.row.a1.run')));
      final name = tester.getRect(
        find.byKey(const ValueKey('auto.row.a1.name')),
      );
      expect(run.top, greaterThan(name.bottom), reason: 'sotto il testo');
    });

    for (final width in [560.0, 400.0]) {
      testWidgets('a ${width.toInt()} px e 2× i glifi cresciuti non fanno '
          'strabordare i controlli', (tester) async {
        await bench.seed(
          [
            automation('a1', name: 'Riepilogo serale', cron: '0 20 * * *'),
            automation('p1', name: 'In pausa', active: false),
            automation(
              'g1',
              name: 'Sparita',
              projectPath: '/non/esiste/un-progetto-dal-nome-lungo',
            ),
          ],
          logs: [runLog('a1', error: 'boom')],
        );
        await pump(tester, size: Size(width, 2400), textScale: 2);

        expect(tester.takeException(), isNull);
        for (final id in ['a1', 'p1', 'g1']) {
          final row = tester.getRect(find.byKey(ValueKey('auto.row.$id')));
          for (final part in ['run', 'menu', 'switch']) {
            final rect = tester.getRect(
              find.byKey(ValueKey('auto.row.$id.$part')),
            );
            expect(
              rect.right,
              lessThanOrEqualTo(row.right),
              reason: '$id.$part',
            );
          }
        }
      });
    }

    testWidgets('il riquadro della lista che non si legge: il glifo cresce '
        'col testo', (tester) async {
      await bench.db.close();
      await pump(tester, textScale: 2);

      final glyph = find.descendant(
        of: find.byType(AutomationList),
        matching: find.byIcon(AppIcons.xCircle),
      );
      expect(tester.getSize(glyph), const Size(32, 32));
      expect(tester.takeException(), isNull);
    });

    testWidgets('largo: i controlli a destra, gli interruttori in colonna', (
      tester,
    ) async {
      await bench.seed([
        automation('a1', name: 'Alfa'),
        automation('m1', name: 'Beta', cron: null),
      ]);
      await pump(tester, size: const Size(1440, 900));

      final a = tester.getRect(
        find.byKey(const ValueKey('auto.row.a1.switch')),
      );
      final m = tester.getRect(
        find.byKey(const ValueKey('auto.row.m1.switch')),
      );
      expect(a.left, m.left);
      final name = tester.getRect(
        find.byKey(const ValueKey('auto.row.a1.name')),
      );
      expect(a.left, greaterThan(name.right));
    });
  });
}

/// Il tema scuro dell'app com'è su Linux, dove l'app gira davvero: densità
/// compatta (ogni pulsante di Material 8 px più basso) e niente spazio per
/// il dito. I temi dell'app si calcolano una volta, con la piattaforma del
/// primo test che li legge: qui si mette quella di Linux, e a fine prova
/// quella di prima. La lista si veste di `AppTheme.darkTheme` da sé.
void _compactTheme() {
  final before = AppTheme.darkTheme;
  AppTheme.darkTheme = before.copyWith(
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  addTearDown(() => AppTheme.darkTheme = before);
}

/// La riga [id] ha la luce: il bordo del suo pannello non è più il filo.
bool _lit(WidgetTester tester, String id) =>
    _border(tester, id) != AutomationInk.hairline;

/// Il colore del bordo del pannello della riga [id].
Color? _border(WidgetTester tester, String id) {
  final row = find.byKey(ValueKey('auto.row.$id'));
  final boxes = find.descendant(
    of: row,
    matching: find.byWidgetPredicate(
      (w) =>
          w is DecoratedBox &&
          w.position == DecorationPosition.background &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).borderRadius ==
              BorderRadius.circular(12),
    ),
  );
  final box = tester.widget<DecoratedBox>(boxes.first);
  return ((box.decoration as BoxDecoration).border as Border?)?.top.color;
}

/// I gesti che aprono altre finestre, contati invece che aperti: lo storico
/// dalle azioni delle righe, l'editor dall'unica strada che lo apre
/// ([editor], con la sua guardia vera), nello stesso elenco.
class _Recorder extends AutomationRowActions {
  final calls = <String>[];

  /// Quello che l'editor finto crea: null, chiuso senza creare niente.
  Future<Automation?> Function()? creating;

  late final editor = AutomationEditorOpener(
    show: (context, request) async {
      final original = request.original;
      if (original == null) {
        calls.add('nuova');
        return creating?.call();
      }
      calls.add(
        request.duplicate
            ? 'duplica ${original.id}'
            : 'modifica ${original.id} ${request.focus.name}',
      );
      return null;
    },
  );

  @override
  void history(BuildContext context, Automation automation) =>
      calls.add('storico ${automation.id}');
}

/// Un database che non risponde mai: ogni lettura resta in volo.
class _SilentDatabase implements Database {
  @override
  dynamic noSuchMethod(Invocation invocation) => Completer<Never>().future;
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

/// Impostazioni ferme: niente letto o scritto su disco.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}
