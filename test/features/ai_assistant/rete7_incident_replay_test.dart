import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_history_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_send_harness.dart';

import '../../support/find_tooltip.dart';

/// The user's real incident, replayed from a copy of the rete7 chat's
/// history file (trimmed: reasoning, stats and file dumps removed). It was
/// saved before task records existed, and it ends like this:
///
/// - the build log pasted at 19:11:42, and the agent reading a file;
/// - «⏹ Compito fermato: la chat è stata chiusa mentre lavorava»;
/// - «continua», answered without tools: «… passa ad Agent mode».
///
/// Reopened with the pill on Agent, a typed «continua» and ↻ on that
/// reply both ran a task whose whole request was the word «continua».
/// They must take up the build-log task.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const fixture = 'test/fixtures/rete7_incident_history.json';
  const buildLogId = '1791738702252-52';
  const chatReplyId = '1791765999287-2';

  List<AiMessage> transcript() => [
    for (final m in jsonDecode(File(fixture).readAsStringSync()) as List)
      AiMessage.fromJson(m as Map<String, dynamic>),
  ];
  final buildLog = transcript().firstWhere((m) => m.id == buildLogId).content;

  test('the copy is the incident: legacy format, ending on the stopped '
      'build-log task and a tool-less reply to «continua»', () {
    final messages = transcript();
    expect(messages.any((m) => m.task != null), isFalse);
    expect(buildLog, startsWith('Launching lib/main.dart on Linux'));
    expect(messages[messages.length - 3].content, contains('Compito fermato'));
    expect(messages[messages.length - 2].content, 'continua');
    expect(messages.last.id, chatReplyId);
    expect(messages.last.content, contains('passa ad Agent mode'));
  });

  group('the app reopens the chat from its file, pill on Agent', () {
    /// The app after the restart: the copy is the session's history file.
    Future<ChatHarness> reopen() async {
      final h = ChatHarness.create(realFiles: true);
      File(fixture).copySync(h.historyFile.path);
      await h.ready();
      await h.until(() => h.messages.any((m) => m.id == chatReplyId));
      expect(h.messages.any((m) => m.id == chatReplyId), isTrue);
      return h;
    }

    /// The build-log task ran, in Agent mode, and is saved under its name.
    Future<void> expectBuildLogTaskRan(ChatHarness h) async {
      expect(h.agent.calls, hasLength(1));
      expect(h.agent.calls.first.last.content, buildLog);
      expect(h.llm.chatSystems, isEmpty, reason: 'answered as a conversation');
      final report = h.messages.lastWhere((m) => m.task != null);
      expect(report.task!.request, buildLog);
      await h.until(() => h.saved.contains(report.id));
      final saved = await JsonFileChatHistoryStore(
        () async => h.historyFile,
      ).load();
      expect(saved.lastWhere((m) => m.task != null).task!.request, buildLog);
      // The history before is all still there.
      expect(saved.map((m) => m.id), contains(buildLogId));
    }

    test('typed «continua» takes up the build-log task', () async {
      final h = await reopen();
      addTearDown(h.dispose);

      await h.chat.sendComposed('continua');

      await expectBuildLogTaskRan(h);
      expect(h.messages.lastWhere((m) => m.role == 'user').content, 'continua');
    });

    test('↻ on «passa ad Agent mode» takes up the build-log task, and says '
        'it will', () async {
      final h = await reopen();
      addTearDown(h.dispose);
      expect(h.chat.retryRerunsTask, isTrue);

      await h.chat.retryLast();

      await expectBuildLogTaskRan(h);
      expect(h.messages.any((m) => m.id == chatReplyId), isFalse);
      expect(
        h.messages.where((m) => m.role == 'user' && m.content == 'continua'),
        hasLength(1),
      );
    });
  });

  group('on the chat panel', () {
    testWidgets('«continua» typed in the composer', (tester) async {
      final h = await pumpChatPanel(tester, transcript());
      await tester.enterText(
        find.descendant(
          of: find.byType(ChatInputBar),
          matching: find.byType(TextField),
        ),
        'continua',
      );
      await tester.pump();
      await tapAndRun(tester, find.byIcon(AppIcons.send));

      expect(h.agent.calls.first.last.content, buildLog);
      expect(
        h.messages.lastWhere((m) => m.task != null).task!.request,
        buildLog,
      );
      expect(h.llm.chatSystems, isEmpty);
      await tearDownPanel(tester, h);
    });

    testWidgets('↻ on the last reply', (tester) async {
      final h = await pumpChatPanel(tester, transcript());
      // The real reply is long: its ↻ sits below a phone-sized view.
      tester.view.physicalSize = const Size(1000, 4000);
      await tester.pump();
      expect(findTooltip('Rigenera la risposta'), findsNothing);

      await tapAndRun(tester, findTooltip('Riprova il compito'));

      expect(h.agent.calls.first.last.content, buildLog);
      expect(
        h.messages.lastWhere((m) => m.task != null).task!.request,
        buildLog,
      );
      expect(h.llm.chatSystems, isEmpty);
      await tearDownPanel(tester, h);
    });
  });
}
