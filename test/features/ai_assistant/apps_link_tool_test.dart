import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show craftToolNamesIn;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/apps_tool.dart';
import 'package:brainiac_plus/features/craft_apps/craft_agent_link.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/craft_tool_scope.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:brainiac_plus/features/craft_apps/providers/project_craft_provider.dart';
import 'package:flutter_test/flutter_test.dart';

// P2 Task 5: `apps link | unlink | tools` (spec 2026-11-05, D6-D7).
void main() {
  late Directory ws;
  late List<({String app, bool link})> linked;
  late List<String> launched;
  late CraftToolScope scope;
  late Set<String> projectApps;

  setUp(() {
    ws = Directory.systemTemp.createTempSync('apps_link');
    linked = [];
    launched = [];
    projectApps = {};
    scope = CraftToolScope(linked: () => projectApps);
  });
  tearDown(() => ws.deleteSync(recursive: true));

  AgentToolExecutor executor({
    bool attended = true,
    bool readOnly = false,
    Map<String, List<String>> serverTools = const {
      'gridcraft': ['open_workbook', 'set_cell'],
    },
  }) => AgentToolExecutor(
    workspaceRoot: ws.path,
    // The policy lets the step through: what is checked is the executor's
    // own lock (no collaborators in a run nobody watches).
    policy: ExecutionPolicy.forProject(ws.path, attended: true),
    readOnly: readOnly,
    runCommand: (_) async => const ProcessRunResult.ok(''),
    listCraftApps: attended ? () async => const {} : null,
    launchCraftApp: attended
        ? (app, {file}) async {
            launched.add(app.id);
            return CraftLaunchResult.ok('Aperta ${app.name}');
          }
        : null,
    linkCraftApp: attended
        ? (app, {required link}) async {
            linked.add((app: app.id, link: link));
            link ? projectApps.add(app.id) : projectApps.remove(app.id);
            return (ok: true, message: 'Fatto: ${app.name}.');
          }
        : null,
    craftTools: attended ? scope : null,
    craftServerTools: () => serverTools,
  );

  AgentToolCall apps(String action, {String? name}) =>
      AgentToolCall(tool: ToolType.apps, action: action, taskName: name);

  test('the schema offers list, open, link, unlink, tools', () {
    final schema = AgentToolSchemas.all.firstWhere(
      (t) => (t['function'] as Map)['name'] == 'apps',
    );
    final action =
        (((schema['function'] as Map)['parameters'] as Map)['properties']
            as Map)['action'];
    expect((action as Map)['enum'], [
      'list',
      'open',
      'link',
      'unlink',
      'tools',
    ]);
  });

  test('link calls the linker with link: true', () async {
    final r = await executor().execute(apps('link', name: 'photocraft'));
    expect(r.ok, isTrue, reason: r.output);
    expect(linked, [(app: 'photocraft', link: true)]);
  });

  test('unlink calls it with link: false', () async {
    final r = await executor().execute(apps('unlink', name: 'PhotoCraft'));
    expect(r.ok, isTrue, reason: r.output);
    expect(linked, [(app: 'photocraft', link: false)]);
  });

  test('in a run nobody watches, link is refused', () async {
    final r = await executor(
      attended: false,
    ).execute(apps('link', name: 'photocraft'));
    expect(r.ok, isFalse);
    expect(
      r.output,
      'Refused: linking apps is only available in an interactive '
      'conversation, not in an unattended run.',
    );
  });

  test('plan mode says what it would link and links nothing', () async {
    final r = await executor(
      readOnly: true,
    ).execute(apps('link', name: 'photocraft'));
    expect(r.output, startsWith('PLAN: would link PhotoCraft'));
    expect(linked, isEmpty);
  });

  test('tools loads the app for the run and lists its tools', () async {
    final r = await executor().execute(apps('tools', name: 'gridcraft'));
    expect(r.ok, isTrue, reason: r.output);
    expect(scope.loaded, {'gridcraft'});
    expect(
      r.output,
      'Caricati 2 strumenti di GridCraft: open_workbook, set_cell. Usali dal '
      'prossimo passo.',
    );
  });

  test('tools for an app whose server is off names the switch', () async {
    final r = await executor().execute(apps('tools', name: 'photocraft'));
    expect(r.ok, isFalse);
    expect(
      r.output,
      'Refused: PhotoCraft non è acceso per l\'agente: attivalo dalla card '
      'App creative o da App creative → «Usa con l\'agente».',
    );
    expect(scope.loaded, isEmpty);
  });

  test('tools is retrieval', () {
    expect(
      capabilityOfCall(apps('tools', name: 'gridcraft')),
      CapabilityClass.retrieval,
    );
  });

  test('open with no name and no path opens the one linked app', () async {
    projectApps.add('vectorcraft');
    final r = await executor().execute(apps('open'));
    expect(r.ok, isTrue, reason: r.output);
    expect(launched, ['vectorcraft']);
  });

  test('list marks the linked apps', () {
    final text = formatCraftAppList(
      craftSuite,
      const {},
      linked: {'gridcraft'},
    );
    expect(
      text,
      contains(
        'gridcraft · GridCraft · Fogli di calcolo · '
        'non installata · collegata',
      ),
    );
    expect(
      text,
      isNot(
        contains(
          'photocraft · PhotoCraft · Fotoritocco · '
          'non installata · collegata',
        ),
      ),
    );
  });

  test('craftToolNamesIn groups the suite servers\' tools by app', () {
    Map<String, dynamic> f(String n) => {
      'type': 'function',
      'function': {'name': n},
    };
    expect(
      craftToolNamesIn([
        f('mcp__gridcraft__open_workbook'),
        f('mcp__gridcraft__set_cell'),
        f('mcp__myserver__echo'),
        f('read_file'),
      ]),
      {
        'gridcraft': ['open_workbook', 'set_cell'],
      },
    );
  });

  group('linkCraftAppInProject', () {
    const refused = 'Refused: $kCraftLinkUnwritable';
    final photo = craftSuite.firstWhere((a) => a.id == 'photocraft');

    ProjectCraftController controllerFor(String path) =>
        ProjectCraftController(path, enable: (_) async {});

    void breakDisk() {
      final dir = Directory('${ws.path}/.brainiac');
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      File('${ws.path}/.brainiac').writeAsStringSync('not a folder');
    }

    test('link that cannot be written answers ok: false', () async {
      breakDisk();
      final c = controllerFor(ws.path);
      final r = await linkCraftAppInProject(c, ws.path, photo, link: true);
      expect(r.ok, isFalse);
      expect(r.message, refused);
      expect(c.state.apps, isEmpty);
    });

    test('unlink that cannot be written answers ok: false', () async {
      const ProjectCraftLinkStore().write(
        ws.path,
        const ProjectCraftLink(apps: ['photocraft']),
      );
      final c = controllerFor(ws.path);
      breakDisk();
      final r = await linkCraftAppInProject(c, ws.path, photo, link: false);
      expect(r.ok, isFalse);
      expect(r.message, refused);
      expect(c.state.apps, ['photocraft']);
    });

    test('a broken disk with the app already linked is still ok', () async {
      const ProjectCraftLinkStore().write(
        ws.path,
        const ProjectCraftLink(apps: ['photocraft']),
      );
      final c = controllerFor(ws.path);
      breakDisk();
      final r = await linkCraftAppInProject(c, ws.path, photo, link: true);
      expect(r.ok, isTrue, reason: r.message);
      expect(r.message, startsWith('Collegata PhotoCraft al progetto.'));
    });

    test('a written link and unlink answer as before', () async {
      final c = controllerFor(ws.path);
      final linkedNow = await linkCraftAppInProject(
        c,
        ws.path,
        photo,
        link: true,
      );
      expect(linkedNow.ok, isTrue);
      expect(
        linkedNow.message,
        startsWith('Collegata PhotoCraft al progetto.'),
      );
      final gone = await linkCraftAppInProject(c, ws.path, photo, link: false);
      expect(gone, (ok: true, message: 'Tolta PhotoCraft dal progetto.'));
      expect(const ProjectCraftLinkStore().read(ws.path).apps, isEmpty);
    });

    test('a server that does not start is still a link', () async {
      final c = ProjectCraftController(
        ws.path,
        enable: (_) async => throw StateError('spento'),
      );
      final r = await linkCraftAppInProject(c, ws.path, photo, link: true);
      expect(r.ok, isTrue);
      expect(r.message, contains('non si è acceso'));
      expect(c.state.apps, ['photocraft']);
    });
  });
}
