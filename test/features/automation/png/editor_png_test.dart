// Le PNG dell'editor delle automazioni: vuoto, compilato con «Ogni sera» e
// il riepilogo, una modifica con un cron che non è un chip («Altro…»),
// l'errore di «Quando», la domanda prima che un modello riscriva quello che
// hai scritto, quella prima di scartare le modifiche, i modelli già fra le
// tue (anche col fuoco), una modifica in pausa e senza istruzione, lo
// schermo intero sotto i 600 px, e il testo al doppio.
//
//   AUTOMATIONS_PNG=<cartella> flutter test --no-pub \
//     test/features/automation/png/editor_png_test.dart
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../automation_png.dart';
import '../automation_test_harness.dart';

const _opener = ValueKey('png.opener');

/// La pagina sotto il dialogo: solo la notte dell'app, perché la
/// MaterialApp delle PNG non ha sfondo. Tiene vivo il controller, come la
/// lista nell'app.
class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(automationControllerProvider);
    return const Scaffold(
      key: _opener,
      backgroundColor: HudTheme.background,
      body: SizedBox.expand(),
    );
  }
}

/// I progetti del menu: nomi inventati, sotto la home di chi disegna.
List<WorkspaceProject> _projects() {
  final home = Platform.environment['HOME'] ?? '/home/utente';
  return [
    WorkspaceProject(
      name: 'bollette_bot',
      path: '$home/sviluppo/bollette_bot',
      hasLib: true,
    ),
    WorkspaceProject(name: 'rete7', path: '$home/sviluppo/rete7', hasLib: true),
  ];
}

