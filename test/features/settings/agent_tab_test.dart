import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/decision_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/agent_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/agent/autonomy_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/agent_models_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/autopilot_card.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/decision_engine_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_section_label.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Nessun processo vero dai controlli di Rizzo.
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
  _Seed(ExtendedAppSettings seed) : super(_NullStorage()) {
    state = seed;
  }
}

/// La scheda Agente, sola, su una finestra di [size]. Né Rizzo né Ollama
/// veri: il motore decisioni è spento e Ollama non ha modelli.
Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(1280, 2000),
  ExtendedAppSettings settings = const ExtendedAppSettings(),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
        decisionEngineAvailableProvider.overrideWith((ref) async => false),
        localServerControlProvider.overrideWithValue(
          LocalServerControl(
            runner: _NoProcess(),
            home: '/home/tester',
            isLinux: true,
            pathExists: (_) => false,
          ),
        ),
        ollamaAvailableModelsProvider.overrideWith(
          (ref, url) async => const <OllamaModel>[],
        ),
      ],
      child: const MaterialApp(home: Scaffold(body: AgentTab())),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

CollapsibleSection _section(WidgetTester tester, String title) => tester
    .widget<CollapsibleSection>(find.widgetWithText(CollapsibleSection, title));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Le tre sezioni stavano nella scheda AI, nel gruppo AGENTI: le stesse
  // testate, con le stesse chiavi, nella loro scheda.
  testWidgets('le sezioni dell\'agente, con le testate che avevano nella '
      'scheda AI', (tester) async {
    await _pump(tester);

    for (final (title, icon, subtitle, content) in [
      (
        'Autopilota (modalità Agente)',
        AppIcons.replay,
        'Quanto un compito può andare avanti da solo',
        AutopilotCard,
      ),
      (
        'Motore decisioni',
        AppIcons.decisions,
        'Facoltativo: chiede una conferma in più, non sblocca nulla',
        DecisionEngineCard,
      ),
      (
        'Modelli per agente',
        AppIcons.agents,
        'Scegli un modello per un agente: gli altri usano quello '
            'dell\'assistente («Globale»).',
        AgentModelsSection,
      ),
    ]) {
      final section = _section(tester, title);
      expect(section.key, ValueKey(title), reason: title);
      expect(section.icon, icon, reason: title);
      expect(section.subtitle, subtitle, reason: title);
      expect(
        find.descendant(
          of: find.widgetWithText(CollapsibleSection, title),
          matching: find.byType(content),
        ),
        findsOneWidget,
        reason: title,
      );
    }
  });

  // L'autonomia si cambiava solo dalla plancia: ora apre la scheda, nella
  // sua sezione, con la sua chiave.
  testWidgets('«Autonomia», la sezione nuova, con la scelta della plancia', (
    tester,
  ) async {
    await _pump(tester);

    final section = _section(tester, 'Autonomia');
    expect(section.key, const ValueKey('Autonomia'));
    expect(section.icon, AppIcons.slidersHorizontal);
    expect(
      section.subtitle,
      'Cosa fa senza che tu lo chieda: la stessa scelta della plancia',
    );
    expect(
      find.descendant(
        of: find.widgetWithText(CollapsibleSection, 'Autonomia'),
        matching: find.byType(AutonomySection),
      ),
      findsOneWidget,
    );
  });

  // I gruppi della spec (2026-11-19-settings-ia-design, «Agente»): ognuno
  // con la frase che dice a cosa risponde, parola per parola.
  // COME RISPONDE dal 2026-12-14, venuto dalla scheda Motore. In colonna
  // (sotto i 1200 px) nell'ordine del codice.
  testWidgets('quattro gruppi, nell\'ordine: autonomia, sicurezza, squadra, '
      'come risponde; ognuno con la sua frase', (tester) async {
    await _pump(tester, size: const Size(900, 5000));

    final groups = tester
        .widgetList<SettingsGroupHeader>(find.byType(SettingsGroupHeader))
        .map((g) => (g.label, g.description))
        .toList();
    expect(groups, [
      ('AUTONOMIA', 'Quanto fa da solo, e quando si ferma a chiedere.'),
      ('SICUREZZA', 'Cosa deve chiederti prima di agire.'),
      ('SQUADRA', 'Chi lavora ai compiti e con quale modello.'),
      ('COME RISPONDE', 'Ragionamento, lunghezza e tempo di ogni uso.'),
    ]);
    for (final (label, description) in groups) {
      expect(find.text(description), findsOneWidget, reason: label);
    }
    for (final label in ['AUTONOMIA', 'SICUREZZA', 'SQUADRA']) {
      expect(
        find.byKey(ValueKey('group.$label')),
        findsOneWidget,
        reason: label,
      );
    }
    expect(find.byKey(const ValueKey('agent.group.response')), findsOneWidget);
    // Nessun occhiello senza la sua frase.
    expect(find.byType(SettingsSectionLabel), findsNothing);

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    for (final (above, below) in [
      ('AUTONOMIA', 'Autonomia'),
      ('Autonomia', 'Autopilota (modalità Agente)'),
      ('Autopilota (modalità Agente)', 'SICUREZZA'),
      ('SICUREZZA', 'Motore decisioni'),
      ('Motore decisioni', 'SQUADRA'),
      ('SQUADRA', 'Modelli per agente'),
      ('Modelli per agente', 'COME RISPONDE'),
      ('COME RISPONDE', 'Come risponde, uso per uso'),
    ]) {
      expect(top(above), lessThan(top(below)), reason: '$above, $below');
    }
    // La riga verso «Parametri del modello», sotto il riepilogo.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('agent.paramsLink'))).dy,
      greaterThan(top('Come risponde, uso per uso')),
    );
  });

  // Da 1200 px due colonne, come Sistema, Voce, Telefoni e Strumenti: a
  // sinistra quanto fa da solo e cosa chiede, a destra con cosa lavora.
  testWidgets('largo: AUTONOMIA e SICUREZZA a sinistra, SQUADRA e COME '
      'RISPONDE a destra, in cima alla pari', (tester) async {
    await _pump(tester, size: const Size(1600, 2400));

    expect(find.byKey(const ValueKey('agent.columns')), findsOneWidget);
    double left(String text) => tester.getTopLeft(find.text(text)).dx;
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(left('SICUREZZA'), moreOrLessEquals(left('AUTONOMIA')));
    expect(left('COME RISPONDE'), moreOrLessEquals(left('SQUADRA')));
    expect(
      left('Come risponde, uso per uso'),
      moreOrLessEquals(left('Modelli per agente')),
    );
    expect(left('SQUADRA'), greaterThan(left('AUTONOMIA') + 400));
    expect(top('SQUADRA'), moreOrLessEquals(top('AUTONOMIA')));
    expect(top('COME RISPONDE'), greaterThan(top('Modelli per agente')));
  });

  // La scheda è corta: le sezioni sono pannelli sempre aperti, come nel
  // layout largo della scheda AI.
  testWidgets('le sezioni sono sempre aperte', (tester) async {
    await _pump(tester);

    for (final title in [
      'Autonomia',
      'Autopilota (modalità Agente)',
      'Motore decisioni',
      'Modelli per agente',
      'Come risponde, uso per uso',
    ]) {
      expect(_section(tester, title).collapsible, isFalse, reason: title);
    }
  });

  // La scelta della scheda e la manopola della plancia sono la stessa
  // impostazione: cambiata qui, il resto dell'app la legge.
  testWidgets('scegliere un\'autonomia nella scheda la cambia per tutta '
      'l\'app', (tester) async {
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('autonomy.assisted')));
    await tester.pump();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AgentTab)),
    );
    expect(
      container.read(extendedSettingsProvider).autonomyLevel,
      AutonomyLevel.assisted,
    );
  });

  // La colonna leggibile delle schede Voce e Sistema sotto i 1200 px: un
  // interruttore non finisce lontano dalla sua etichetta.
  testWidgets('a 1100 px la colonna leggibile, sulla griglia a 24', (
    tester,
  ) async {
    await _pump(tester, size: const Size(1100, 3000));

    final list = find.byType(ListView).first;
    // The list fills the tab, so that the wheel works everywhere; its
    // content stays readable.
    final padding = tester.widget<ListView>(list).padding! as EdgeInsets;
    expect(padding.copyWith(right: 24), SettingsSpacing.page);
    expect(
      tester.getSize(list).width - padding.right + 24,
      lessThanOrEqualTo(Breakpoints.readableForm),
    );
    expect(tester.getTopLeft(find.text('AUTONOMIA')).dx, 28);
  });

  // Il motore decisioni era un pannello fatto a mano, l'unico della scheda
  // AI con un'icona Material, un titolo a 15 senza sottotitolo e sempre
  // aperto anche nel layout stretto, pur dicendosi «Facoltativo». Le prove
  // di allora, nella scheda dove sta ora.
  group('il motore decisioni è una sezione come le altre', () {
    Finder section() =>
        find.widgetWithText(CollapsibleSection, 'Motore decisioni');

    testWidgets('sezione aperta, con la sua icona Lucide', (tester) async {
      await _pump(tester);

      expect(section(), findsOneWidget);
      expect(find.byIcon(Icons.rule), findsNothing);
      expect(
        find.descendant(
          of: section(),
          matching: find.byIcon(AppIcons.decisions),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: section(),
          matching: find.text(
            'Facoltativo: chiede una conferma in più, non sblocca nulla',
          ),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Dove gira'));
      await tester.pump();
      expect(find.text('Dove gira').hitTestable(), findsOneWidget);
    });

    // Il sottotitolo dice già «Facoltativo»: ripeterlo tre righe sotto, in
    // apertura dell'ultima frase del corpo, era un'eco. Il corpo dice solo
    // cosa succede da spento.
    testWidgets('«Facoltativo» una volta sola, nella testata', (tester) async {
      await _pump(tester);

      expect(
        find.descendant(
          of: section(),
          matching: find.textContaining('Facoltativo'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: section(),
          // Cosa succede da spento: restano solo i blocchi fissi.
          matching: find.textContaining('spento valgono solo quelli'),
        ),
        findsOneWidget,
      );
    });

    // Nel layout stretto della scheda AI era chiusa finché non la si apriva;
    // qui la scheda è corta, e il suo contenuto si vede senza toccarla.
    testWidgets('su una finestra stretta si legge senza aprirla', (
      tester,
    ) async {
      await _pump(tester, size: const Size(800, 1400));

      await tester.ensureVisible(find.text('Dove gira'));
      await tester.pump();
      expect(find.text('Dove gira').hitTestable(), findsOneWidget);
    });
  });

  // Diceva «Dai a una persona il suo modello — le altre seguono il preset»:
  // tre termini per due concetti, e nessuno era «Globale», la parola
  // scritta su ogni riga.
  testWidgets('il sottotitolo di «Modelli per agente» usa le parole della '
      'sezione: prima «persona» e «preset», tre termini per due concetti', (
    tester,
  ) async {
    await _pump(tester, settings: const ExtendedAppSettings());
    await tester.scrollUntilVisible(
      find.text('Modelli per agente'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();

    expect(
      find.text(
        'Scegli un modello per un agente: gli altri usano quello '
        'dell\'assistente («Globale»).',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('persona'), findsNothing);
  });
}
