/// The last exchanges of the chat as the Core shows them: one question, one
/// answer (spec 2026-12-29-one-core-design). The steps of an agent's run stay
/// in the app: here is what it said at the end.
library;

import '../ai_assistant/models/ai_message.dart';

class CoreLine {
  final bool you;
  final String text;

  const CoreLine({required this.you, required this.text});
}

const kCoreTurnsMax = 3;

/// Longer than this, the panel shows the start and the chat has the rest.
const kCoreLineMax = 1200;

List<CoreLine> coreTalkOf(List<AiMessage> messages) {
  final turns = <(String, String?)>[];
  for (final m in messages) {
    if (m.opensTurn) {
      turns.add((m.content, null));
    } else if (turns.isNotEmpty &&
        m.role == 'assistant' &&
        m.interaction == null &&
        m.content.trim().isNotEmpty) {
      turns.last = (turns.last.$1, m.content);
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
