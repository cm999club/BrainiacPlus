import 'package:brainiac_plus/core/google/google_product.dart';
import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/whatsapp/whatsapp_link.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:brainiac_plus/features/connections/git/git_providers.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/google/google_parts.dart';
import 'package:brainiac_plus/features/connections/local_services/local_services_section.dart';
import 'package:brainiac_plus/features/connections/seo/seo_providers.dart';
import 'package:brainiac_plus/features/connections/whatsapp/whatsapp_providers.dart';
import 'package:brainiac_plus/features/settings/widgets/tools/integrations_grid.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:brainiac_plus/features/ai_assistant/research/research_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/vault_settings.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/vault_settings_card.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/screens/pages/mcp_servers_page.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/tools_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/browser_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp_servers_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/research_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_section_label.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:brainiac_plus/features/settings/widgets/tools/project_roots_section.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// Le impostazioni del vault in memoria: spento, come al primo avvio.
class _VaultOff implements VaultSettingsStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String value) async {}
}

/// La scheda Strumenti, sola. Né NotebookLM (l'account Google dell'utente) né il
/// SearXNG veri: la sezione «Ricerca» li sonda appena nasce. Il vault c'è
/// ([supported]) o no, come su Linux e su Android.
Future<void> _pump(
  WidgetTester tester, {
  // Sotto la finestra larga: la colonna unica, nell'ordine della spec.
  Size size = const Size(1100, 2800),
  bool supported = true,
  ExtendedAppSettings settings = const ExtendedAppSettings(),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
        notebookLmClientProvider.overrideWithValue(NotebookLmClient()),
        searxngProbeProvider.overrideWithValue((_) async => false),
        vaultSupportedProvider.overrideWithValue(supported),
        vaultSettingsStoreProvider.overrideWithValue(_VaultOff()),
        // La griglia INTEGRAZIONI legge lo stato di quattro parti di
        // Connessioni: nessun gh, OpenWA, SEO né sonda dei servizi veri.
        integrationsLiveStatusProvider.overrideWithValue(true),
        githubAppTokenProvider.overrideWithValue(null),
        ghAuthProvider.overrideWith(
          (ref) async => const GhAuth(installed: true, activeLogin: 'octo'),
        ),
        gitHostStoreProvider.overrideWithValue(null),
        gitSignerProvider.overrideWith(
          (ref) async => const GitSigner(name: 'Ada', email: 'a@example.com'),
        ),
        whatsappHubStepProvider.overrideWith((ref) async => WhatsappStep.ready),
        seoReadyCountProvider.overrideWithValue(0),
        localServicesUpCountProvider.overrideWithValue(2),
      ],
      child: const MaterialApp(home: Scaffold(body: ToolsTab())),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Browser e ricerca stavano nella scheda AI, nel gruppo AGENTI: le stesse
  // testate, con le stesse chiavi, nella loro scheda. I server MCP hanno
  // una pagina loro: le prove della sezione in linea sono passate a
  // screens/pages/mcp_servers_page_test.dart. Le cartelle dei progetti sono
  // una sezione nuova, con la stessa forma.
  testWidgets('le sezioni degli strumenti, con le testate che avevano nella '
      'scheda AI', (tester) async {
    await _pump(tester);

    for (final (title, icon, subtitle, content) in [
      (
        'Browser',
        AppIcons.globe,
        'Il browser che l\'assistente usa per leggere le pagine: Playwright '
            'o Chrome DevTools',
        BrowserSection,
      ),
      (
        'Ricerca',
        AppIcons.search,
        'Da dove l\'assistente prende le fonti: SearXNG locale e, se vuoi, '
            'Gemini Notebook',
        ResearchSection,
      ),
      (
        'Cartelle dei progetti',
        AppIcons.folder,
        'Dove la plancia cerca i progetti: due cartelle fisse e quelle che '
            'aggiungi tu',
        ProjectRootsSection,
      ),
    ]) {
      final section = tester.widget<CollapsibleSection>(
        find.widgetWithText(CollapsibleSection, title),
      );
      expect(section.key, ValueKey(title), reason: title);
      expect(section.icon, icon, reason: title);
      expect(section.subtitle, subtitle, reason: title);
      // Sempre aperte: la scheda è corta.
      expect(section.collapsible, isFalse, reason: title);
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

  // «Ricerca» è la ricerca locale e NotebookLM, distinta dal browser che
  // legge le pagine: due sezioni, vicine, nel gruppo WEB. Nella scheda AI
  // stava subito dopo «Server MCP»; qui subito dopo «Browser».
  testWidgets('«Ricerca»: le fonti dell\'assistente, subito dopo «Browser»', (
    tester,
  ) async {
    await _pump(tester);

    final sections = tester
        .widgetList<CollapsibleSection>(find.byType(CollapsibleSection))
        .toList();
    final titles = [for (final s in sections) s.title];
    expect(titles, contains('Ricerca'));
    expect(titles.indexOf('Ricerca'), titles.indexOf('Browser') + 1);
    final ricerca = sections.singleWhere((s) => s.title == 'Ricerca');
    expect(ricerca.icon, AppIcons.search);
    expect(
      ricerca.subtitle,
      'Da dove l\'assistente prende le fonti: SearXNG locale e, se vuoi, '
      'Gemini Notebook',
    );
    expect(find.byType(ResearchSection), findsOneWidget);
  });

  // I gruppi della spec (2026-11-19-settings-ia-design, «Strumenti»): ognuno
  // con la frase che dice a cosa risponde, parola per parola.
  testWidgets('tre gruppi, nell\'ordine: web, integrazioni, progetti e '
      'memoria; ognuno con la sua frase', (tester) async {
    await _pump(tester);

    final groups = tester
        .widgetList<SettingsGroupHeader>(find.byType(SettingsGroupHeader))
        .map((g) => (g.label, g.description))
        .toList();
    expect(groups, [
      ('WEB', 'Come l\'assistente legge le pagine e cerca le fonti.'),
      (
        'INTEGRAZIONI',
        'I servizi collegati a BrainiacPlus, col loro stato, e i server MCP.',
      ),
      (
        'PROGETTI E MEMORIA',
        'Dove stanno i progetti e dove finisce la memoria.',
      ),
    ]);
    for (final (label, description) in groups) {
      expect(find.text(description), findsOneWidget, reason: label);
      expect(
        find.byKey(ValueKey('group.$label')),
        findsOneWidget,
        reason: label,
      );
    }
    // Nessun occhiello senza la sua frase: anche il vault ha lasciato il
    // suo, «VAULT OBSIDIAN».
    expect(find.byType(SettingsSectionLabel), findsNothing);
    expect(find.text('VAULT OBSIDIAN'), findsNothing);

    double top(Finder f) => tester.getTopLeft(f).dy;
    final order = [
      find.text('WEB'),
      find.text('Browser'),
      find.text('Ricerca'),
      find.text('INTEGRAZIONI'),
      find.byKey(const ValueKey('tools.integrations')),
      find.byKey(const ValueKey('Server MCP')),
      find.text('PROGETTI E MEMORIA'),
      find.text('Cartelle dei progetti'),
      find.byKey(const ValueKey('vault.switch')),
    ];
    for (var i = 0; i + 1 < order.length; i++) {
      expect(
        top(order[i]),
        lessThan(top(order[i + 1])),
        reason: '${order[i]} prima di ${order[i + 1]}',
      );
    }
  });

  // I server MCP si gestiscono nella loro pagina: qui la riga che la apre,
  // col riassunto (screens/pages/mcp_servers_page_test.dart).
  testWidgets('INTEGRAZIONI è la riga dei server MCP, non la sezione', (
    tester,
  ) async {
    await _pump(tester);

    expect(find.byType(McpServersLinkRow), findsOneWidget);
    expect(find.byType(McpServersSection), findsNothing);
    expect(find.text('Nessun server'), findsOneWidget);
  });

  // GitHub, WhatsApp, Instagram, Google, SEO e servizi locali: logo, nome e lo
  // stato che dice il pannello di Connessioni (richiesta dell'utente,
  // 2026-12-18).
  testWidgets('INTEGRAZIONI mostra le parti di Connessioni col loro stato', (
    tester,
  ) async {
    await _pump(tester);

    for (final s in IntegrationsGrid.parts) {
      expect(
        find.byKey(ValueKey('tools.integration.${s.name}')),
        findsOneWidget,
        reason: s.name,
      );
    }
    expect(find.text('Git, GitHub e GitLab'), findsOneWidget);
    expect(find.text('Collegati: GitHub'), findsOneWidget);
    expect(find.text('collegato'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tools.integration.instagram')),
        matching: find.text('da collegare'),
      ),
      findsOneWidget,
    );
    // GitHub, WhatsApp, Instagram
    expect(find.byType(ServiceMark), findsNWidgets(3));
    final google = find.descendant(
      of: find.byType(IntegrationsGrid),
      matching: find.byType(GoogleArt),
    );
    expect(tester.widget<GoogleArt>(google).asset, kGoogleG);
  });

  // Il vault Obsidian stava in fondo a Generali: è uno dei posti dove
  // finisce il lavoro dell'assistente, e sta con gli strumenti, sotto il
  // gruppo che lo dice, una card dopo le cartelle dei progetti.
  testWidgets('il vault Obsidian sta qui, con il suo interruttore', (
    tester,
  ) async {
    await _pump(tester);

    expect(find.byType(VaultSettingsSection), findsOneWidget);
    expect(
      tester
          .widget<VaultSettingsSection>(find.byType(VaultSettingsSection))
          .label,
      isFalse,
    );
    expect(find.byType(VaultSettingsCard), findsOneWidget);
    expect(find.byKey(const ValueKey('vault.switch')), findsOneWidget);
    final roots = tester.getRect(
      find.widgetWithText(CollapsibleSection, 'Cartelle dei progetti'),
    );
    expect(
      tester.getRect(find.byType(VaultSettingsCard)).top - roots.bottom,
      SettingsSpacing.cardGap,
    );
  });

  // A 800 px, con una cartella dal percorso lungo e senza spazi (che sul
  // disco non c'è: anche la riga che lo dice): niente esce dalla card.
  testWidgets('a 800 px un percorso lungo resta nella sua card', (
    tester,
  ) async {
    final long = [
      '/media/archivio',
      for (var i = 0; i < 8; i++) 'una-cartella-dal-nome-molto-lungo-$i',
    ].join('/');
    await _pump(
      tester,
      size: const Size(800, 2400),
      settings: ExtendedAppSettings(projectRoots: [long]),
    );

    expect(tester.takeException(), isNull);
    final card = tester.getRect(
      find.widgetWithText(CollapsibleSection, 'Cartelle dei progetti'),
    );
    expect(card.right, lessThanOrEqualTo(800 - SettingsSpacing.page.right));
    // La terza riga: dopo le due predefinite.
    final row = find.byKey(const ValueKey('projectRoots.2'));
    for (final text in [
      find.descendant(of: row, matching: find.text(long)),
      find.descendant(
        of: row,
        matching: find.text(ProjectRootsSection.missingText),
      ),
    ]) {
      final r = tester.getRect(text);
      expect(r.left, greaterThanOrEqualTo(card.left), reason: '$text');
      expect(r.right, lessThanOrEqualTo(card.right), reason: '$text');
    }
  });

  testWidgets('dove il vault non c\'è (Android) il gruppo ha solo le '
      'cartelle dei progetti', (tester) async {
    await _pump(tester, supported: false);

    expect(find.byType(VaultSettingsCard), findsNothing);
    expect(find.text('VAULT OBSIDIAN'), findsNothing);
    expect(find.text('PROGETTI E MEMORIA'), findsOneWidget);
    expect(find.text('Cartelle dei progetti'), findsOneWidget);
    expect(find.byKey(const ValueKey('Server MCP')), findsOneWidget);
  });

  // La colonna leggibile delle schede Voce e Sistema, sulla griglia a 24.
  testWidgets('a 1100 px la colonna leggibile, sulla griglia a 24', (
    tester,
  ) async {
    await _pump(tester, size: const Size(1100, 1600));

    final list = find.byType(ListView).first;
    // The list fills the tab, so that the wheel works everywhere; its
    // content stays readable.
    final padding = tester.widget<ListView>(list).padding! as EdgeInsets;
    expect(padding.copyWith(right: 24), SettingsSpacing.page);
    expect(
      tester.getSize(list).width - padding.right + 24,
      lessThanOrEqualTo(Breakpoints.readableForm),
    );
    expect(tester.getTopLeft(find.text('WEB')).dx, 28);
  });

  // Dalla finestra larga due colonne: il web a sinistra, integrazioni,
  // cartelle e vault a destra, con le testate alla stessa altezza.
  testWidgets('a 1400 px il web a sinistra, il resto a destra', (tester) async {
    await _pump(tester, size: const Size(1400, 2400));

    final web = tester.getTopLeft(find.text('WEB'));
    final integrations = tester.getTopLeft(find.text('INTEGRAZIONI'));
    expect(web.dx, 28);
    expect(integrations.dy, web.dy);
    expect(integrations.dx, greaterThan(600));
    final projects = tester.getTopLeft(find.text('PROGETTI E MEMORIA'));
    expect(projects.dx, integrations.dx);
    expect(projects.dy, greaterThan(integrations.dy));
    expect(
      tester.getTopLeft(find.text('Ricerca')).dx,
      lessThan(integrations.dx),
    );
  });
}
