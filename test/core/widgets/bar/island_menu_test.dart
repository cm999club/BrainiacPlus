import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/bar/island_bar.dart';
import 'package:brainiac_plus/core/widgets/bar/island_menu.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/bar_bench.dart';
import '../../../support/find_model_logo.dart';
import '../../../support/find_tooltip.dart';

/// The open Isola: every section the app had behind the hamburger, with the
/// same names, and the page's own commands above them.
void main() {
  late ShellHandle shell;
  final shellCalls = <String>[];
  final pushed = <String?>[];

  setUp(() {
    shellCalls.clear();
    pushed.clear();
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) => shellCalls.add('tab:$t/$settingsTab'),
      goHome: () => shellCalls.add('home'),
      route: () => null,
    );
    NavigationService().attachShell(shell);
  });
  tearDown(() => NavigationService().detachShell(shell));

  Future<void> pump(
    WidgetTester tester, {
    IslandBar bar = const IslandBar(title: 'Plancia'),
    List<Override>? overrides,
    Size window = const Size(1440, 900),
    double textScale = 1,
    double? alone,
    bool automation = true,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides ?? barOverrides(),
        child: MaterialApp(
          builder: (context, child) => MediaQuery.withClampedTextScaling(
            minScaleFactor: textScale,
            maxScaleFactor: textScale,
            child: child!,
          ),
          onGenerateRoute: (settings) {
            pushed.add(settings.name);
            return MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => Scaffold(body: Text('page ${settings.name}')),
            );
          },
          home: Scaffold(
            body: alone == null
                ? Builder(
                    builder: (context) => TextButton(
                      onPressed: () =>
                          showIslandMenu(context, bar: ValueNotifier(bar)),
                      child: const Text('open'),
                    ),
                  )
                : Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: alone,
                      child: IslandMenu(
                        bar: bar,
                        tabEnabled: (tab) =>
                            automation ||
                            tab != NavigationService.tabAutomation,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (alone == null) {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(IslandMenu), findsOneWidget);
    }
  }

  testWidgets('every section of the app, by name', (tester) async {
    await pump(tester);

    for (final label in [
      'Automazioni',
      'Workspace V.3D',
      'Grafo della conoscenza',
      'Storico esecuzioni',
      'Pacchetti',
      'Connessioni',
      'Motore',
      'Agente',
      'Strumenti',
      'Voce',
      'Telefoni',
      'Sistema',
      'Personalizza plancia',
      'Cartelle dei progetti',
      'Scorciatoie da tastiera',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // In the Binario already.
    expect(find.text('Agenti'), findsNothing);
    expect(find.text('Processore'), findsNothing);
  });

  testWidgets('a place: the page opens and the Isola is gone from the way '
      'back', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Pacchetti'));
    await tester.pumpAndSettle();

    expect(pushed, [AppRoutes.packages]);
    expect(find.byType(IslandMenu), findsNothing);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.byType(IslandMenu), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('«Workspace V.3D» says what is in it', (tester) async {
    await pump(tester);
    expect(
      findTooltip('La stanza 3D e l\'ufficio degli agenti'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('workspace3d.sidebar.row')));
    await tester.pumpAndSettle();
    expect(pushed, [AppRoutes.workspace3d]);
  });

  testWidgets('a function closes the Isola and what it opens stays', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Cartelle dei progetti'));
    await tester.pumpAndSettle();

    expect(find.byType(IslandMenu), findsNothing);
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('Esc closes it, and so does the arrow in the Isola', (
    tester,
  ) async {
    await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(IslandMenu), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(AppIcons.chevronUp));
    await tester.pumpAndSettle();
    expect(find.byType(IslandMenu), findsNothing);
  });

  testWidgets('the commands of the page come first, and one closes the Isola '
      'before it runs', (tester) async {
    var run = 0;
    await pump(
      tester,
      bar: IslandBar(
        title: 'Sito del panificio',
        commands: [
          IslandCommand(
            icon: AppIcons.play,
            label: 'Avvia',
            onTap: () => run++,
            primary: true,
          ),
        ],
      ),
    );
    expect(
      tester.getTopLeft(find.text('Avvia')).dy,
      lessThan(tester.getTopLeft(find.text('Pacchetti')).dy),
    );
    await tester.tap(find.text('Avvia'));
    await tester.pumpAndSettle();
    expect(run, 1);
    expect(find.byType(IslandMenu), findsNothing);
  });

  group('search', () {
    testWidgets('finds by any word, the machine\'s pages too, and Enter opens '
        'the first', (tester) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'proce');
      await tester.pumpAndSettle();
      expect(find.text('Processore'), findsOneWidget);
      expect(find.text('Pacchetti'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(pushed, [AppRoutes.cpuDetail]);
    });

    testWidgets('says when it finds nothing', (tester) async {
      await pump(tester);
      await tester.enterText(find.byType(TextField), 'zzzz');
      await tester.pumpAndSettle();
      expect(find.byType(IslandMenu), findsOneWidget);
      expect(find.text('Pacchetti'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(pushed, isEmpty);
    });
  });

  testWidgets('it stays in the window at the smallest size, larger letters '
      'too', (tester) async {
    for (final scale in [1.0, 1.15, 1.3]) {
      await pump(tester, window: const Size(800, 600), textScale: scale);
      final menu = tester.getRect(find.byType(IslandMenu));
      expect(menu.bottom, lessThanOrEqualTo(600 - 12), reason: '$scale');
      expect(menu.left, greaterThanOrEqualTo(12), reason: '$scale');
      expect(tester.takeException(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

  group('settings', () {
    testWidgets('each door opens its own tab', (tester) async {
      for (final (label, tab) in [
        ('Motore', SettingsTab.engine),
        ('Agente', SettingsTab.agent),
        ('Strumenti', SettingsTab.tools),
        ('Voce', SettingsTab.voice),
        ('Telefoni', SettingsTab.devices),
        ('Sistema', SettingsTab.system),
      ]) {
        shellCalls.clear();
        await pump(tester);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(shellCalls, [
          'tab:${NavigationService.tabSettings}/$tab',
        ], reason: label);
        expect(find.byType(IslandMenu), findsNothing, reason: label);
      }
    });

    testWidgets('a page that wants to stay keeps everything as it was', (
      tester,
    ) async {
      await pump(tester);
      final guards = ProviderScope.containerOf(
        tester.element(find.byType(IslandMenu)),
      ).read(leaveGuardsProvider);
      var allow = false;
      addTearDown(guards.register(() async => allow));

      await tester.tap(find.text('Voce'));
      await tester.pumpAndSettle();
      expect(shellCalls, isEmpty);
      expect(find.byType(IslandMenu), findsOneWidget);

      allow = true;
      await tester.tap(find.text('Voce'));
      await tester.pumpAndSettle();
      expect(shellCalls, [
        'tab:${NavigationService.tabSettings}/${SettingsTab.voice}',
      ]);
    });
  });

  group('the engine', () {
    Color? dot(WidgetTester tester, Pattern tooltip) =>
        (tester
                    .widget<Container>(
                      find.descendant(
                        of: findTooltip(tooltip),
                        matching: find.byType(Container),
                      ),
                    )
                    .decoration!
                as BoxDecoration)
            .color;

    testWidgets('silent: red, and it says so', (tester) async {
      await pump(
        tester,
        overrides: barOverrides(probe: (primary: false, fallback: false)),
      );
      expect(dot(tester, RegExp('non risponde')), HudTheme.danger);
    });

    testWidgets('the model chosen that Ollama has not: amber', (tester) async {
      await pump(
        tester,
        overrides: barOverrides(
          preset: 'ollama',
          model: 'qwen3:32b',
          installed: const ['mistral:7b'],
        ),
      );
      expect(dot(tester, 'Ollama: modello mancante'), HudTheme.amber);
    });

    testWidgets('the model is there: green, with its logo', (tester) async {
      await pump(
        tester,
        overrides: barOverrides(
          preset: 'ollama',
          model: 'qwen3:32b',
          installed: const ['qwen3:32b'],
        ),
      );
      expect(dot(tester, 'Ollama: risponde'), HudTheme.ok);
      expect(findModelLogo(ModelMaker.qwen, size: 15), findsOneWidget);
    });
  });

  group('Automazioni', () {
    final next = DateTime(2026, 11, 3, 8);
    Finder readout() => find.byKey(const ValueKey('auto.sidebar.readout'));

    testWidgets('how many are on and when the next one starts, and all of it '
        'out loud', (tester) async {
      await pump(
        tester,
        overrides: barOverrides(
          automations: AutomationsSummary(
            active: 2,
            nextRun: next,
            needsFix: 0,
          ),
        ),
      );
      expect(tester.widget<Text>(readout()).data, endsWith('08:00'));
      expect(find.byKey(const ValueKey('auto.sidebar.dot')), findsNothing);
      expect(
        find.bySemanticsLabel(
          RegExp(
            'Automazioni.*2 attive, prossima oggi alle 08:00',
            dotAll: true,
          ),
        ),
        findsOneWidget,
      );
      // The readout gives way, the name does not.
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('Automazioni'))
            .didExceedMaxLines,
        isFalse,
      );
    });

    testWidgets('something to fix: a red dot, always with the word', (
      tester,
    ) async {
      await pump(
        tester,
        overrides: barOverrides(
          automations: AutomationsSummary(
            active: 2,
            nextRun: next,
            needsFix: 1,
          ),
        ),
      );
      expect(tester.widget<Text>(readout()).data, startsWith('1 da sistemare'));
      final dot = tester.widget<Container>(
        find.byKey(const ValueKey('auto.sidebar.dot')),
      );
      expect((dot.decoration! as BoxDecoration).color, HudTheme.danger);
    });

    testWidgets('nothing to say: only the name; a tap opens the tab', (
      tester,
    ) async {
      await pump(tester);
      expect(readout(), findsNothing);
      await tester.tap(find.text('Automazioni'));
      await tester.pumpAndSettle();
      expect(shellCalls, ['tab:${NavigationService.tabAutomation}/null']);
    });

    testWidgets('switched off: no row, and nothing of theirs is read', (
      tester,
    ) async {
      await pump(
        tester,
        alone: 900,
        automation: false,
        overrides: [
          ...barOverrides(),
          automationsSummaryProvider.overrideWith(
            (ref) => throw StateError('read with the area off'),
          ),
        ],
      );
      expect(find.text('Automazioni'), findsNothing);
      expect(find.text('Grafo della conoscenza'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
