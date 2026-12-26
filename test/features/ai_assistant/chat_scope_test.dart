import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_scope_selector.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  ChatScopeGate gateOver(StateController<String?> scope) => ChatScopeGate(
    scope: scope,
    inFlight: StateController<int>(0),
    pending: StateController<PendingChatScope?>(null),
  );

  group('ProjectScopeLease', () {
    test('entering a project scopes the chat; leaving restores the scope '
        'from before', () {
      final scope = StateController<String?>(null);
      final lease = ProjectScopeLease.enter(gateOver(scope), '/p/rete7');
      expect(scope.state, '/p/rete7');
      lease.leave();
      expect(scope.state, isNull);
    });

    test('a scope chosen meanwhile is not clobbered on leave', () {
      final scope = StateController<String?>('/p/a');
      final lease = ProjectScopeLease.enter(gateOver(scope), '/p/b');
      scope.state = '/p/c'; // the agent opened another project
      lease.leave();
      expect(scope.state, '/p/c');
    });

    test('leaving after the providers are gone is a no-op', () {
      final scope = StateController<String?>(null);
      final lease = ProjectScopeLease.enter(gateOver(scope), '/p/a');
      scope.dispose();
      expect(lease.leave, returnsNormally);
    });

    test('nested project screens unwind in order', () {
      final scope = StateController<String?>(null);
      final gate = gateOver(scope);
      final outer = ProjectScopeLease.enter(gate, '/p/a');
      final inner = ProjectScopeLease.enter(gate, '/p/b');
      inner.leave();
      expect(scope.state, '/p/a');
      outer.leave();
      expect(scope.state, isNull);
    });
  });

  group('a running agent task keeps its scope', () {
    test('leaving the project page mid-task leaves the scope alone; the '
        'scope from before comes back when the task ends', () {
      final scope = StateController<String?>(null);
      final gate = gateOver(scope);
      final lease = ProjectScopeLease.enter(gate, '/p/rete7');
      gate.taskStarted();

      lease.leave();
      expect(scope.state, '/p/rete7', reason: 'the task is still in there');
      expect(gate.pending.state?.path, isNull);
      expect(gate.pending.state, isNotNull);

      gate.taskEnded();
      expect(scope.state, isNull);
      expect(gate.pending.state, isNull);
    });

    test('a project page opened and closed during the task changes '
        'nothing', () {
      final scope = StateController<String?>('/p/a');
      final gate = gateOver(scope);
      gate.taskStarted();
      final lease = ProjectScopeLease.enter(gate, '/p/b');
      expect(scope.state, '/p/a');
      lease.leave();
      gate.taskEnded();
      expect(scope.state, '/p/a');
    });

    test('after leaving the task\'s page, a second page unwinds to where '
        'the user really was', () {
      final scope = StateController<String?>(null);
      final gate = gateOver(scope);
      final first = ProjectScopeLease.enter(gate, '/p/a');
      gate.taskStarted();
      first.leave(); // the user went back to the dashboard
      final second = ProjectScopeLease.enter(gate, '/p/b');
      gate.taskEnded();
      expect(scope.state, '/p/b');
      second.leave();
      expect(scope.state, isNull, reason: 'not back into /p/a');
    });

    test('a chained task starting before the previous one closes keeps '
        'the guard up', () {
      final scope = StateController<String?>('/p/a');
      final gate = gateOver(scope);
      gate.taskStarted(); // step 1
      gate.taskStarted(); // step 2, started from step 1's end listener
      gate.taskEnded(); // step 1's finally
      expect(gate.request('/p/b'), isFalse);
      expect(scope.state, '/p/a');
      gate.taskEnded();
      expect(scope.state, '/p/b');
    });

    test('asking for the scope the task is already in withdraws an older '
        'request', () {
      final scope = StateController<String?>('/p/a');
      final gate = gateOver(scope);
      gate.taskStarted();
      gate.request('/p/b');
      gate.request('/p/a');
      gate.taskEnded();
      expect(scope.state, '/p/a');
    });

    test('ending a task after the providers are gone is a no-op', () {
      final scope = StateController<String?>(null);
      final gate = gateOver(scope);
      gate.taskStarted();
      scope.dispose();
      expect(gate.taskEnded, returnsNormally);
    });
  });

  group('saved scope', () {
    test('the choice made from the selector survives a restart', () async {
      SharedPreferences.setMockInitialValues({});
      await saveChatScope('/p/rete7');
      expect(await loadSavedChatScope(), '/p/rete7');
      await saveChatScope(null);
      expect(await loadSavedChatScope(), isNull);
    });
  });

  group('ChatScopeSelector', () {
    Future<ProviderContainer> pump(
      WidgetTester tester, {
      String? active,
      bool locked = false,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(
        overrides: [workspaceProjectsProvider.overrideWith((ref) async => [])],
      );
      addTearDown(container.dispose);
      container.read(activeProjectProvider.notifier).state = active;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(body: ChatScopeSelector(locked: locked)),
          ),
        ),
      );
      await tester.pump();
      return container;
    }

    testWidgets('says plainly when the chat is free', (tester) async {
      await pump(tester);
      expect(find.text('Chat libera'), findsOneWidget);
      expect(find.textContaining('cartella dell\'agente'), findsOneWidget);
    });

    testWidgets('a project is called by the name the person gave', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('scope_title');
      addTearDown(() => dir.deleteSync(recursive: true));
      const ProjectManifest(
        type: 'creative',
        recipe: 'creative.video',
        kind: ProjectKind.generic,
        title: 'Caffè del mattino',
      ).save(dir.path);
      await pump(tester, active: dir.path);
      expect(find.text('Caffè del mattino'), findsOneWidget);
    });

    testWidgets('choosing «Chat libera» from a project scope switches it', (
      tester,
    ) async {
      final c = await pump(tester, active: '/p/rete7');
      expect(find.text('rete7'), findsOneWidget);
      await tester.tap(find.text('rete7'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chat libera').last);
      await tester.pumpAndSettle();
      expect(c.read(activeProjectProvider), isNull);
    });

    testWidgets('choosing another scope while a task runs waits for the '
        'task to end', (tester) async {
      final c = await pump(tester, active: '/p/rete7');
      c.read(chatTasksInFlightProvider.notifier).state = 1;
      await tester.tap(find.text('rete7'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chat libera').last);
      await tester.pumpAndSettle();
      expect(c.read(activeProjectProvider), '/p/rete7');

      ChatScopeGate.read(c.read).taskEnded();
      expect(c.read(activeProjectProvider), isNull);
    });

    testWidgets('locked inside a project page: no menu, a lock', (
      tester,
    ) async {
      final c = await pump(tester, active: '/p/rete7', locked: true);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      await tester.tap(find.text('rete7'));
      await tester.pumpAndSettle();
      expect(find.text('Chat libera'), findsNothing);
      expect(c.read(activeProjectProvider), '/p/rete7');
    });
  });
}
