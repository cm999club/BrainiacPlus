import 'dart:async';

import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/model_params/param_probe.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/param_probe_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/model_params_page.dart';
import 'package:brainiac_plus/features/settings/screens/pages/settings_subpage.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/engine_advanced.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/model_params_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/param_probe_panel.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/profile_editor.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/profile_summary.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/model_params/request_preview.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/find_tooltip.dart';

/// The space that does not break a line: a number and its unit stay
/// together («5 min», «≈ 90 s»).
const _n = '\u00A0';

// «Parametri del modello»: l'editor del profilo e le tre sezioni chiuse
// sotto di lui stavano nella scheda Motore, nel gruppo PARAMETRI DEL
// MODELLO; ora hanno questa pagina (spec 2026-11-19-settings-ia, «Pagine
// dedicate e dialog»). Le prove che le cercavano nella scheda sono qui, con
// le stesse asserzioni; il riepilogo e la riga che apre la pagina restano
// in ai_services_tab_test.dart.

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings settings) : super(_NullStorage()) {
    state = settings;
  }
}

/// Nessun motore risponde: la prova non parte mai da sola, e qui nessuno la
/// lancia.
class _NoEngine implements ProbeHttp {
  @override
  Future<ProbeHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    required Duration timeout,
    ProbeCancel? cancel,
  }) async => throw const ProbeHttpException('Nessun motore.');

  @override
  Future<Object?> getJson(
    String url, {
    Duration timeout = const Duration(seconds: 5),
  }) async => null;
}

/// La scheda «sotto», e la pagina spinta sopra come la apre la riga della
/// scheda, sul profilo [profile] se dato (la riga del riepilogo lo sceglie
/// prima di aprirla). [toEditor]: come la apre una riga del riepilogo, già
/// scesa sull'editor.
Future<ProviderContainer> _open(
  WidgetTester tester, {
  ExtendedAppSettings settings = const ExtendedAppSettings(
    aiBackendPreset: 'ollama',
  ),
  ModelProfileId? profile,
  Size size = const Size(1400, 6000),
  bool toEditor = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
        enginesLiveProvider.overrideWith(
          (ref) async => const EngineLive(up: {}),
        ),
        qwenPropsProvider.overrideWith((ref) async => null),
        mcpToolCountProvider.overrideWithValue(0),
        paramProbeProvider.overrideWithValue(ParamProbe(http: _NoEngine())),
        inferenceGateProvider.overrideWithValue(InferenceGate()),
        chatTaskRunningProvider.overrideWithValue(false),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: Text('la scheda')),
      ),
    ),
  );
  final tab = tester.element(find.text('la scheda'));
  final container = ProviderScope.containerOf(tab);
  if (profile != null) {
    container.read(selectedModelProfileProvider.notifier).state = profile;
  }
  // Come la riga: la pagina si spinge, e la si lascia andare.
  unawaited(ModelParamsPage.open(tab, toEditor: toEditor));
  await tester.pumpAndSettle();
  return container;
}

