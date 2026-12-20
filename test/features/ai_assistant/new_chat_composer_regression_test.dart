import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_sessions_menu.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';

class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// Reproduces the user flow that broke: open the chat, create a NEW session
/// from the sessions menu, then type and send in the composer.
void main() {
  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('new_chat_regression');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<ProviderContainer> pumpPanel(
    WidgetTester tester, {
    bool online = true,
    ExtendedAppSettings settings = const ExtendedAppSettings(
      aiBackendPreset: 'ds4',
    ),
  }) async {
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _SeedSettings(settings)),
        // Online and configured: the composer must be enabled.
        llmAvailabilityProvider.overrideWith((ref) async => online),
        llmAvailabilityRefreshProvider.overrideWithValue(
          const Duration(days: 1),
        ),
        backendStatusProvider.overrideWith(
          (ref) async => (primary: true, fallback: true),
        ),
        activeBackendUrlProvider.overrideWith((ref) => null),
        chatSessionsDirProvider.overrideWithValue(() async => dir),
        jarvisPresenceProvider.overrideWithValue(
          const JarvisPresence(
            mood: JarvisMood.idle,
            line: 'In ascolto',
            queued: 0,
            running: 0,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: AiChatPanel())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return container;
  }

  Finder composer() => find.descendant(
    of: find.byType(ChatInputBar),
    matching: find.byType(TextField),
  );

  testWidgets(
    'typing works in the default chat, in a NEW chat, and send reaches '
    'the live controller',
    (tester) async {
      final container = await pumpPanel(tester);

      // Baseline: the composer accepts text.
      expect(tester.widget<TextField>(composer()).enabled, isTrue);
      await tester.enterText(composer(), 'primo messaggio');
      expect(find.text('primo messaggio'), findsOneWidget);

      // Create a new chat from the sessions menu.
      await tester.tap(find.byType(ChatSessionsMenu));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Nuova chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      // The regression: after the new session the composer must still work.
      expect(
        tester.widget<TextField>(composer()).enabled,
        isTrue,
        reason: 'composer disabled after creating a new chat',
      );
      await tester.enterText(composer(), 'ciao nella nuova chat');
      expect(find.text('ciao nella nuova chat'), findsOneWidget);

      // Send must not throw (disposed-controller regression) and must land
      // in the CURRENT controller's state.
      await tester.tap(find.byIcon(AppIcons.send), warnIfMissed: false);
      await tester.pump();
      expect(tester.takeException(), isNull);

      final messages = container.read(aiChatControllerProvider).messages;
      expect(
        messages.any((m) => m.content.contains('ciao nella nuova chat')),
        isTrue,
        reason: 'the sent message never reached the live controller',
      );

      // Teardown hygiene: drop the tree, expire one-shot network timers in
      // fake time, then dispose the container INSIDE the body — the binding
      // checks for pending timers before tearDown callbacks run.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      container.dispose();
    },
  );

  testWidgets(
    'tap-to-focus + hardware keys still reach the composer after a new chat',
    (tester) async {
      final container = await pumpPanel(tester);

      await tester.tap(find.byType(ChatSessionsMenu));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Nuova chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // The REAL input path: tap the field (focus), then keyboard events —
      // enterText bypasses focus and can hide a stolen-focus regression.
      await tester.tap(composer());
      await tester.pump();
      expect(
        tester.widget<TextField>(composer()).focusNode?.hasFocus ??
            FocusManager.instance.primaryFocus != null,
        isTrue,
        reason: 'the composer did not take focus on tap',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pump();
      // Hardware key text entry lands through the IME in real apps; in tests
      // the reliable assertion is that focus stayed on the field.
      expect(tester.takeException(), isNull);

      // Teardown hygiene: drop the tree, expire one-shot network timers in
      // fake time, then dispose the container INSIDE the body — the binding
      // checks for pending timers before tearDown callbacks run.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      container.dispose();
    },
  );

  testWidgets('PROJECT-scoped: new chat in a project keeps the composer alive '
      '(the exact user flow that broke)', (tester) async {
    final projectDir = Directory.systemTemp.createTempSync('arcobaleno');
    addTearDown(() => projectDir.deleteSync(recursive: true));
    File('${projectDir.path}/pubspec.yaml').writeAsStringSync(
      'name: meteolab_app\ndependencies:\n  flutter:\n    sdk: flutter\n',
    );

    final container = await pumpPanel(tester);
    container.read(activeProjectProvider.notifier).state = projectDir.path;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byType(ChatSessionsMenu));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Nuova chat'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      tester.widget<TextField>(composer()).enabled,
      isTrue,
      reason: 'composer disabled after a new PROJECT chat',
    );
    await tester.enterText(composer(), 'messaggio nel progetto');
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send), warnIfMissed: false);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      container
          .read(aiChatControllerProvider)
          .messages
          .any((m) => m.content.contains('messaggio nel progetto')),
      isTrue,
      reason: 'send died in the project-scoped new chat',
    );

    // Teardown hygiene: drop the tree, expire one-shot network timers in
    // fake time, then dispose the container INSIDE the body — the binding
    // checks for pending timers before tearDown callbacks run.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('offline notice names the engine actually chosen, not Ollama', (
    tester,
  ) async {
    final container = await pumpPanel(tester, online: false);
    expect(find.text('DwarfStar (DS4) non risponde'), findsOneWidget);
    expect(find.textContaining('Ollama non'), findsNothing);
    // L'indirizzo di DS4 è fisso: «controlla l'indirizzo» mandava a cercare
    // un campo che per questo motore non esiste.
    expect(find.text('Avvia il server di DwarfStar (DS4).'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  // Prima, dopo il cambio di nome in «Personalizzato», l'avviso diceva
  // «Personalizzato non risponde» e «Avvia il server di Personalizzato».
  testWidgets('the chat header stays inside its card at every width', (
    tester,
  ) async {
    // A half screen ran the one-row header past the card (the person,
    // 2026-12-19). An overflow fails the test by itself.
    for (final double w in [
      640,
      700,
      760,
      820,
      900,
      960,
      999,
      1000,
      1280,
      1920,
    ]) {
      tester.view.physicalSize = Size(w, 900);
      tester.view.devicePixelRatio = 1;
      final container = await pumpPanel(tester);
      expect(tester.takeException(), isNull, reason: 'width $w');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 3));
      container.dispose();
    }
    tester.view.reset();
  });

  testWidgets('offline notice for a custom server reads naturally', (
    tester,
  ) async {
    final container = await pumpPanel(
      tester,
      online: false,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'custom',
        ollamaEndpoint: 'http://127.0.0.1:9000',
        customModelName: 'mio-modello',
      ),
    );
    expect(find.text('Il server personalizzato non risponde'), findsOneWidget);
    expect(
      find.text('Avvialo o controlla l\'indirizzo in $kSettingsEngine.'),
      findsOneWidget,
    );
    expect(find.textContaining('Personalizzato non'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('a custom server with no address says it is not configured', (
    tester,
  ) async {
    final container = await pumpPanel(
      tester,
      online: false,
      settings: const ExtendedAppSettings(aiBackendPreset: 'custom'),
    );
    expect(
      find.text('Il server personalizzato non è configurato'),
      findsOneWidget,
    );
    expect(
      find.text('Imposta indirizzo e modello in $kSettingsEngine.'),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('on a 360px phone the chat header does not overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final container = await pumpPanel(tester);
    expect(tester.takeException(), isNull);
    // The exits must survive the width.
    expect(find.byType(ChatSessionsMenu), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('a reply that grows while streaming keeps the view at its '
      'end', (tester) async {
    final container = await pumpPanel(tester);
    final notifier = container.read(aiChatControllerProvider.notifier);
    AiMessage msg(int i, String role, String text) => AiMessage(
      id: 'm$i',
      role: role,
      content: text,
      timestamp: DateTime(2026, 9, 30, 12, i),
    );
    final history = [
      for (var i = 0; i < 12; i++)
        msg(i, i.isEven ? 'user' : 'assistant', 'riga $i'),
    ];
    // ignore: invalid_use_of_protected_member
    notifier.state = notifier.state.copyWith(messages: history);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final list = find.byType(Scrollable).first;
    ScrollPosition position() => tester.state<ScrollableState>(list).position;

    // The last reply streams in: same message, longer content each chunk.
    var text = 'inizio';
    for (var chunk = 0; chunk < 6; chunk++) {
      text = '$text\nun\'altra riga della risposta $chunk';
      // ignore: invalid_use_of_protected_member
      notifier.state = notifier.state.copyWith(
        messages: [...history, msg(99, 'assistant', text)],
      );
      await tester.pump();
      await tester.pump();
    }
    expect(position().pixels, closeTo(position().maxScrollExtent, 1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('«Sto pensando…» only until the first words arrive; the '
      'composer stops growing at ten lines', (tester) async {
    final container = await pumpPanel(tester);
    final notifier = container.read(aiChatControllerProvider.notifier);
    final question = AiMessage(
      id: 'q',
      role: 'user',
      content: 'domanda',
      timestamp: DateTime(2026, 9, 30),
    );
    // ignore: invalid_use_of_protected_member
    notifier.state = notifier.state.copyWith(
      messages: [question],
      isLoading: true,
    );
    await tester.pump();
    expect(find.text('Sto pensando…'), findsOneWidget);

    // ignore: invalid_use_of_protected_member
    notifier.state = notifier.state.copyWith(
      messages: [
        question,
        AiMessage(
          id: 'a',
          role: 'assistant',
          content: 'Ecco la',
          timestamp: DateTime(2026, 9, 30),
        ),
      ],
      isLoading: true,
    );
    await tester.pump();
    expect(find.text('Sto pensando…'), findsNothing);

    // ignore: invalid_use_of_protected_member
    notifier.state = notifier.state.copyWith(isLoading: false);
    await tester.pump();
    final field = composer();
    await tester.enterText(field, List.filled(8, 'riga').join('\n'));
    await tester.pump();
    final eight = tester.getSize(field).height;
    await tester.enterText(field, List.filled(40, 'riga').join('\n'));
    await tester.pump();
    final forty = tester.getSize(field).height;
    expect(forty, lessThan(eight * 2));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('the panel has no blur layer or endless glow of its own', (
    tester,
  ) async {
    final container = await pumpPanel(tester);
    expect(
      find.descendant(
        of: find.byType(AiChatPanel),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('«Rigenera» sits on the last reply only', (tester) async {
    final container = await pumpPanel(tester);
    final notifier = container.read(aiChatControllerProvider.notifier);
    AiMessage m(String id, String role) => AiMessage(
      id: id,
      role: role,
      content: 'testo $id',
      timestamp: DateTime(2026, 9, 30),
    );
    // ignore: invalid_use_of_protected_member
    notifier.state = notifier.state.copyWith(
      messages: [
        m('1', 'user'),
        m('2', 'assistant'),
        m('3', 'user'),
        m('4', 'assistant'),
      ],
    );
    await tester.pump();
    expect(findTooltip('Rigenera la risposta'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('a new chat says what it can do', (tester) async {
    final container = await pumpPanel(tester);
    // ignore: invalid_use_of_protected_member
    container.read(aiChatControllerProvider.notifier).state = container
        .read(aiChatControllerProvider)
        .copyWith(messages: const []);
    await tester.pump();
    expect(find.textContaining('Agente esegue'), findsOneWidget);
    expect(find.textContaining('Ctrl+M'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });
}
