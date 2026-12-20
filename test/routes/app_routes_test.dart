import 'dart:async';

import 'package:brainiac_plus/core/navigation/automation_navigation_service.dart';
import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_action_executor.dart';
import 'package:brainiac_plus/features/automation/services/automation_create_args.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every route referenced by chat actions is registered', () {
    final routes = AppRoutes.getRoutes();

    // Derivato dalla tabella vera dell'esecutore, non da una lista
    // scritta a mano: quando una schermata viene messa da parte (o
    // riaccesa) in core/config/feature_flags.dart, questo test continua a
    // dire la verità invece di rompersi o, peggio, di passare a vuoto.
    for (final route in AgentActionExecutor.navigableRoutes) {
      expect(routes.containsKey(route), isTrue, reason: route);
    }
  });

  test('le app creative hanno una rotta registrata: la sidebar, il chip '
      'della chat e lo spool ci arrivano per nome', () {
    expect(AppRoutes.craftApps, '/craft-apps');
    expect(AppRoutes.getRoutes().containsKey(AppRoutes.craftApps), isTrue);
  });

  test('Workspace V.3D ha una rotta registrata finché il flag è acceso: '
      'la riga del menu ci arriva per nome', () {
    expect(AppRoutes.workspace3d, '/workspace-3d');
    expect(
      AppRoutes.getRoutes().containsKey(AppRoutes.workspace3d),
      kWorkspace3dEnabled,
    );
  });

  test('le azioni verso schermate messe da parte non sono navigabili — '
      'un chip suggerito non deve poter mandare il Navigator contro una '
      'rotta inesistente', () {
    final routes = AppRoutes.getRoutes();
    expect(
      AgentActionExecutor.navigableRoutes.contains(AppRoutes.terminal),
      routes.containsKey(AppRoutes.terminal),
    );
    expect(
      AgentActionExecutor.navigableRoutes.contains(AppRoutes.fileManager),
      routes.containsKey(AppRoutes.fileManager),
    );
    expect(
      AgentActionExecutor.navigableRoutes.contains(AppRoutes.automation),
      routes.containsKey(AppRoutes.automation),
    );
  });

  // Ogni sottorotta delle impostazioni porta alla sua scheda: le nuove
  // (una per scheda) e quelle di prima, che i chip della chat e le azioni
  // dell'agente mandano ancora. Prima `/settings/automation` e
  // `/settings/api-keys` finivano nella pagina «Non ancora».
  group('le sottorotte delle impostazioni atterrano sulla scheda giusta', () {
    const expected = {
      '/settings/ai': SettingsTab.engine,
      '/settings/api-keys': SettingsTab.engine,
      '/settings/agent': SettingsTab.agent,
      '/settings/automation': SettingsTab.agent,
      '/settings/tools': SettingsTab.tools,
      '/settings/voice': SettingsTab.voice,
      '/settings/devices': SettingsTab.devices,
      '/settings/system': SettingsTab.system,
      '/settings/appearance': SettingsTab.system,
    };

    test('i nomi delle costanti sono quelli delle rotte', () {
      expect(AppRoutes.settingsAI, '/settings/ai');
      expect(AppRoutes.settingsApiKeys, '/settings/api-keys');
      expect(AppRoutes.settingsAgent, '/settings/agent');
      expect(AppRoutes.settingsAutomation, '/settings/automation');
      expect(AppRoutes.settingsTools, '/settings/tools');
      expect(AppRoutes.settingsVoice, '/settings/voice');
      expect(AppRoutes.settingsDevices, '/settings/devices');
      expect(AppRoutes.settingsSystem, '/settings/system');
      expect(AppRoutes.settingsAppearance, '/settings/appearance');
      expect(AppRoutes.settingsSubRoutes, expected);
    });

    test('con una shell: la scheda delle impostazioni, sulla sottoscheda '
        'giusta', () {
      for (final MapEntry(key: route, value: tab) in expected.entries) {
        final shellTab = AppRoutes.shellTabFor(route, null);
        expect(shellTab?.tab, NavigationService.tabSettings, reason: route);
        expect(shellTab?.settingsTab, tab, reason: route);
      }
    });

    testWidgets('senza una shell: la rotta costruisce la plancia sulla '
        'scheda delle impostazioni e sulla sottoscheda giusta', (t) async {
      late BuildContext context;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      final routes = AppRoutes.getRoutes();
      for (final MapEntry(key: route, value: tab) in expected.entries) {
        expect(routes.containsKey(route), isTrue, reason: route);
        final page = routes[route]!(context);
        expect(page, isA<DashboardScreen>(), reason: route);
        final dashboard = page as DashboardScreen;
        expect(
          dashboard.initialTabIndex,
          NavigationService.tabSettings,
          reason: route,
        );
        expect(dashboard.initialSettingsTabIndex, tab, reason: route);
      }
    });

    // `/settings` senza un indice apre la prima scheda, il motore; con un
    // indice, quella scheda.
    test('/settings senza indice è il motore, con un indice quella scheda', () {
      expect(
        AppRoutes.shellTabFor(AppRoutes.settings, null)?.settingsTab,
        SettingsTab.engine,
      );
      for (var tab = 0; tab < SettingsTab.count; tab++) {
        expect(
          AppRoutes.shellTabFor(AppRoutes.settings, tab)?.settingsTab,
          tab,
        );
      }
    });

    testWidgets('con una shell, una sottorotta cambia scheda invece di '
        'spingere una seconda plancia', (tester) async {
      final calls = <String>[];
      final shell = ShellHandle(
        selectTab: (tab, {settingsTab}) => calls.add('tab:$tab/$settingsTab'),
        goHome: () => calls.add('home'),
        route: () => null,
      );
      NavigationService().attachShell(shell);
      addTearDown(() => NavigationService().detachShell(shell));

      final pushed = <String?>[];
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            navigatorKey: navKey,
            home: const Text('shell'),
            onGenerateRoute: (s) {
              pushed.add(s.name);
              return MaterialPageRoute<void>(builder: (_) => const Text('x'));
            },
          ),
        ),
      );

      for (final route in [
        AppRoutes.settingsDevices,
        AppRoutes.settingsAutomation,
      ]) {
        await AppRoutes.navigateTo<void>(navKey.currentContext!, route);
        await tester.pumpAndSettle();
      }

      expect(pushed, isEmpty);
      expect(calls, [
        'tab:${NavigationService.tabSettings}/${SettingsTab.devices}',
        'tab:${NavigationService.tabSettings}/${SettingsTab.agent}',
      ]);
    });
  });

  group('le rotte delle automazioni diventano intenzioni', () {
    test('/automation con un intero è il vecchio indice di sotto-scheda', () {
      expect(
        AppRoutes.automationIntentFor(AppRoutes.automation, null),
        AutomationIntent.list,
      );
      expect(
        AppRoutes.automationIntentFor(AppRoutes.automation, 1),
        AutomationIntent.models,
      );
      expect(
        AppRoutes.automationIntentFor(AppRoutes.automation, 2),
        const AutomationIntent.create(),
      );
      expect(
        AppRoutes.automationIntentFor(AppRoutes.automation, 'a1'),
        AutomationIntent.list,
      );
    });

    test('/automation/create porta istruzione, nome e quando nell\'editor, '
        'e scarta quello che non regge', () {
      final intent = AppRoutes.automationIntentFor(AppRoutes.automationCreate, {
        'prompt': 'Controlla i test',
        'name': 'Test rossi',
        'cron': '0 9 * * *',
      });
      expect(intent?.view, AutomationView.create);
      expect(
        intent?.prefill,
        const AutomationCreateArgs(
          instruction: 'Controlla i test',
          name: 'Test rossi',
          cron: '0 9 * * *',
        ),
      );

      final junk = AppRoutes.automationIntentFor(AppRoutes.automationCreate, {
        'cron': 'quando mi va',
        'prompt': 42,
      });
      expect(junk, const AutomationIntent.create());
      expect(
        AppRoutes.automationIntentFor(AppRoutes.automationCreate, 'x'),
        const AutomationIntent.create(),
      );
    });

    test('le altre rotte non sono delle automazioni', () {
      expect(AppRoutes.automationIntentFor(AppRoutes.settings, 2), isNull);
      expect(AppRoutes.automationIntentFor(AppRoutes.dashboard, null), isNull);
    });

    test('sono una scheda della shell', () {
      for (final route in [AppRoutes.automation, AppRoutes.automationCreate]) {
        expect(
          AppRoutes.shellTabFor(route, null)?.tab,
          NavigationService.tabAutomation,
          reason: route,
        );
      }
    });

    testWidgets('con una shell, un chip della chat cambia scheda invece di '
        'spingere una seconda DashboardScreen, e porta l\'editor '
        'precompilato', (tester) async {
      final calls = <String>[];
      final shell = ShellHandle(
        selectTab: (tab, {settingsTab}) => calls.add('tab:$tab'),
        goHome: () => calls.add('home'),
        route: () => null,
      );
      NavigationService().attachShell(shell);
      addTearDown(() => NavigationService().detachShell(shell));
      // La pagina aperta, come la shell la mostra dopo il cambio di scheda.
      final received = <AutomationIntent>[];
      void page(AutomationIntent intent) => received.add(intent);
      AutomationNavigationService().attach(page);
      addTearDown(() => AutomationNavigationService().detach(page));

      final pushed = <String?>[];
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            navigatorKey: navKey,
            home: const Text('shell'),
            onGenerateRoute: (s) {
              pushed.add(s.name);
              return MaterialPageRoute<void>(builder: (_) => const Text('x'));
            },
          ),
        ),
      );

      await AppRoutes.navigateTo<void>(
        navKey.currentContext!,
        AppRoutes.automationCreate,
        arguments: const {'prompt': 'Guarda il disco', 'cron': '0 20 * * *'},
        // L'area accesa per costruzione: niente dipende dal flag.
        tabEnabled: (_) => true,
      );
      await tester.pumpAndSettle();

      expect(pushed, isEmpty);
      expect(calls, ['tab:${NavigationService.tabAutomation}']);
      expect(received.single.view, AutomationView.create);
      expect(received.single.prefill.instruction, 'Guarda il disco');
      expect(received.single.prefill.cron, '0 20 * * *');
    });

    testWidgets('con l\'area messa da parte non si cambia scheda: la rotta va '
        'al Navigator, che la dice non trovata invece di mostrare la '
        'plancia in silenzio', (tester) async {
      final calls = <String>[];
      final shell = ShellHandle(
        selectTab: (tab, {settingsTab}) => calls.add('tab:$tab'),
        goHome: () => calls.add('home'),
        route: () => null,
      );
      NavigationService().attachShell(shell);
      addTearDown(() => NavigationService().detachShell(shell));
      final received = <AutomationIntent>[];
      void page(AutomationIntent intent) => received.add(intent);
      AutomationNavigationService().attach(page);
      addTearDown(() => AutomationNavigationService().detach(page));

      final pushed = <String?>[];
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            navigatorKey: navKey,
            home: const Text('shell'),
            onGenerateRoute: (s) {
              pushed.add(s.name);
              return MaterialPageRoute<void>(builder: (_) => const Text('x'));
            },
          ),
        ),
      );

      for (final route in [AppRoutes.automation, AppRoutes.automationCreate]) {
        // With the tab set aside the route is pushed, and a pushed route
        // answers when it is popped: these two stay.
        unawaited(
          AppRoutes.navigateTo<void>(
            navKey.currentContext!,
            route,
            tabEnabled: (tab) => tab != NavigationService.tabAutomation,
          ),
        );
        await tester.pumpAndSettle();
      }

      expect(calls, isEmpty);
      expect(received, isEmpty);
      expect(pushed, [AppRoutes.automation, AppRoutes.automationCreate]);
    });
  });
}
