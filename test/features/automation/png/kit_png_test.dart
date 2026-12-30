// Le PNG di «Strumenti e skill»: il campo nell'editor col riepilogo, le tre
// schede della scelta, quello che manca, la riga della lista.
//
//   AUTOMATIONS_PNG=<cartella> flutter test --no-pub \
//     test/features/automation/png/kit_png_test.dart
import 'dart:async';

import 'package:brainiac_plus/features/ai_assistant/models/work_kit.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_list.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../automation_kit_fixtures.dart';
import '../automation_png.dart';
import '../automation_test_harness.dart';

const _opener = ValueKey('png.opener');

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

Automation _evening(WorkKit kit) =>
    automation(
      'k1',
      name: 'Serate dal gruppo',
      prompt:
          'Leggi i messaggi nuovi del gruppo e, per ogni serata annunciata, '
          'prepara l\'evento nell\'agenda con data, titolo, artisti e prezzo.',
      cron: '0 20 * * *',
    ).copyWith(
      config: {
        ...automation('k1', name: 'x', prompt: 'y').config,
        'prompt':
            'Leggi i messaggi nuovi del gruppo e, per ogni serata annunciata, '
            'prepara l\'evento nell\'agenda con data, titolo, artisti e prezzo.',
        AutomationDraft.kitKey: kit.toJson(),
      },
    );

Future<void> _open(WidgetTester tester, Automation original) async {
  final page = tester.element(find.byKey(_opener));
  unawaited(
    ProviderScope.containerOf(
      page,
    ).read(automationEditorOpenerProvider).open(page, original: original),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  late AutomationTestBench bench;
  final skip = automationPngDir == null;
  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  setUpAll(loadDashboardPngFonts);
  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  void shot(
    String name,
    Size size,
    Future<void> Function(WidgetTester) prepare, {
    WorkKit? kit,
    List<Override>? overrides,
  }) => testWidgets(
    '$name, ${size.width.toInt()}',
    (tester) => drawAutomationPng(
      tester,
      bench: bench,
      name: name,
      size: size,
      home: const _Host(),
      extra: [
        workspaceProjectsProvider.overrideWith((ref) async => const []),
        ...overrides ?? kitTestOverrides(),
      ],
      prepare: (tester) async {
        await _open(tester, _evening(kit ?? kitTestKit));
        await prepare(tester);
      },
    ),
    skip: skip,
    variant: linux,
  );

  Future<void> toField(WidgetTester tester) async {
    await tester.ensureVisible(
      find.byKey(const ValueKey('auto.editor.kit.note')),
    );
    await tester.pump();
  }

  for (final size in [automationPngSizes.first, automationPngSizes.last]) {
    shot('kit-field', size, toField);
    shot('kit-servers', size, (tester) async {
      await _tap(tester, 'auto.editor.kit.add.servers');
    });
  }
  shot('kit-whatsapp', automationPngSizes.first, (tester) async {
    await _tap(tester, 'auto.editor.kit.add.whatsapp');
  });
  shot('kit-skills', automationPngSizes.first, (tester) async {
    await _tap(tester, 'auto.editor.kit.add.skills');
  });
  shot(
    'kit-problems',
    automationPngSizes.first,
    toField,
    kit: kitTestKit.copyWith(
      servers: const [
        KitServer(name: 'Calendario', mode: KitServerMode.auto),
        KitServer(name: 'Magazzino', mode: KitServerMode.ask),
      ],
    ),
    overrides: kitTestOverrides(goneSkills: {'estrai-serate'}),
  );

  testWidgets(
    'la riga della lista',
    (tester) async {
      await bench.seed([
        _evening(kitTestKit),
        automation(
          'k2',
          name: 'Scorte di fine settimana',
          prompt: 'controlla le scorte',
          cron: '0 9 * * 5',
        ).copyWith(
          config: {
            'prompt': 'controlla le scorte',
            AutomationDraft.kitKey: const WorkKit(
              servers: [KitServer(name: 'Magazzino', mode: KitServerMode.ask)],
            ).toJson(),
          },
        ),
        automation(
          'k3',
          name: 'Spazio sui dischi',
          prompt: 'controlla lo spazio libero',
          cron: '0 8 * * *',
        ),
      ]);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'kit-list',
        size: automationPngSizes[1],
        home: const Scaffold(
          backgroundColor: HudTheme.background,
          body: Padding(padding: EdgeInsets.all(24), child: AutomationList()),
        ),
        extra: kitTestOverrides(),
      );
    },
    skip: skip,
    variant: linux,
  );
}
