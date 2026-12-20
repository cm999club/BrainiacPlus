import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_profile.dart';
import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/services/mention_source.dart';
import 'package:brainiac_plus/features/ai_assistant/providers/skill_catalog_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_catalog.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/slash_menu.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

final _catalog = [
  SkillEntry.fromProject(
    ProjectSkill(
      name: 'poster-bar',
      path: '/p/poster-bar.md',
      content: '---\ndescription: Locandina A3\n---\nPasso 1\nPasso 2',
    ),
  ),
  SkillEntry.fromPrompt('vectorcraft', const McpPrompt(name: 'poster')),
];

void main() {
  final source = MentionSource(
    agents: [
      AgentProfile(
        id: 'dashboard',
        name: 'Dashboard Agent',
        description: 'Metrics.',
      ),
    ],
    skills: [
      SkillEntry.fromProject(
        ProjectSkill(
          name: 'code-review',
          path: '/p/code-review.md',
          content: 'Rivedi',
        ),
      ),
    ],
    files: ['lib/main.dart'],
  );

  Widget host(
    void Function(ChatComposition) onSend, {
    bool enabled = true,
    bool? canSend,
  }) {
    return ProviderScope(
      overrides: [
        mentionSourceProvider.overrideWithValue(source),
        skillCatalogProvider.overrideWithValue(_catalog),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ChatInputBar(
              onSend: onSend,
              enabled: enabled,
              canSend: canSend,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('typing text and tapping send emits a composition', (
    tester,
  ) async {
    ChatComposition? sent;
    await tester.pumpWidget(host((c) => sent = c));

    await tester.enterText(find.byType(TextField), 'add a battery widget');
    await tester.pump();
    await tester.tap(find.byIcon(AppIcons.send));
    await tester.pump();

    expect(sent, isNotNull);
    expect(sent!.text, 'add a battery widget');
    expect(sent!.attachments, isEmpty);
  });

  group('while the agent waits for an answer', () {
    const request = InteractionRequest(
      id: 'ask-1',
      kind: InteractionKind.question,
      title: 'Colore?',
      questions: [
        InteractionQuestion(
          header: 'Tema',
          question: 'Colore?',
          options: [
            InteractionOption(label: 'Blu'),
            InteractionOption(label: 'Rosso'),
          ],
        ),
      ],
    );

    Future<(InteractionBroker, Future<InteractionAnswer?>)> pumpAsking(
      WidgetTester tester,
      void Function(ChatComposition) onSend, {
      bool inChat = true,
    }) async {
      final broker = InteractionBroker();
      final future = broker.request(request);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mentionSourceProvider.overrideWithValue(source),
            interactionBrokerProvider.overrideWithValue(broker),
            chatInteractionKeyProvider.overrideWithValue('-::s'),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                // A run is going: sending is off, answering is not.
                child: ChatInputBar(
                  onSend: onSend,
                  canSend: false,
                  answersQuestions: inChat,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return (broker, future);
    }

    testWidgets('the hint says you can answer here', (tester) async {
      await pumpAsking(tester, (_) {});
      expect(find.text('Rispondi o scegli sopra…'), findsOneWidget);
    });

    testWidgets('a composer outside the chat never answers a hidden card', (
      tester,
    ) async {
      final (broker, _) = await pumpAsking(tester, (_) {}, inChat: false);
      expect(find.text('Rispondi o scegli sopra…'), findsNothing);
      await tester.enterText(find.byType(TextField), 'aggiungi il dark mode');
      await tester.pump();
      await tester.tap(find.byIcon(AppIcons.send));
      await tester.pump();
      expect(broker.pending, hasLength(1));
    });

    testWidgets('an attachment alone does not get past a busy send', (
      tester,
    ) async {
      var sends = 0;
      final (broker, _) = await pumpAsking(tester, (_) => sends++);
      // Nessun testo: niente risposta, e l'invio resta spento.
      await tester.tap(find.byIcon(AppIcons.send));
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(sends, 0);
      expect(broker.pending, hasLength(1));
    });

    testWidgets('sending text answers the question, not the chat', (
      tester,
    ) async {
      ChatComposition? sent;
      final (broker, future) = await pumpAsking(tester, (c) => sent = c);
      await tester.enterText(find.byType(TextField), 'verde');
      await tester.pump();
      await tester.tap(find.byIcon(AppIcons.send));
      await tester.pump();
      expect(sent, isNull);
      // Prima la coda: se nessuno ha risposto, il future non finirebbe mai.
      expect(broker.pending, isEmpty);
      expect((await future)!.texts['Colore?'], 'verde');
    });
  });

  testWidgets('send is inert while the composer is empty', (tester) async {
    var calls = 0;
    await tester.pumpWidget(host((_) => calls++));

    await tester.tap(find.byIcon(AppIcons.send));
    await tester.pump();

    expect(calls, 0);
  });

  testWidgets('typing @ shows the mention popup and picking one adds a chip', (
    tester,
  ) async {
    ChatComposition? sent;
    await tester.pumpWidget(host((c) => sent = c));

    await tester.enterText(find.byType(TextField), 'fix @dash');
    await tester.pump();

    // The popup surfaces the matching agent, under its Italian name.
    expect(find.text('Plancia'), findsOneWidget);

    await tester.tap(find.text('Plancia'));
    await tester.pump();

    // The @query is stripped from the field and a chip appears.
    expect(find.text('dashboard'), findsOneWidget); // chip label
    expect(find.text('Plancia'), findsNothing); // popup gone

    await tester.tap(find.byIcon(AppIcons.send));
    await tester.pump();

    expect(sent, isNotNull);
    expect(sent!.text, 'fix');
    expect(sent!.attachments.single.kind, AttachmentKind.agent);
    expect(sent!.attachments.single.value, 'dashboard');
  });

  testWidgets('a message with only an attachment can still be sent', (
    tester,
  ) async {
    ChatComposition? sent;
    await tester.pumpWidget(host((c) => sent = c));

    await tester.enterText(find.byType(TextField), '@main');
    await tester.pump();
    await tester.tap(find.text('main.dart'));
    await tester.pump();

    // Field is now empty but the file chip remains → send is active.
    await tester.tap(find.byIcon(AppIcons.send));
    await tester.pump();

    expect(sent, isNotNull);
    expect(sent!.text, isEmpty);
    expect(sent!.attachments.single.value, 'lib/main.dart');
  });

  testWidgets('REGRESSIONE (sweep UX): Invio manda il messaggio — prima '
      'l\'unico modo era cliccare il bottone, perché un TextField con '
      'maxLines null non chiama mai onSubmitted su desktop', (tester) async {
    ChatComposition? sent;
    await tester.pumpWidget(host((c) => sent = c));

    await tester.enterText(find.byType(TextField), 'ciao');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(sent, isNotNull);
    expect(sent!.text, 'ciao');
  });

  testWidgets('REGRESSIONE (sweep UX): mentre l\'assistente risponde si '
      'può ancora SCRIVERE, ma non inviare', (tester) async {
    ChatComposition? sent;
    await tester.pumpWidget(host((c) => sent = c, canSend: false));

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.enabled, isTrue);

    await tester.enterText(find.byType(TextField), 'la domanda dopo');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(sent, isNull);
    // Il testo abbozzato resta lì, pronto a partire quando la risposta
    // atterra: non viene buttato via.
    expect(find.text('la domanda dopo'), findsOneWidget);
  });

  testWidgets('col composer spento (backend giù) non si scrive né si invia', (
    tester,
  ) async {
    ChatComposition? sent;
    await tester.pumpWidget(host((c) => sent = c, enabled: false));

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.enabled, isFalse);
    expect(sent, isNull);
  });

  testWidgets('a prefill goes to the composer in front, not to the one '
      'hidden under a sheet', (tester) async {
    final container = ProviderContainer(
      overrides: [
        mentionSourceProvider.overrideWithValue(source),
        skillCatalogProvider.overrideWithValue(_catalog),
      ],
    );
    addTearDown(container.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatInputBar(key: const Key('behind'), onSend: (_) {}),
            ),
          ),
        ),
      ),
    );
    showModalBottomSheet<void>(
      context: navigator.currentContext!,
      builder: (_) => ChatInputBar(key: const Key('front'), onSend: (_) {}),
    );
    await tester.pumpAndSettle();

    container.read(composerPrefillProvider.notifier).state = 'usa la skill';
    await tester.pump();

    String textOf(String key) => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(TextField),
          ),
        )
        .controller!
        .text;
    expect(textOf('front'), 'usa la skill');
    expect(textOf('behind'), isEmpty);
  });

  testWidgets('with the @ popup open, Invio picks the match instead of '
      'sending «@dash»', (tester) async {
    ChatComposition? sent;
    await tester.pumpWidget(host((c) => sent = c));
    await tester.enterText(find.byType(TextField), 'fix @dash');
    await tester.pump();
    expect(find.text('Plancia'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sent, isNull);
    expect(find.text('dashboard'), findsOneWidget); // chip

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(sent!.text, 'fix');
    expect(sent!.attachments.single.value, 'dashboard');
  });

  testWidgets('Esc closes the @ popup, and with nothing to close it reaches '
      'the sheet around the composer', (tester) async {
    var sheetClosed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mentionSourceProvider.overrideWithValue(source),
          skillCatalogProvider.overrideWithValue(_catalog),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    sheetClosed++,
              },
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ChatInputBar(onSend: (_) {}),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'fix @dash');
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Plancia'), findsNothing);
    expect(sheetClosed, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(sheetClosed, 1);
  });

  testWidgets('while a reply is being written, send becomes stop', (
    tester,
  ) async {
    var stopped = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mentionSourceProvider.overrideWithValue(source),
          skillCatalogProvider.overrideWithValue(_catalog),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatInputBar(onSend: (_) {}, onStop: () => stopped++),
            ),
          ),
        ),
      ),
    );
    expect(find.byIcon(AppIcons.send), findsNothing);
    await tester.tap(findTooltip('Ferma la risposta'));
    await tester.pump();
    expect(stopped, 1);
  });

  group('the / menu', () {
    testWidgets('/po lists both skills; Enter inserts the chip', (
      tester,
    ) async {
      ChatComposition? sent;
      await tester.pumpWidget(host((c) => sent = c));
      await tester.enterText(find.byType(TextField), '/po');
      await tester.pump();
      expect(find.byType(SlashMenu), findsOneWidget);
      expect(find.text('/poster-bar'), findsOneWidget);
      expect(find.text('/vectorcraft:poster'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.byType(SlashMenu), findsNothing);
      expect(find.text('/poster-bar'), findsOneWidget); // the chip
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '');

      await tester.enterText(find.byType(TextField), 'per sabato');
      await tester.pump();
      await tester.tap(find.byIcon(AppIcons.send));
      await tester.pump();
      expect(
        sent!.toPrompt(),
        contains('Usa la skill poster-bar:\nPasso 1\nPasso 2'),
      );
      expect(sent!.toPrompt(), isNot(contains('description:')));
    });

    testWidgets('Esc closes the menu', (tester) async {
      await tester.pumpWidget(host((_) {}));
      await tester.enterText(find.byType(TextField), 'fai /po');
      await tester.pump();
      expect(find.byType(SlashMenu), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(SlashMenu), findsNothing);
    });

    testWidgets('a / inside a word does not open it', (tester) async {
      await tester.pumpWidget(host((_) {}));
      await tester.enterText(find.byType(TextField), 'apri src/app');
      await tester.pump();
      expect(find.byType(SlashMenu), findsNothing);
    });

    testWidgets('a skill handed by the panel becomes a chip', (tester) async {
      await tester.pumpWidget(host((_) {}));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ChatInputBar)),
      );
      container.read(composerSkillProvider.notifier).state = _catalog.first;
      await tester.pump();
      expect(find.text('/poster-bar'), findsOneWidget);
      expect(container.read(composerSkillProvider), isNull);
    });
  });

  // Phase 3 of the images (spec 2026-11-20-images-settings): an image in a
  // format no model reads says so before it is sent, and the attach menu
  // no longer promises that the assistant reads an image from its path.
  group('images a model cannot read', () {
    Future<void> drop(WidgetTester tester, String path) async {
      tester.widget<DropTarget>(find.byType(DropTarget)).onDragDone!(
        DropDoneDetails(
          files: [DropItemFile(path)],
          localPosition: Offset.zero,
          globalPosition: Offset.zero,
        ),
      );
      await tester.pump();
    }

    testWidgets('a HEIC chip turns amber and says it will not be read', (
      tester,
    ) async {
      await tester.pumpWidget(host((_) {}));
      await drop(tester, '/a/y.heic');

      expect(find.text('y.heic · non si legge'), findsOneWidget);
      expect(findTooltip('Il modello legge PNG, JPEG, WebP e GIF'), findsOne);
      expect(find.byIcon(AppIcons.warning), findsOneWidget);
    });

    testWidgets('a PNG chip is just its name', (tester) async {
      await tester.pumpWidget(host((_) {}));
      await drop(tester, '/a/x.png');

      expect(find.text('x.png'), findsOneWidget);
      expect(find.textContaining('non si legge'), findsNothing);
      expect(
        findTooltip('Il modello legge PNG, JPEG, WebP e GIF'),
        findsNothing,
      );
    });

    testWidgets('the attach menu says who reads an image', (tester) async {
      await tester.pumpWidget(host((_) {}));
      await tester.tap(findTooltip('Allega file, immagine o link'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'PNG, JPEG, WebP o GIF: la legge il modello che vede le immagini',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('dal percorso'), findsNothing);
    });
  });

  group('Ctrl+Z nel composer', () {
    Future<void> chord(
      WidgetTester tester,
      LogicalKeyboardKey key, {
      bool shift = false,
    }) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    String field(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;

    testWidgets('undoes the text back to empty, and redoes it', (tester) async {
      await tester.pumpWidget(host((_) {}));
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'ciao');
      await tester.pump(const Duration(seconds: 2));
      await tester.enterText(find.byType(TextField), 'ciao mondo');
      await tester.pump(const Duration(seconds: 2));

      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(field(tester), 'ciao');
      // Il campo di Flutter si fermava qui: il vuoto non entrava.
      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(field(tester), '');
      await chord(tester, LogicalKeyboardKey.keyZ, shift: true);
      expect(field(tester), 'ciao');
      await chord(tester, LogicalKeyboardKey.keyY);
      expect(field(tester), 'ciao mondo');
    });

    testWidgets('a mention picked and undone gives back «@que» without the '
        'chip, and redo puts the chip back', (tester) async {
      await tester.pumpWidget(host((_) {}));
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'fix @dash');
      await tester.pump(const Duration(seconds: 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(find.text('dashboard'), findsOneWidget);
      expect(field(tester), 'fix ');

      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(field(tester), 'fix @dash');
      expect(find.text('dashboard'), findsNothing);

      await chord(tester, LogicalKeyboardKey.keyZ, shift: true);
      expect(field(tester), 'fix ');
      expect(find.text('dashboard'), findsOneWidget);
    });

    testWidgets('after a send Ctrl+Z does not bring the sent message back; '
        '↑ in the empty field does, chips included', (tester) async {
      final sent = <ChatComposition>[];
      await tester.pumpWidget(host(sent.add));
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'fix @dash');
      await tester.pump(const Duration(seconds: 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter); // la chip
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter); // l'invio
      await tester.pump();
      expect(sent, hasLength(1));
      expect(field(tester), '');

      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(field(tester), '');
      expect(find.text('dashboard'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(field(tester), 'fix ');
      expect(find.text('dashboard'), findsOneWidget);
    });

    testWidgets('with nothing left to undo Ctrl+Z goes to the chat', (
      tester,
    ) async {
      var asked = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            mentionSourceProvider.overrideWithValue(source),
            skillCatalogProvider.overrideWithValue(_catalog),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ChatInputBar(
                onSend: (_) {},
                onUndoPastStart: () => asked++,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'ciao');
      await tester.pump(const Duration(seconds: 2));

      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(field(tester), '');
      expect(asked, 0, reason: 'the first Ctrl+Z undoes the text');

      await chord(tester, LogicalKeyboardKey.keyZ);
      expect(asked, 1);
    });
  });

  group('the bottom bar', () {
    testWidgets('a long text grows upward: the buttons stay on its last line', (
      tester,
    ) async {
      await tester.pumpWidget(host((_) {}));
      final micBefore = tester.getCenter(find.byIcon(Icons.mic_none_rounded));
      final sendBefore = tester.getCenter(find.byIcon(AppIcons.send));
      // One line: microphone, «+» and send share one centre.
      expect(micBefore.dy, moreOrLessEquals(sendBefore.dy, epsilon: 0.5));

      await tester.enterText(find.byType(TextField), 'uno\ndue\ntre\nquattro');
      await tester.pump();
      final field = tester.getRect(find.byType(TextField));
      final mic = tester.getCenter(find.byIcon(Icons.mic_none_rounded));
      final send = tester.getCenter(find.byIcon(AppIcons.send));
      expect(mic.dy, moreOrLessEquals(send.dy, epsilon: 0.5));
      // On the field's last line, not halfway up its height.
      expect(field.bottom - mic.dy, lessThan(30));
    });

    testWidgets('the microphone tip covers the whole button', (tester) async {
      await tester.pumpWidget(host((_) {}));
      final tip = find.ancestor(
        of: find.byIcon(Icons.mic_none_rounded),
        matching: findTooltip(RegExp('.')),
      );
      expect(tip, findsOneWidget);
      // The button is 44 px: the tip used to wrap only the 22 px icon.
      expect(tester.getSize(tip).width, greaterThanOrEqualTo(44));
    });

    testWidgets('a click on the empty glass puts the cursor in the field', (
      tester,
    ) async {
      await tester.pumpWidget(host((_) {}));
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isFalse);
      // Between «+» and the field: glass, no button.
      final plus = tester.getRect(find.byIcon(Icons.add));
      await tester.tapAt(Offset(plus.right + 18, plus.center.dy));
      await tester.pump();
      expect(field.focusNode!.hasFocus, isTrue);
    });

    testWidgets('send off says why; with text it gives the keys', (
      tester,
    ) async {
      await tester.pumpWidget(host((_) {}));
      expect(findTooltip(RegExp('per inviare')), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'ciao');
      await tester.pump();
      expect(findTooltip(RegExp('Invio')), findsWidgets);
      expect(findTooltip(RegExp('per inviare')), findsNothing);
    });
  });
}