/// La lista della pagina, quella che scorre.
ScrollPosition _scroll(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(SettingsSubpage),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

/// Il riquadro della lista sullo schermo: quello che si vede della pagina.
Rect _viewport(WidgetTester tester) => tester.getRect(
  find
      .descendant(
        of: find.byType(SettingsSubpage),
        matching: find.byType(Scrollable),
      )
      .first,
);

/// Le sezioni della pagina, dall'alto.
List<CollapsibleSection> _sections(WidgetTester tester) => tester
    .widgetList<CollapsibleSection>(find.byType(CollapsibleSection))
    .toList();

/// La sezione che contiene [content]: aperta o chiusa.
AnimatedCrossFade _fadeOf(WidgetTester tester, Type content) =>
    tester.widget<AnimatedCrossFade>(
      find
          .ancestor(
            of: find.byType(content),
            matching: find.byType(AnimatedCrossFade),
          )
          .first,
    );

void main() {
  testWidgets('il titolo è l\'ultimo pezzo del percorso che l\'app scrive, '
      'con la riga che dice cosa c\'è', (tester) async {
    await _open(tester);

    expect(find.byType(SettingsSubpage), findsOneWidget);
    final page = tester.widget<SettingsSubpage>(find.byType(SettingsSubpage));
    expect(page.title, 'Parametri del modello');
    expect(kSettingsModelParams, endsWith('→ ${page.title}'));
    expect(find.text('Parametri del modello'), findsOneWidget);
    expect(find.text(page.subtitle), findsOneWidget);
    expect(find.text('la scheda'), findsNothing);
  });

  // Erano il gruppo PARAMETRI DEL MODELLO della scheda: il riepilogo, il
  // profilo scelto subito sotto, poi Avanzato, Anteprima e Prova chiusi.
  testWidgets('la scelta del profilo e il profilo aperti, poi Avanzato, '
      'Anteprima e Prova chiusi, ognuno con la sua icona', (tester) async {
    await _open(tester);

    final sections = _sections(tester);
    expect(
      [for (final s in sections) s.title],
      [
        'Come risponde, uso per uso',
        'Profilo: Chat',
        'Avanzato per motore',
        'Anteprima della richiesta',
        'Prova sul motore',
      ],
    );
    expect(
      [for (final s in sections) s.icon],
      [
        AppIcons.slidersHorizontal,
        AppIcons.edit,
        AppIcons.cpu,
        AppIcons.fileCode,
        AppIcons.flaskConical,
      ],
    );
    // Le icone non si ripetono, come nella scheda.
    final icons = [for (final s in sections) s.icon];
    expect(icons.toSet().length, icons.length);
    expect(
      [for (final s in sections) s.collapsible],
      [false, false, true, true, true],
    );
    // Le chiavi di prima: aperta o chiusa è uno stato della sezione.
    for (final key in [
      'Come risponde, uso per uso',
      'Profilo del modello',
      'Avanzato per motore',
      'Anteprima della richiesta',
      'Prova sul motore',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }

    // Riepilogo ed editor, aperti; cinque righe, una per profilo.
    for (final widget in [ProfileSummary, ProfileEditor]) {
      expect(find.byType(widget), findsOneWidget);
      expect(_fadeOf(tester, widget).crossFadeState, CrossFadeState.showSecond);
    }
    for (final id in ModelProfileId.values) {
      expect(find.byKey(Key('params-row-${id.name}')), findsOneWidget);
    }
    expect(
      sections[1].subtitle,
      'Ragionamento, lunghezza, tempo e protezioni di questo uso',
    );
  });

  // Nella scheda larga l'editor andava a tutta larghezza; la pagina ha la
  // colonna leggibile di ogni pagina dedicata (SettingsSubpage), anche su
  // una finestra larga: l'editor è nella sua forma a una colonna.
  testWidgets('a 1400 px l\'editor sta nella colonna leggibile', (
    tester,
  ) async {
    await _open(tester);

    expect(
      tester.getSize(find.byType(ProfileEditor)).width,
      lessThan(Breakpoints.readableForm),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('si apre sul profilo scelto prima di aprirla', (tester) async {
    await _open(tester, profile: ModelProfileId.research);

    expect(find.text('Profilo: Ricerca'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('params-editor')),
        matching: find.textContaining('Approfondisci: le domande'),
      ),
      findsOneWidget,
    );
    final row = tester.widget<Semantics>(
      find
          .ancestor(
            of: find.byKey(const Key('params-row-research')),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(row.properties.selected, isTrue);
  });

  testWidgets('cambiare profilo cambia il titolo dell\'editor e non lo '
      'richiude', (tester) async {
    await _open(tester);
    expect(find.text('Profilo: Chat'), findsOneWidget);

    await tester.tap(find.byKey(const Key('params-row-research')));
    await tester.pump();

    expect(find.text('Profilo: Chat'), findsNothing);
    expect(find.text('Profilo: Ricerca'), findsOneWidget);
    // Era aperto, e lo resta: la sezione è la stessa.
    expect(
      _fadeOf(tester, ProfileEditor).crossFadeState,
      CrossFadeState.showSecond,
    );
  });

  // Le righe del riepilogo sono la sola scelta del profilo: l'editor aveva
  // anche una sua fila di cinque segmenti, tagliata a metà parola con il
  // testo grande nella colonna leggibile («Strumenti rapic»). Qui le righe
  // non portano altrove: niente freccia.
  testWidgets('una sola scelta del profilo: le righe, senza freccia', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _open(tester);

    expect(find.byKey(const Key('profile-choice')), findsNothing);
    expect(find.byType(SegmentedButton<ModelProfileId>), findsNothing);
    for (final id in ModelProfileId.values) {
      final row = find.byKey(Key('params-row-${id.name}'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.byIcon(AppIcons.chevronRight)),
        findsNothing,
        reason: id.name,
      );
    }
    // Una scelta fra cinque, per chi legge lo schermo.
    expect(
      tester.getSemantics(find.byKey(const Key('params-row-agent'))),
      isSemantics(
        isButton: true,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );
    semantics.dispose();
  });

  // A 800×600 le cinque righe riempivano la finestra e l'editor stava tutto
  // sotto la piega: chi arrivava da una riga della scheda per quel profilo
  // vedeva di nuovo le cinque righe.
  testWidgets('aperta da una riga del riepilogo, scende sull\'editor di quel '
      'profilo', (tester) async {
    await _open(
      tester,
      size: const Size(800, 600),
      profile: ModelProfileId.agent,
      toEditor: true,
    );

    final title = find.text('Profilo: Agente');
    expect(title.hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(title).dy - _viewport(tester).top,
      lessThan(60),
      reason: 'la testata dell\'editor in cima alla pagina',
    );
    expect(
      find.byKey(const Key('params-row-chat')).hitTestable(),
      findsNothing,
    );
  });

  testWidgets('aperta dalla riga «Parametri del modello», parte dall\'alto', (
    tester,
  ) async {
    await _open(tester, size: const Size(800, 600));

    expect(_scroll(tester).pixels, 0);
    expect(
      find.byKey(const Key('params-row-chat')).hitTestable(),
      findsOneWidget,
    );
  });

  // Il tocco spostava solo il bordo della riga, con l'editor sotto la piega.
  testWidgets('a 800×600 un tocco su una riga porta in vista il suo editor', (
    tester,
  ) async {
    await _open(tester, size: const Size(800, 600));

    await tester.tap(find.byKey(const Key('params-row-research')));
    await tester.pumpAndSettle();

    final title = find.text('Profilo: Ricerca');
    expect(title.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(title).dy - _viewport(tester).top, lessThan(60));
    expect(find.byType(ModelParamsPage), findsOneWidget);
  });

  // Su una finestra alta l'editor è già lì sotto le righe: la pagina non
  // salta a ogni tocco.
  testWidgets('con l\'editor in vista un tocco non fa scorrere la pagina', (
    tester,
  ) async {
    await _open(tester, size: const Size(1400, 1600));

    await tester.tap(find.byKey(const Key('params-row-research')));
    await tester.pumpAndSettle();

    expect(_scroll(tester).pixels, 0);
    expect(find.text('Profilo: Ricerca').hitTestable(), findsOneWidget);
  });

  // Qui il riepilogo sceglie soltanto: l'editor è subito sotto, e una
  // seconda pagina sopra questa non servirebbe a niente.
  testWidgets('un tocco su una riga della pagina sceglie il profilo, senza '
      'aprire un\'altra pagina', (tester) async {
    final container = await _open(tester);

    await tester.tap(find.byKey(const Key('params-row-agent')));
    await tester.pumpAndSettle();

    expect(container.read(selectedModelProfileProvider), ModelProfileId.agent);
    expect(find.byType(ModelParamsPage), findsOneWidget);
    expect(find.text('Profilo: Agente'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    // Un solo passo indietro e si è nella scheda.
    expect(find.text('la scheda'), findsOneWidget);
  });

  testWidgets('un tocco su una riga mostra quel profilo nell\'editor anche '
      'dopo aver provato a chiuderlo', (tester) async {
    await _open(tester);

    // L'editor è il gruppo, non il suo dettaglio: la sua testata non è una
    // freccia che lo chiude (come il riepilogo qui sopra).
    await tester.tap(find.text('Profilo: Chat'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('params-row-research')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Profilo: Ricerca'), findsOneWidget);
    expect(
      _fadeOf(tester, ProfileEditor).crossFadeState,
      CrossFadeState.showSecond,
    );
    final section = tester.widget<CollapsibleSection>(
      find.widgetWithText(CollapsibleSection, 'Profilo: Ricerca'),
    );
    expect(section.collapsible, isFalse);
  });

  // Dove stanno gli editor cambia; come si scrive un valore no: passa dalle
  // impostazioni, e le chiamate al modello lo rileggono a ogni chiamata.
  testWidgets('un cambio passa dalle impostazioni e il riepilogo lo segue', (
    tester,
  ) async {
    final container = await _open(tester);

    await tester.ensureVisible(find.byKey(const Key('time-limit-300')));
    await tester.tap(find.byKey(const Key('time-limit-300')));
    await tester.pump();

    expect(
      container
          .read(extendedSettingsProvider)
          .modelProfiles
          .profileFor(ModelProfileId.chat)
          .timeLimit,
      const Duration(minutes: 5),
    );
    expect(
      (tester.widget(find.byKey(const Key('params-row-chat-detail'))) as Text)
          .data,
      contains('tempo massimo 5${_n}min'),
    );
  });

  // Sotto il profilo: il resto dei parametri, chiuso. Un tocco lo apre.
  group('«Avanzato per motore», «Anteprima della richiesta», «Prova sul '
      'motore»', () {
    /// A section under the editor: where it stands, what it says, closed,
    /// and that a tap opens it onto [content].
    Future<void> checkClosedSection(
      WidgetTester tester, {
      required int after,
      required String title,
      required IconData icon,
      required String subtitle,
      required Type content,
      required Finder shown,
    }) async {
      final sections = _sections(tester);
      final titles = [for (final s in sections) s.title];
      final editor = titles.indexOf('Profilo: Chat');
      expect(titles[editor + after], title);
      // Le ultime tre della pagina, nell'ordine.
      expect(editor + 3, titles.length - 1);
      final section = sections[editor + after];
      expect(section.icon, icon);
      expect(section.subtitle, subtitle);
      // Closed: the section is a row, and a tap opens it.
      expect(section.collapsible, isTrue);
      expect(_fadeOf(tester, content).crossFadeState, CrossFadeState.showFirst);
      await tester.ensureVisible(find.text(title));
      await tester.tap(find.text(title));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        _fadeOf(tester, content).crossFadeState,
        CrossFadeState.showSecond,
      );
      expect(shown, findsOneWidget);
    }

    testWidgets('«Avanzato per motore» sotto il profilo, chiuso', (
      tester,
    ) async {
      await _open(tester);
      await checkClosedSection(
        tester,
        after: 1,
        title: 'Avanzato per motore',
        icon: AppIcons.cpu,
        subtitle:
            'Campionatori e opzioni che solo un motore capisce. Valgono per '
            'ogni uso su quel motore.',
        content: EngineAdvanced,
        // Opened on the engine that answers: Ollama's keep-alive is there.
        shown: find.byKey(const Key('adv-keepAlive')),
      );
    });

    testWidgets('«Anteprima della richiesta» sotto «Avanzato», chiusa', (
      tester,
    ) async {
      await _open(tester);
      await checkClosedSection(
        tester,
        after: 2,
        title: 'Anteprima della richiesta',
        icon: AppIcons.fileCode,
        subtitle:
            'Il corpo che parte per ogni motore, e cosa non parte o non ha '
            'effetto',
        content: RequestPreview,
        shown: find.byKey(const Key('preview-json')),
      );
    });

    testWidgets('«Prova sul motore» sotto l\'anteprima, chiusa', (
      tester,
    ) async {
      await _open(tester);
      await checkClosedSection(
        tester,
        after: 3,
        title: 'Prova sul motore',
        icon: AppIcons.flaskConical,
        subtitle: 'Una chiamata vera: cosa ha fatto il motore con i parametri',
        content: ParamProbePanel,
        shown: find.byKey(const Key('probe-run')),
      );
      // Opening it asks nothing of any engine: the probe is never automatic.
      expect(find.byKey(const Key('probe-result')), findsNothing);
    });
  });

  group('si torna alla scheda', () {
    testWidgets('con Esc', (tester) async {
      await _open(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(ModelParamsPage), findsNothing);
      expect(find.text('la scheda'), findsOneWidget);
    });

    testWidgets('con «Indietro»', (tester) async {
      await _open(tester);

      await tester.tap(findTooltip('Indietro (Esc)'));
      await tester.pumpAndSettle();

      expect(find.byType(ModelParamsPage), findsNothing);
      expect(find.text('la scheda'), findsOneWidget);
    });

    // Esc in un campo prima lascia il campo: un valore a metà non si perde
    // con la pagina.
    testWidgets('Esc in un campo lascia il campo, non la pagina', (
      tester,
    ) async {
      await _open(tester);
      final field = find.descendant(
        of: find.byKey(const Key('params-editor')),
        matching: find.byType(EditableText),
      );
      expect(field, findsWidgets);
      await tester.ensureVisible(field.first);
      await tester.tap(field.first);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ModelParamsPage), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ModelParamsPage), findsNothing);
    });
  });
}
