import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/agent_renames_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_agents_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A service whose delete fails in silence, as the real one does when the
/// file cannot be removed: the old file stays next to the new one.
class _StickyDelete extends ProjectAgentsService {
  const _StickyDelete();

  @override
  void delete(String projectPath, String id) {}
}

/// A rename in the «Sottoagenti» panel is told to whoever follows it (the
/// office, O7) — only when it really was one: the old file gone, the new
/// one there.
void main() {
  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('agents_rename'));
  tearDown(() => project.deleteSync(recursive: true));

  File file(String id) => File('${project.path}/.brainiac/agents/$id.md');

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    ProjectAgentsService service = const ProjectAgentsService(),
  }) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: ProjectAgentsPanel(
              projectPath: project.path,
              service: service,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  Future<void> rename(WidgetTester tester, String id, String name) async {
    await tester.tap(find.byKey(ValueKey('agent-edit-$id')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('agent-name')), name);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();
  }

  testWidgets('«Ricerca» → «Analisi» records the rename', (tester) async {
    file('ricerca')
      ..createSync(recursive: true)
      ..writeAsStringSync('---\nname: "Ricerca"\n---\nCerca.\n');
    final c = await pump(tester);
    await rename(tester, 'ricerca', 'Analisi');

    expect(file('ricerca').existsSync(), isFalse);
    expect(c.read(agentRenamesProvider), [
      AgentRename(
        project.path,
        'ricerca',
        'analisi',
        'Analisi',
        fromName: 'Ricerca',
      ),
    ]);
  });

  testWidgets('deleting the renamed subagent forgets the rename: nothing '
      'may follow it to a file that is gone', (tester) async {
    file('ricerca')
      ..createSync(recursive: true)
      ..writeAsStringSync('---\nname: "Ricerca"\n---\nCerca.\n');
    final c = await pump(tester);
    await rename(tester, 'ricerca', 'Analisi');
    expect(c.read(agentRenamesProvider), hasLength(1));

    await tester.tap(find.byKey(const ValueKey('agent-delete-analisi')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Elimina'));
    await tester.pumpAndSettle();
    expect(file('analisi').existsSync(), isFalse);
    expect(c.read(agentRenamesProvider), isEmpty);
  });

  testWidgets('a delete that leaves the old file records nothing: two files '
      'are not a rename', (tester) async {
    file('ricerca')
      ..createSync(recursive: true)
      ..writeAsStringSync('---\nname: "Ricerca"\n---\nCerca.\n');
    final c = await pump(tester, service: const _StickyDelete());
    await rename(tester, 'ricerca', 'Analisi');

    expect(file('ricerca').existsSync(), isTrue);
    expect(file('analisi').existsSync(), isTrue);
    expect(c.read(agentRenamesProvider), isEmpty);
  });

  testWidgets('a save that keeps the name records nothing', (tester) async {
    file('ricerca')
      ..createSync(recursive: true)
      ..writeAsStringSync('---\nname: "Ricerca"\n---\nCerca.\n');
    final c = await pump(tester);
    await tester.tap(find.byKey(const ValueKey('agent-edit-ricerca')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('agent-role')), 'Fonti');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('panel-save')));
    await tester.pump();
    expect(c.read(agentRenamesProvider), isEmpty);
  });
}
