import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_sidebar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';

void main() {
  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('sidebar_test');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('lists the conversations, creates one, switches to it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [chatSessionsDirProvider.overrideWithValue(() async => dir)],
    );
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ChatSessionsSidebar())),
        ),
      );
      await container.read(chatSessionsProvider(null).notifier).ready;
    });
    await tester.pump();

    final before = container.read(chatSessionsProvider(null)).sessions.length;
    // The header counts them: «CONVERSAZIONI · N».
    expect(find.textContaining('CONVERSAZIONI'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Nuova chat'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    final state = container.read(chatSessionsProvider(null));
    expect(state.sessions.length, before + 1);
    // Every conversation has a row with its own options menu.
    expect(
      findTooltip('Opzioni della conversazione'),
      findsNWidgets(state.sessions.length),
    );
  });

  testWidgets('la ricerca filtra per titolo, e dice quante ne restano — '
      'cercare una conversazione di settimana scorsa voleva dire '
      'scorrere quindici righe per volta', (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [chatSessionsDirProvider.overrideWithValue(() async => dir)],
    );
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ChatSessionsSidebar())),
        ),
      );
      final notifier = container.read(chatSessionsProvider(null).notifier);
      await notifier.ready;
      // Sei è la soglia: sotto, il campo sarebbe cromatura in più.
      for (var i = 0; i < 5; i++) {
        await notifier.newSession();
      }
      await notifier.rename(
        container.read(chatSessionsProvider(null)).sessions.first.id,
        'Rifattorizzare il parser',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Rifattorizzare il parser'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'parser');
    await tester.pump();

    expect(find.text('Rifattorizzare il parser'), findsOneWidget);
    expect(find.text('Chat 2'), findsNothing);
    // Dice quante ne restano su quante: una lista corta senza spiegazione
    // sembra una lista che ha perso delle righe.
    expect(find.textContaining('SU '), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'zzz-niente');
    await tester.pump();
    expect(find.textContaining('Nessuna conversazione'), findsOneWidget);
  });

  testWidgets('the list has a title over each date group: a chat from today '
      'sits under «Oggi»', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [chatSessionsDirProvider.overrideWithValue(() async => dir)],
    );
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ChatSessionsSidebar())),
        ),
      );
      await container.read(chatSessionsProvider(null).notifier).ready;
      await container.read(chatSessionsProvider(null).notifier).newSession();
    });
    await tester.pump();

    expect(find.text('Oggi'), findsOneWidget);
    expect(find.text('Più vecchie'), findsNothing);
  });

  testWidgets('the options menu offers «Condividi chat…», and it opens the '
      'share dialog for that conversation', (tester) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [chatSessionsDirProvider.overrideWithValue(() async => dir)],
    );
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ChatSessionsSidebar())),
        ),
      );
      await container.read(chatSessionsProvider(null).notifier).ready;
      await container.read(chatSessionsProvider(null).notifier).newSession();
    });
    await tester.pump();

    await tester.tap(findTooltip('Opzioni della conversazione').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Condividi chat…'));
    await tester.pump();

    expect(find.textContaining('Condividi «'), findsOneWidget);
    expect(find.text('Copia identificativo'), findsOneWidget);
  });

  testWidgets('«Fissa in alto» puts a conversation under «Fissate», with a '
      'pin; the header counts them; «Togli da in alto» brings it back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [chatSessionsDirProvider.overrideWithValue(() async => dir)],
    );
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ChatSessionsSidebar())),
        ),
      );
      final c = container.read(chatSessionsProvider(null).notifier);
      await c.ready;
      await c.newSession();
      await c.newSession();
    });
    await tester.pump();
    final n = container.read(chatSessionsProvider(null)).sessions.length;
    expect(find.text('CONVERSAZIONI · $n'), findsOneWidget);
    expect(find.text('Fissate'), findsNothing);

    await tester.tap(findTooltip('Opzioni della conversazione').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fissa in alto'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();

    final state = container.read(chatSessionsProvider(null));
    expect(state.sessions.where((s) => s.pinned), hasLength(1));
    expect(find.text('Fissate'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Fissate')).dy,
      lessThan(tester.getTopLeft(find.text('Oggi')).dy),
    );
    expect(find.byIcon(Icons.push_pin), findsOneWidget);

    await tester.tap(findTooltip('Opzioni della conversazione').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Togli da in alto'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(
      container
          .read(chatSessionsProvider(null))
          .sessions
          .where((s) => s.pinned),
      isEmpty,
    );
    expect(find.text('Fissate'), findsNothing);
  });

  testWidgets('«Staccale» shows only with somewhere to go, and calls it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [chatSessionsDirProvider.overrideWithValue(() async => dir)],
    );
    addTearDown(container.dispose);
    var detached = 0;

    Future<void> show(VoidCallback? onDetach) async {
      await tester.runAsync(() async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(body: ChatSessionsSidebar(onDetach: onDetach)),
            ),
          ),
        );
        await container.read(chatSessionsProvider(null).notifier).ready;
      });
      await tester.pump();
    }

    await show(null);
    expect(find.byKey(const ValueKey('chat-sessions-detach')), findsNothing);
    await show(() => detached++);
    await tester.tap(find.byKey(const ValueKey('chat-sessions-detach')));
    expect(detached, 1);
  });
}
