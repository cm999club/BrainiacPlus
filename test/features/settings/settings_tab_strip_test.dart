import 'dart:async';

import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/colors.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:brainiac_plus/features/settings/screens/modern_settings_screen.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le impostazioni seminate senza toccare il disco.
class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// L'esito dell'avvio automatico, fissato: niente file scritti dal test.
class _FixedAutostart extends LinuxAutostartController {
  _FixedAutostart(LinuxAutostartResult? initial)
    : super(LinuxDesktopIntegration(), isLinux: true) {
    state = initial;
  }
}

/// Il pallino con questa etichetta, letto dalla sua Semantics.
Finder _dot(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pump(
    WidgetTester t, {
    required bool aiUp,
    ExtendedAppSettings settings = const ExtendedAppSettings(),
    List<String> installed = const [],
    LinuxAutostartResult? autostart,
    ({bool primary, bool? fallback})? probe,
    double? width,
    bool? dark,
  }) async {
    if (width != null) {
      t.view.physicalSize = Size(width, 600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }
    final controller = TabController(
      length: SettingsTab.count,
      vsync: const TestVSync(),
    );
    addTearDown(controller.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _SeedSettings(settings),
          ),
          backendStatusProvider.overrideWith(
            (ref) async =>
                probe ?? (primary: aiUp, fallback: aiUp ? null : false),
          ),
          ollamaAvailableModelsProvider.overrideWith(
            (ref, url) async => [
              for (final name in installed)
                OllamaModel(name: name, modifiedAt: DateTime(2026, 10, 1)),
            ],
          ),
          // La voce resta «in verifica»: qui non interessa.
          voiceStatusProvider.overrideWith(
            (ref) => Completer<VoiceStatus>().future,
          ),
          linuxAutostartControllerProvider.overrideWith(
            (ref) => _FixedAutostart(autostart),
          ),
        ],
        // With [dark] the app's real themes, dark or light; without, the
        // default one of MaterialApp.
        child: MaterialApp(
          theme: dark == null ? null : AppTheme.lightTheme,
          darkTheme: dark == null ? null : AppTheme.darkTheme,
          themeMode: dark == null
              ? ThemeMode.system
              : (dark ? ThemeMode.dark : ThemeMode.light),
          home: Scaffold(body: SettingsTabStrip(controller: controller)),
        ),
      ),
    );
    await t.pump();
  }

  testWidgets('la scheda scelta è segnata, non riempita: era un blocco '
      'arancione pieno, l\'elemento più forte della pagina', (t) async {
    await pump(t, aiUp: true);

    final indicator =
        t.widget<TabBar>(find.byType(TabBar)).indicator! as BoxDecoration;
    expect(indicator.gradient, isNull);
    expect(indicator.color!.a, lessThanOrEqualTo(0.15));
    expect(indicator.border, isNotNull);
  });

  // Il corallo è la voce, «acceso»: un guasto è rosso, come nella Voce e
  // nel log di DS4. Prima il pallino «non risponde» era corallo, dentro la
  // cornice corallo della scheda scelta.
  testWidgets('«non risponde» è rosso, e sulla scheda scelta si vede '
      'ancora: la cornice è segnata, non piena', (t) async {
    await pump(t, aiUp: false);

    expect(_dot('non risponde'), findsOneWidget);
    final dot = t.widget<Container>(
      find.descendant(
        of: _dot('non risponde'),
        matching: find.byType(Container),
      ),
    );
    expect((dot.decoration! as BoxDecoration).color, HudTheme.danger);
    final indicator =
        t.widget<TabBar>(find.byType(TabBar)).indicator! as BoxDecoration;
    expect(indicator.gradient, isNull);
  });

  group('il pallino dell\'AI guarda anche il modello', () {
    testWidgets('Ollama risponde ma non ha il modello scelto: ogni '
        'risposta fallisce, e il pallino diceva «attivo»', (t) async {
      await pump(
        t,
        aiUp: true,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'bartowski/x:Q4',
        ),
        installed: ['qwen3:32b'],
      );
      await t.pump();

      expect(_dot('modello mancante'), findsOneWidget);
      expect(_dot('attivo'), findsNothing);
    });

    testWidgets('il modello scelto è installato: «attivo»', (t) async {
      await pump(
        t,
        aiUp: true,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'qwen3:32b',
        ),
        installed: ['qwen3:32b'],
      );
      await t.pump();

      expect(_dot('attivo'), findsOneWidget);
      expect(_dot('modello mancante'), findsNothing);
    });

    testWidgets('elenco dei modelli vuoto: non prova niente, «attivo»', (
      t,
    ) async {
      await pump(
        t,
        aiUp: true,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'bartowski/x:Q4',
        ),
      );
      await t.pump();

      expect(_dot('attivo'), findsOneWidget);
      expect(_dot('modello mancante'), findsNothing);
    });

    // Qwen e DS4 caricano il modello che dice il loro server: non c'è
    // niente da scegliere tra gli installati, e un elenco che non combacia
    // col nome del preset non è un modello mancante. Come l'avviso nella
    // testata del motore, il controllo vale solo per Ollama.
    testWidgets('Qwen, elenco che non nomina il suo modello: «attivo»', (
      t,
    ) async {
      await pump(
        t,
        aiUp: true,
        settings: const ExtendedAppSettings(aiBackendPreset: 'llamacpp'),
        installed: ['Qwen3.8-27B-Q4_K_M.gguf'],
      );
      await t.pump();

      expect(_dot('attivo'), findsOneWidget);
      expect(_dot('modello mancante'), findsNothing);
    });

    // DS4 spento, Ollama su ma senza il modello di riserva salvato: la
    // testata del motore diceva che il modello di riserva mancava, e il
    // pallino diceva «attivo».
    testWidgets('DS4 spento e Ollama senza il modello di riserva: lo dice', (
      t,
    ) async {
      await pump(
        t,
        aiUp: false,
        probe: (primary: false, fallback: true),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ollamaModelName: 'missing:1b',
        ),
        installed: ['qwen3:32b'],
      );
      await t.pump();

      expect(_dot('modello di riserva mancante'), findsOneWidget);
      expect(_dot('attivo'), findsNothing);
    });

    testWidgets('DS4 spento e Ollama col modello di riserva: «attivo»', (
      t,
    ) async {
      await pump(
        t,
        aiUp: false,
        probe: (primary: false, fallback: true),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          ollamaModelName: 'qwen3:32b',
        ),
        installed: ['qwen3:32b'],
      );
      await t.pump();

      expect(_dot('attivo'), findsOneWidget);
      expect(_dot('modello di riserva mancante'), findsNothing);
    });
  });

  // Generali (oggi Sistema) non aveva pallino «perché non ha niente che
  // fallisca»: ma l'integrazione col desktop (avvio automatico e icona del
  // dock) può fallire, e lo diceva solo dentro la scheda. Il pallino compare
  // solo allora — un indicatore sempre verde sarebbe decorazione.
  group('il pallino di Sistema c\'è solo se l\'integrazione col desktop '
      'fallisce', () {
    Finder generaliDot(String label) => find.descendant(
      of: find.widgetWithText(Tab, 'Sistema'),
      matching: _dot(label),
    );

    // Il controller fallisce anche quando cade solo l'icona del dock, con
    // l'avvio automatico spento: «avvio automatico non riuscito» accusava
    // l'interruttore sbagliato.
    testWidgets('solo l\'icona del dock non riesce, con l\'avvio automatico '
        'spento: Sistema non incolpa l\'avvio automatico', (t) async {
      await pump(
        t,
        aiUp: true,
        autostart: const LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.failed,
          message:
              'Avvio automatico spento. Icona nel dock: Non riesco a '
              'scrivere ~/.local/share/applications: Permesso negato.',
        ),
      );

      expect(
        generaliDot('integrazione col desktop non riuscita'),
        findsOneWidget,
      );
      expect(generaliDot('avvio automatico non riuscito'), findsNothing);
      final dot = t.widget<Container>(
        find.descendant(
          of: generaliDot('integrazione col desktop non riuscita'),
          matching: find.byType(Container),
        ),
      );
      // Rosso, come la riga dentro Sistema che riassume: era ambra, e la
      // striscia diceva «da controllare» mentre la scheda diceva «guasto».
      expect((dot.decoration! as BoxDecoration).color, HudTheme.danger);
    });

    testWidgets('avvio automatico verificato: nessun pallino', (t) async {
      await pump(
        t,
        aiUp: true,
        autostart: const LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.enabledVerified,
          message: 'Avvio automatico attivo e verificato.',
        ),
      );

      expect(
        find.descendant(
          of: find.widgetWithText(Tab, 'Sistema'),
          matching: find.byType(Semantics),
        ),
        findsNothing,
      );
    });
  });

  // Sei schede, ognuna una domanda, nell'ordine di SettingsTab: erano tre
  // (AI, Voce, Generali), e chi cercava «browser», «MCP» o «telefono» non
  // sapeva dove guardare.
  testWidgets('sei schede, nell\'ordine di SettingsTab: Motore, Agente, '
      'Strumenti, Voce, Telefoni, Sistema', (t) async {
    await pump(t, aiUp: true, width: 1400);

    expect(find.byType(Tab), findsNWidgets(SettingsTab.count));
    const labels = {
      SettingsTab.engine: 'Motore',
      SettingsTab.agent: 'Agente',
      SettingsTab.tools: 'Strumenti',
      SettingsTab.voice: 'Voce',
      SettingsTab.devices: 'Telefoni',
      SettingsTab.system: 'Sistema',
    };
    final tabs = t.widgetList<Tab>(find.byType(Tab)).toList();
    for (final MapEntry(key: index, value: label) in labels.entries) {
      expect(
        find.descendant(
          of: find.byWidget(tabs[index]),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: 'scheda $index',
      );
    }
    expect(find.text('AI'), findsNothing);
    expect(find.text('Generali'), findsNothing);
  });

  // Il pallino dell'AI è passato a Motore, quello di Generali a Sistema;
  // le schede nuove non ne hanno: niente lì è uno stato che si rompe da
  // solo, e un pallino sempre spento sarebbe decorazione.
  testWidgets('i pallini: il motore su Motore, la voce su Voce, nessuno '
      'su Agente, Strumenti e Telefoni', (t) async {
    await pump(t, aiUp: true, width: 1400);
    await t.pump();

    Finder dotIn(String tab, String label) => find.descendant(
      of: find.widgetWithText(Tab, tab),
      matching: _dot(label),
    );
    expect(dotIn('Motore', 'attivo'), findsOneWidget);
    expect(dotIn('Voce', 'in verifica'), findsOneWidget);
    for (final tab in ['Agente', 'Strumenti', 'Telefoni', 'Sistema']) {
      expect(
        find.descendant(
          of: find.widgetWithText(Tab, tab),
          matching: find.byType(Semantics),
        ),
        findsNothing,
        reason: tab,
      );
    }
  });

  testWidgets('«non risponde» sta sulla scheda Motore', (t) async {
    await pump(t, aiUp: false, width: 1400);

    expect(
      find.descendant(
        of: find.widgetWithText(Tab, 'Motore'),
        matching: _dot('non risponde'),
      ),
      findsOneWidget,
    );
  });

  // Cinque etichette su sei sono sempre quelle delle schede non scelte. Nel
  // tema chiaro la striscia è lo stesso vetro al 55% sul gradiente
  // indaco-viola che la schermata dipinge, e il bianco al 55% delle
  // etichette stava a 3,8-4,1:1, sotto 4,5:1 per un testo di 13 px.
  // Misurato su tutti e due i capi del gradiente, col colore con cui
  // l'etichetta è disegnata e quello della striscia com'è scritto.
  for (final dark in [false, true]) {
    testWidgets('le etichette delle schede non scelte si leggono sulla '
        'striscia — tema ${dark ? 'scuro' : 'chiaro'}', (t) async {
      await pump(t, aiUp: true, width: 1400, dark: dark);

      final strip =
          t
                  .widget<Container>(
                    find
                        .ancestor(
                          of: find.byType(TabBar),
                          matching: find.byType(Container),
                        )
                        .first,
                  )
                  .decoration!
              as BoxDecoration;
      final ink = t
          .renderObject<RenderParagraph>(find.text('Agente'))
          .text
          .style!
          .color!;
      expect(
        ink,
        SettingsTabStrip.unselectedLabelColorOf(t.element(find.text('Agente'))),
      );
      for (final page
          in dark
              ? [AppColors.gradientDarkStart, AppColors.gradientDarkEnd]
              : [AppColors.gradientStart, AppColors.gradientEnd]) {
        final ground = Color.alphaBlend(strip.color!, page);
        final ratio = contrastRatio(Color.alphaBlend(ink, ground), ground);
        expect(
          ratio,
          greaterThanOrEqualTo(wcagAaRatio),
          reason: '$ink su $ground è ${ratio.toStringAsFixed(2)}:1',
        );
      }
      // Nel tema scuro resta il bianco al 55% di sempre, a 5,5:1.
      if (dark) expect(ink, Colors.white.withValues(alpha: 0.55));
    });
  }

  // Sei etichette su una finestra stretta si schiacciavano contro i loro
  // pallini: sotto 880 px la striscia scorre, e le schede partono da
  // sinistra con la loro larghezza. Sopra, si dividono la striscia.
  test('la soglia è 880 px', () {
    expect(SettingsTabStrip.scrollableBelow, 880);
  });

  for (final (width, scrolls) in [
    (480.0, true),
    (800.0, true),
    (879.0, true),
    (1100.0, false),
    (1400.0, false),
  ]) {
    testWidgets('a ${width.toInt()} px la striscia '
        '${scrolls ? 'scorre, da sinistra' : 'non scorre'}', (t) async {
      await pump(t, aiUp: true, width: width);

      final bar = t.widget<TabBar>(find.byType(TabBar));
      expect(bar.isScrollable, scrolls);
      expect(bar.tabAlignment, scrolls ? TabAlignment.start : isNull);
      expect(t.takeException(), isNull);
      if (scrolls) {
        // La prima scheda parte dal bordo sinistro della striscia, non
        // spostata né al centro: 24 di margine, il bordo di un pixel, 4 di
        // cornice e i 16 del rientro dell'etichetta.
        expect(
          t.getTopLeft(find.byType(Tab).first).dx,
          lessThanOrEqualTo(24 + 1 + 4 + 16),
        );
      }
    });
  }
}
