import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart' as pairing;
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/tailnet_status.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:brainiac_plus/features/settings/screens/modern_settings_screen.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/agent_tab.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/heretic/heretic_card.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/ai_services_tab.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/engine_deck.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/devices_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/system_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/tools_tab.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/voice_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/agent_models_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/autopilot_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/browser_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/decision_engine_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/hardware_diagnostics_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp_servers_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/observability_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/research_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_section_label.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_switch_row.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/engine_control_fakes.dart';
import 'images_fakes.dart';

/// Nessun processo vero dai controlli di DS4, Qwen e Rizzo.
class _NoProcess implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String e,
    List<String> a, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => const ProcessRunResult(exitCode: 0, stdout: '', stderr: '');
}

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed([ExtendedAppSettings seed = const ExtendedAppSettings()])
    : super(_NullStorage()) {
    state = seed;
  }
}

/// Nessun esito ancora: niente file scritti dal test.
class _NoAutostart extends LinuxAutostartController {
  _NoAutostart() : super(LinuxDesktopIntegration(), isLinux: true);
}

EdgeInsets _paddingOf(Widget scroll) =>
    (scroll is ListView
            ? scroll.padding
            : (scroll as SingleChildScrollView).padding)!
        as EdgeInsets;

/// The margin of a tab, without the empty part on the right that the list
/// covers so that the wheel works there too.
EdgeInsets _leftPage(Widget scroll) =>
    _paddingOf(scroll).copyWith(right: SettingsSpacing.page.right);

/// How wide the column of a tab is, its two margins included.
double _contentWidth(WidgetTester t, Finder list) =>
    t.getSize(list).width -
    _paddingOf(t.widget(list)).right +
    SettingsSpacing.page.right;

