import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/sidebar_destinations.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';
import '../../support/find_model_logo.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required String preset,
    ({bool primary, bool? fallback})? probe,
    String? model,
    // Gli installati di Ollama: vuoto non prova niente, come nella striscia
    // delle impostazioni. Nessuna lettura vera verso 127.0.0.1:11434.
    List<String> installed = const [],
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(
              ExtendedAppSettings(
                aiBackendPreset: preset,
                ollamaModelName: model,
              ),
            ),
          ),
          backendStatusProvider.overrideWith(
            (ref) async => probe ?? (primary: true, fallback: null),
          ),
          ollamaAvailableModelsProvider.overrideWith(
            (ref, url) async => [
              for (final name in installed)
                OllamaModel(name: name, modifiedAt: DateTime(2026, 10, 1)),
            ],
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: SidebarDestinations())),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Il nome è quello del motore scelto, non di chi risponde: col failover
  // il pallino accanto dice se risponde lui o la sua riserva.
  testWidgets('la sidebar nomina il motore scelto', (tester) async {
    // Qwen spento, risponde Ollama come riserva: il nome resta Qwen.
    await pump(
      tester,
      preset: 'llamacpp',
      probe: (primary: false, fallback: true),
    );

    expect(
      find.text(LocalAiPresets.labelForUrl(LocalAiPresets.llamacppBaseUrl)),
      findsOneWidget,
    );
    expect(
      find.text(LocalAiPresets.labelForUrl(LocalAiPresets.ollamaBaseUrl)),
      findsNothing,
    );
  });

  // Una porta per ogni scheda delle impostazioni: prima erano tre (il
  // motore, Voce, «Impostazioni» che apriva Generali) e il resto stava
  // sepolto in fondo a una scheda.
  testWidgets('porta a ogni scheda delle impostazioni: il motore, Agente, '
      'Strumenti, Voce, Telefoni, Sistema', (tester) async {
    await pump(tester, preset: 'ds4');

    expect(
      find.text(LocalAiPresets.labelForUrl(LocalAiPresets.ds4BaseUrl)),
      findsOneWidget,
    );
    for (final label in [
      'Agente',
      'Strumenti',
      'Voce',
      'Telefoni',
      'Sistema',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // «Impostazioni» apriva Generali, che oggi è Sistema.
    expect(find.text('Impostazioni'), findsNothing);
  });

  // Il motore prima, poi le altre nell'ordine della striscia delle
  // schede: chi legge con la tastiera o lo schermo le incontra così.
  testWidgets('nell\'ordine delle schede', (tester) async {
    await pump(tester, preset: 'ollama');

    final engine = tester.getRect(find.text('Ollama'));
    final others = [
      for (final label in [
        'Agente',
        'Strumenti',
        'Voce',
        'Telefoni',
        'Sistema',
      ])
        tester.getRect(find.text(label)),
    ];
    expect(others.first.top, greaterThan(engine.top));
    for (var i = 1; i < others.length; i++) {
      expect(others[i].center.dx, greaterThan(others[i - 1].center.dx));
    }
  });

  // Ogni porta ha un nome scritto, e chi legge lo schermo sente un
  // pulsante con quel nome.
  testWidgets('ogni scheda è un pulsante col suo nome', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, preset: 'ollama');

    for (final label in [
      'Agente',
      'Strumenti',
      'Voce',
      'Telefoni',
      'Sistema',
    ]) {
      expect(
        tester.getSemantics(find.text(label)),
        isSemantics(label: label, isButton: true, hasTapAction: true),
        reason: label,
      );
    }
    semantics.dispose();
  });

  testWidgets('niente riga «Connettori MCP»: portava esattamente dove '
      'porta la riga del backend sopra di lei, e prometteva una sezione '
      'su sette senza poterci atterrare', (tester) async {
    await pump(tester, preset: 'ds4');

    expect(find.text('Connettori MCP'), findsNothing);
  });

  testWidgets('niente voci finte: nessun «account» e nessuna «lingua», '
      'perché l\'app non è localizzata e non ha account', (tester) async {
    await pump(tester, preset: 'ollama');

    expect(find.textContaining('Account'), findsNothing);
    expect(find.textContaining('Lingua'), findsNothing);
  });

  testWidgets('backend muto: il pallino lo dice accanto al nome', (
    tester,
  ) async {
    await pump(
      tester,
      preset: 'llamacpp',
      probe: (primary: false, fallback: false),
    );

    expect(findTooltip('non risponde'), findsOneWidget);
    // Rosso, come nella striscia delle impostazioni: era corallo, il
    // colore di «acceso».
    expect(dotColor(tester), HudTheme.danger);
  });

  // Il pallino della sidebar aveva una regola sua: verde «risponde» col
  // modello scelto che Ollama non ha, mentre la scheda AI, a un clic, lo
  // segnava in ambra. Ogni risposta fallisce lo stesso.
  testWidgets('il modello scelto che Ollama non ha: ambra, «modello '
      'mancante»', (tester) async {
    await pump(
      tester,
      preset: 'ollama',
      model: 'qwen3:32b',
      installed: const ['mistral:7b'],
    );

    expect(findTooltip('modello mancante'), findsOneWidget);
    expect(findTooltip('risponde'), findsNothing);
    expect(dotColor(tester), HudTheme.amber);
  });

  testWidgets('il modello c\'è: verde, «risponde»', (tester) async {
    await pump(
      tester,
      preset: 'ollama',
      model: 'qwen3:32b',
      installed: const ['qwen3:32b'],
    );

    expect(findTooltip('risponde'), findsOneWidget);
    expect(dotColor(tester), HudTheme.ok);
  });

  // Le destinazioni tolgono di colpo ogni pagina aperta: prima chiedono a
  // quelle che hanno qualcosa da perdere.
  group('le pagine che hanno qualcosa da perdere sono interpellate', () {
    late List<String> shellCalls;
    late ShellHandle shell;
    setUp(() {
      shellCalls = [];
      shell = ShellHandle(
        selectTab: (t, {settingsTab}) => shellCalls.add('tab:$t/$settingsTab'),
        goHome: () => shellCalls.add('home'),
        route: () => null,
      );
      NavigationService().attachShell(shell);
    });
    tearDown(() => NavigationService().detachShell(shell));

    testWidgets('una pagina che dice di restare tiene la sidebar dov\'è; '
        'una che lascia andare, la lascia andare', (tester) async {
      await pump(tester, preset: 'ollama');
      final guards = ProviderScope.containerOf(
        tester.element(find.byType(SidebarDestinations)),
      ).read(leaveGuardsProvider);
      var allow = false;
      var asked = 0;
      final remove = guards.register(() async {
        asked++;
        return allow;
      });
      addTearDown(remove);

      await tester.tap(find.text('Voce'));
      await tester.pump();
      expect(asked, 1);
      expect(shellCalls, isEmpty);
      expect(find.byType(SidebarDestinations), findsOneWidget);

      allow = true;
      await tester.tap(find.text('Voce'));
      await tester.pump();
      expect(asked, 2);
      expect(shellCalls, [
        'tab:${NavigationService.tabSettings}/${SettingsTab.voice}',
      ]);
    });

    testWidgets('nessuna pagina registrata: si va subito', (tester) async {
      await pump(tester, preset: 'ollama');
      await tester.tap(find.text('Sistema'));
      await tester.pump();
      expect(shellCalls, [
        'tab:${NavigationService.tabSettings}/${SettingsTab.system}',
      ]);
    });

    // Ogni porta apre la sua scheda, non un'altra: gli indici sono quelli
    // di SettingsTab.
    testWidgets('ogni porta apre la sua scheda', (tester) async {
      await pump(tester, preset: 'ollama');

      for (final (label, tab) in [
        ('Ollama', SettingsTab.engine),
        ('Agente', SettingsTab.agent),
        ('Strumenti', SettingsTab.tools),
        ('Voce', SettingsTab.voice),
        ('Telefoni', SettingsTab.devices),
        ('Sistema', SettingsTab.system),
      ]) {
        shellCalls.clear();
        await tester.tap(find.text(label));
        await tester.pump();
        expect(shellCalls, [
          'tab:${NavigationService.tabSettings}/$tab',
        ], reason: label);
      }
    });
  });

  group('LeaveGuards', () {
    test('asks the page on top first and stops at the first no; a removed '
        'guard is not asked', () async {
      final guards = LeaveGuards();
      final asked = <String>[];
      final removeA = guards.register(() async {
        asked.add('a');
        return true;
      });
      final removeB = guards.register(() async {
        asked.add('b');
        return false;
      });
      expect(await guards.mayLeave(), isFalse);
      expect(asked, ['b'], reason: 'the one below is not asked after a no');

      asked.clear();
      removeB();
      expect(await guards.mayLeave(), isTrue);
      expect(asked, ['a']);

      asked.clear();
      removeA();
      expect(await guards.mayLeave(), isTrue);
      expect(asked, isEmpty);
    });
  });
  testWidgets('la riga del motore porta il logo del modello al posto del '
      'fulmine', (tester) async {
    await pump(tester, preset: 'ds4');
    expect(findModelLogo(ModelMaker.deepseek, size: 16), findsOneWidget);
    expect(find.byIcon(Icons.bolt_outlined), findsNothing);
  });

  testWidgets('un modello senza autore noto tiene il fulmine', (tester) async {
    await pump(tester, preset: 'ollama', model: 'foo-bar');
    expect(find.byIcon(Icons.bolt_outlined), findsOneWidget);
  });
}

/// Il colore del pallino accanto al nome del motore.
Color? dotColor(WidgetTester tester) {
  final dot = tester.widget<Container>(
    find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration! as BoxDecoration).shape == BoxShape.circle,
    ),
  );
  return (dot.decoration! as BoxDecoration).color;
}
