import 'dart:async';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
import 'package:brainiac_plus/features/dashboard/controllers/chat_overlay_request_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/docked_composer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

/// The dashboard shell, reduced: the docked composer, and the chat
/// workspace's unlocked panel once something asks for the overlay.
class _Shell extends ConsumerStatefulWidget {
  const _Shell();
  @override
  ConsumerState<_Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<_Shell> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    ref.listen(chatOverlayRequestProvider, (p, n) {
      if (p != null && n != p) setState(() => open = true);
    });
    return Scaffold(
      body: Column(
        children: [
          Expanded(child: open ? const AiChatPanel() : const SizedBox()),
          if (!open) const DockedComposer(),
        ],
      ),
    );
  }
}

/// The scope last picked from the selector comes back once per app run,
/// when the first unlocked chat panel appears. That panel can appear while
/// a task already works in the global chat: the dashboard's composer
/// sends, then opens the overlay. The restore wrote the scope directly,
/// past the guard, so the chat was rebuilt and the task stopped.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// A harness at app start: the global chat, a project saved in the
  /// selector, the agent's model held.
  Future<ChatHarness> appStart() async {
    final h = ChatHarness.create();
    SharedPreferences.setMockInitialValues({'chat_scope_v1': h.project});
    h.container.read(activeProjectProvider.notifier).state = null;
    h.container.listen(aiChatControllerProvider, (_, _) {});
    h.agent.hold = Completer<void>();
    await h.container.read(chatSessionsProvider(null).notifier).ready;
    await h.settle();
    await h.chat.restored;
    return h;
  }

  test('a task running in the global chat keeps it: the saved scope is '
      'not restored under it', () async {
    final h = await appStart();
    addTearDown(h.dispose);
    final before = h.chat;
    final running = before.sendComposed('correggi gli errori di build');
    await h.until(() => h.agent.calls.isNotEmpty);
    expect(h.container.read(chatTaskRunningProvider), isTrue);

    // The chat overlay opens: its unlocked panel watches this.
    await h.container.read(savedChatScopeRestoredProvider.future);
    await h.settle();

    expect(h.container.read(activeProjectProvider), isNull);
    expect(identical(h.chat, before), isTrue, reason: 'chat was rebuilt');
    expect(h.agent.aborted, isFalse, reason: 'the task was stopped');

    h.agent.hold!.complete();
    await running;
    final global = h.stores['null|default']!.saved;
    expect(global.any((m) => m.content.contains('chiusa mentre')), isFalse);
    expect(global.last.task?.request, 'correggi gli errori di build');
    // Nothing is left waiting to pull the chat away once the task ends.
    expect(h.container.read(pendingChatScopeProvider), isNull);
    expect(h.container.read(activeProjectProvider), isNull);
  });

  test('with nothing running, the saved scope still comes back', () async {
    final h = await appStart();
    addTearDown(h.dispose);

    await h.container.read(savedChatScopeRestoredProvider.future);

    expect(h.container.read(activeProjectProvider), h.project);
  });

  testWidgets('the first send from the dashboard\'s composer opens the '
      'overlay, and the task it started keeps running', (tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final h = ChatHarness.create();
    SharedPreferences.setMockInitialValues({'chat_scope_v1': h.project});
    h.container.read(activeProjectProvider.notifier).state = null;
    h.agent.hold = Completer<void>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: const MaterialApp(home: _Shell()),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final before = h.chat;

    await tester.enterText(
      find.descendant(
        of: find.byType(ChatInputBar),
        matching: find.byType(TextField),
      ),
      'correggi gli errori di build',
    );
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(h.agent.calls, isNotEmpty, reason: 'the agent ran');
    expect(find.byType(AiChatPanel), findsOneWidget);
    expect(h.container.read(activeProjectProvider), isNull);
    expect(before.mounted, isTrue);
    expect(h.agent.aborted, isFalse, reason: 'the task was stopped');

    h.agent.hold!.complete();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(h.messages.last.task?.request, 'correggi gli errori di build');
    await tearDownPanel(tester, h);
  });
}
