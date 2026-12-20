import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_view_prefs.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_view_toolbar.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_sidebar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../chat_send_harness.dart';

AiMessage _m(String id, String role, String content) => AiMessage(
  id: id,
  role: role,
  content: content,
  timestamp: DateTime(2026, 12, 5, 10),
);

/// Una risposta lunga come una ricerca: venti righe di risultati.
final _search = [
  'Ho cercato sul web:',
  for (var i = 1; i <= 20; i++) '- Risultato $i: una pagina sul gelato',
  'La più utile è quella su **pistacchio di Bronte**.',
].join('\n');

final _seed = [
  _m('u1', 'user', 'Cerca le ricette di gelato'),
  _m('a1', 'assistant', _search),
  _m('u2', 'user', 'E il sorbetto al limone?'),
  _m('a2', 'assistant', 'Il sorbetto al limone non ha latte.'),
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('preferences', () {
    test('the layout survives a round trip and rejects nonsense', () {
      const prefs = ChatLayoutPrefs(
        sidebarVisible: false,
        sidebarWidth: 300,
        panelWidth: 600,
        panelSide: ChatPanelSide.left,
        readingWidth: double.infinity,
      );
      final back = ChatLayoutPrefs.fromJson(
        jsonDecode(jsonEncode(prefs.toJson())),
      );
      expect(back, prefs);
      final odd = ChatLayoutPrefs.fromJson({
        'sidebarWidth': 9999,
        'panelSide': 'up',
        'readingWidth': 123,
      });
      expect(odd.sidebarWidth, ChatLayoutPrefs.kMaxSidebarWidth);
      expect(odd.panelSide, ChatPanelSide.right);
      expect(odd.readingWidth, ChatLayoutPrefs.kDefaultReadingWidth);
      expect(ChatLayoutPrefs.fromJson('x'), const ChatLayoutPrefs());
    });

    test('search finds answers and reasoning, case aside', () {
      final hits = chatSearchHits(_seed, 'LIMONE');
      expect(hits, [2, 3]);
      expect(chatSearchHits(_seed, '  '), isEmpty);
    });
  });

  testWidgets('compact folds a long answer, normal shows it whole', (
    tester,
  ) async {
    final h = await pumpChatPanel(tester, _seed);
    addTearDown(h.dispose);
    expect(find.byKey(const ValueKey('chat.clamp.toggle')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('chat.view.compact')));
    await tester.pump();
    expect(h.container.read(chatViewModeProvider), ChatViewMode.compact);
    final toggle = find.byKey(const ValueKey('chat.clamp.toggle'));
    expect(toggle, findsOneWidget);
    expect(find.text('Mostra tutto'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('Riduci'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('chat.view.normal')));
    await tester.pump();
    expect(find.byKey(const ValueKey('chat.clamp.toggle')), findsNothing);
    final saved = await SharedPreferences.getInstance();
    expect(saved.getString(kChatViewModePrefKey), 'normal');
  });

  testWidgets('Ctrl+F style search lights the matching message', (
    tester,
  ) async {
    final h = await pumpChatPanel(tester, _seed);
    addTearDown(h.dispose);
    await tester.tap(find.byKey(const ValueKey('chat.search.open')));
    await tester.pump();
    expect(find.byKey(const ValueKey('chat.search')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('chat.search.field')),
      'limone',
    );
    await tester.pump(const Duration(milliseconds: 400));
    // Si parte dal più recente.
    expect(find.text('2 di 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat.searchHit')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('chat.search.older')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('1 di 2'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('chat.search.field')),
      'nessunaparola',
    );
    await tester.pump();
    expect(find.text('Nessun messaggio'), findsOneWidget);
    expect(find.byKey(const ValueKey('chat.searchHit')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('chat.search.close')));
    await tester.pump();
    expect(find.byKey(const ValueKey('chat.search')), findsNothing);
    expect(find.byKey(const ValueKey('chat.search.open')), findsOneWidget);
  });

  testWidgets('the workspace layout: hide the sidebar, drag its edge', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final h = ChatHarness.create(seed: _seed);
    addTearDown(h.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: const MaterialApp(home: Scaffold(body: ChatWorkspace())),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(ChatSessionsSidebar), findsOneWidget);
    expect(tester.getSize(find.byType(ChatSessionsSidebar)).width, 260);

    await tester.drag(
      find.byKey(const ValueKey('chat.resize.sidebar')),
      const Offset(80, 0),
    );
    await tester.pump();
    expect(h.container.read(chatLayoutProvider).sidebarWidth, 340);
    expect(tester.getSize(find.byType(ChatSessionsSidebar)).width, 340);

    await tester.tap(find.byKey(const ValueKey('chat.layout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat.layout.sidebar')));
    await tester.pumpAndSettle();
    expect(h.container.read(chatLayoutProvider).sidebarVisible, isFalse);
    expect(find.byType(ChatSessionsSidebar), findsNothing);

    await tester.tap(find.byKey(const ValueKey('chat.layout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat.layout.reset')));
    await tester.pumpAndSettle();
    expect(h.container.read(chatLayoutProvider), const ChatLayoutPrefs());
    expect(find.byType(ChatSessionsSidebar), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