void main() {
  test('sei schede: Motore, Agente, Strumenti, Voce, Telefoni, Sistema', () {
    expect(SettingsTab.engine, 0);
    expect(SettingsTab.agent, 1);
    expect(SettingsTab.tools, 2);
    expect(SettingsTab.voice, 3);
    expect(SettingsTab.devices, 4);
    expect(SettingsTab.system, 5);
    expect(SettingsTab.count, 6);
  });

  // I nomi di prima restano per chi li usa ancora: «AI» è la scheda del
  // motore, «Generali» quella del sistema.
  test('gli alias di prima puntano alle schede di oggi', () {
    expect(SettingsTab.ai, SettingsTab.engine);
    expect(SettingsTab.general, SettingsTab.system);
  });

  test('sanitize tiene l\'indice dentro le schede che esistono davvero — '
      'anche un indice oltre le sei, o negativo', () {
    expect(SettingsTab.sanitize(-5), SettingsTab.engine);
    expect(SettingsTab.sanitize(0), SettingsTab.engine);
    for (var i = 0; i < SettingsTab.count; i++) {
      expect(SettingsTab.sanitize(i), i);
    }
    expect(SettingsTab.sanitize(5), SettingsTab.system);
    expect(SettingsTab.sanitize(6), SettingsTab.system);
    expect(SettingsTab.sanitize(99), SettingsTab.system);
  });

  /// La pagina com'è dipinta: il colore del pixel in un punto.
  Future<Color Function(Offset)> paintedPage(WidgetTester t) async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find
          .ancestor(
            of: find.byType(ModernSettingsScreen),
            matching: find.byType(RepaintBoundary),
          )
          .first,
    );
    late ByteData bytes;
    late int width;
    await t.runAsync(() async {
      final image = await boundary.toImage();
      width = image.width;
      bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      image.dispose();
    });
    return (p) {
      final i = (p.dy.floor() * width + p.dx.floor()) * 4;
      return Color.fromARGB(
        255,
        bytes.getUint8(i),
        bytes.getUint8(i + 1),
        bytes.getUint8(i + 2),
      );
    };
  }

  /// La schermata intera, sulla scheda [tab]. Ogni servizio è finto:
  /// niente processi, rete o file veri. Con [dark] i temi veri dell'app,
  /// scuro o chiaro; senza, quello di default di MaterialApp. [height]: alta
  /// abbastanza, la lista della scheda costruisce tutto.
  Future<void> pumpShell(
    WidgetTester t, {
    required double width,
    double height = 900,
    int tab = SettingsTab.system,
    ExtendedAppSettings settings = const ExtendedAppSettings(),
    Future<bool> Function()? ollamaProbe,
    Duration ollamaRefresh = const Duration(hours: 1),
    void Function()? onInstalledRead,
    bool? dark,
    // `ollama.service`: absent, a machine where Ollama is still to install.
    OllamaUnit? unit = OllamaUnit.missing,
  }) async {
    t.view.physicalSize = Size(width, height);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
          backendStatusProvider.overrideWith(
            (ref) => Completer<({bool primary, bool? fallback})>().future,
          ),
          backendLiveStatusProvider.overrideWith(
            (ref) async => BackendLiveStatus.online,
          ),
          ollamaProbeProvider.overrideWithValue(
            ollamaProbe ?? () async => false,
          ),
          ollamaReachableRefreshProvider.overrideWithValue(ollamaRefresh),
          ds4ControlServiceProvider.overrideWithValue(
            Ds4ControlService(
              runner: _NoProcess(),
              home: '/home/tester',
              isLinux: true,
              pathExists: (_) => false,
            ),
          ),
          localServerControlProvider.overrideWithValue(
            LocalServerControl(
              runner: _NoProcess(),
              home: '/home/tester',
              isLinux: true,
              pathExists: (_) => false,
            ),
          ),
          decisionEngineAvailableProvider.overrideWith((ref) async => false),
          // Né `nlm` (account Google dell'utente) né il SearXNG veri: la
          // sezione «Ricerca» li sonda appena nasce.
          notebookLmClientProvider.overrideWithValue(
            NotebookLmClient(
              run: (_, _) async => ProcessResult(1, 0, '[]', ''),
            ),
          ),
          searxngProbeProvider.overrideWithValue((_) async => false),
          hardwareInfoProvider.overrideWith(
            (ref) async => HardwareInfo(
              totalMemoryMB: 16384,
              cpuCores: 8,
              cpuModel: 'test-cpu',
              osName: 'linux',
              osVersion: 'test',
            ),
          ),
          recommendedModelsProvider.overrideWith((ref) async => const []),
          allRatedModelsProvider.overrideWith((ref) async => const []),
          ollamaAvailableModelsProvider.overrideWith((ref, url) async {
            onInstalledRead?.call();
            return const <OllamaModel>[];
          }),
          voiceStatusProvider.overrideWith(
            (ref) async => const VoiceStatus(
              input: VoiceTooling(
                recorder: '/usr/bin/pw-record',
                whisper: '/w/whisper-cli',
                model: '/w/ggml-small.bin',
              ),
              output: TtsTooling(
                piper: '/p/piper',
                voice: '/p/paola.onnx',
                player: '/usr/bin/pw-play',
              ),
              mic: MicDiagnosis(
                health: MicHealth.ok,
                sources: [
                  AudioSource(id: 'mic', label: 'Cuffie', isMonitor: false),
                ],
              ),
            ),
          ),
          voiceStatusRefreshProvider.overrideWithValue(const Duration(days: 1)),
          phoneClientProvider.overrideWith((ref) => Stream.value(null)),
          tailnetHealthProvider.overrideWith(
            (ref) async => const TailnetHealth(
              active: true,
              selfName: 'Nebula',
              onlinePeers: 1,
              totalPeers: 2,
            ),
          ),
          reachableAddressesProvider.overrideWith(
            (ref) async => const [
              pairing.ReachableAddress('192.168.0.103', pairing.ReachKind.lan),
            ],
          ),
          linuxAutostartControllerProvider.overrideWith(
            (ref) => _NoAutostart(),
          ),
          // L'osservabilità (scheda Sistema) sonda Prometheus, Grafana e
          // openlit: nessuna sonda in rete da un test.
          stackProberProvider.overrideWithValue((_) async => false),
          // La macchina su cui la scheda Motore giudica i modelli delle
          // immagini: niente sysfs, df o Ollama veri.
          ...imagesFakes(),
          // Il motore delle immagini: niente docker né ComfyUI; il suo
          // mazzo legge quello che gli si dà.
          ...imageFakes(deck: deckReads()),
          // L'unità e il servizio di Ollama, i processi dei motori: niente
          // systemctl, pkexec o /proc veri.
          ...engineMachineFakes(unit: unit),
        ],
        child: dark == null
            ? MaterialApp(home: ModernSettingsScreen(initialTabIndex: tab))
            : MaterialApp(
                theme: AppTheme.lightTheme,
                darkTheme: AppTheme.darkTheme,
                themeMode: dark ? ThemeMode.dark : ThemeMode.light,
                home: ModernSettingsScreen(initialTabIndex: tab),
              ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }

  // La colonna della shell centrava la testata: su una finestra larga
  // «IMPOSTAZIONI» partiva a metà pagina, mentre la striscia delle schede
  // e ogni pannello partono a 24 — e sul telefono la testata stava a 24.
  // 480, non 360: il font dei test ha glifi larghi un em, e a 360
  // «Generali» non entra nella sua scheda (con il font vero sì).
  for (final width in [1400.0, 480.0]) {
    testWidgets('la testata parte a 24 come la striscia delle schede '
        '(${width.toInt()} px)', (t) async {
      await pumpShell(t, width: width);

      expect(t.getTopLeft(find.text('IMPOSTAZIONI')).dx, 24);
      expect(
        t
            .getTopLeft(find.text('Come ragiona, come parla, come si comporta'))
            .dx,
        24,
      );
    });
  }

  // Chi legge lo schermo salta al titolo della pagina: il nome e la frase
  // sotto sono un'intestazione sola, detta una volta.
  testWidgets('la testata è un\'intestazione di livello 1: «IMPOSTAZIONI» e '
      'la frase sotto, insieme', (t) async {
    final semantics = t.ensureSemantics();
    await pumpShell(t, width: 1400);

    final name = t.getSemantics(find.text('IMPOSTAZIONI'));
    final line = t.getSemantics(
      find.text('Come ragiona, come parla, come si comporta'),
    );
    expect(name.id, line.id, reason: 'due nodi: letti come due cose');
    final data = name.getSemanticsData();
    expect(
      data.label,
      'IMPOSTAZIONI\nCome ragiona, come parla, come si comporta',
    );
    expect(data.flagsCollection.isHeader, isTrue);
    expect(data.headingLevel, 1);
    semantics.dispose();
  });

  // Corallo al 70% sulla pagina era 3,2:1 a 11 px. Lo stesso corallo
  // pieno è la stessa tinta, e si legge — sulla notte del tema scuro. Sul
  // gradiente indaco-viola che la schermata dipinge nel tema chiaro lo
  // stesso corallo stava a 1,4:1: lì l'occhiello è bianco, e sotto le prime
  // lettere il gradiente è ancora l'indaco da cui parte (#6366F1), dove il
  // bianco arriva solo a 4,47:1 (4,49:1 sul pixel dipinto). Misurato sul
  // pixel sotto l'inizio e la fine della parola, con i temi veri dell'app,
  // a due larghezze: più la finestra è grande, più l'angolo è indaco puro.
  for (final dark in [true, false]) {
    for (final width in [1400.0, 1920.0]) {
      testWidgets('l\'occhiello «IMPOSTAZIONI» si legge sulla pagina — tema '
          '${dark ? 'scuro' : 'chiaro'}, ${width.round()} px', (t) async {
        await pumpShell(t, width: width, dark: dark);
        final page = await paintedPage(t);
        final label = find.text('IMPOSTAZIONI');
        final ink = t.renderObject<RenderParagraph>(label).text.style!.color!;
        final r = t.getRect(label);

        expect(ink, dark ? HudTheme.accent : Colors.white);
        for (final (where, ground) in [
          ('inizio', page(Offset(r.left - 3, r.center.dy))),
          ('fine', page(Offset(r.right + 3, r.center.dy))),
        ]) {
          expect(
            contrastRatio(ink, ground),
            greaterThanOrEqualTo(wcagAaRatio),
            reason:
                '$where: $ink su $ground è '
                '${contrastRatio(ink, ground).toStringAsFixed(2)}:1',
          );
        }
      });
    }
  }

  // Il velo del fuoco di default sulle righe era 1,4:1 sulla card: da
  // tastiera non si capiva quale riga avesse il fuoco. Solo qui, non nel
  // tema dell'app intera.
  testWidgets('le righe delle impostazioni hanno un velo del fuoco più forte', (
    t,
  ) async {
    await pumpShell(t, width: 1400);

    final row = find.byType(SettingsSwitchRow).first;
    expect(
      Theme.of(t.element(row)).focusColor,
      Colors.white.withValues(alpha: 0.2),
    );
  });

  // La scheda AI stretta aveva un margine di 20, le altre 24: le sue card
  // sporgevano di 4 px oltre il bordo della striscia. E partiva 12 px più
  // in basso di Voce e Generali: passando da una scheda all'altra il
  // contenuto saltava. A 1920 l'AI larga era centrata, 160 px più a
  // destra delle altre; a 1100 quella stretta, senza tetto di larghezza.
  // Le schede nuove nascono con lo stesso margine. Voce, Telefoni e Sistema
  // hanno i gruppi con la loro riga (SettingsGroupHeader): le loro prove
  // sono in fondo, con l'occhiello del gruppo al posto di quello nudo.
  const allTabs = [
    (SettingsTab.engine, 'Motore'),
    (SettingsTab.agent, 'Agente'),
    (SettingsTab.tools, 'Strumenti'),
  ];
  for (final width in [720.0, 1100.0, 1400.0, 1920.0]) {
    for (final (tab, name) in allTabs) {
      testWidgets('$name a ${width.toInt()} px: lo stesso margine di pagina '
          'delle altre schede', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          await pumpShell(t, width: width, tab: tab);

          final page = find.byType(TabBarView);
          final list = find
              .descendant(of: page, matching: find.byType(ListView))
              .first;
          expect(_leftPage(t.widget(list)), SettingsSpacing.page);

          // Il primo occhiello: nudo (SettingsSectionLabel) o in testa a
          // un'intestazione di gruppo con la sua frase (SettingsGroupHeader),
          // con lo stesso rientro.
          final label = find
              .descendant(
                of: find
                    .byWidgetPredicate(
                      (w) =>
                          w is SettingsSectionLabel || w is SettingsGroupHeader,
                    )
                    .first,
                matching: find.byType(Text),
              )
              .first;
          expect(t.getTopLeft(label).dx, 28, reason: '24 di margine + 4');
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }

  // Fra 760 e 1199 px la scheda AI stretta andava da bordo a bordo, mentre
  // Voce e Generali si fermano alla larghezza leggibile: passando di
  // scheda il contenuto cambiava larghezza.
  for (final (tab, name) in allTabs) {
    testWidgets('$name a 1100 px: non più larga della colonna leggibile', (
      t,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpShell(t, width: 1100, tab: tab);

        final list = find
            .descendant(
              of: find.byType(TabBarView),
              matching: find.byType(ListView),
            )
            .first;
        expect(
          _contentWidth(t, list),
          lessThanOrEqualTo(Breakpoints.readableForm),
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  // Ogni indice apre la sua scheda: una rotta, la barra laterale della chat
  // o un rimando che chiede «Telefoni» atterra sui telefoni, non su
  // un'altra scheda.
  for (final (tab, type) in [
    (SettingsTab.engine, AIServicesTab),
    (SettingsTab.agent, AgentTab),
    (SettingsTab.tools, ToolsTab),
    (SettingsTab.voice, VoiceTab),
    (SettingsTab.devices, DevicesTab),
    (SettingsTab.system, SystemTab),
  ]) {
    testWidgets('l\'indice $tab apre $type, e la striscia lo segna', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpShell(t, width: 1400, tab: tab);

        expect(find.byType(type), findsOneWidget);
        expect(t.widget<TabBar>(find.byType(TabBar)).controller!.index, tab);
        if (tab == SettingsTab.engine) {
          // The engine deck, and no «Modelli»: each engine's model is in
          // its card.
          expect(find.byType(EngineDeck), findsOneWidget);
          expect(find.text('Modelli'), findsNothing);
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  // Le sezioni spostate stanno in una scheda sola: niente copie rimaste
  // indietro nella scheda di prima. La scheda si costruisce tutta: a 900 px
  // di altezza la lista non arrivava sotto le due colonne, dove stavano
  // AGENTI e MANUTENZIONE, e la prova passava che le sezioni ci fossero o
  // no. Si cercano per tipo e per titolo della testata, non per testo:
  // «Ricerca» è anche una riga di «Come risponde, uso per uso». Nel layout
  // largo e in quello stretto.
  for (final width in [1400.0, 1100.0]) {
    testWidgets('le sezioni spostate non restano nella scheda del motore '
        '(${width.toInt()} px)', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpShell(t, width: width, height: 9000, tab: SettingsTab.engine);

        final list = find
            .descendant(
              of: find.byType(AIServicesTab),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first;
        expect(
          t.state<ScrollableState>(list).position.maxScrollExtent,
          0,
          reason: 'la scheda si costruisce tutta',
        );
        // Il fondo della scheda c'è: l'officina dei modelli. «Come risponde,
        // uso per uso» è nella scheda Agente (2026-12-14).
        expect(
          find.byType(HereticCard),
          findsOneWidget,
          reason: 'il fondo della scheda c\'è',
        );
        expect(find.text('Come risponde, uso per uso'), findsNothing);
        expect(find.byType(EngineDeck), findsOneWidget);
        expect(find.text('Modelli'), findsNothing);

        for (final type in [
          AutopilotCard,
          DecisionEngineCard,
          AgentModelsSection,
          BrowserSection,
          ResearchSection,
          McpServersSection,
          ObservabilitySection,
          HardwareDiagnosticsSection,
        ]) {
          expect(find.byType(type), findsNothing, reason: '$type');
        }
        for (final title in [
          'Autopilota (modalità Agente)',
          'Motore decisioni',
          'Modelli per agente',
          'Browser',
          'Ricerca',
          'Server MCP',
          'Osservabilità',
          'Il tuo sistema',
          'Servizi cloud',
        ]) {
          expect(
            find.byWidgetPredicate(
              (w) => w is CollapsibleSection && w.title == title,
            ),
            findsNothing,
            reason: title,
          );
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  // Gli installati di Ollama sono una lettura fatta una volta: con DS4,
  // Qwen o Personalizzato scelti e Ollama spento all'apertura restavano []
  // per tutta la sessione, e «Modelli per agente» non offriva nessun
  // modello di Ollama anche dopo averlo avviato.
  testWidgets('Ollama che si accende fa rileggere i suoi modelli, qualunque '
      'sia il motore', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      var up = false;
      var reads = 0;
      await pumpShell(
        t,
        width: 1400,
        tab: SettingsTab.engine,
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        ollamaProbe: () async => up,
        ollamaRefresh: const Duration(milliseconds: 100),
        onInstalledRead: () => reads++,
      );
      expect(reads, greaterThan(0));
      final before = reads;

      up = true;
      await t.pump(const Duration(milliseconds: 150));
      await t.pump();

      expect(reads, greaterThan(before));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // Voce, Telefoni e Sistema coi gruppi della spec (2026-11-19
  // settings-ia, «Sottocategorie»): l'occhiello del primo gruppo e la sua
  // riga stanno a 28 come ogni occhiello, e la colonna resta leggibile.
  const groupedTabs = [
    (SettingsTab.voice, 'Voce'),
    (SettingsTab.devices, 'Telefoni'),
    (SettingsTab.system, 'Sistema'),
  ];
  for (final width in [720.0, 1100.0, 1400.0, 1920.0]) {
    for (final (tab, name) in groupedTabs) {
      testWidgets('$name a ${width.toInt()} px: lo stesso margine di pagina '
          'delle altre schede, col primo gruppo', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          await pumpShell(t, width: width, tab: tab);

          final page = find.byType(TabBarView);
          // Telefoni stretta è una colonna intera (SingleChildScrollView,
          // per il Tab), le altre una ListView: lo stesso margine.
          final list = find.descendant(of: page, matching: _pageScroll).first;
          final scroll = t.widget(list);
          expect(_leftPage(scroll), SettingsSpacing.page);

          final first = t.widget<SettingsGroupHeader>(
            find
                .descendant(
                  of: page,
                  matching: find.byType(SettingsGroupHeader),
                )
                .first,
          );
          for (final text in [first.label, first.description]) {
            expect(
              t.getTopLeft(find.text(text)).dx,
              28,
              reason: '$text: 24 di margine + 4',
            );
          }
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }
  }

  for (final (tab, name) in groupedTabs) {
    testWidgets('$name a 1100 px: non più larga della colonna leggibile, '
        'coi gruppi', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpShell(t, width: 1100, tab: tab);

        final list = find
            .descendant(of: find.byType(TabBarView), matching: _pageScroll)
            .first;
        expect(
          _contentWidth(t, list),
          lessThanOrEqualTo(Breakpoints.readableForm),
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}

/// La lista di una scheda: una ListView, o la colonna intera di Telefoni.
final _pageScroll = find.byWidgetPredicate(
  (w) => w is ListView || w is SingleChildScrollView,
);
