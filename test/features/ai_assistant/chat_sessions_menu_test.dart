import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_menu.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('chat_sessions_menu'));
  tearDown(() => dir.deleteSync(recursive: true));

  // The sessions store uses sync file IO exactly so these tests can settle
  // with a plain pumpAndSettle (fake async never completes real async IO).
  Future<void> settleIo(WidgetTester tester) => tester.pumpAndSettle();

  Future<ProviderContainer> pumpMenu(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: [chatSessionsDirProvider.overrideWithValue(() async => dir)],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: ChatSessionsMenu())),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byType(ChatSessionsMenu));
    await tester.pumpAndSettle();
  }

  testWidgets('menu lists the default session', (tester) async {
    await pumpMenu(tester);
    await openMenu(tester);
    expect(find.text('Chat 1'), findsOneWidget);
    expect(find.text('Nuova chat'), findsOneWidget);
  });

  testWidgets('Nuova chat creates and activates a second session', (
    tester,
  ) async {
    final container = await pumpMenu(tester);
    await openMenu(tester);
    await tester.tap(find.text('Nuova chat'));
    await settleIo(tester);

    final state = container.read(chatSessionsProvider(null));
    expect(state.sessions, hasLength(2));
    expect(state.activeId, isNot(kDefaultChatSessionId));

    await openMenu(tester);
    expect(find.text('Chat 2'), findsOneWidget);
  });

  testWidgets('tapping a session switches back to it', (tester) async {
    final container = await pumpMenu(tester);
    await openMenu(tester);
    await tester.tap(find.text('Nuova chat'));
    await settleIo(tester);

    await openMenu(tester);
    await tester.tap(find.text('Chat 1'));
    await settleIo(tester);
    expect(
      container.read(chatSessionsProvider(null)).activeId,
      kDefaultChatSessionId,
    );
  });

  testWidgets('rename dialog renames the active session', (tester) async {
    final container = await pumpMenu(tester);
    await openMenu(tester);
    await tester.tap(find.text('Rinomina…'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'Refactor idee');
    await tester.tap(find.text('Salva'));
    await settleIo(tester);

    final state = container.read(chatSessionsProvider(null));
    expect(state.sessions.single.title, 'Refactor idee');
  });

  testWidgets('delete asks for confirmation, then removes the session', (
    tester,
  ) async {
    final container = await pumpMenu(tester);
    await openMenu(tester);
    await tester.tap(find.text('Nuova chat'));
    await settleIo(tester);

    await openMenu(tester);
    await tester.tap(find.text('Elimina chat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Eliminare'), findsOneWidget);

    await tester.tap(find.text('Elimina'));
    await settleIo(tester);

    final state = container.read(chatSessionsProvider(null));
    expect(state.sessions, hasLength(1));
    expect(state.activeId, kDefaultChatSessionId);
  });
}
