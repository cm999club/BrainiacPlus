// The panels opened from the Kit's lens drawn to PNG, each by itself, to look
// at them.
//
//   mkdir -p /abs/folder && KIT_PANELS_PNG=/abs/folder \
//     flutter test test/features/ai_assistant/kit_panels_png_test.dart
//
// `--dart-define=ONLY=piano,regole` draws only those. Without KIT_PANELS_PNG
// the test is skipped. Files: <panel>.png, and <panel>-stretto.png at the
// width of a floating window.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_description_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_agents_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_skills_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_sources_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_memory_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_rules_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_settings_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/rules_views.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project_plan_panel.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/providers/agent_sandbox_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/run_sandbox.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/threads/project_threads_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_engine_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_env_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_sandbox_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_threads_panel.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/project_craft_page.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';

import '../craft_apps/craft_suite_provider_test.dart'
    show FakeCraftSuiteService;
import '../dashboard/dashboard_png.dart' show loadDashboardPngFonts;

const _only = String.fromEnvironment('ONLY');

void main() {
  final dir = Platform.environment['KIT_PANELS_PNG'];

  setUpAll(() async {
    if (dir != null) await loadDashboardPngFonts();
  });

  void writeProject(String root) {
    void file(String path, String text) => File('$root/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
    file('pubspec.yaml', 'name: palestra_pro\n');
    ProjectManifest.fromPlan(
      planRecipe(
        recipeById('api.go')!,
        slug: 'palestra_pro',
        root: root,
        port: 5123,
      ),
    ).save(root);
    file(
      '.brainiac/description.md',
      'Gestionale per palestre: iscritti, abbonamenti e ingressi, tutto dal '
          'computer della reception.\n\n'
          '## Per chi è\nChi sta alla reception, col cliente davanti.\n\n'
          '## Cosa fa\n- Iscrive un cliente in due minuti\n'
          "- Avvisa quando scade l'abbonamento\n- Conta gli ingressi\n",
    );
    file(
      '.brainiac/plan.md',
      '# Piano\n\nObiettivo: Aprire le prenotazioni online entro gennaio\n\n'
          '- [x] Schermata di accesso\n- [x] Elenco dei corsi\n'
          '- [ ] Prenotare un posto e ricevere la conferma\n'
          '- [ ] Pagamenti alla reception\n- [ ] Promemoria il giorno prima\n',
    );
    file(
      '.brainiac/rules.md',
      '# Regole\n\n## Come risponde\n\n'
          '- Rispondi breve, in italiano. <!-- obbligatoria -->\n'
          '- Fai vedere le modifiche prima di salvare. <!-- chat · agente -->\n\n'
          '## Codice\n\n- Ogni funzione nuova ha la sua prova.\n'
          '- Niente pacchetti nuovi senza chiedere. '
          '<!-- obbligatoria · spenta -->\n',
    );
    file(
      '.brainiac/memory.md',
      '- [2026-11-03] Il database è SQLite, niente Postgres.\n'
          '- [2026-11-20] La reception usa un tablet da 11 pollici.\n'
          '- [2026-12-12] Il listino cambia il primo di ogni mese.\n',
    );
    file(
      '.brainiac/skills/chiusura-cassa.md',
      '---\nwhen: a fine giornata\n---\nControlla gli incassi e prepara il '
          'foglio per il commercialista.\n',
    );
    file(
      '.brainiac/skills/rilascio.md',
      '---\nuser_only: true\n---\nCostruisce e pubblica la versione nuova.\n',
    );
    file('.env', 'PORT=5123\nDB_PATH=./dati.sqlite\nADMIN_EMAIL=\n');
    file('.env.example', 'PORT=\nDB_PATH=\nSMTP_HOST=\nSMTP_USER=\n');
    file('assets/logo.svg', '<svg/>');
    file('assets/volantino.svg', '<svg/>');
    file('assets/listino.xlsx', '');
    file('.brainiac/craft.json', '{"schema":1,"apps":["vectorcraft"]}');
    CloudEngineStore(home: '$root/casa').write(
      root,
      ProjectCloudEngine(
        provider: CloudProviderId.anthropic,
        model: 'claude-sonnet-5-5',
        acceptedAt: DateTime(2026, 12),
      ),
    );
    const team = ProjectAgentsService();
    team.addAll(root, team.missingSquad(root));
    const ProjectSourcesService().addAll(root, const [
      SourceDraft(
        url: 'https://docs.flutter.dev/testing',
        title: 'Testing Flutter apps',
        provider: 'manual',
      ),
      SourceDraft(
        url: 'https://sqlite.org/whentouse.html',
        title: 'Appropriate Uses For SQLite',
        provider: 'searxng',
        excerpt: 'SQLite does not compete with client/server databases.',
      ),
    ]);
  }

  final panels = <String, Widget Function(String root)>{
    'descrizione': (root) => ProjectDescriptionPanel(projectPath: root),
    'descrizione-testo': (root) => ProjectDescriptionPanel(
      projectPath: root,
      initialView: DescriptionView.text,
    ),
    'piano': (root) => ProjectPlanPanel(
      projectPath: root,
      onRunStep: (_) {},
      onRunNext: () {},
    ),
    'piano-lavora': (root) => ProjectPlanPanel(
      projectPath: root,
      runningStep: 2,
      onRunStep: (_) {},
      onRunNext: () {},
    ),
    'piano-vuoto': (_) => ProjectPlanPanel(
      projectPath: '/nessun/progetto',
      onRunStep: (_) {},
      onRunNext: () {},
    ),
    'avvio': (root) => ProjectSettingsPanel(projectPath: root, onTry: (_) {}),
    'regole': (root) => ProjectRulesPanel(projectPath: root),
    'regole-agente': (root) =>
        ProjectRulesPanel(projectPath: root, initialView: RulesView.agent),
    'memoria': (root) =>
        ProjectMemoryPanel(projectPath: root, onTidy: () async {}),
    'memoria-vuota': (_) =>
        const ProjectMemoryPanel(projectPath: '/nessun/progetto'),
    'skill': (root) => ProjectSkillsPanel(projectPath: root),
    'squadra': (root) => ProjectAgentsPanel(projectPath: root),
    'fonti': (root) => ProjectSourcesPanel(projectPath: root),
    'fonti-notebook': (root) {
      File('$root/.brainiac/research.json').writeAsStringSync(
        '{"notebookId":"nb-a","notebookTitle":"Biblioteca Flutter"}',
      );
      return ProjectSourcesPanel(projectPath: root);
    },
    'variabili': (root) => ProjectEnvPanel(projectPath: root),
    'motore-locale': (_) =>
        const ProjectEnginePanel(projectPath: '/nessun/progetto'),
    'motore': (root) => ProjectEnginePanel(projectPath: root, onOpenEnv: () {}),
    'app': (root) => ProjectCraftPage(projectPath: root),
    'app-vuota': (_) => const ProjectCraftPage(projectPath: '/nessun/progetto'),
    'sandbox': (root) => ProjectSandboxPanel(projectPath: root),
    'thread': (root) => ProjectThreadsPanel(projectPath: root),
  };

  testWidgets('the Kit\'s panels, drawn', skip: dir == null, (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final root = Directory.systemTemp.createTempSync('kit_panels_png');
    addTearDown(() => root.deleteSync(recursive: true));
    writeProject(root.path);
    var rounds = 0;
    ProjectThreadsController threads() => ProjectThreadsController(
      storeFor: (p) => ProjectThreadsStore(
        () async => projectThreadsFileIn(Directory('${root.path}/casa'), p),
      ),
      enqueue: (prompt, {required projectPath}) => 'bgtask:${++rounds}',
    );
    await t.runAsync(
      () => threads().open(
        projectPath: root.path,
        title: 'Prenotazioni online',
        goal: 'Prenotare un posto a un corso e ricevere la conferma.',
      ),
    );

    Future<void> draw(String name, Widget panel, Size size) async {
      t.view.physicalSize = size * 2;
      await t.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('png'),
          child: ProviderScope(
            key: UniqueKey(),
            overrides: [
              cloudEngineStoreProvider.overrideWithValue(
                CloudEngineStore(home: '${root.path}/casa'),
              ),
              craftSuiteServiceProvider.overrideWithValue(
                FakeCraftSuiteService()
                  ..installs = const {
                    'vectorcraft': CraftInstall(
                      version: '0.9.2',
                      installation: 'user',
                    ),
                    'gridcraft': CraftInstall(
                      version: '1.1.0',
                      installation: 'user',
                    ),
                  },
              ),
              runSandboxReadyProvider.overrideWith(
                (ref, path) async => const SandboxReady(landlockAbi: 6),
              ),
              projectThreadsProvider.overrideWith((_) => threads()),
              threadQueueTasksProvider.overrideWithValue(const []),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              locale: const Locale('it'),
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(body: panel),
            ),
          ),
        ),
      );
      // Real file IO and pictures land outside fake time.
      for (var i = 0; i < 4; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.runAsync(() async {
        final image = await t
            .renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('png')),
            )
            .toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    final chosen = _only.split(',');
    for (final MapEntry(key: name, value: build) in panels.entries) {
      if (_only.isNotEmpty && !chosen.contains(name)) continue;
      await draw(name, build(root.path), const Size(600, 720));
      await draw('$name-stretto', build(root.path), const Size(340, 640));
    }
    await t.pumpWidget(const SizedBox());
  });
}
