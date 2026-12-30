/// The last exchanges of the chat as the Core shows them: one question, one
/// answer (spec 2026-12-29-one-core-design). The steps of an agent's run stay
/// in the app: here is what it said at the end.
library;

import '../ai_assistant/models/ai_message.dart';
import '../ai_assistant/services/agent_turn.dart';

class CoreLine {
  final bool you;
  final String text;

  const CoreLine({required this.you, required this.text});
}

const kCoreTurnsMax = 3;

/// Longer than this, the panel shows the start and the chat has the rest.
const kCoreLineMax = 1200;

/// [running]: a run is still at work on the last question, so what it wrote
/// so far is not the answer yet. A finished run answers with what the chat
/// shows as its answer ([AgentTurn.answer]), not with its status line.
List<CoreLine> coreTalkOf(List<AiMessage> messages, {bool running = false}) {
  final turns = <(String, String?)>[];
  for (final entry in groupChat(messages, running: running)) {
    final m = entry.message;
    if (m != null && m.opensTurn) {
      turns.add((m.content, null));
      continue;
    }
    final said = m == null
        ? entry.turn!.answer
        : m.role == 'assistant' && m.interaction == null
        ? m.content
        : '';
    if (turns.isNotEmpty && said.trim().isNotEmpty) {
      turns.last = (turns.last.$1, said);
    }
  }
  final from = turns.length > kCoreTurnsMax ? turns.length - kCoreTurnsMax : 0;
  return [
    for (final (question, answer) in turns.skip(from)) ...[
      CoreLine(you: true, text: _short(question)),
      if (answer != null) CoreLine(you: false, text: _short(answer)),
    ],
  ];
}

/// Paragraphs stay, markdown furniture goes: neither the shell nor the
/// Core's window lays out markdown.
String _short(String text) {
  final t = text
      .replaceAll(RegExp(r'^\s*```.*$', multiLine: true), '')
      .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
      .replaceAll(RegExp(r'\*\*|__|`'), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  if (t.length <= kCoreLineMax) return t;
  return '${t.substring(0, kCoreLineMax - 1).trimRight()}…';
}
