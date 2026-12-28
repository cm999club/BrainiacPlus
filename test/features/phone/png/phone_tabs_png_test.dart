// PNG di revisione delle schede del telefono (Macchina, Attività,
// Progetti), sul fondo Neon cosmico vero. Solo a richiesta:
//   PHONE_PNG=<cartella> flutter test test/features/phone/png/
// Senza la variabile i test si saltano. I pixel sono quelli di
// `flutter test` (Skia software), non quelli del telefono.

import 'package:brainiac_plus/features/devices/phone_api/phone_project_create.dart';
import 'package:brainiac_plus/features/phone/automations/phone_automations_tab.dart';
import 'package:brainiac_plus/features/phone/home/phone_home_dashboard.dart';
import 'package:brainiac_plus/features/phone/machine/phone_machine_tab.dart';
import 'package:brainiac_plus/features/phone/projects/phone_new_project_screen.dart';
import 'package:brainiac_plus/features/phone/projects/phone_projects_tab.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_png_data.dart';
import 'phone_png_harness.dart';

/// Qualche lettura dello stato, come dopo un paio di minuti a schermo.
Future<void> _readSeveralTimes(WidgetTester tester) async {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(PhoneMachineTab)),
  );
  for (var i = 0; i < 12; i++) {
    container.invalidate(phoneStatusProvider);
    container.invalidate(phoneGpuLevelProvider);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  final skip = phonePngSetup();

  testWidgets('macchina', skip: skip, (tester) async {
    final client = pngClient();
    await drawPhone(
      tester,
      name: 'macchina',
      client: client,
      tab: 2,
      child: const PhoneMachineTab(),
      prepare: _readSeveralTimes,
    );
  });

  testWidgets('macchina-calda', skip: skip, (tester) async {
    final client = pngClient(hot: true);
    await drawPhone(
      tester,
      name: 'macchina-calda',
      client: client,
      tab: 2,
      child: const PhoneMachineTab(),
      prepare: _readSeveralTimes,
    );
  });

  testWidgets('macchina-lettura', skip: skip, (tester) async {
    final client = pngClient();
    await drawPhone(
      tester,
      name: 'macchina-lettura',
      client: client,
      height: 1500,
      child: const PhoneMachineReadingScreen(part: 'cpu', title: 'Processore'),
    );
  });

  testWidgets('attivita', skip: skip, (tester) async {
    final client = pngClient();
    await drawPhone(
      tester,
      name: 'attivita',
      client: client,
      tab: 3,
      height: 1200,
      child: const PhoneAutomationsTab(),
    );
  });

  testWidgets('attivita-vuota', skip: skip, (tester) async {
    final client = pngClient(noAutomations: true);
    await drawPhone(
      tester,
      name: 'attivita-vuota',
      client: client,
      tab: 3,
      child: const PhoneAutomationsTab(),
    );
  });

  testWidgets('progetti', skip: skip, (tester) async {
    final client = pngClient();
    await drawPhone(
      tester,
      name: 'progetti',
      client: client,
      tab: 1,
      height: 1100,
      child: PhoneProjectsTab(onOpenVoice: () {}),
    );
  });

  testWidgets('progetti-chat', skip: skip, (tester) async {
    final client = pngClient();
    await drawPhone(
      tester,
      name: 'progetti-chat',
      client: client,
      tab: 1,
      child: PhoneProjectsTab(onOpenVoice: () {}),
      prepare: (tester) async {
        await tester.tap(find.text('rete7').first);
      },
    );
  });

  // «Nuovo progetto»: la galleria, le parole, il lucchetto, le domande,
  // l'attesa e la fine.
  ValueKey<String> np(String id) => ValueKey('phone.newProject.$id');

  Future<void> newProject(
    WidgetTester tester,
    String name, {
    bool canRun = false,
    double height = 844,
    Map<String, Object?>? creation,
    Future<void> Function(WidgetTester)? prepare,
  }) async {
    final client = pngClient();
    client.handlers['project.recipes'] = (_) async =>
        phoneProjectRecipesJson(canRun: canRun);
    client.handlers['project.create'] = (_) async => {'creation': '1'};
    client.handlers['project.creation'] = (_) async =>
        creation ??
        {'phase': 'done', 'path': '/work/pane', 'name': 'pane-in-casa'};
    await drawPhone(
      tester,
      name: name,
      client: client,
      tab: 1,
      height: height,
      child: const PhoneNewProjectScreen(),
      prepare: (tester) async {
        final container = ProviderScope.containerOf(
          tester.element(find.byType(PhoneNewProjectScreen)),
        );
        await container.read(phoneLinkProvider.notifier).refresh();
        await tester.pump();
        await prepare?.call(tester);
      },
    );
    // Chi segue una creazione che non finisce lascia un timer.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  Future<void> idea(WidgetTester tester, String words) async {
    await tester.enterText(find.byKey(np('words')), words);
    await tester.pump();
    await tester.tap(find.byKey(np('go')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('nuovo-galleria', skip: skip, (tester) async {
    await newProject(tester, 'nuovo-galleria');
  });

  testWidgets('nuovo-galleria-tutta', skip: skip, (tester) async {
    await newProject(tester, 'nuovo-galleria-tutta', height: 1500);
  });

  testWidgets('nuovo-parole', skip: skip, (tester) async {
    await newProject(
      tester,
      'nuovo-parole',
      prepare: (tester) async {
        await tester.enterText(
          find.byKey(np('words')),
          'un video per il forno',
        );
      },
    );
  });

  testWidgets('nuovo-lucchetto', skip: skip, (tester) async {
    await newProject(
      tester,
      'nuovo-lucchetto',
      prepare: (tester) => idea(tester, 'un bot telegram per le bollette'),
    );
  });

  testWidgets('nuovo-idea', skip: skip, (tester) async {
    await newProject(
      tester,
      'nuovo-idea',
      prepare: (tester) => idea(tester, 'un reel su come faccio il pane'),
    );
  });

  testWidgets('nuovo-idea-tutta', skip: skip, (tester) async {
    await newProject(
      tester,
      'nuovo-idea-tutta',
      canRun: true,
      height: 1250,
      prepare: (tester) => idea(tester, 'un bot telegram per le bollette'),
    );
  });

  testWidgets('nuovo-attesa', skip: skip, (tester) async {
    await newProject(
      tester,
      'nuovo-attesa',
      canRun: true,
      creation: {
        'phase': 'running',
        'done': 3,
        'total': 6,
        'step': 'Scarico le dipendenze',
      },
      prepare: (tester) async {
        await idea(tester, 'un bot telegram per le bollette');
        await tester.tap(find.byKey(np('create')));
      },
    );
  });

  testWidgets('nuovo-pronto', skip: skip, (tester) async {
    await newProject(
      tester,
      'nuovo-pronto',
      prepare: (tester) async {
        await idea(tester, 'un reel su come faccio il pane');
        await tester.tap(find.byKey(np('create')));
      },
    );
  });
}