Future<void> _openEditor(
  WidgetTester tester, {
  Automation? original,
  bool duplicate = false,
}) async {
  final page = tester.element(find.byKey(_opener));
  unawaited(
    ProviderScope.containerOf(page)
        .read(automationEditorOpenerProvider)
        .open(page, original: original, duplicate: duplicate),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.pump();
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pump();
}

final _linux = TargetPlatformVariant.only(TargetPlatform.linux);

void main() {
  late AutomationTestBench bench;

  setUpAll(loadDashboardPngFonts);
  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  List<Override> extra() => [
    workspaceProjectsProvider.overrideWith((ref) async => _projects()),
  ];

  for (final size in automationPngSizes) {
    final w = size.width.toInt();

    testWidgets(
      'vuoto, $w',
      (tester) async {
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'editor-empty',
          size: size,
          home: const _Host(),
          extra: extra(),
          prepare: (tester) => _openEditor(tester),
        );
      },
      skip: automationPngDir == null,
      // Linux, come l'app: su Android (il default dei test) un campo col
      // fuoco disegna la goccia della selezione.
      variant: _linux,
    );

    testWidgets(
      'ogni sera con il riepilogo, $w',
      (tester) async {
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'editor-evening',
          size: size,
          home: const _Host(),
          extra: extra(),
          prepare: (tester) async {
            await _openEditor(tester);
            await _type(
              tester,
              'auto.editor.instruction',
              'Controlla lo spazio libero sui dischi e, se uno è pieno oltre '
                  'l\'85 %, dimmi quali cartelle della home occupano di più. '
                  'Non cancellare niente.',
            );
            await _tap(tester, 'auto.editor.schedule.evening');
            // Il modulo torna in cima, dove lo si legge.
            await tester.drag(
              find.byKey(const ValueKey('auto.editor.form')),
              const Offset(0, 2000),
            );
            await tester.pump();
          },
        );
      },
      skip: automationPngDir == null,
      // Linux, come l'app: su Android (il default dei test) un campo col
      // fuoco disegna la goccia della selezione.
      variant: _linux,
    );

    testWidgets(
      'errore di «Quando», $w',
      (tester) async {
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'editor-schedule-error',
          size: size,
          home: const _Host(),
          extra: extra(),
          prepare: (tester) async {
            await _openEditor(tester);
            await _type(
              tester,
              'auto.editor.instruction',
              'Guarda i progetti e dimmi quali hanno test rossi.',
            );
            await _tap(tester, 'auto.editor.schedule.custom');
            // Una frase che prima diventava «Capito: ogni giorno alle
            // 09:00.», e partiva anche il sabato e la domenica.
            await _type(
              tester,
              'auto.editor.schedule.text',
              'ogni giorno lavorativo alle 9',
            );
            // «Quando» in cima alla vista, col suo titolo e un po' d'aria.
            await tester.ensureVisible(find.text('Quando').first);
            await tester.pump();
            await tester.drag(
              find.byKey(const ValueKey('auto.editor.form')),
              const Offset(0, 40),
            );
            await tester.pump();
          },
        );
      },
      skip: automationPngDir == null,
      // Linux, come l'app: su Android (il default dei test) un campo col
      // fuoco disegna la goccia della selezione.
      variant: _linux,
    );

    testWidgets(
      'modifica senza istruzione: l\'avviso col triangolo ambra e le parole '
      'bianche, sotto il campo e nel piede, $w',
      (tester) async {
        final a = automation(
          'a1',
          name: 'Promemoria del mattino',
          projectPath: '/non/esiste/vecchio',
        );
        await bench.seed([a]);
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'editor-edit-warning',
          size: size,
          home: const _Host(),
          extra: extra(),
          prepare: (tester) async {
            await _openEditor(tester, original: a);
            await _type(tester, 'auto.editor.instruction', '');
          },
        );
      },
      skip: automationPngDir == null,
      // Linux, come l'app: su Android (il default dei test) un campo col
      // fuoco disegna la goccia della selezione.
      variant: _linux,
    );

    if (size.width == 1100) {
      testWidgets(
        'la domanda prima che un modello riscriva quello che hai scritto: '
        '«Tieni il mio» e «Sostituisci» come «Annulla» ed «Elimina» della '
        'lista, $w',
        (tester) async {
          await drawAutomationPng(
            tester,
            bench: bench,
            name: 'editor-replace',
            size: size,
            home: const _Host(),
            extra: extra(),
            prepare: (tester) async {
              await _openEditor(tester);
              await _type(
                tester,
                'auto.editor.instruction',
                'Guarda i progetti e dimmi quali hanno test rossi.',
              );
              // Col mouse, come nell'app sul desktop: il fuoco di «Tieni il
              // mio» si vede, con il suo anello.
              final template = find.byKey(
                ValueKey(
                  'auto.editor.template.'
                  '${AutomationTemplates.runnable.first.id}',
                ),
              );
              await tester.ensureVisible(template);
              await tester.pump();
              await tester.tap(template, kind: PointerDeviceKind.mouse);
              await tester.pump();
            },
          );
        },
        skip: automationPngDir == null,
        // Linux, come l'app: su Android (il default dei test) un campo col
        // fuoco disegna la goccia della selezione.
        variant: _linux,
      );

      testWidgets(
        '«Scartare le modifiche?»: la domanda dell\'area, come «Sostituire '
        'quello che hai scritto?», col fuoco su «Continua a modificare», $w',
        (tester) async {
          await drawAutomationPng(
            tester,
            bench: bench,
            name: 'editor-discard',
            size: size,
            home: const _Host(),
            extra: extra(),
            prepare: (tester) async {
              await _openEditor(tester);
              await _type(
                tester,
                'auto.editor.instruction',
                'Guarda i progetti e dimmi quali hanno test rossi.',
              );
              // Esc dalla tastiera: il fuoco parte da «Continua a
              // modificare», e il suo anello si vede.
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pump();
            },
          );
        },
        skip: automationPngDir == null,
        // Linux, come l'app: su Android (il default dei test) un campo col
        // fuoco disegna la goccia della selezione.
        variant: _linux,
      );
    }

    if (size.width >= 600) {
      testWidgets(
        'modifica con un cron fuori dai chip, $w',
        (tester) async {
          final home = Platform.environment['HOME'] ?? '/home/utente';
          final a = automation(
            'a1',
            name: 'Giro dei giorni feriali',
            cron: '30 7 * * 1-5',
            projectPath: '$home/sviluppo/rete7',
          );
          await bench.seed([a]);
          await drawAutomationPng(
            tester,
            bench: bench,
            name: 'editor-edit-custom',
            size: size,
            home: const _Host(),
            extra: extra(),
            prepare: (tester) => _openEditor(tester, original: a),
          );
        },
        skip: automationPngDir == null,
        // Linux, come l'app: su Android (il default dei test) un campo col
        // fuoco disegna la goccia della selezione.
        variant: _linux,
      );
    }
  }

  // Due modelli già fra le tue, come nella galleria: la spunta al posto del
  // loro glifo e «già tra le tue» accanto al nome; stretto, i chip vanno a
  // capo senza tagliare.
  for (final size in [automationPngSizes.first, automationPngSizes.last]) {
    testWidgets(
      'modelli già fra le tue, ${size.width.toInt()}',
      (tester) async {
        await bench.seed([
          automation('a1', name: AutomationTemplates.runnable[0].name),
          automation(
            'a2',
            name: AutomationTemplates.runnable[1].name,
            cron: '0 20 * * *',
          ),
        ]);
        await drawAutomationPng(
          tester,
          bench: bench,
          name: 'editor-in-use',
          size: size,
          home: const _Host(),
          extra: extra(),
          prepare: (tester) => _openEditor(tester),
        );
      },
      skip: automationPngDir == null,
      // Linux, come l'app: su Android (il default dei test) un campo col
      // fuoco disegna la goccia della selezione.
      variant: _linux,
    );
  }

  // Un modello già fra le tue col fuoco della tastiera (Maiusc+Tab da «Cosa
  // deve fare»): «· già tra le tue» si legge ancora sotto il velo del fuoco,
  // più tenue del nome.
  testWidgets(
    'un modello già fra le tue col fuoco della tastiera, 1100',
    (tester) async {
      await bench.seed([
        automation('a1', name: AutomationTemplates.runnable[0].name),
        automation(
          'a2',
          name: AutomationTemplates.runnable[1].name,
          cron: '0 20 * * *',
        ),
      ]);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'editor-in-use-focus',
        size: automationPngSizes[1],
        home: const _Host(),
        extra: extra(),
        prepare: (tester) async {
          await _openEditor(tester);
          // Indietro dai modelli, fino al primo: l'ultimo prima, poi su.
          for (var i = 0; i < AutomationTemplates.runnable.length; i++) {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
            await tester.pump();
          }
        },
      );
    },
    skip: automationPngDir == null,
    // Linux, come l'app: su Android (il default dei test) un campo col
    // fuoco disegna la goccia della selezione.
    variant: _linux,
  );

  // In pausa e senza istruzione, modificandola: «Attiva» dice che non parte
  // (non che «Esegui ora» funziona), e la riga sotto «Quando» dice le due
  // cose che la farebbero partire.
  testWidgets(
    'in pausa e senza istruzione, 1100',
    (tester) async {
      final a = automation(
        'a1',
        name: 'Promemoria del mattino',
        prompt: '',
        active: false,
      );
      await bench.seed([a]);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'editor-paused-empty',
        size: automationPngSizes[1],
        home: const _Host(),
        extra: extra(),
        prepare: (tester) async {
          await _openEditor(tester, original: a);
          // «Quando» in cima alla vista, e sotto, fino ad «Attiva».
          await tester.ensureVisible(find.text('Quando').first);
          await tester.pump();
          await tester.ensureVisible(
            find.byKey(const ValueKey('auto.editor.active')),
          );
          await tester.pump();
        },
      );
    },
    skip: automationPngDir == null,
    // Linux, come l'app: su Android (il default dei test) un campo col
    // fuoco disegna la goccia della selezione.
    variant: _linux,
  );

  // In pausa e «Solo a mano», modificandola: «Attiva» dice «la avvii solo
  // tu», come «Stato» nel riepilogo e la riga della lista; «non parte da
  // sola» è solo di una pianificata.
  testWidgets(
    'in pausa e a mano, 1100',
    (tester) async {
      final a = automation(
        'a1',
        name: 'Rapporto settimanale',
        prompt: 'scrivi un rapporto di quello che ho fatto questa settimana',
        cron: null,
        active: false,
      );
      await bench.seed([a]);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'editor-paused-manual',
        size: automationPngSizes[1],
        home: const _Host(),
        extra: extra(),
        prepare: (tester) async {
          await _openEditor(tester, original: a);
          await tester.ensureVisible(
            find.byKey(const ValueKey('auto.editor.active')),
          );
          await tester.pump();
        },
      );
    },
    skip: automationPngDir == null,
    variant: _linux,
  );

  // «Su quale progetto» aperto dalla tastiera: il fuoco sulla scelta di
  // adesso, con l'anello viola tenue dell'area da solo, come le voci del ⋯
  // delle righe; sotto, la fascia della scelta di adesso, all'8 %.
  testWidgets(
    'il menu di «Su quale progetto» dalla tastiera, 1100',
    (tester) async {
      final home = Platform.environment['HOME'] ?? '/home/utente';
      final a = automation('a1', projectPath: '$home/sviluppo/rete7');
      await bench.seed([a]);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'editor-project-menu-keys',
        size: automationPngSizes[1],
        home: const _Host(),
        extra: extra(),
        prepare: (tester) async {
          await _openEditor(tester, original: a);
          final field = find.byKey(const ValueKey('auto.editor.project'));
          await tester.ensureVisible(field);
          await tester.pump();
          // Il fuoco sul campo, come col Tab; Invio apre il menu.
          Focus.of(
            tester.element(
              find
                  .descendant(of: field, matching: find.byType(GestureDetector))
                  .first,
            ),
          ).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
        },
      );
    },
    skip: automationPngDir == null,
    // Linux, come l'app: su Android (il default dei test) un campo col
    // fuoco disegna la goccia della selezione.
    variant: _linux,
  );

  testWidgets(
    'il testo ingrandito due volte, su «Su quale progetto»: la cartella e la '
    'freccia del menu grandi come le parole, e il campo alto come prima',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final home = Platform.environment['HOME'] ?? '/home/utente';
      final a = automation('a1', projectPath: '$home/sviluppo/rete7');
      await bench.seed([a]);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'editor-text2x-project',
        size: automationPngSizes[1],
        home: const _Host(),
        extra: extra(),
        prepare: (tester) async {
          await _openEditor(tester, original: a);
          // Il campo a metà della vista, col suo titolo e la riga sotto.
          await Scrollable.ensureVisible(
            tester.element(find.byKey(const ValueKey('auto.editor.project'))),
            alignment: 0.4,
          );
          await tester.pump();
        },
      );
    },
    skip: automationPngDir == null,
    // Linux, come l'app: su Android (il default dei test) un campo col
    // fuoco disegna la goccia della selezione.
    variant: _linux,
  );

  testWidgets(
    'il testo ingrandito due volte: i glifi grandi come le parole accanto, '
    'e niente che trabocca',
    (tester) async {
      // Il testo al doppio per tutta la finestra: l'editor si apre sul
      // navigatore, sopra la pagina, e una MediaQuery intorno alla pagina
      // non lo raggiungerebbe.
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'editor-text2x',
        size: automationPngSizes[1],
        home: const _Host(),
        extra: extra(),
        prepare: (tester) async {
          await _openEditor(tester);
          await _type(
            tester,
            'auto.editor.instruction',
            'Guarda i progetti e dimmi quali hanno test rossi.',
          );
          // «Altro…» che non capisce: i chip, la croce sotto il campo e
          // quella del piede, tutti accanto alle loro parole.
          await _tap(tester, 'auto.editor.schedule.custom');
          await _type(tester, 'auto.editor.schedule.text', 'quando mi va');
          await tester.ensureVisible(find.text('Quando').first);
          await tester.pump();
          await tester.drag(
            find.byKey(const ValueKey('auto.editor.form')),
            const Offset(0, 40),
          );
          await tester.pump();
        },
      );
    },
    skip: automationPngDir == null,
    // Linux, come l'app: su Android (il default dei test) un campo col
    // fuoco disegna la goccia della selezione.
    variant: _linux,
  );
}
