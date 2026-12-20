import 'dart:async';

import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_list.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_row.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_runs_sheet.dart'
    show showAutomationHistory;
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'automation_png.dart' show loadDashboardPngFonts;
import 'automation_test_harness.dart';

import '../../support/find_tooltip.dart';

/// Quello che chi legge lo schermo sente della riga oltre alla sua frase: i
/// tasti che agiscono su di lei, tutti, con le parole e nell'ordine della
/// legenda. Prima diceva solo «Modifica», poi lasciava fuori Canc e Ctrl+H,
/// poi li diceva con altri verbi e in un altro ordine, senza le frecce.
const _rowHint =
    'Frecce per scegliere, Inizio e Fine per la prima e l\'ultima, Invio '
    'modifica, Ctrl+Invio esegui ora, Spazio pausa o riattiva, Canc elimina '
    '(chiede prima), Ctrl+H storico, Maiusc+F10 altre azioni.';

/// «Eliminare «nome»?» e il suo corpo, come li dice il dialogo.
const _deleteBody = 'Sparisce anche il suo storico. Non si può annullare.';
const _deleteBodyBusy =
    'Sparisce anche il suo storico. Non si può annullare. Il compito già '
    'affidato all\'agente va avanti: lo annulli dal pannello degli agenti.';

void main() {
  late AutomationTestBench bench;
  late _Recorder actions;

  setUp(() async {
    bench = await AutomationTestBench.open();
    actions = _Recorder();
  });
  tearDown(() => bench.close());

  /// La lista sul banco, in una pagina che scorre; [settle] falso quando
  /// uno spinner girerebbe per sempre.
  Future<void> pump(
    WidgetTester tester, {
    ExtendedAppSettings settings = const ExtendedAppSettings(),
    bool reduceMotion = false,
    bool settle = true,
    double width = 1100,
    double height = 1600,
    ThemeMode themeMode = ThemeMode.dark,
    double textScale = 1,
    List<Override> extra = const [],
  }) async {
    tester.view.physicalSize = Size(width, height);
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
          ...extra,
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: themeMode,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduceMotion,
              textScaler: TextScaler.linear(textScale),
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
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
    }
  }

  Finder inRow(String id, Finder matching) => find.descendant(
    of: find.byKey(ValueKey('auto.row.$id')),
    matching: matching,
  );

  String textOf(WidgetTester tester, String key) {
    final text = tester.widget<Text>(find.byKey(ValueKey(key)));
    return text.data ?? text.textSpan!.toPlainText();
  }

  /// Il tooltip dell'interruttore della riga [id].
  String switchTipOf(WidgetTester tester, String id) => tester
      .widget<Tooltip>(
        find
            .ancestor(
              of: find.byKey(ValueKey('auto.row.$id.switch')),
              matching: find.byType(Tooltip),
            )
            .first,
      )
      .message!;

  BackgroundTask task(String id, TaskStatus status, {String? error}) =>
      BackgroundTask(
        id: id,
        prompt: 'x',
        projectPath: null,
        planMode: false,
        status: status,
        createdAt: AutomationTestBench.now,
        startedAt: status == TaskStatus.queued ? null : AutomationTestBench.now,
        error: error,
      );

  /// La piastrella della riga [id]: lo stato [look], e il glifo [icon] nel
  /// tono [tone]. Il glifo e il colore veri, non solo la chiave: uno
  /// scambio nella tabella della piastrella passerebbe inosservato.
  void expectTile(
    WidgetTester tester,
    String id,
    String look, {
    required IconData icon,
    required Color tone,
  }) {
    final tile = inRow(id, find.byKey(ValueKey('auto.row.tile.$look')));
    expect(tile, findsOneWidget, reason: look);
    final glyph = tester.widget<Icon>(
      find.descendant(of: tile, matching: find.byType(Icon)),
    );
    expect(glyph.icon, icon, reason: look);
    expect(glyph.color, tone, reason: look);
  }

  /// Se un tocco in [at] arriva a [target] (il suo primo oggetto disegnato
  /// è sul percorso del tocco).
  bool reaches(WidgetTester tester, Finder target, Offset at) {
    final box = tester.renderObject(target);
    return tester
        .hitTestOnBinding(at)
        .path
        .any((entry) => identical(entry.target, box));
  }

  /// Il passo inline della riga [id] ([slot]: `fix` o `why`): le sue
  /// parole, alto come il rigo (18, non 40: la riga non si allarga), e un
  /// bersaglio di 40 lo stesso, anche sul tema compatto: lo prendono anche
  /// i 10 px sopra e sotto le sue parole, non i 13.
  void expectStep(WidgetTester tester, String id, String slot, String label) {
    final step = find.byKey(ValueKey('auto.row.$id.$slot'));
    expect(step, findsOneWidget, reason: '$id.$slot');
    final words = find.descendant(of: step, matching: find.text(label));
    expect(words, findsOneWidget, reason: label);
    expect(tester.getSize(step).height, lessThan(24), reason: label);
    final rect = tester.getRect(words);
    for (final (dy, hit) in const [
      (-10.0, true),
      (10.0, true),
      (-13.0, false),
      (13.0, false),
    ]) {
      final at = dy < 0
          ? rect.topCenter + Offset(0, dy)
          : rect.bottomCenter + Offset(0, dy);
      expect(reaches(tester, step, at), hit, reason: '$label, $dy px');
    }
  }

  /// [at] è l'anello fermo di chi lavora, col movimento ridotto: tre quarti
  /// di cerchio viola tenue, come nello storico.
  void expectStillRing(WidgetTester tester, Finder at) {
    final ring = tester.widget<CircularProgressIndicator>(
      find.descendant(of: at, matching: find.byType(CircularProgressIndicator)),
    );
    expect(ring.value, 0.75);
    expect(ring.strokeWidth, 2);
    expect(ring.color, HudTheme.violetSoft);
    expect(find.descendant(of: at, matching: find.byType(Icon)), findsNothing);
  }

  /// La parola dello stato accanto all'interruttore non c'è: la dice il
  /// titolo del gruppo sopra, [title].
  void expectSaidByTitle(WidgetTester tester, String id, String title) {
    expect(find.byKey(ValueKey('auto.row.$id.state')), findsNothing);
    expect(find.text(title), findsOneWidget, reason: title);
  }

  group('ogni riga dice il suo stato con glifo e parola', () {
    testWidgets('pianificata: quando parte e la prossima', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester);

      expectTile(
        tester,
        'a1',
        'scheduled',
        icon: AppIcons.scheduledWork,
        tone: HudTheme.accent,
      );
      expectSaidByTitle(tester, 'a1', 'Attive');
      expect(
        textOf(tester, 'auto.row.a1.schedule'),
        'Ogni giorno alle 08:00 · prossima oggi alle 08:00',
      );
      expect(textOf(tester, 'auto.row.a1.last'), 'Mai eseguita');
      expect(
        textOf(tester, 'auto.row.a1.instruction'),
        'guarda i progetti e dimmi quali hanno test rossi',
      );
      expect(textOf(tester, 'auto.row.a1.name'), 'Controllo mattutino');
    });

    testWidgets('solo a mano: il titolo lo dice, la riga non lo ripete', (
      tester,
    ) async {
      await bench.seed([automation('m1', cron: null)]);
      await pump(tester);

      expectTile(
        tester,
        'm1',
        'manual',
        icon: AppIcons.circlePlay,
        tone: AutomationInk.muted,
      );
      expectSaidByTitle(tester, 'm1', 'Solo a mano');
      // «Solo a mano» come pianificazione, sotto il titolo «Solo a mano»:
      // tre volte nella stessa riga, prima.
      expect(find.byKey(const ValueKey('auto.row.m1.schedule')), findsNothing);
      expect(textOf(tester, 'auto.row.m1.last'), 'Mai eseguita');
    });

    testWidgets('in pausa: l\'interruttore spento', (tester) async {
      await bench.seed([automation('p1', active: false)]);
      await pump(tester);

      expectTile(
        tester,
        'p1',
        'paused',
        icon: AppIcons.circlePause,
        tone: HudTheme.indigo,
      );
      expectSaidByTitle(tester, 'p1', 'In pausa');
      // «Da sola»: «Esegui ora» la fa partire anche in pausa.
      expect(
        textOf(tester, 'auto.row.p1.schedule'),
        'In pausa · non parte da sola finché non la riattivi',
      );
      expect(
        tester
            .widget<Switch>(find.byKey(const ValueKey('auto.row.p1.switch')))
            .value,
        isFalse,
      );
    });

    testWidgets('senza istruzione: da sistemare, ambra, e «Esegui ora» spento '
        'col motivo', (tester) async {
      await bench.seed([automation('d1', prompt: null)]);
      await pump(tester);

      expectTile(
        tester,
        'd1',
        'defect',
        icon: AppIcons.triangleAlert,
        tone: HudTheme.amber,
      );
      expectSaidByTitle(tester, 'd1', 'Da sistemare (1)');
      expect(
        textOf(tester, 'auto.row.d1.schedule'),
        'Ogni giorno alle 08:00 · non partirà: manca l\'istruzione',
      );
      expect(
        find.byKey(const ValueKey('auto.row.d1.instruction')),
        findsNothing,
      );

      final run = find.byKey(const ValueKey('auto.row.d1.run'));
      expect(tester.widget<ButtonStyleButton>(run).enabled, isFalse);
      final tip = find.ancestor(of: run, matching: find.byType(Tooltip));
      expect(tester.widget<Tooltip>(tip.first).message, kNoInstructionReason);
      expect(
        kNoInstructionReason,
        'Manca l\'istruzione: aprila e scrivi cosa deve fare.',
      );
    });

    testWidgets('ultima fallita: la croce rossa, l\'ora e «Vedi perché», che '
        'apre lo storico', (tester) async {
      await bench.seed([automation('f1')], logs: [runLog('f1', error: 'boom')]);
      await pump(tester);

      // La croce dello storico (`RunToneStyle`), non quella cerchiata:
      // prima la stessa fallita era ⊗ qui e ✕ nello storico.
      expectTile(
        tester,
        'f1',
        'failed',
        icon: AppIcons.close,
        tone: HudTheme.danger,
      );
      expectSaidByTitle(tester, 'f1', 'Da sistemare (1)');
      expect(textOf(tester, 'auto.row.f1.last'), 'Ultima: fallita alle 03:00');
      // Fallita, ma la prossima resta: la riga continua a dirla.
      expect(
        textOf(tester, 'auto.row.f1.schedule'),
        'Ogni giorno alle 08:00 · prossima oggi alle 08:00',
      );

      await tester.tap(find.byKey(const ValueKey('auto.row.f1.why')));
      await tester.pump();
      expect(actions.calls, ['storico f1']);
    });

    testWidgets('fallita perché il motore non rispondeva: la spina staccata, '
        'neutra, come nello storico che si apre da lei', (tester) async {
      // Prima la stessa esecuzione era una croce rossa qui e una spina
      // staccata nello storico: la regola stava solo nello storico.
      await bench.seed(
        [automation('e1')],
        logs: [runLog('e1', error: 'Connection refused (127.0.0.1:8081)')],
      );
      await pump(tester);

      expectTile(
        tester,
        'e1',
        'external',
        icon: AppIcons.unplug,
        tone: AutomationInk.muted,
      );
      // Nessun tono: il fondo e il bordo neutri della piastrella.
      final tile = tester.widget<Container>(
        inRow('e1', find.byKey(const ValueKey('auto.row.tile.external'))),
      );
      final box = tile.decoration! as BoxDecoration;
      expect(box.color, Colors.white.withValues(alpha: 0.06));
      expect(
        (box.border! as Border).top.color,
        Colors.white.withValues(alpha: 0.12),
      );
      // Il resto non cambia: è fallita, e la riga lo dice.
      expectSaidByTitle(tester, 'e1', 'Da sistemare (1)');
      expect(textOf(tester, 'auto.row.e1.last'), 'Ultima: fallita alle 03:00');
      expectStep(tester, 'e1', 'why', 'Vedi perché');
    });

    testWidgets('partita, ma senza nessun log: dice quando, mai «Mai '
        'eseguita»', (tester) async {
      // Il controller ora legge sempre l'ultimo log di ognuna, anche di una
      // settimanale sommersa dai log di un'oraria: resta il caso del log
      // che non c'è (il database può averlo rifiutato), con l'ora e il conto
      // sull'automazione. Qui i log non ci sono proprio.
      final weekly = DateTime(2026, 10, 28, 9);
      await bench.seed([
        automation(
          'w1',
          name: 'Settimanale',
          cron: '0 9 * * 3',
        ).copyWith(lastRun: weekly, executionCount: 3, successCount: 3),
      ]);
      await pump(tester);

      // Quando, sì; l'esito qui non si sa, e non lo si inventa.
      // 5 giorni e 22 ore: «5 g fa», come lo dicono le altre liste.
      expect(textOf(tester, 'auto.row.w1.last'), 'Ultima: 5 g fa · esito —');
    });

    testWidgets('consegnata, e la coda non ha più il compito: affidata '
        'all\'agente', (tester) async {
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:9')],
      );
      await pump(tester);

      expect(
        textOf(tester, 'auto.row.a1.last'),
        'Ultima: affidata all\'agente 4 h fa',
      );
    });

    testWidgets('in coda: la clessidra viola sulla piastrella, che non gira; '
        'lo spinner sul pulsante finché il compito è vivo', (tester) async {
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:1')],
      );
      await pump(tester, settle: false);
      bench.queue.put([task('bgtask:1', TaskStatus.queued)]);
      await tester.pump();

      // Viola tenue: il colore della mente al lavoro, non quello di uno
      // stato da sistemare. La clessidra, come «In coda» nello storico:
      // prima era il cronometro, che nello storico vuol dire una durata.
      expectTile(
        tester,
        'a1',
        'queued',
        icon: AppIcons.hourglass,
        tone: HudTheme.violetSoft,
      );
      final tile = inRow(
        'a1',
        find.byKey(const ValueKey('auto.row.tile.queued')),
      );
      expect(
        find.descendant(
          of: tile,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      // Gira solo «Esegui ora»: il compito c'è ed è vivo.
      final spinner = inRow(
        'a1',
        find.byKey(const ValueKey('auto.row.working.spinner')),
      );
      expect(spinner, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.a1.run')),
          matching: spinner,
        ),
        findsOneWidget,
      );
      expect(
        textOf(tester, 'auto.row.a1.last'),
        'Ultima: in coda · affidata 4 h fa',
      );
      final run = find.byKey(const ValueKey('auto.row.a1.run'));
      expect(tester.widget<ButtonStyleButton>(run).enabled, isFalse);
      expect(find.byIcon(AppIcons.timer), findsNothing);
    });

    testWidgets('in corso: lo spinner sulla piastrella e sul pulsante', (
      tester,
    ) async {
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:1')],
      );
      await pump(tester, settle: false);
      bench.queue.put([task('bgtask:1', TaskStatus.running)]);
      await tester.pump();

      expect(
        inRow('a1', find.byKey(const ValueKey('auto.row.tile.working'))),
        findsOneWidget,
      );
      expect(
        inRow('a1', find.byKey(const ValueKey('auto.row.working.spinner'))),
        findsNWidgets(2),
      );
      expect(find.byIcon(AppIcons.timer), findsNothing);
    });

    testWidgets('in corso, poi completata', (tester) async {
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:1')],
      );
      await pump(tester, reduceMotion: true);
      bench.queue.put([task('bgtask:1', TaskStatus.running)]);
      await tester.pumpAndSettle();

      expect(
        textOf(tester, 'auto.row.a1.last'),
        'Ultima: in corso · affidata 4 h fa',
      );
      // Movimento ridotto: l'anello fermo dello storico al posto dello
      // spinner, sulla piastrella e sul pulsante. Prima era il cronometro.
      expect(
        find.byKey(const ValueKey('auto.row.working.spinner')),
        findsNothing,
      );
      final still = inRow(
        'a1',
        find.byKey(const ValueKey('auto.row.working.still')),
      );
      expect(still, findsNWidgets(2));
      for (final ring in still.evaluate()) {
        expectStillRing(tester, find.byWidget(ring.widget));
      }
      expect(
        inRow('a1', find.byKey(const ValueKey('auto.row.tile.working'))),
        findsOneWidget,
      );
      expect(find.byIcon(AppIcons.timer), findsNothing);

      bench.queue.setStatus('bgtask:1', TaskStatus.completed);
      await tester.pumpAndSettle();

      expect(textOf(tester, 'auto.row.a1.last'), 'Ultima: completata 4 h fa');
      expect(
        find.byKey(const ValueKey('auto.row.tile.scheduled')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.byKey(const ValueKey('auto.row.a1.run')),
            )
            .enabled,
        isTrue,
      );
    });

    testWidgets('rifiutata dal controllo di sicurezza: bloccata', (
      tester,
    ) async {
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:1')],
      );
      await pump(tester);
      // Un compito fallito senza mai partire: il controllo l'ha fermato.
      bench.queue.put([
        BackgroundTask(
          id: 'bgtask:1',
          prompt: 'x',
          projectPath: null,
          planMode: false,
          status: TaskStatus.failed,
          createdAt: AutomationTestBench.now,
          error: 'comando distruttivo',
        ),
      ]);
      await tester.pumpAndSettle();

      // Chi l'ha bloccata: «bloccata» da sola si leggeva come l'autonomia.
      expect(
        textOf(tester, 'auto.row.a1.last'),
        'Ultima: bloccata dal controllo di sicurezza alle 03:00',
      );
      // Il segno dello storico per un blocco: niente si è rotto, il sistema
      // ha rifiutato apposta. Prima era la croce rossa di una fallita.
      expectTile(
        tester,
        'a1',
        'blocked',
        icon: AppIcons.triangleAlert,
        tone: HudTheme.amber,
      );
      expect(find.byKey(const ValueKey('auto.row.a1.why')), findsOneWidget);
    });

    testWidgets('col risparmio energia niente spinner: in coda la clessidra '
        'e, sul pulsante, l\'anello fermo', (tester) async {
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:1')],
      );
      await pump(
        tester,
        settings: const ExtendedAppSettings(powerSaveEnabled: true),
      );
      bench.queue.put([task('bgtask:1', TaskStatus.queued)]);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('auto.row.working.spinner')),
        findsNothing,
      );
      expectTile(
        tester,
        'a1',
        'queued',
        icon: AppIcons.hourglass,
        tone: HudTheme.violetSoft,
      );
      final still = find.byKey(const ValueKey('auto.row.working.still'));
      expect(still, findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.a1.run')),
          matching: still,
        ),
        findsOneWidget,
      );
      expectStillRing(tester, still);
      expect(find.byIcon(AppIcons.timer), findsNothing);
    });

    testWidgets('lavora in una cartella che non c\'è più: la riga dice che '
        'lavora nella sandbox', (tester) async {
      final handle = tester.ensureSemantics();
      await bench.seed([
        automation('g1', name: 'Sparita', projectPath: '/non/esiste/vecchio'),
        automation('k1', name: 'Al suo posto', projectPath: '/progetti/alfa'),
        automation('s1', name: 'Senza progetto'),
      ]);
      await pump(tester);

      final where = find.byKey(const ValueKey('auto.row.g1.where'));
      expect(where, findsOneWidget);
      expect(
        find.descendant(
          of: where,
          matching: find.text(
            'Lavora nella sandbox: la cartella «vecchio» non c\'è più',
          ),
        ),
        findsOneWidget,
      );
      // Il tono sul triangolo, le parole bianche.
      final glyph = tester.widget<Icon>(
        find.descendant(of: where, matching: find.byType(Icon)),
      );
      expect(glyph.icon, AppIcons.triangleAlert);
      expect(glyph.color, HudTheme.amber);
      final words = tester.widget<Text>(
        find.descendant(of: where, matching: find.byType(Text)),
      );
      expect(words.style!.color, AutomationInk.body);
      expect(words.style!.fontSize, 13);
      // Sotto la pianificazione, sopra l'ultima esecuzione.
      expect(
        tester.getTopLeft(where).dy,
        greaterThanOrEqualTo(
          tester
              .getBottomLeft(find.byKey(const ValueKey('auto.row.g1.schedule')))
              .dy,
        ),
      );
      expect(
        tester.getBottomLeft(where).dy,
        lessThanOrEqualTo(
          tester.getTopLeft(find.byKey(const ValueKey('auto.row.g1.last'))).dy,
        ),
      );
      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.g1'))).label,
        'Sparita, pianificata, ogni giorno alle 08:00, prossima oggi alle '
        '08:00, lavora nella sandbox: la cartella «vecchio» non c\'è più, '
        'mai eseguita',
      );
      // Il gruppo, la piastrella e «Esegui ora» restano quelli di prima
      // (spec §4): parte lo stesso, nella sandbox.
      expectSaidByTitle(tester, 'g1', 'Attive');
      expect(
        inRow('g1', find.byKey(const ValueKey('auto.row.tile.scheduled'))),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.byKey(const ValueKey('auto.row.g1.run')),
            )
            .enabled,
        isTrue,
      );

      // Una cartella che c'è, o nessun progetto: niente in più.
      for (final id in ['k1', 's1']) {
        expect(find.byKey(ValueKey('auto.row.$id.where')), findsNothing);
        expect(
          tester.getSemantics(find.byKey(ValueKey('auto.row.$id'))).label,
          isNot(contains('sandbox')),
          reason: id,
        );
      }
      handle.dispose();
    });
  });

  group('la riga e lo storico che si apre da lei dicono la stessa cosa', () {
    // Le parole disegnate davvero: la riga della lista e lo storico vero,
    // per ogni esito che la memoria degli agenti dice di un compito che la
    // coda non tiene più. Prima, per un compito fermo a chiedere, la riga
    // diceva «serve te · affidata» — c'è bisogno di te, e l'agente ce l'ha
    // ancora — e lo storico accanto «Fermata a chiedere: non si può più
    // riprendere».
    // E i segni, non solo le parole: la piastrella della riga (stato,
    // glifo, tono) e il glifo, il tono e il bordo della riga dello storico,
    // scritti per ogni esito. Prima il confronto era sulle parole, e una
    // piastrella che ignorasse «da fuori» per gli esiti della memoria
    // passava inosservata.
    const scheduled = (
      look: 'scheduled',
      icon: AppIcons.scheduledWork,
      tone: HudTheme.accent,
    );
    final external = (
      look: 'external',
      icon: AppIcons.unplug,
      tone: AutomationInk.muted,
    );
    const outside = (
      icon: AppIcons.unplug,
      color: GraphNodeStyle.neutral,
      edge: 0.28,
    );
    for (final (props, task, line, tile, history) in [
      (
        const {'outcome': 'completed'},
        null,
        'Ultima: completata 4 h fa',
        scheduled,
        (icon: AppIcons.check, color: HudTheme.ok, edge: 0.16),
      ),
      (
        const {'outcome': 'stopped', 'summary': 'Su quale progetto?'},
        null,
        'Ultima: fermata a chiedere 4 h fa',
        scheduled,
        (icon: AppIcons.hand, color: GraphNodeStyle.neutral, edge: 0.16),
      ),
      (
        const {'outcome': 'cancelled'},
        null,
        'Ultima: annullata 4 h fa',
        scheduled,
        (icon: AppIcons.circleStop, color: GraphNodeStyle.neutral, edge: 0.16),
      ),
      (
        const {'outcome': 'interrupted'},
        null,
        'Ultima: interrotta 4 h fa',
        scheduled,
        (icon: AppIcons.unplug, color: GraphNodeStyle.neutral, edge: 0.16),
      ),
      // Il motore che non risponde, detto dal riassunto: da fuori.
      (
        const {'outcome': 'failed', 'summary': 'Il motore AI non ha risposto.'},
        null,
        'Ultima: fallita alle 03:00',
        external,
        outside,
      ),
      // Da fuori perché lo dice il codice d'arresto della memoria, anche se
      // il riassunto non lo direbbe.
      (
        const {
          'outcome': 'failed',
          'stopCode': 'backendUnavailable',
          'summary': 'boom',
        },
        null,
        'Ultima: fallita alle 03:00',
        external,
        outside,
      ),
      (
        const {
          'outcome': 'failed',
          'stopCode': 'blockedBySafety',
          'summary': 'comando distruttivo',
        },
        null,
        'Ultima: bloccata dal controllo di sicurezza alle 03:00',
        (look: 'blocked', icon: AppIcons.triangleAlert, tone: HudTheme.amber),
        (icon: AppIcons.triangleAlert, color: HudTheme.amber, edge: 0.45),
      ),
      // Senza memoria: si sa solo della consegna, e lo dicono tutti e due.
      (
        const <String, String>{},
        null,
        'Ultima: affidata all\'agente 4 h fa',
        scheduled,
        (icon: AppIcons.send, color: GraphNodeStyle.neutral, edge: 0.16),
      ),
      // Ancora in coda, fallita per il trasporto: da fuori per l'esito che
      // la coda ha scritto, non per il testo.
      (
        const <String, String>{},
        BackgroundTask(
          id: 'bgtask:9',
          prompt: 'x',
          projectPath: null,
          planMode: false,
          status: TaskStatus.failed,
          createdAt: AutomationTestBench.now,
          startedAt: AutomationTestBench.now,
          error: 'boom',
          outcome: const RunOutcome(
            verdict: RunVerdict.failed,
            stopCode: StopCode.transportError,
            rationale: 'boom',
          ),
        ),
        'Ultima: fallita alle 03:00',
        external,
        outside,
      ),
    ]) {
      final name = task != null
          ? 'coda ${task.outcome!.stopCode.name}'
          : 'memoria ${props['stopCode'] ?? props['outcome'] ?? 'vuota'}';
      testWidgets('$name: «$line», coi segni di tutti e due', (tester) async {
        final a = automation('a1');
        await bench.seed([a], logs: [runLog('a1', taskId: 'bgtask:9')]);
        await pump(tester);
        if (props.isNotEmpty) bench.memory.remember('bgtask:9', props);
        if (task != null) bench.queue.put([task]);
        await tester.pumpAndSettle();

        final said = textOf(tester, 'auto.row.a1.last');
        expect(said, line);
        expectTile(tester, 'a1', tile.look, icon: tile.icon, tone: tile.tone);

        // Lo storico, per la strada che la riga gli fa fare.
        unawaited(
          showAutomationHistory(
            tester.element(find.byKey(const ValueKey('auto.row.a1'))),
            a,
          ),
        );
        await tester.pumpAndSettle();
        final word = tester
            .widget<Text>(
              find.byKey(const ValueKey('auto.history.run.a1-3.word')),
            )
            .data!;
        expect(said, startsWith('Ultima: ${word.toLowerCase()}'));

        final run = find.byKey(const ValueKey('auto.history.run.a1-3'));
        final glyph = tester.widget<Icon>(
          find.descendant(of: run, matching: find.byIcon(history.icon)),
        );
        expect(glyph.color, history.color, reason: name);
        final frame = tester.widget<DecoratedBox>(
          find
              .descendant(
                of: run,
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is DecoratedBox &&
                      w.position == DecorationPosition.background &&
                      w.decoration is BoxDecoration &&
                      (w.decoration as BoxDecoration).border != null,
                ),
              )
              .first,
        );
        final edge =
            ((frame.decoration as BoxDecoration).border! as Border).top.color;
        expect(
          (edge.r, edge.g, edge.b),
          (history.color.r, history.color.g, history.color.b),
          reason: name,
        );
        expect(edge.a, closeTo(history.edge, 0.005), reason: name);
      });
    }

    testWidgets('fermo a chiedere: «serve te» finché la coda lo tiene, poi '
        '«fermata a chiedere» quando la coda lo lascia', (tester) async {
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:9')],
      );
      // La coda del banco non ha punti di ripresa (sono suoi, privati): qui
      // il compito si riprende, come nella sessione in cui si è fermato.
      await pump(
        tester,
        extra: [
          automationTaskResumableProvider.overrideWith((ref, id) => true),
        ],
      );
      bench.queue.put([task('bgtask:9', TaskStatus.needsInput)]);
      await tester.pumpAndSettle();
      expect(
        textOf(tester, 'auto.row.a1.last'),
        'Ultima: serve te · affidata 4 h fa',
      );

      // La coda lo lascia andare, e la memoria ha registrato com'è finito:
      // lo stesso esito, ma nessuno può più rispondergli. La riga si
      // ridisegna anche se l'esito è sempre «fermo a chiedere».
      bench.memory.remember('bgtask:9', const {'outcome': 'stopped'});
      bench.queue.put(const []);
      await tester.pumpAndSettle();
      expect(
        textOf(tester, 'auto.row.a1.last'),
        'Ultima: fermata a chiedere 4 h fa',
      );
    });

    testWidgets('fermo a chiedere, e la coda non lo sa più riprendere (dopo '
        'un riavvio): «fermata a chiedere», non più affidato', (tester) async {
      // La coda ricarica i compiti fermi a chiedere, ma il punto da cui
      // ripartire viveva in memoria: il pannello degli agenti offre solo
      // «Ricomincia». Prima la riga diceva ancora «serve te · affidata».
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:9')],
      );
      await pump(
        tester,
        extra: [
          automationTaskResumableProvider.overrideWith((ref, id) => false),
        ],
      );
      bench.queue.put([task('bgtask:9', TaskStatus.needsInput)]);
      await tester.pumpAndSettle();

      final said = textOf(tester, 'auto.row.a1.last');
      expect(said, 'Ultima: fermata a chiedere 4 h fa');
      expect(said, isNot(contains('affidata')));
    });

    testWidgets('fermo a chiedere e uscito dalla coda: chi legge lo schermo '
        'non sente «serve te»', (tester) async {
      final handle = tester.ensureSemantics();
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:9')],
      );
      await pump(tester);
      bench.memory.remember('bgtask:9', const {'outcome': 'stopped'});
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.a1'))),
        isSemantics(
          label:
              'Controllo mattutino, pianificata, ogni giorno alle 08:00, '
              'prossima oggi alle 08:00, ultima: fermata a chiedere 4 h fa',
          hint: _rowHint,
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
        ),
      );
      // Non chiede niente: resta fra le attive, col suo glifo.
      expectTile(
        tester,
        'a1',
        'scheduled',
        icon: AppIcons.scheduledWork,
        tone: HudTheme.accent,
      );
      handle.dispose();
    });
  });

  group('pausa e ripresa', () {
    testWidgets('l\'interruttore la mette in pausa, lo dice, e «Annulla» la '
        'riattiva', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester);

      final toggle = find.byKey(const ValueKey('auto.row.a1.switch'));
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(
        find.text('In pausa: non parte da sola finché non la riattivi.'),
        findsOneWidget,
      );
      // Senza un puntatore sopra (un tocco) la lista si riordina subito:
      // la riga sta fra quelle in pausa, e il titolo lo dice per lei.
      expect(
        find.byKey(const ValueKey('auto.list.group.paused')),
        findsOneWidget,
      );
      expectSaidByTitle(tester, 'a1', 'In pausa');
      expect(tester.widget<Switch>(toggle).value, isFalse);
      // Il clic sull'interruttore resta suo: non apre anche l'editor.
      expect(actions.calls, isEmpty);

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      expectSaidByTitle(tester, 'a1', 'Attive');
      expect(tester.widget<Switch>(toggle).value, isTrue);
    });

    testWidgets('Spazio su una a mano: la pausa non promette «finché non la '
        'riattivi», che riattivata resta a mano; su Linux si sente col nome', (
      tester,
    ) async {
      // Prima il toast, la riga e Orca dicevano «non parte da sola finché
      // non la riattivi»: riattivata, una a mano la avvii tu lo stesso.
      final semantics = tester.ensureSemantics();
      await bench.seed([automation('m1', name: 'Alfa', cron: null)]);
      await pump(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'auto.row.m1');
      // I tasti della lista, la prima volta che una riga prende il fuoco.
      tester.takeAnnouncements();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      // «Esegui ora» con lo spazio che non va a capo: il nome del pulsante
      // resta intero anche dove la frase va a capo, come in «Stato».
      expect(
        find.text('In pausa: la avvii solo tu, con «Esegui\u00a0ora».'),
        findsOneWidget,
      );
      expect(find.textContaining('finché non la riattivi'), findsNothing);
      final said = tester.takeAnnouncements();
      expect(said, hasLength(1));
      expect(
        said.single.message,
        startsWith('Alfa: in pausa: la avvii solo tu, con «Esegui\u00a0ora».'),
      );
      semantics.dispose();
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('riattivata: dice quando partirà', (tester) async {
      await bench.seed([automation('p1', active: false)]);
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('auto.row.p1.switch')));
      await tester.pumpAndSettle();

      expect(
        find.text('Riattivata · prossima oggi alle 08:00.'),
        findsOneWidget,
      );
    });

    testWidgets('riattivata a mano: solo «Riattivata.»', (tester) async {
      await bench.seed([automation('p1', active: false, cron: null)]);
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('auto.row.p1.switch')));
      await tester.pumpAndSettle();

      expect(find.text('Riattivata.'), findsOneWidget);
    });

    testWidgets('riattivata ma ferma da un blocco: lo dice subito', (
      tester,
    ) async {
      await bench.seed([automation('p1', active: false)]);
      tester.view.physicalSize = const Size(1100, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          gate: const AutomationGate(
            featureEnabled: true,
            autonomyAllows: false,
            switchOn: true,
          ),
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: AutomationList()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('auto.row.p1.switch')));
      await tester.pumpAndSettle();

      expect(
        find.text('Riattivata. Ferma: l\'autonomia è «Solo su richiesta».'),
        findsOneWidget,
      );
      // Accanto all'interruttore acceso niente «Ferma»: si leggeva «Ferma
      // [●]». Lo dicono la piastrella e la pianificazione.
      expect(find.byKey(const ValueKey('auto.row.p1.state')), findsNothing);
      expect(
        textOf(tester, 'auto.row.p1.schedule'),
        'Ogni giorno alle 08:00 · ferma: l\'autonomia è «Solo su richiesta»',
      );
      // Il glifo di «Ferma», lo stesso del banner e dell'intestazione.
      expectTile(
        tester,
        'p1',
        'stopped',
        icon: AppIcons.power,
        tone: HudTheme.amber,
      );
      // L'interruttore acceso non la fa partire: il tooltip dice dove la si
      // sblocca. Il clic ha dato il fuoco alla riga: il tasto c'è, attaccato
      // al gesto che fa (Spazio la mette in pausa, non la sblocca).
      expect(
        switchTipOf(tester, 'p1'),
        'Metti in pausa «Controllo mattutino» (Spazio) · per farla ripartire, '
        'sblocca dal riquadro qui sopra',
      );
    });

    testWidgets('messa in pausa sotto un blocco: il toast e la riga non '
        'promettono «finché non la riattivi», che riattivata resterebbe '
        'ferma', (tester) async {
      // Prima la pausa diceva «non parte da sola finché non la riattivi», e
      // subito dopo «Annulla» rispondeva «Riattivata. Ferma: …».
      await bench.seed([automation('a1')]);
      tester.view.physicalSize = const Size(1100, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          gate: const AutomationGate(
            featureEnabled: true,
            autonomyAllows: false,
            switchOn: true,
          ),
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: AutomationList()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.switch')));
      await tester.pumpAndSettle();

      expect(find.text('In pausa: non parte da sola.'), findsOneWidget);
      expect(find.textContaining('finché non la riattivi'), findsNothing);
      expect(
        textOf(tester, 'auto.row.a1.schedule'),
        'In pausa · non parte da sola',
      );
    });

    testWidgets('il tooltip dell\'interruttore nomina l\'automazione', (
      tester,
    ) async {
      await bench.seed([
        automation('a1'),
        automation('p1', name: 'Backup', active: false),
      ]);
      await pump(tester);

      expect(switchTipOf(tester, 'a1'), 'Metti in pausa «Controllo mattutino»');
      expect(switchTipOf(tester, 'p1'), 'Riattiva «Backup»');
    });

    testWidgets('ferma, senza fuoco: il tooltip dice dove la si sblocca, '
        'senza un tasto che lì non arriva', (tester) async {
      await bench.seed([automation('a1', name: 'Alfa')]);
      tester.view.physicalSize = const Size(1100, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        bench.scope(
          gate: const AutomationGate(
            featureEnabled: true,
            autonomyAllows: false,
            switchOn: true,
          ),
          extra: [
            extendedSettingsProvider.overrideWith(
              (ref) => _FixedSettings(const ExtendedAppSettings()),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: AutomationList()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        switchTipOf(tester, 'a1'),
        'Metti in pausa «Alfa» · per farla ripartire, sblocca dal riquadro '
        'qui sopra',
      );
      expect(find.byKey(const ValueKey('auto.row.a1.state')), findsNothing);
      // A voce il nome della proprietà, come sulle altre.
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.a1.switch'))),
        isSemantics(
          label: 'Attiva «Alfa»',
          hasToggledState: true,
          isToggled: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });
  });

  group('ogni riga da sistemare dice il suo prossimo passo', () {
    testWidgets('senza istruzione: «Scrivi cosa deve fare» apre l\'editor '
        'sull\'istruzione', (tester) async {
      _compactTheme();
      await bench.seed([automation('d1', prompt: null)]);
      await pump(tester);

      expectStep(tester, 'd1', 'fix', 'Scrivi cosa deve fare');
      expect(find.byKey(const ValueKey('auto.row.d1.why')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('auto.row.d1.fix')));
      await tester.pump();
      expect(actions.calls, ['modifica d1 instruction']);
    });

    testWidgets('pianificazione rotta: «Correggi «Quando»» apre l\'editor sul '
        '«Quando»', (tester) async {
      _compactTheme();
      await bench.seed([automation('x1', cron: 'quando mi va')]);
      await pump(tester);

      // Il campo col suo nome, e lo stesso verbo dell'editor («Correggi
      // «Quando»: …»): «Correggi quando», senza virgolette, si leggeva come
      // una frase a metà.
      expectStep(tester, 'x1', 'fix', 'Correggi «Quando»');
      await tester.tap(find.byKey(const ValueKey('auto.row.x1.fix')));
      await tester.pump();
      expect(actions.calls, ['modifica x1 schedule']);
    });

    testWidgets('un difetto e un\'esecuzione andata male: il passo è il '
        'difetto, uno solo', (tester) async {
      await bench.seed(
        [automation('d1', prompt: null)],
        logs: [runLog('d1', error: 'boom')],
      );
      await pump(tester);

      expectStep(tester, 'd1', 'fix', 'Scrivi cosa deve fare');
      expect(find.byKey(const ValueKey('auto.row.d1.why')), findsNothing);
    });

    testWidgets('«Vedi perché» resta in ogni gruppo, anche in pausa; una '
        'riga senza niente da fare non ha passo', (tester) async {
      await bench.seed(
        [
          automation('p1', name: 'In pausa', active: false),
          automation('a1', name: 'Tranquilla'),
        ],
        logs: [runLog('p1', error: 'boom')],
      );
      await pump(tester);

      expectStep(tester, 'p1', 'why', 'Vedi perché');
      await tester.tap(find.byKey(const ValueKey('auto.row.p1.why')));
      await tester.pump();
      expect(actions.calls, ['storico p1']);
      expect(find.byKey(const ValueKey('auto.row.a1.why')), findsNothing);
      expect(find.byKey(const ValueKey('auto.row.a1.fix')), findsNothing);
    });

    testWidgets('il passo tiene il passo della lista: «Ultima» a 18 px dalla '
        'pianificazione come nelle altre righe, e la riga cresce di 3 px', (
      tester,
    ) async {
      await bench.seed(
        [automation('f1'), automation('a1', name: 'Tranquilla')],
        logs: [
          runLog('f1', error: 'boom'),
          runLog('a1', taskId: 'bgtask:1'),
        ],
      );
      await pump(tester);

      double gap(String id) =>
          tester.getTopLeft(find.byKey(ValueKey('auto.row.$id.last'))).dy -
          tester.getTopLeft(find.byKey(ValueKey('auto.row.$id.schedule'))).dy;
      // Prima il passo, alto 40, portava «Ultima» 29 px sotto la
      // pianificazione invece di 18.
      expect(gap('a1'), closeTo(18.2, 0.5));
      expect(gap('f1'), closeTo(gap('a1'), 1));

      final withStep = tester.getSize(
        find.byKey(const ValueKey('auto.row.f1')),
      );
      final without = tester.getSize(find.byKey(const ValueKey('auto.row.a1')));
      // Le stesse righe di testo: sotto il passo 11 px (la metà bassa del
      // suo bersaglio) invece degli 8 delle altre. Prima erano 14 px.
      expect(withStep.height - without.height, closeTo(3, 1));
    });

    testWidgets('il passo si prende anche 10 px sopra e sotto le sue parole; '
        'un clic su «Ultima…», alla sua sinistra, resta della riga', (
      tester,
    ) async {
      await bench.seed(
        [
          automation('d1', name: 'Senza istruzione', prompt: null),
          automation('x1', name: 'Rotta', cron: 'quando mi va'),
          automation('f1', name: 'Fallita'),
        ],
        logs: [runLog('f1', error: 'boom')],
      );
      await pump(tester);

      for (final (id, slot, label, call) in const [
        ('d1', 'fix', 'Scrivi cosa deve fare', 'modifica d1 instruction'),
        ('x1', 'fix', 'Correggi «Quando»', 'modifica x1 schedule'),
        ('f1', 'why', 'Vedi perché', 'storico f1'),
      ]) {
        final words = tester.getRect(
          find.descendant(
            of: find.byKey(ValueKey('auto.row.$id.$slot')),
            matching: find.text(label),
          ),
        );
        for (final at in [
          words.topCenter - const Offset(0, 10),
          words.bottomCenter + const Offset(0, 10),
        ]) {
          actions.calls.clear();
          await tester.tapAt(at, kind: PointerDeviceKind.mouse);
          await tester.pumpAndSettle();
          expect(actions.calls, [call], reason: '$label, $at');
        }
      }

      actions.calls.clear();
      await tester.tap(
        find.byKey(const ValueKey('auto.row.f1.last')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(actions.calls, ['modifica f1 instruction']);
    });

    testWidgets('anche stretta, coi controlli sotto il testo: il passo non '
        'apre un vuoto sopra l\'interruttore', (tester) async {
      // Prima, sotto i 720 px, il passo (alto 40) e i 10 px sopra i
      // controlli si sommavano: ogni riga da sistemare aveva una fascia
      // vuota fra le parole e l'interruttore che le altre non hanno.
      await bench.seed(
        [automation('f1'), automation('a1', name: 'Tranquilla')],
        logs: [
          runLog('f1', error: 'boom'),
          runLog('a1', taskId: 'bgtask:1'),
        ],
      );
      await pump(tester, width: 560);

      // Dalle ultime parole della riga al bordo alto dell'interruttore: con
      // il passo sono le sue, «Vedi perché», che sotto di sé ha gli 11 px
      // della metà bassa del suo bersaglio.
      double gap(String id, Finder lastWords) =>
          tester.getTopLeft(find.byKey(ValueKey('auto.row.$id.switch'))).dy -
          tester.getBottomLeft(lastWords).dy;
      final withStep = gap(
        'f1',
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.f1.why')),
          matching: find.text('Vedi perché'),
        ),
      );
      final without = gap('a1', find.byKey(const ValueKey('auto.row.a1.last')));
      expect((withStep - without).abs(), lessThanOrEqualTo(3));
    });
  });

  group('esegui ora', () {
    testWidgets('lo affida all\'agente, lo dice, e gira finché il compito è '
        'in coda', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester, settle: false);

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.run')));
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }

      expect(
        find.text('«Controllo mattutino» affidata all\'agente in background.'),
        findsOneWidget,
      );
      expect(bench.queue.state.tasks, hasLength(1));
      // In coda: la clessidra sulla piastrella, lo spinner sul pulsante.
      expect(
        inRow('a1', find.byKey(const ValueKey('auto.row.tile.queued'))),
        findsOneWidget,
      );
      expect(
        inRow('a1', find.byKey(const ValueKey('auto.row.working.spinner'))),
        findsOneWidget,
      );
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.byKey(const ValueKey('auto.row.a1.run')),
            )
            .enabled,
        isFalse,
      );

      bench.queue.setStatus('bgtask:1', TaskStatus.completed);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('auto.row.working.spinner')),
        findsNothing,
      );
      // L'ora della consegna è quella vera del controller, non quella
      // ferma del banco: basta la parola.
      expect(
        textOf(tester, 'auto.row.a1.last'),
        startsWith('Ultima: completata '),
      );
    });

    testWidgets('non partita: il toast dice perché, e il suo «Storico» apre '
        'lo storico per la strada della riga', (tester) async {
      // I toast non importano lo storico (farebbe un giro di import): la
      // riga passa il suo `history`, lo stesso di «Storico» nel menu.
      await bench.close();
      bench = await AutomationTestBench.open(refuse: 'rm -rf');
      await bench.seed([
        automation('a1', name: 'Pulizia', prompt: 'svuota build/ con rm -rf'),
      ]);
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.run')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '«Pulizia» non è partita. Il controllo di sicurezza l\'ha fermata: '
          'comando distruttivo.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Storico'));
      await tester.pumpAndSettle();
      expect(actions.calls, ['storico a1']);
    });
  });

  group('il pulsante secondario', () {
    testWidgets('«Esegui ora» resta un bersaglio da 40 anche col tema '
        'compatto di Linux, che stringe i pulsanti di Material a 32', (
      tester,
    ) async {
      _compactTheme();
      await bench.seed([automation('a1')]);
      await pump(tester);

      final run = tester.getSize(find.byKey(const ValueKey('auto.row.a1.run')));
      expect(run.height, greaterThanOrEqualTo(40));
      expect(run.width, greaterThanOrEqualTo(40));
    });
  });

  group('i glifi crescono col testo', () {
    /// Il lato del glifo [icon] dentro [scope], come si disegna.
    double glyphIn(WidgetTester tester, Finder scope, IconData icon) => tester
        .getSize(find.descendant(of: scope, matching: find.byIcon(icon)))
        .height;

    testWidgets('a 1×: la piastrella 36 col glifo a 18, ⋯ a 18 in 40, '
        '«Esegui ora» a 16', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester);

      final tile = inRow(
        'a1',
        find.byKey(const ValueKey('auto.row.tile.scheduled')),
      );
      expect(tester.getSize(tile), const Size(36, 36));
      expect(glyphIn(tester, tile, AppIcons.scheduledWork), 18);
      final menu = find.byKey(const ValueKey('auto.row.a1.menu'));
      expect(glyphIn(tester, menu, AppIcons.moreHorizontal), 18);
      expect(tester.getSize(menu), const Size(40, 40));
      final run = find.byKey(const ValueKey('auto.row.a1.run'));
      expect(glyphIn(tester, run, AppIcons.play), 16);
    });

    testWidgets('a 2×: la piastrella 54 col glifo a 27, ⋯ a 36 in 58, '
        '«Esegui ora» a 32; e niente straborda', (tester) async {
      // Prima restavano a 36/18, 18 e 16 accanto a parole alte 26-30 px.
      await bench.seed(
        [
          automation('a1'),
          automation('d1', name: 'Senza istruzione', prompt: null),
        ],
        logs: [runLog('a1', taskId: 'bgtask:1')],
      );
      await pump(tester, textScale: 2, settle: false);
      bench.queue.put([task('bgtask:1', TaskStatus.queued)]);
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      final defect = inRow(
        'd1',
        find.byKey(const ValueKey('auto.row.tile.defect')),
      );
      expect(tester.getSize(defect), const Size(54, 54));
      expect(glyphIn(tester, defect, AppIcons.triangleAlert), 27);
      final queued = inRow(
        'a1',
        find.byKey(const ValueKey('auto.row.tile.queued')),
      );
      expect(tester.getSize(queued), const Size(54, 54));
      expect(glyphIn(tester, queued, AppIcons.hourglass), 27);

      final menu = find.byKey(const ValueKey('auto.row.d1.menu'));
      expect(glyphIn(tester, menu, AppIcons.moreHorizontal), 36);
      final square = tester.getSize(menu);
      expect(square.width, greaterThanOrEqualTo(58));
      expect(square.height, greaterThanOrEqualTo(58));

      final run = find.byKey(const ValueKey('auto.row.d1.run'));
      expect(glyphIn(tester, run, AppIcons.play), 32);
      // Al lavoro, lo spinner cresce con lui: 30 come il glifo meno 2.
      expect(
        tester.getSize(
          inRow('a1', find.byKey(const ValueKey('auto.row.working.spinner'))),
        ),
        const Size(30, 30),
      );
    });

    testWidgets('la piastrella si ferma a una volta e mezza', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester, textScale: 3);

      expect(tester.takeException(), isNull);
      final tile = inRow(
        'a1',
        find.byKey(const ValueKey('auto.row.tile.scheduled')),
      );
      expect(tester.getSize(tile), const Size(54, 54));
    });
  });

  group('clic e tastiera', () {
    /// Il bordo dell'anello del fuoco della riga [id], o null se è spento.
    Color? ringOf(WidgetTester tester, String id) {
      final ring = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byKey(ValueKey('auto.row.$id')),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.position == DecorationPosition.foreground,
              ),
            )
            .first,
      );
      final border = (ring.decoration as BoxDecoration).border as Border?;
      return border?.top.color;
    }

    String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

    testWidgets('smontata sotto un FocusManager nuovo, col fuoco, la riga '
        'non chiede di ridisegnarsi', (tester) async {
      // Dopo un test fallito il banco lascia l'albero com'è e cambia
      // FocusManager, e il test dopo smonta quelle righe. Prima il dispose
      // della riga rileggeva `lastInputWasKeyboard`: col FocusManager nuovo
      // il valore si azzerava, e l'avviso arrivava alla riga stessa, già
      // smontata. Il test dopo falliva per lei.
      await bench.seed([automation('a1', name: 'Alfa')]);
      await pump(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focused(), 'auto.row.a1');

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

    testWidgets('un clic su «Esegui ora» spento non apre l\'editor', (
      tester,
    ) async {
      await bench.seed(
        [automation('d1', prompt: null), automation('a1', name: 'Alfa')],
        logs: [runLog('a1', taskId: 'bgtask:1')],
      );
      await pump(tester, settle: false);
      bench.queue.put([task('bgtask:1', TaskStatus.queued)]);
      await tester.pump();

      for (final id in ['d1', 'a1']) {
        final run = find.byKey(ValueKey('auto.row.$id.run'));
        expect(tester.widget<ButtonStyleButton>(run).enabled, isFalse);
        await tester.tap(run, kind: PointerDeviceKind.mouse);
        await tester.pump();
      }
      // Spento è spento: prima il clic passava alla riga, e si apriva
      // l'editor di un'automazione che non avevi chiesto di modificare.
      expect(actions.calls, isEmpty);
    });

    testWidgets('«Vedi perché» si prende senza mirare: alto almeno 40, anche '
        'col tema compatto di Linux', (tester) async {
      // Prima era alto 24 (e 20 ancora prima): il minimo di WCAG, sotto il
      // bersaglio da 40 dell'area.
      _compactTheme();
      await bench.seed([automation('f1')], logs: [runLog('f1', error: 'x')]);
      await pump(tester);

      expectStep(tester, 'f1', 'why', 'Vedi perché');
    });

    testWidgets('su Linux un clic dà il fuoco alla riga ma non accende '
        'l\'anello; un tasto sì', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await bench.seed([
          automation('a1', name: 'Alfa'),
          automation('a2', name: 'Beta', cron: '0 9 * * *'),
        ]);
        await pump(tester);
        // Prima la tastiera, come chi arriva col Tab.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(ringOf(tester, 'a1'), HudTheme.violetSoft);

        await tester.tap(
          find.byKey(const ValueKey('auto.row.a2.name')),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();

        expect(focused(), 'auto.row.a2');
        expect(ringOf(tester, 'a2'), isNull);
        expect(ringOf(tester, 'a1'), isNull);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(focused(), 'auto.row.a1');
        expect(ringOf(tester, 'a1'), HudTheme.violetSoft);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('dopo un clic su una riga, i tasti agiscono su di lei', (
      tester,
    ) async {
      await bench.seed([
        automation('a1', name: 'Alfa'),
        automation('a2', name: 'Beta', prompt: 'quella di Beta'),
      ]);
      await pump(tester, reduceMotion: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focused(), 'auto.row.a1');

      // Il ⋯ di Beta: non è un posto da fuoco, ma la riga diventa lei.
      await tester.tap(
        find.byKey(const ValueKey('auto.row.a2.menu')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(focused(), 'auto.row.a2');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(bench.queue.state.tasks.single.prompt, 'quella di Beta');
    });

    testWidgets('i tasti nei tooltip solo sulla riga col fuoco, l\'unica su '
        'cui arrivano', (tester) async {
      await bench.seed([
        automation('a1', name: 'Alfa'),
        automation('a2', name: 'Beta', cron: '0 9 * * *'),
      ]);
      await pump(tester);

      String? tipOf(String key) {
        final tips = find.ancestor(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(Tooltip),
        );
        return tips.evaluate().isEmpty
            ? null
            : tester.widget<Tooltip>(tips.first).message;
      }

      // Nessuna riga col fuoco: nessun tasto promesso, e nessun tooltip che
      // ripeta «Esegui ora».
      expect(tipOf('auto.row.a1.run'), isNull);
      expect(tipOf('auto.row.a1.switch'), 'Metti in pausa «Alfa»');

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focused(), 'auto.row.a1');

      expect(tipOf('auto.row.a1.run'), 'Esegui ora (Ctrl+Invio)');
      expect(tipOf('auto.row.a1.switch'), 'Metti in pausa «Alfa» (Spazio)');
      expect(tipOf('auto.row.a2.run'), isNull);
      expect(tipOf('auto.row.a2.switch'), 'Metti in pausa «Beta»');
    });

    testWidgets('un interruttore che non riesce dice il motivo di adesso, mai '
        'quello di un guasto di prima', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester);
      final toggle = find.byKey(const ValueKey('auto.row.a1.switch'));

      await bench.db.close();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Non sono riuscito a metterla in pausa: il database è chiuso.',
        ),
        findsOneWidget,
      );
      expect(tester.widget<Switch>(toggle).value, isTrue);

      // Un database nuovo, senza la riga: il controller dà falso senza
      // scrivere un errore, e quello di prima è ancora lì.
      final db = await databaseFactoryFfiNoIsolate.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      );
      addTearDown(db.close);
      await AutomationRepository.createTables(db);
      AutomationRepository.useDatabase(db);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.text('Non sono riuscito a metterla in pausa: non la trovo più.'),
        findsOneWidget,
      );
    });

    testWidgets('lo stesso rifiuto due volte di fila dice il motivo tutte e '
        'due le volte', (tester) async {
      // Lo stesso StateError dà la stessa stringa: prima la riga guardava
      // l'identità dell'errore, e il secondo rifiuto sembrava quello di
      // prima («non la trovo più»). Ora conta i rifiuti.
      await bench.seed([automation('a1')]);
      await pump(tester);
      final toggle = find.byKey(const ValueKey('auto.row.a1.switch'));
      AutomationRepository.useDatabase(_RefusingDatabase());
      addTearDown(() => AutomationRepository.useDatabase(bench.db));

      for (final attempt in ['primo', 'secondo']) {
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Non sono riuscito a metterla in pausa: il database delle '
            'automazioni ha dato un errore.',
          ),
          findsOneWidget,
          reason: '$attempt rifiuto',
        );
        expect(tester.widget<Switch>(toggle).value, isTrue);
      }
    });
  });

  group('il menu ⋯', () {
    Future<void> openMenu(WidgetTester tester, String id) async {
      await tester.tap(find.byKey(ValueKey('auto.row.$id.menu')));
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String id, String item) async {
      await openMenu(tester, id);
      await tester.tap(find.byKey(ValueKey('auto.row.menu.$item')));
      await tester.pumpAndSettle();
    }

    /// I tasti della voce [item], nel loro chip; null se non ne ha.
    String? keysOf(WidgetTester tester, String item) {
      final chip = find.descendant(
        of: find.byKey(ValueKey('auto.row.menu.$item')),
        matching: find.byType(AutomationKeyChip),
      );
      return chip.evaluate().isEmpty
          ? null
          : tester.widget<AutomationKeyChip>(chip).keys;
    }

    testWidgets('esegui ora e pausa in testa, poi modifica, storico, duplica '
        'ed elimina; ognuna coi suoi tasti nel chip', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester);

      await openMenu(tester, 'a1');
      final labels = [
        'Esegui ora',
        'Metti in pausa',
        'Modifica',
        'Storico',
        'Duplica',
        'Elimina…',
      ];
      for (final label in labels) {
        expect(
          find.descendant(
            of: find.byWidgetPredicate((w) => w is PopupMenuItem),
            matching: find.text(label),
          ),
          findsOneWidget,
          reason: label,
        );
      }
      // Nell'ordine, dall'alto.
      final tops = [
        for (final item in [
          'run',
          'toggle',
          'edit',
          'history',
          'duplicate',
          'delete',
        ])
          tester.getTopLeft(find.byKey(ValueKey('auto.row.menu.$item'))).dy,
      ];
      expect(tops, orderedEquals([...tops]..sort()));
      expect(
        {
          for (final item in [
            'run',
            'toggle',
            'edit',
            'history',
            'duplicate',
            'delete',
          ])
            item: keysOf(tester, item),
        },
        {
          'run': 'Ctrl+Invio',
          'toggle': 'Spazio',
          'edit': 'Invio',
          'history': 'Ctrl+H',
          'duplicate': null,
          'delete': 'Canc',
        },
      );
      expect(findTooltip('Altre azioni'), findsOneWidget);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await choose(tester, 'a1', 'edit');
      await choose(tester, 'a1', 'history');
      await choose(tester, 'a1', 'duplicate');
      expect(actions.calls, [
        'modifica a1 instruction',
        'storico a1',
        'duplica a1',
      ]);

      await choose(tester, 'a1', 'delete');
      expect(find.text('Eliminare «Controllo mattutino»?'), findsOneWidget);
    });

    testWidgets('«Elimina…» porta il cestino rosso, come il dialogo che apre; '
        'le parole restano bianche', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester);

      await openMenu(tester, 'a1');
      final delete = find.byKey(const ValueKey('auto.row.menu.delete'));
      final bin = tester.widget<Icon>(
        find.descendant(of: delete, matching: find.byIcon(AppIcons.delete)),
      );
      expect(bin.color, HudTheme.danger);
      final words = tester.widget<Text>(
        find.descendant(of: delete, matching: find.text('Elimina…')),
      );
      expect(words.style!.color, AutomationInk.title);
      expect(words.style!.color!.a, closeTo(0.92, 0.005));
      // Le altre voci tengono il glifo neutro.
      final edit = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.menu.edit')),
          matching: find.byIcon(AppIcons.squarePen),
        ),
      );
      expect(edit.color, AutomationInk.body);
    });

    testWidgets('⋯ ha un nome per chi legge lo schermo anche su Linux: il '
        'glifo lo porta, il tooltip resta di chi guarda', (tester) async {
      // Su Linux il motore passa ad ATK solo etichetta e valore: il nome nel
      // tooltip non arrivava, e Orca sentiva un pulsante senza nome.
      final handle = tester.ensureSemantics();
      await bench.seed([automation('a1')]);
      await pump(tester);

      final node = tester.getSemantics(
        find.byKey(const ValueKey('auto.row.a1.menu')),
      );
      expect(node.label, 'Altre azioni per «Controllo mattutino»');
      expect(node.tooltip, isEmpty);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

      // Sotto il puntatore il tooltip c'è ancora, corto.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('auto.row.a1.menu'))),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Altre azioni'), findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      handle.dispose();
    });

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

    /// Se la voce [item] porta l'anello del fuoco dell'area.
    bool ringed(WidgetTester tester, String item) => tester
        .widgetList<DecoratedBox>(
          find.descendant(
            of: find.byKey(ValueKey('auto.row.menu.$item')),
            matching: find.byType(DecoratedBox),
          ),
        )
        .any((box) {
          final decoration = box.decoration;
          return decoration is BoxDecoration &&
              decoration.border is Border &&
              (decoration.border! as Border).top ==
                  const BorderSide(color: HudTheme.violetSoft, width: 2);
        });

    Future<void> shiftF10(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('aperto dalla tastiera, il fuoco va alla prima voce accesa, '
        'e si vede: l\'anello viola tenue, da solo', (tester) async {
      // Prima Maiusc+F10 lasciava il fuoco sul menu intero: nessuna voce lo
      // aveva, e quella su cui si arrivava con le frecce aveva solo il velo
      // di Material, a 1,5:1.
      await bench.seed([
        automation('a1'),
        automation('d1', name: 'Senza istruzione', prompt: null),
      ]);
      await pump(tester, reduceMotion: true);

      // La prima riga è quella da sistemare: senza istruzione «Esegui ora» è
      // spenta, e il fuoco va alla pausa.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await shiftF10(tester);
      expect(focusIn(tester, 'toggle'), isTrue);
      expect(focusIn(tester, 'run'), isFalse);
      expect(ringed(tester, 'toggle'), isTrue);
      expect(ringed(tester, 'run'), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await shiftF10(tester);
      expect(focusIn(tester, 'run'), isTrue);
      expect(ringed(tester, 'run'), isTrue);
      expect(ringed(tester, 'toggle'), isFalse);
      // L'anello da solo, senza velo, come sulle righe (spec §10): sul
      // bianco al 20 % il cestino rosso di «Elimina…» scendeva a 2:1, e
      // l'anello a 2,8:1; sul 12 % di Material il cestino a 2,6:1.
      final veil = Theme.of(
        tester.element(find.byKey(const ValueKey('auto.row.menu.run'))),
      ).focusColor;
      expect(veil.a, 0);
      final under = Color.alphaBlend(veil, HudTheme.panel);
      expect(contrastRatio(HudTheme.danger, under), greaterThanOrEqualTo(3));
      expect(
        contrastRatio(HudTheme.violetSoft, under),
        greaterThanOrEqualTo(3),
      );

      // Le frecce lo portano alla voce dopo, con l'anello.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(focusIn(tester, 'toggle'), isTrue);
      expect(ringed(tester, 'toggle'), isTrue);
      expect(ringed(tester, 'run'), isFalse);
    });

    testWidgets('aperto col puntatore, nessuna voce prende il fuoco', (
      tester,
    ) async {
      await bench.seed([automation('a1')]);
      await pump(tester, reduceMotion: true);

      await tester.tap(
        find.byKey(const ValueKey('auto.row.a1.menu')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      for (final item in ['run', 'toggle', 'edit', 'delete']) {
        expect(focusIn(tester, item), isFalse, reason: item);
        expect(ringed(tester, item), isFalse, reason: item);
      }
    });

    for (final (platform, spoken) in const [
      (TargetPlatform.linux, true),
      (TargetPlatform.android, false),
    ]) {
      testWidgets(
        'su ${platform.name} il menu si chiama «Azioni per «nome»»; '
        '${spoken ? 'aperto dalla tastiera Orca lo sente, una volta' : 'nessun annuncio in più'}',
        (tester) async {
          // Prima si chiamava «Popup menu», in inglese, e su Linux Maiusc+F10
          // non diceva niente: il nome della finestra lì non arriva.
          debugDefaultTargetPlatformOverride = platform;
          try {
            final handle = tester.ensureSemantics();
            await bench.seed([automation('a1')]);
            await pump(tester, reduceMotion: true);
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
            tester.takeAnnouncements();

            await shiftF10(tester);
            const said = 'Azioni per «Controllo mattutino»';
            expect(
              tester.takeAnnouncements(),
              spoken ? [isAccessibilityAnnouncement(said)] : isEmpty,
            );
            final named = find.semantics
                .byPredicate(
                  (node) => node.getSemanticsData().flagsCollection.namesRoute,
                )
                .evaluate()
                .map((node) => node.label);
            expect(named, contains(said));
            expect(named, isNot(contains('Popup menu')));
            await tester.pump(const Duration(seconds: 1));
            expect(tester.takeAnnouncements(), isEmpty, reason: 'una volta');
            handle.dispose();
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }

    testWidgets(
      '«Esegui ora» dal menu la affida all\'agente, come Ctrl+Invio',
      (tester) async {
        await bench.seed([automation('a1')]);
        await pump(tester, reduceMotion: true);

        await choose(tester, 'a1', 'run');
        expect(
          find.text(
            '«Controllo mattutino» affidata all\'agente in background.',
          ),
          findsOneWidget,
        );
        expect(bench.queue.state.tasks, hasLength(1));

        // Già al lavoro: la voce è spenta, e non ne mette un'altra in coda.
        await openMenu(tester, 'a1');
        final run = find.byKey(const ValueKey('auto.row.menu.run'));
        expect(tester.widget<PopupMenuItem<Object?>>(run).enabled, isFalse);
        await tester.tap(run, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(bench.queue.state.tasks, hasLength(1));
      },
    );

    testWidgets('senza istruzione «Esegui ora» è spenta: non ha niente da '
        'affidare', (tester) async {
      await bench.seed([automation('d1', prompt: null)]);
      await pump(tester);

      await openMenu(tester, 'd1');
      final run = find.byKey(const ValueKey('auto.row.menu.run'));
      expect(tester.widget<PopupMenuItem<Object?>>(run).enabled, isFalse);
      // Spenta si vede: le parole al 60 %, mai sotto il 55; e il glifo con
      // loro, come il pulsante «Esegui ora» spento della riga. Prima il
      // glifo restava al 75 %, più acceso delle parole.
      final label = tester.widget<Text>(
        find.descendant(of: run, matching: find.text('Esegui ora')),
      );
      expect(label.style!.color, AutomationInk.faint);
      final glyph = tester.widget<Icon>(
        find.descendant(of: run, matching: find.byIcon(AppIcons.play)),
      );
      expect(glyph.color, AutomationInk.faint);
      expect(
        AutomationInk.secondary(
          tester.element(run),
        ).iconColor!.resolve(const {WidgetState.disabled}),
        AutomationInk.faint,
      );
      await tester.tap(run, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(
        ProviderScope.containerOf(
          tester.element(find.byType(AutomationList)),
        ).read(backgroundAgentQueueProvider).tasks,
        isEmpty,
      );
      expect(find.text(kNoInstructionReason), findsNothing);
      expect(actions.calls, isEmpty);
    });

    testWidgets('«Riattiva» porta il glifo del suo modo di partire, come '
        '«Metti in pausa» quello della pausa', (tester) async {
      // Il calendario di una pianificata, ⏵ di una a mano: il modo di
      // partire, non lo stato in cui la riattivazione la lascia (una senza
      // istruzione resta da sistemare). Prima era ⏵ per tutte, che nell'area
      // vuol dire «Solo a mano», proprio sotto ▷ «Esegui ora».
      await bench.seed([
        automation('a1'),
        automation('m1', name: 'A mano in pausa', cron: null, active: false),
      ]);
      await pump(tester);

      await openMenu(tester, 'a1');
      final toggle = find.byKey(const ValueKey('auto.row.menu.toggle'));
      expect(
        find.descendant(of: toggle, matching: find.text('Metti in pausa')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: toggle,
          matching: find.byIcon(AppIcons.circlePause),
        ),
        findsOneWidget,
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.text('In pausa: non parte da sola finché non la riattivi.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Switch>(find.byKey(const ValueKey('auto.row.a1.switch')))
            .value,
        isFalse,
      );

      await openMenu(tester, 'a1');
      expect(
        find.descendant(of: toggle, matching: find.text('Riattiva')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: toggle,
          matching: find.byIcon(AppIcons.scheduledWork),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: toggle, matching: find.byIcon(AppIcons.circlePlay)),
        findsNothing,
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(
        find.text('Riattivata · prossima oggi alle 08:00.'),
        findsOneWidget,
      );

      // Una a mano in pausa parte a mano: il suo ⏵.
      await openMenu(tester, 'm1');
      expect(
        find.descendant(of: toggle, matching: find.text('Riattiva')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: toggle, matching: find.byIcon(AppIcons.circlePlay)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: toggle,
          matching: find.byIcon(AppIcons.scheduledWork),
        ),
        findsNothing,
      );
    });
  });

  group('movimento ridotto', () {
    /// Quanto dura l'entrata della finestra che contiene [inside].
    Duration entranceOf(WidgetTester tester, Finder inside) =>
        ModalRoute.of(tester.element(inside))!.transitionDuration;

    Future<void> openDelete(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      expect(
        entranceOf(tester, find.byKey(const ValueKey('auto.row.menu.edit'))),
        isNot(Duration.zero),
        reason: 'il menu, fuori dal risparmio energia, si apre come gli altri',
      );
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();
    }

    testWidgets('col risparmio energia il menu e il dialogo si aprono senza '
        'animazione', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(
        tester,
        settings: const ExtendedAppSettings(powerSaveEnabled: true),
      );

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      expect(
        entranceOf(tester, find.byKey(const ValueKey('auto.row.menu.edit'))),
        Duration.zero,
      );
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();
      expect(
        entranceOf(tester, find.byKey(const ValueKey('auto.delete.dialog'))),
        Duration.zero,
      );
    });

    testWidgets('anche col movimento ridotto del sistema', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester, reduceMotion: true);

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      expect(
        entranceOf(tester, find.byKey(const ValueKey('auto.row.menu.edit'))),
        Duration.zero,
      );
    });

    testWidgets('senza, si aprono come gli altri', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester);

      await openDelete(tester);
      expect(
        entranceOf(tester, find.byKey(const ValueKey('auto.delete.dialog'))),
        isNot(Duration.zero),
      );
    });
  });

  group('eliminare', () {
    testWidgets('col tema compatto di Linux «Tienila» ed «Elimina» restano '
        'bersagli da 40, e col fuoco hanno l\'anello', (tester) async {
      // Prima misuravano 32 di altezza, e il fuoco era il velo di Material,
      // senza anello.
      _compactTheme();
      await bench.seed([automation('a1')]);
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();

      const ring = BorderSide(color: HudTheme.violetSoft, width: 2);
      for (final key in ['auto.delete.cancel', 'auto.delete.confirm']) {
        final button = find.byKey(ValueKey(key));
        final size = tester.getSize(button);
        expect(size.height, greaterThanOrEqualTo(40), reason: key);
        expect(size.width, greaterThanOrEqualTo(40), reason: key);
        final style = tester.widget<ButtonStyleButton>(button).style!;
        expect(style.side?.resolve({WidgetState.focused}), ring, reason: key);
      }
      // «Tienila» ha il fuoco appena il dialogo si apre: si vede.
      expect(
        Focus.of(
          tester.element(
            find.descendant(
              of: find.byKey(const ValueKey('auto.delete.cancel')),
              matching: find.text('Tienila'),
            ),
          ),
        ).hasFocus,
        isTrue,
      );
    });

    testWidgets('«Tienila» ed «Elimina» sono i pulsanti delle domande '
        'dell\'area, gli stessi di «Sostituire…» nell\'editor', (tester) async {
      // Prima ognuna aveva i suoi: il pulsante che tiene al 92 % qui e al
      // 75 % là, il velo rosso all'8 % qui e al 12 % là.
      await bench.seed([automation('a1')]);
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();

      ButtonStyle styleOf(String key) =>
          tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).style!;
      _expectSameButton(styleOf('auto.delete.cancel'), AutomationInk.dismiss());
      _expectSameButton(
        styleOf('auto.delete.confirm'),
        AutomationInk.destructive(),
      );
    });

    testWidgets('«Tienila» la tiene: il pulsante che tiene dice cosa tiene', (
      tester,
    ) async {
      // Prima era «Annulla», subito dopo «Non si può annullare.» (spec §9:
      // il pulsante che tiene dice cosa tiene, come «Tieni il mio»
      // nell'editor).
      await bench.seed([automation('a1')]);
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();

      expect(
        find.text('Sparisce anche il suo storico. Non si può annullare.'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.delete.dialog')),
          matching: find.text('Tienila'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.delete.cancel')),
          matching: find.text('Tienila'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.delete.dialog')),
          matching: find.text('Annulla'),
        ),
        findsNothing,
      );
      await tester.tap(find.byKey(const ValueKey('auto.delete.cancel')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.delete.dialog')), findsNothing);
      expect(find.byKey(const ValueKey('auto.row.a1')), findsOneWidget);
    });

    testWidgets('«Elimina» la toglie, con lo storico, e lo dice', (
      tester,
    ) async {
      await bench.seed(
        [automation('a1'), automation('a2', name: 'Seconda')],
        logs: [runLog('a1', error: 'boom')],
      );
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.delete.confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.row.a1')), findsNothing);
      expect(
        find.text('Automazione «Controllo mattutino» eliminata.'),
        findsOneWidget,
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AutomationList)),
      );
      expect(
        container
            .read(automationControllerProvider)
            .logs
            .where((l) => l.automationId == 'a1'),
        isEmpty,
      );
    });

    testWidgets('la domanda dell\'area: bordo corallo, il cestino rosso '
        'davanti al titolo, il corpo a 13, gli stessi margini di «Sostituire '
        'quello che hai scritto?»', (tester) async {
      // Prima era un AlertDialog: il filo bianco, nessun glifo, i suoi
      // margini e il corpo a 14.
      await bench.seed([automation('a1')]);
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();

      final dialog = tester.widget<Dialog>(
        find.byKey(const ValueKey('auto.delete.dialog')),
      );
      expect(dialog.backgroundColor, HudTheme.background);
      expect(dialog.insetPadding, const EdgeInsets.all(24));
      expect(dialog.clipBehavior, Clip.antiAlias);
      final shape = dialog.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(16));
      expect(shape.side.color, HudTheme.accent.withValues(alpha: 0.35));
      // Al più 420 di larghezza: il foglio del dialogo, non lo schermo
      // intorno.
      expect(
        tester
            .getSize(
              find
                  .descendant(
                    of: find.byKey(const ValueKey('auto.delete.dialog')),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .width,
        lessThanOrEqualTo(420),
      );

      final glyph = tester.widget<Icon>(
        find.byKey(const ValueKey('auto.delete.glyph')),
      );
      expect(glyph.icon, AppIcons.delete);
      expect(glyph.color, HudTheme.danger);
      expect(glyph.size, 18);
      final title = find.text('Eliminare «Controllo mattutino»?');
      expect(
        tester.getTopLeft(title).dx -
            tester
                .getTopRight(find.byKey(const ValueKey('auto.delete.glyph')))
                .dx,
        10,
      );
      final titleStyle = tester.widget<Text>(title).style!;
      expect(titleStyle.fontSize, 16);
      expect(titleStyle.fontWeight, FontWeight.w600);
      expect(titleStyle.color, AutomationInk.title);
      final body = tester.widget<Text>(find.text(_deleteBody)).style!;
      expect(body.fontSize, 13);
      expect(body.height, 1.45);
      expect(body.color, AutomationInk.body);
      // «Tienila» prima di «Elimina», in fondo a destra.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('auto.delete.cancel'))).dx,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('auto.delete.confirm')))
              .dx,
        ),
      );
    });

    testWidgets('al lavoro: il dialogo dice che il compito va avanti, e il '
        'toast porta agli agenti', (tester) async {
      // deleteAutomation non annulla il compito in coda o in corso: prima il
      // dialogo e il toast lasciavano credere che sparisse tutto.
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', taskId: 'bgtask:1')],
      );
      await pump(tester, reduceMotion: true);
      bench.queue.put([task('bgtask:1', TaskStatus.running)]);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();
      expect(find.text(_deleteBodyBusy), findsOneWidget);
      expect(find.text(_deleteBody), findsNothing);

      await tester.tap(find.byKey(const ValueKey('auto.delete.confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.row.a1')), findsNothing);
      expect(
        find.text(
          'Automazione «Controllo mattutino» eliminata. Il suo compito '
          'continua nel pannello degli agenti.',
        ),
        findsOneWidget,
      );
      // «Segui» apre il pannello degli agenti, come dopo «Esegui ora». Lì
      // il compito, in corso, gira: niente pumpAndSettle.
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('auto.toast')),
          matching: find.text('Segui'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(BottomSheet), findsOneWidget);
    });

    testWidgets('a riposo il dialogo e il toast restano quelli di prima, '
        'senza «Segui»', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester);

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();
      expect(find.text(_deleteBody), findsOneWidget);
      expect(find.text(_deleteBodyBusy), findsNothing);

      await tester.tap(find.byKey(const ValueKey('auto.delete.confirm')));
      await tester.pumpAndSettle();
      expect(
        find.text('Automazione «Controllo mattutino» eliminata.'),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.toast')),
          matching: find.text('Segui'),
        ),
        findsNothing,
      );
    });

    for (final (platform, spoken) in const [
      (TargetPlatform.linux, true),
      (TargetPlatform.android, false),
    ]) {
      testWidgets(
        'su ${platform.name} la domanda ha il suo nome; '
        '${spoken ? 'Orca la sente con un annuncio, uno' : 'nessun annuncio in più'}',
        (tester) async {
          // Su Linux ATK non ha il ruolo del dialogo e non riceve il nome
          // della finestra: «Non si può annullare» non arrivava a Orca prima
          // di un'eliminazione. L'AlertDialog di prima si chiamava «Avviso».
          debugDefaultTargetPlatformOverride = platform;
          try {
            final handle = tester.ensureSemantics();
            await bench.seed([automation('a1')]);
            await pump(tester);
            await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
            await tester.pumpAndSettle();
            tester.takeAnnouncements();

            await tester.tap(
              find.byKey(const ValueKey('auto.row.menu.delete')),
            );
            await tester.pumpAndSettle();

            const said = 'Eliminare «Controllo mattutino»? $_deleteBody';
            expect(
              tester.takeAnnouncements(),
              spoken ? [isAccessibilityAnnouncement(said)] : isEmpty,
            );
            final named = find.semantics
                .byPredicate(
                  (node) => node.getSemanticsData().flagsCollection.namesRoute,
                )
                .evaluate()
                .map((node) => node.label);
            expect(named, contains(said));
            expect(named, isNot(contains('Avviso')));
            expect(named, isNot(contains('Alert')));

            await tester.pump(const Duration(seconds: 1));
            expect(tester.takeAnnouncements(), isEmpty, reason: 'una volta');
            handle.dispose();
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );

      /// I nomi delle finestre aperte, come li sente chi legge lo schermo.
      Iterable<String> routeNames() => find.semantics
          .byPredicate(
            (node) => node.getSemanticsData().flagsCollection.namesRoute,
          )
          .evaluate()
          .map((node) => node.label);

      /// Il dialogo di «Eliminare…» di `a1`, aperto dal menu ⋯.
      Future<void> askToDelete(WidgetTester tester) async {
        await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
        await tester.pumpAndSettle();
        tester.takeAnnouncements();
        await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
        await tester.pumpAndSettle();
      }

      // Al lavoro la domanda dice che il compito va avanti: anche nel nome
      // della finestra e, su Linux, nell'annuncio. Prima lo provava solo il
      // testo che si vede.
      for (final status in [TaskStatus.running, TaskStatus.queued]) {
        testWidgets('su ${platform.name}, col compito ${status.name}: il '
            'compito che va avanti è nel nome della domanda'
            '${spoken ? ' e nel suo annuncio' : ''}', (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            final handle = tester.ensureSemantics();
            await bench.seed(
              [automation('a1')],
              logs: [runLog('a1', taskId: 'bgtask:1')],
            );
            // Lo spinner fermo: col movimento ridotto la pagina si ferma.
            await pump(tester, reduceMotion: true);
            bench.queue.put([task('bgtask:1', status)]);
            await tester.pumpAndSettle();

            await askToDelete(tester);

            const said = 'Eliminare «Controllo mattutino»? $_deleteBodyBusy';
            expect(find.text(_deleteBodyBusy), findsOneWidget);
            expect(
              tester.takeAnnouncements(),
              spoken ? [isAccessibilityAnnouncement(said)] : isEmpty,
            );
            expect(routeNames(), contains(said));
            handle.dispose();
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }

      testWidgets('su ${platform.name}, il compito finisce con la domanda '
          'aperta: il corpo e il nome tornano quelli di sempre, '
          '${spoken ? 'senza un secondo annuncio, ' : ''}e il toast non '
          'offre «Segui»', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          final handle = tester.ensureSemantics();
          await bench.seed(
            [automation('a1')],
            logs: [runLog('a1', taskId: 'bgtask:1')],
          );
          await pump(tester, reduceMotion: true);
          bench.queue.put([task('bgtask:1', TaskStatus.running)]);
          await tester.pumpAndSettle();
          await askToDelete(tester);
          expect(tester.takeAnnouncements(), hasLength(spoken ? 1 : 0));

          bench.queue.setStatus('bgtask:1', TaskStatus.completed);
          await tester.pumpAndSettle();

          expect(find.text(_deleteBody), findsOneWidget);
          expect(find.text(_deleteBodyBusy), findsNothing);
          expect(
            routeNames(),
            contains('Eliminare «Controllo mattutino»? $_deleteBody'),
          );
          // L'annuncio si fa una volta, quando la domanda si apre.
          expect(tester.takeAnnouncements(), isEmpty);

          await tester.tap(find.byKey(const ValueKey('auto.delete.confirm')));
          await tester.pumpAndSettle();
          expect(
            find.text('Automazione «Controllo mattutino» eliminata.'),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('auto.toast')),
              matching: find.text('Segui'),
            ),
            findsNothing,
          );
          handle.dispose();
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('il dialogo resta notte anche col tema chiaro', (tester) async {
      await bench.seed([automation('a1')]);
      await pump(tester, themeMode: ThemeMode.light);

      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();

      final dialog = tester.widget<Dialog>(
        find.byKey(const ValueKey('auto.delete.dialog')),
      );
      expect(dialog.backgroundColor, HudTheme.background);
      expect(
        Theme.of(
          tester.element(find.byKey(const ValueKey('auto.delete.cancel'))),
        ).brightness,
        Brightness.dark,
      );
      // Anche l'interruttore della riga: notte, non il grigio del chiaro.
      expect(
        Theme.of(
          tester.element(find.byKey(const ValueKey('auto.row.a1.switch'))),
        ).brightness,
        Brightness.dark,
      );
    });
  });

  group('per chi legge lo schermo', () {
    testWidgets('la riga è un nodo con la sua frase; i pulsanti dentro hanno '
        'i loro nomi', (tester) async {
      final handle = tester.ensureSemantics();
      await bench.seed(
        [automation('a1')],
        logs: [runLog('a1', hour: 5, taskId: 'bgtask:1')],
      );
      await pump(tester, settle: false);
      bench.queue.put([task('bgtask:1', TaskStatus.completed)]);
      await tester.pumpAndSettle();

      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.a1'))),
        isSemantics(
          label:
              'Controllo mattutino, pianificata, ogni giorno alle 08:00, '
              'prossima oggi alle 08:00, ultima: completata 2 h fa',
          hint: _rowHint,
          isButton: true,
          isFocusable: true,
          hasTapAction: true,
        ),
      );
      // Il nome della proprietà, e il valore dice com'è: «Attiva, attivato».
      // Prima il nome era il prossimo gesto, e si sentiva «Metti in pausa,
      // attivato».
      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.a1.switch'))),
        isSemantics(
          label: 'Attiva «Controllo mattutino»',
          hasToggledState: true,
          isToggled: true,
          hasTapAction: true,
        ),
      );
      expect(find.bySemanticsLabel(RegExp('^Esegui ora')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('«Esegui ora» dice quale, come l\'interruttore e ⋯: accanto '
        'ad «Attiva «Alfa»» non è un «Esegui ora» qualunque', (tester) async {
      final handle = tester.ensureSemantics();
      await bench.seed([
        automation('a1'),
        automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
      ]);
      await pump(tester);

      expect(
        find.bySemanticsLabel('Esegui ora «Controllo mattutino»'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Esegui ora «Guardia del disco»'),
        findsOneWidget,
      );
      // Sullo schermo resta «Esegui ora».
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('auto.row.a1.run')),
          matching: find.text('Esegui ora'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('in pausa l\'interruttore ha lo stesso nome, spento; il '
        'tooltip dice ancora il gesto', (tester) async {
      final handle = tester.ensureSemantics();
      await bench.seed([automation('p1', active: false)]);
      await pump(tester);

      expect(
        tester.getSemantics(find.byKey(const ValueKey('auto.row.p1.switch'))),
        isSemantics(
          label: 'Attiva «Controllo mattutino»',
          hasToggledState: true,
          isToggled: false,
          hasTapAction: true,
        ),
      );
      expect(switchTipOf(tester, 'p1'), 'Riattiva «Controllo mattutino»');
      handle.dispose();
    });
  });

  group('contrasto, misurato', () {
    final glass = Color.alphaBlend(AutomationInk.card, HudTheme.background);

    test(
      'il testo della riga e «Vedi perché» stanno sopra 4,5:1 sul vetro',
      () {
        for (final (name, ink) in [
          ('titolo', AutomationInk.title),
          ('corpo', AutomationInk.body),
          ('tenue', AutomationInk.muted),
          ('debole', AutomationInk.faint),
        ]) {
          expect(
            contrastRatio(Color.alphaBlend(ink, glass), glass),
            greaterThanOrEqualTo(wcagAaRatio),
            reason: name,
          );
        }
        expect(
          contrastRatio(HudTheme.accent, glass),
          greaterThanOrEqualTo(wcagAaRatio),
        );
        // Anche con la riga nuova accesa del tutto (il velo corallo al 5 %).
        final lit = Color.alphaBlend(
          HudTheme.accent.withValues(alpha: 0.05),
          glass,
        );
        expect(contrastRatio(HudTheme.accent, lit), greaterThanOrEqualTo(4.5));
      },
    );

    testWidgets('sotto il puntatore e premuto il passo corallo scurisce '
        'invece di schiarire: resta sopra 4,5:1 sul vetro', (tester) async {
      // Il velo corallo di Material (8 e 10 %) schiariva il vetro sotto «Vedi
      // perché» e «Scrivi cosa deve fare»: da 4,79:1 a 4,37 e 4,23:1.
      await bench.seed(
        [automation('f1'), automation('d1', name: 'Senza', prompt: null)],
        logs: [runLog('f1', error: 'boom')],
      );
      await pump(tester);

      for (final key in ['auto.row.f1.why', 'auto.row.d1.fix']) {
        final style = tester
            .widget<TextButton>(find.byKey(ValueKey(key)))
            .style!;
        for (final states in const [
          {WidgetState.hovered},
          {WidgetState.pressed},
          {WidgetState.hovered, WidgetState.pressed},
        ]) {
          final veil = style.overlayColor?.resolve(states);
          expect(veil, isNotNull, reason: '$key $states');
          expect(
            contrastRatio(HudTheme.accent, Color.alphaBlend(veil!, glass)),
            greaterThanOrEqualTo(wcagAaRatio),
            reason: '$key $states',
          );
        }
        // A riposo niente velo: il vetro della riga.
        expect(style.overlayColor?.resolve(const {}), isNull, reason: key);
      }
    });

    testWidgets('«Elimina» del dialogo: parole bianche sulla notte, il rosso '
        'sul bordo e sul glifo', (tester) async {
      // Prima era pieno di rosso, con le parole bianche sopra: 3,76:1 a 14
      // px, sotto i 4,5:1 del testo.
      await bench.seed([automation('a1')]);
      await pump(tester);
      await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
      await tester.pumpAndSettle();

      final confirm = find.byKey(const ValueKey('auto.delete.confirm'));
      final style = tester.widget<ButtonStyleButton>(confirm).style!;
      final ink = style.foregroundColor!.resolve(const {})!;
      expect(ink, AutomationInk.title);
      final fill = style.backgroundColor?.resolve(const {});
      expect(fill == null || fill.a == 0, isTrue, reason: 'senza fondo');
      const night = HudTheme.background;
      expect(
        contrastRatio(Color.alphaBlend(ink, night), night),
        greaterThanOrEqualTo(wcagAaRatio),
      );
      final side = style.side!.resolve(const {})!;
      expect(side.color, HudTheme.danger);
      expect(contrastRatio(side.color, night), greaterThanOrEqualTo(3));
      final bin = tester.widget<Icon>(
        find.descendant(of: confirm, matching: find.byType(Icon)),
      );
      expect(bin.icon, AppIcons.delete);
      expect(bin.color, HudTheme.danger);
      expect(
        find.descendant(of: confirm, matching: find.text('Elimina')),
        findsOneWidget,
      );
    });

    test('ogni glifo di stato sta sopra 3:1 sulla sua piastrella', () {
      for (final tone in [
        HudTheme.accent,
        HudTheme.violetSoft,
        HudTheme.indigo,
        HudTheme.amber,
        HudTheme.danger,
      ]) {
        final tile = Color.alphaBlend(
          tone.withValues(alpha: AutomationInk.tileTint),
          glass,
        );
        expect(
          contrastRatio(tone, tile),
          greaterThanOrEqualTo(3),
          reason: '$tone',
        );
      }
      // L'anello del fuoco si vede sul vetro.
      expect(
        contrastRatio(HudTheme.violetSoft, glass),
        greaterThanOrEqualTo(3),
      );
    });
  });

  group('frasi pure', () {
    final now = DateTime(2026, 11, 3, 7);
    test('l\'ultima esecuzione in una riga', () {
      expect(lastRunLine(null, now: now), 'Mai eseguita');
      LastRun run(AutomationRunOutcome o, DateTime at) =>
          LastRun(outcome: o, at: at);
      expect(
        lastRunLine(
          run(AutomationRunOutcome.completed, DateTime(2026, 11, 3, 5)),
          now: now,
        ),
        'Ultima: completata 2 h fa',
      );
      expect(
        lastRunLine(
          run(AutomationRunOutcome.failed, DateTime(2026, 11, 3, 3, 35)),
          now: now,
        ),
        'Ultima: fallita alle 03:35',
      );
      // Di un altro giorno, l'ora da sola direbbe oggi.
      expect(
        lastRunLine(
          run(AutomationRunOutcome.failed, DateTime(2026, 11, 2, 3, 35)),
          now: now,
        ),
        'Ultima: fallita ieri alle 03:35',
      );
      expect(
        lastRunLine(
          run(AutomationRunOutcome.blocked, DateTime(2026, 10, 30, 9)),
          now: now,
        ),
        'Ultima: bloccata dal controllo di sicurezza il 30/10 alle 09:00',
      );
      // Oltre la settimana la data, con l'articolo e l'ora come le fallite:
      // non «completata 20/10/2026».
      expect(
        lastRunLine(
          run(AutomationRunOutcome.completed, DateTime(2026, 10, 20, 9)),
          now: now,
        ),
        'Ultima: completata il 20/10 alle 09:00',
      );
      expect(
        lastRunLine(
          run(AutomationRunOutcome.queued, DateTime(2026, 10, 20, 9)),
          now: now,
        ),
        'Ultima: in coda · affidata il 20/10 alle 09:00',
      );
      expect(
        lastRunLine(
          run(AutomationRunOutcome.completed, DateTime(2026, 10, 28, 9)),
          now: now,
        ),
        'Ultima: completata 5 g fa',
      );
      expect(
        lastRunLine(
          run(AutomationRunOutcome.handedOff, DateTime(2026, 11, 3, 6, 55)),
          now: now,
        ),
        'Ultima: affidata all\'agente 5 min fa',
      );
      expect(
        lastRunLine(
          run(AutomationRunOutcome.running, DateTime(2026, 11, 3, 6, 55)),
          now: now,
        ),
        'Ultima: in corso · affidata 5 min fa',
      );
      expect(
        lastRunLine(
          run(AutomationRunOutcome.needsInput, DateTime(2026, 11, 3, 6)),
          now: now,
        ),
        'Ultima: serve te · affidata 1 h fa',
      );
      // Ferma a chiedere, ma la coda non la tiene più (lo dice la memoria):
      // nessuno può più risponderle, e l'agente non ce l'ha più.
      expect(
        lastRunLine(
          LastRun(
            outcome: AutomationRunOutcome.needsInput,
            at: DateTime(2026, 11, 1, 6),
            fromMemory: true,
          ),
          now: now,
        ),
        'Ultima: fermata a chiedere 2 g fa',
      );
      // Le altre dalla memoria si dicono come sempre.
      expect(
        lastRunLine(
          LastRun(
            outcome: AutomationRunOutcome.completed,
            at: DateTime(2026, 11, 3, 5),
            fromMemory: true,
          ),
          now: now,
        ),
        'Ultima: completata 2 h fa',
      );
      expect(
        lastRunLine(
          run(AutomationRunOutcome.interrupted, DateTime(2026, 11, 3, 6)),
          now: now,
        ),
        'Ultima: interrotta 1 h fa',
      );
    });

    test('partita, ma senza il suo log: dice quando, e che l\'esito qui non '
        'si sa; «Mai eseguita» solo se non è mai partita', () {
      final weekly = DateTime(2026, 10, 28, 9);
      expect(
        lastRunLine(null, now: now, ranAt: weekly, runs: 3),
        'Ultima: 5 g fa · esito —',
      );
      expect(
        lastRunLine(null, now: now, ranAt: DateTime(2026, 10, 20, 9), runs: 9),
        'Ultima: il 20/10 alle 09:00 · esito —',
      );
      // Contata ma senza l'ora (un record di prima): il conto, che è vero.
      expect(
        lastRunLine(null, now: now, runs: 1),
        'Eseguita 1 volta · esito —',
      );
      expect(
        lastRunLine(null, now: now, runs: 3),
        'Eseguita 3 volte · esito —',
      );
      expect(lastRunLine(null, now: now), 'Mai eseguita');

      // Il log dell'ultima non è arrivato: l'esito di una prima non passa per
      // il suo.
      final older = LastRun(
        outcome: AutomationRunOutcome.completed,
        at: DateTime(2026, 11, 2, 7),
      );
      expect(
        lastRunLine(older, now: now, ranAt: DateTime(2026, 11, 3, 5), runs: 4),
        'Ultima: 2 h fa · esito —',
      );
      // Lo stesso istante: è quella, con il suo esito.
      expect(
        lastRunLine(older, now: now, ranAt: older.at, runs: 4),
        'Ultima: completata 1 g fa',
      );
    });

    test('la frase della riga: le parti a virgole, e l\'esito che non si sa '
        'in parole', () {
      final a = automation('a1');
      final state = automationRunState(a, gate: AutomationGate.open, now: now);
      expect(
        automationRowLabel(
          a,
          state,
          lastLine: 'Ultima: in coda · affidata 4 h fa',
        ),
        'Controllo mattutino, pianificata, ogni giorno alle 08:00, prossima '
        'oggi alle 08:00, ultima: in coda, affidata 4 h fa',
      );
      expect(
        automationRowLabel(a, state, lastLine: 'Ultima: 5 g fa · esito —'),
        'Controllo mattutino, pianificata, ogni giorno alle 08:00, prossima '
        'oggi alle 08:00, ultima: 5 g fa, esito non disponibile',
      );
    });

    test('le ore in monospace, il resto no', () {
      const base = TextStyle(fontSize: 13);
      final span = timedSpan(
        'Ogni giorno alle 08:00 · prossima oggi alle 08:00',
        base,
      );
      final parts = span.children!.cast<TextSpan>();
      expect(parts.map((p) => p.text), [
        'Ogni giorno alle ',
        '08:00',
        ' · prossima oggi alle ',
        '08:00',
      ]);
      expect(parts[1].style?.fontFamily, 'monospace');
      expect(parts[0].style, isNull);
      expect(
        span.toPlainText(),
        'Ogni giorno alle 08:00 · prossima oggi alle 08:00',
      );
    });

    test('la frase della riga dice perché è da sistemare, una volta sola', () {
      final failed = automation('f1');
      final state = automationRunState(
        failed,
        gate: AutomationGate.open,
        now: now,
        lastRun: LastRun(
          outcome: AutomationRunOutcome.failed,
          at: DateTime(2026, 11, 3, 3, 35),
        ),
      );
      expect(
        automationRowLabel(
          failed,
          state,
          lastLine: 'Ultima: fallita alle 03:35',
        ),
        'Controllo mattutino, da sistemare, l\'ultima esecuzione è fallita, '
        'ogni giorno alle 08:00, prossima oggi alle 08:00, ultima: fallita '
        'alle 03:35',
      );

      final broken = automation('d1', prompt: null);
      final brokenState = automationRunState(
        broken,
        gate: AutomationGate.open,
        now: now,
      );
      // Il motivo è già nella pianificazione: non si ripete.
      expect(
        automationRowLabel(broken, brokenState, lastLine: 'Mai eseguita'),
        'Controllo mattutino, da sistemare, ogni giorno alle 08:00, non '
        'partirà: manca l\'istruzione, mai eseguita',
      );
    });

    test('la frase della riga non ripete la parola dello stato', () {
      final paused = automation('p1', active: false);
      final state = automationRunState(
        paused,
        gate: AutomationGate.open,
        now: now,
      );
      expect(
        automationRowLabel(paused, state, lastLine: 'Mai eseguita'),
        'Controllo mattutino, in pausa, non parte da sola finché non la '
        'riattivi, mai eseguita',
      );
    });

    test('in pausa e senza istruzione: la pausa una volta, poi quello che '
        'riattivarla non sistemerebbe', () {
      // Prima diceva «non parte da sola finché non la riattivi»: riattivata,
      // senza istruzione non sarebbe partita lo stesso.
      final broken = automation('p2', active: false, prompt: null);
      final label = automationRowLabel(
        broken,
        automationRunState(broken, gate: AutomationGate.open, now: now),
        lastLine: 'Mai eseguita',
      );
      expect(label, contains('in pausa, non partirà: manca l\'istruzione'));
      expect('in pausa'.allMatches(label.toLowerCase()), hasLength(1));
      expect(
        label,
        'Controllo mattutino, in pausa, non partirà: manca l\'istruzione, mai '
        'eseguita',
      );

      // A mano: riattivata la avvii tu lo stesso.
      final manual = automation('m2', active: false, cron: null);
      expect(
        automationRowLabel(
          manual,
          automationRunState(manual, gate: AutomationGate.open, now: now),
          lastLine: 'Mai eseguita',
        ),
        'Controllo mattutino, in pausa, la avvii solo tu, mai eseguita',
      );
    });

    test('ferma: il perché subito dopo il nome, al posto della parola, e '
        'una volta sola', () {
      // Prima: «Alfa, ferma, ogni giorno alle 08:00, ferma: l'autonomia è
      // …», la parola due volte.
      final a = automation('a1', name: 'Alfa');
      for (final (gate, why) in const [
        (
          AutomationGate(
            featureEnabled: true,
            autonomyAllows: false,
            switchOn: true,
          ),
          'ferma: l\'autonomia è «Solo su richiesta»',
        ),
        (
          AutomationGate(
            featureEnabled: true,
            autonomyAllows: true,
            switchOn: false,
          ),
          'ferma: le pianificazioni sono spente',
        ),
      ]) {
        final state = automationRunState(a, gate: gate, now: now);
        expect(
          automationRowLabel(a, state, lastLine: 'Mai eseguita'),
          'Alfa, $why, ogni giorno alle 08:00, mai eseguita',
        );
      }
      // Anche a mano, con l'area spenta.
      final manual = automation('m1', name: 'Beta', cron: null);
      expect(
        automationRowLabel(
          manual,
          automationRunState(
            manual,
            gate: const AutomationGate(
              featureEnabled: false,
              autonomyAllows: true,
              switchOn: true,
            ),
            now: now,
          ),
          lastLine: 'Mai eseguita',
        ),
        'Beta, ferma: l\'area automazioni è spenta, solo a mano, mai eseguita',
      );
    });

    test(
      'un cron che non si dice in parole: «su misura», mai il cron nudo',
      () {
        final a = automation('a1', cron: '0 9 1-7 * 1');
        final state = automationRunState(
          a,
          gate: AutomationGate.open,
          now: now,
        );
        final label = automationRowLabel(a, state, lastLine: 'Mai eseguita');
        expect(label, contains('su misura, prossima'));
        expect(label, isNot(contains('«0 9')));
      },
    );
  });

  // Con i glifi veri: quante righe fa una parola dipende dalla larghezza dei
  // caratteri, e quelli del font dei test sono quadratini larghi un em.
  // Gruppo per ultimo: i font veri restano caricati.
  group('con i font dell\'app', () {
    setUpAll(loadDashboardPngFonts);

    /// Su quante righe va [label] nella voce [item] del menu aperto.
    int linesOf(WidgetTester tester, String item, String label) {
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(ValueKey('auto.row.menu.$item')),
          matching: find.text(label),
        ),
      );
      final boxes = words.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: label.length),
      );
      return {for (final box in boxes) box.top.round()}.length;
    }

    for (final scale in const [1.5, 2.0]) {
      testWidgets('col testo a ×$scale il menu ⋯ cresce con lui: ogni voce '
          'sta su un rigo, e il menu nella finestra', (tester) async {
        // Material ferma il menu a 280 px a ogni misura del testo, e il glifo
        // e i chip dei tasti crescono col testo: a 2× per le parole restavano
        // 30 px, e «Esegui ora» andava a capo lettera per lettera,
        // «Es/e/g/ui/or/a»; a 1,5× «Esegui / ora».
        await bench.seed([
          automation('a1'),
          automation('p1', name: 'Backup', active: false),
        ]);
        await pump(tester, height: 760, textScale: scale);

        for (final (id, toggle) in const [
          ('a1', 'Metti in pausa'),
          ('p1', 'Riattiva'),
        ]) {
          final button = find.byKey(ValueKey('auto.row.$id.menu'));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();

          for (final (item, label) in [
            ('run', 'Esegui ora'),
            ('toggle', toggle),
            ('edit', 'Modifica'),
            ('history', 'Storico'),
            ('duplicate', 'Duplica'),
            ('delete', 'Elimina…'),
          ]) {
            expect(
              linesOf(tester, item, label),
              1,
              reason: '«$label» di $id a ×$scale',
            );
          }
          expect(tester.takeException(), isNull);
          // Più largo, si apre verso sinistra: resta nella finestra.
          final menu = tester.getRect(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('auto.row.menu.run')),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(menu.left, greaterThanOrEqualTo(0), reason: '$menu');
          expect(menu.top, greaterThanOrEqualTo(0), reason: '$menu');
          expect(menu.right, lessThanOrEqualTo(1100), reason: '$menu');
          expect(menu.bottom, lessThanOrEqualTo(760), reason: '$menu');

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('auto.row.menu.run')), findsNothing);
        }
      });
    }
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

/// [actual] si disegna come [recipe] in ogni stato: le parole, il fondo, il
/// velo, il bordo, la forma e la misura.
void _expectSameButton(ButtonStyle actual, ButtonStyle recipe) {
  for (final states in const [
    <WidgetState>{},
    {WidgetState.hovered},
    {WidgetState.pressed},
    {WidgetState.focused},
  ]) {
    final why = '$states';
    expect(
      actual.foregroundColor?.resolve(states),
      recipe.foregroundColor?.resolve(states),
      reason: why,
    );
    expect(
      actual.backgroundColor?.resolve(states),
      recipe.backgroundColor?.resolve(states),
      reason: why,
    );
    expect(
      actual.overlayColor?.resolve(states),
      recipe.overlayColor?.resolve(states),
      reason: why,
    );
    expect(actual.side?.resolve(states), recipe.side?.resolve(states));
    expect(actual.shape?.resolve(states), recipe.shape?.resolve(states));
    expect(
      actual.minimumSize?.resolve(states),
      recipe.minimumSize?.resolve(states),
    );
  }
  expect(actual.visualDensity, recipe.visualDensity);
}

/// I gesti che aprono altre finestre, contati invece che aperti: lo storico
/// dalle azioni delle righe, l'editor dall'unica strada che lo apre
/// ([editor], con la sua guardia vera), nello stesso elenco.
class _Recorder extends AutomationRowActions {
  final calls = <String>[];

  late final editor = AutomationEditorOpener(
    show: (context, request) async {
      final original = request.original;
      calls.add(
        original == null
            ? 'nuova'
            : request.duplicate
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

/// Un database che rifiuta ogni operazione con lo stesso `StateError`, e
/// quindi con la stessa stringa ogni volta.
class _RefusingDatabase implements Database {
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

/// Impostazioni ferme: niente letto o scritto su disco.
class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}
