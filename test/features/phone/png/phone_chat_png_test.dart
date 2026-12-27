// PNG di revisione della chat del telefono. Solo a richiesta:
//   PHONE_PNG=<cartella> flutter test test/features/phone/png/
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:brainiac_plus/features/phone/projects/phone_chat_view.dart';
import 'package:brainiac_plus/features/phone/projects/phone_session_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../projects/phone_session_fakes.dart';
import 'phone_png_data.dart';
import 'phone_png_harness.dart';

String _tool(AgentToolCall call, String output, {bool ok = true}) =>
    toolResultMarkdown(ToolResult(call: call, ok: ok, output: output));

final _run = <Map<String, Object?>>[
  {
    'id': 'u1',
    'role': 'user',
    'content': 'Perché il punteggio non si aggiorna a fine partita?',
    'at': '2026-12-16T09:20:00.000Z',
  },
  {
    'id': 's1',
    'role': 'assistant',
    'run': 'step',
    'at': '2026-12-16T09:20:10.000Z',
    'content':
        'Guardo dove si calcola il punteggio.\n\n${_tool(const AgentToolCall(tool: ToolType.grep, query: 'updateScore'), 'lib/match.dart:42: void updateScore(int team) {\nlib/board.dart:18: match.updateScore(team);')}',
  },
  {
    'id': 's2',
    'role': 'assistant',
    'run': 'step',
    'at': '2026-12-16T09:20:20.000Z',
    'content': _tool(
      const AgentToolCall(tool: ToolType.run, command: 'flutter test'),
      '00:04 +18: All tests passed!',
    ),
  },
  {
    'id': 'r1',
    'role': 'assistant',
    'run': 'report',
    'ms': 48000,
    'at': '2026-12-16T09:20:48.000Z',
    'content':
        '✅ Fatto: 1 file modificato\n\n'
        'Il punteggio si fermava perché **`endMatch` chiudeva la partita '
        'prima** dell\'ultimo gol.\n\n'
        '## Cosa ho cambiato\n\n'
        '- il gol si conta prima di chiudere\n'
        '- un test nuovo copre il gol all\'ultimo secondo\n\n'
        '```dart\nvoid endMatch() {\n  flushGoals();\n  state = ended;\n}\n```\n\n'
        '| Prova | Prima | Adesso |\n|---|---|---|\n'
        '| Gol al 90° | perso | contato |\n| Pareggio | giusto | giusto |',
  },
];

void main() {
  final skip = phonePngSetup();
  late FakeSessionClient client;

  Future<void> chat(
    WidgetTester tester,
    String name,
    List<Map<String, Object?>> messages, {
    bool busy = false,
    double height = 844,
    Future<void> Function(WidgetTester)? prepare,
  }) async {
    client = pngClient();
    client.handlers['chat.read'] = (_) async => {
      'messages': messages,
      'more': false,
    };
    client.handlers['focus.get'] = (_) async => {
      'project': '/work/rete7',
      'sessionId': 'b',
      'busy': busy,
      'readsWhileWorking': true,
    };
    client.handlers['interactions.list'] = (_) async => {
      'interactions': <Object?>[],
      'canAnswer': true,
    };
    await drawPhone(
      tester,
      name: name,
      client: client,
      height: height,
      pushed: true,
      child: const PhoneChatView(
        project: '/work/rete7',
        projectName: 'rete7',
        sessionId: 'b',
        title: 'Correggi il livello 3',
      ),
      prepare: (tester) async {
        final container = ProviderScope.containerOf(
          tester.element(find.byType(PhoneChatView)),
        );
        await container.read(phoneLinkProvider.notifier).refresh();
        await tester.pump();
        await prepare?.call(tester);
      },
    );
  }

  testWidgets('chat-vuota', skip: skip, (tester) async {
    await chat(tester, 'chat-vuota', const []);
  });

  testWidgets('chat-risposta', skip: skip, (tester) async {
    await chat(tester, 'chat-risposta', _run, height: 1000);
  });

  for (final (name, internet) in [
    ('chat-rete-ok', 'online'),
    ('chat-rete-cade', 'offline'),
  ]) {
    testWidgets(name, skip: skip, (tester) async {
      await chat(
        tester,
        name,
        _run,
        prepare: (tester) async {
          for (final state in {'online', internet}) {
            client.push('internet.changed', {'internet': state});
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
          }
        },
      );
    });
  }

  testWidgets('chat-passaggi', skip: skip, (tester) async {
    await chat(
      tester,
      'chat-passaggi',
      _run,
      height: 1200,
      prepare: (tester) async {
        await tester.tap(find.byKey(const ValueKey('turn.steps.toggle')));
      },
    );
  });

  testWidgets('chat-al-lavoro', skip: skip, (tester) async {
    await chat(tester, 'chat-al-lavoro', _run.sublist(0, 3), busy: true);
  });

  testWidgets('chat-artefatto', skip: skip, (tester) async {
    await chat(tester, 'chat-artefatto', const [
      {
        'id': 'u',
        'role': 'user',
        'content': 'Mi prepari il regolamento del torneo?',
        'at': '2026-12-15T18:02:00.000Z',
      },
      {
        'id': 'a',
        'role': 'assistant',
        'ms': 12400,
        'at': '2026-12-15T18:02:14.000Z',
        'content':
            'Ecco una prima versione, da ritoccare con le vostre date.\n\n'
            '<artifact title="Regolamento del torneo" type="markdown">\n'
            '# Regolamento\n\n1. Otto squadre\n2. Partite da 20 minuti\n'
            '</artifact>\n\nVuoi anche il **calendario**?',
      },
      {
        'id': 'u2',
        'role': 'user',
        'content': 'Sì, con le finali di domenica',
        'at': '2026-12-16T08:11:00.000Z',
      },
      {
        'id': 'e',
        'role': 'assistant',
        'content': 'Il motore non risponde.',
        'error': true,
        'at': '2026-12-16T08:11:30.000Z',
      },
    ]);
  });
}
