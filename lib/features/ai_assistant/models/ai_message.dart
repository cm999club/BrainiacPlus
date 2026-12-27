import 'agent_task_record.dart';
import 'answer_stats.dart';
import 'interaction.dart';
import 'unread_image.dart';

/// AI Chat Message model
class AiMessage {
  final String id;
  final String role; // 'user' or 'assistant'
  final String content;
  final DateTime timestamp;
  final bool isError;
  final String? codeSnippet;
  final List<String>? filesPaths;
  final String? agentId;
  final String? intent;
  final List<String>? actions;

  /// The model's private chain-of-thought (from a THINKING model like
  /// DeepSeek V4), separated out of [content] so the answer reads clean and
  /// the reasoning is available on demand. Null when the model didn't think
  /// out loud.
  final String? reasoning;

  /// Tokens, speed and time of this answer. Null for user messages and for
  /// answers saved before the chat measured them.
  final AnswerStats? stats;

  /// On an agent run's report: what it takes to pick the task up again
  /// after a restart. Null everywhere else.
  final AgentTaskRecord? task;

  /// On an agent step: the arguments of its MCP calls, one entry per tool
  /// result in the order of [content] (empty for the app's own tools). The
  /// boxes under the answer read them. Null when no call has any.
  final List<Map<String, Object?>>? toolArgs;

  /// Una domanda o un'approvazione dell'agente, con com'è finita. Null su
  /// ogni altro messaggio.
  final InteractionRecord? interaction;

  /// On a question: its images that no model read, and why (path →
  /// reason); the bubble shows a chip under each ([unreadImageLabel]).
  /// Null when every image was read, and on every other message. Stored as
  /// reason names: the words are computed when shown, so a change of copy
  /// never rewrites history.
  final Map<String, UnreadImageReason>? unreadImages;

  /// A user message that was spoken, not typed: asked again (↻,
  /// «Riprova») it stays a conversation, as it was the first time.
  bool get isSpoken => role == 'user' && intent == kSpokenIntent;

  /// A user message a phone wrote while its device could not run the
  /// agent: asked again from the PC (↻) it stays a conversation.
  bool get isFromPhone => role == 'user' && intent == kPhoneIntent;

  /// A message added to the run in progress ([kMidRunIntent]).
  bool get isMidRun => role == 'user' && intent == kMidRunIntent;

  /// A message that opens a turn: the user's, not one added to a run.
  bool get opensTurn => role == 'user' && !isMidRun;

  AiMessage({
    required this.id,
    required this.role,
    required this.content,
    required this.timestamp,
    this.isError = false,
    this.codeSnippet,
    this.filesPaths,
    this.agentId,
    this.intent,
    this.actions,
    this.reasoning,
    this.stats,
    this.task,
    this.toolArgs,
    this.interaction,
    this.unreadImages,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'role': role,
    'content': content,
    'timestamp': timestamp.toIso8601String(),
    'isError': isError,
    'codeSnippet': codeSnippet,
    'filesPaths': filesPaths,
    'agentId': agentId,
    'intent': intent,
    'actions': actions,
    'reasoning': reasoning,
    if (stats != null) 'stats': stats!.toJson(),
    if (task != null) 'task': task!.toJson(),
    if (toolArgs != null) 'toolArgs': toolArgs,
    if (interaction != null) 'interaction': interaction!.toJson(),
    if (unreadImages != null)
      'unreadImages': {
        for (final e in unreadImages!.entries) e.key: e.value.name,
      },
  };

  factory AiMessage.fromJson(Map<String, dynamic> json) => AiMessage(
    id: json['id'] as String,
    role: json['role'] as String,
    content: json['content'] as String,
    timestamp: DateTime.parse(json['timestamp'] as String),
    isError: json['isError'] as bool? ?? false,
    codeSnippet: json['codeSnippet'] as String?,
    filesPaths: (json['filesPaths'] as List?)?.cast<String>(),
    agentId: json['agentId'] as String?,
    intent: json['intent'] as String?,
    actions: (json['actions'] as List?)?.cast<String>(),
    reasoning: json['reasoning'] as String?,
    stats: AnswerStats.tryFromJson(json['stats']),
    task: AgentTaskRecord.tryFromJson(json['task']),
    toolArgs: _toolArgsFromJson(json['toolArgs']),
    interaction: InteractionRecord.fromJson(json['interaction']),
    unreadImages: _unreadImagesFromJson(json['unreadImages']),
  );
}

/// A damaged list is none: its entries match the results by position.
List<Map<String, Object?>>? _toolArgsFromJson(Object? raw) {
  if (raw is! List || raw.any((e) => e is! Map<String, Object?>)) return null;
  return raw.cast<Map<String, Object?>>();
}

/// The reasons of a saved question: a reason this build does not know is
/// dropped (a newer build's, or a damaged file); nothing left is none.
Map<String, UnreadImageReason>? _unreadImagesFromJson(Object? raw) {
  if (raw is! Map) return null;
  final byName = UnreadImageReason.values.asNameMap();
  final reasons = <String, UnreadImageReason>{
    for (final MapEntry(:key, :value) in raw.entries)
      if (key is String && value is String && byName[value] != null)
        key: byName[value]!,
  };
  return reasons.isEmpty ? null : reasons;
}

/// Splits a raw model reply into (reasoning, answer).
///
/// THINKING models wrap their chain-of-thought in `<think>…</think>` (some
/// leave the closing tag off when truncated). Returns the inner reasoning
/// (trimmed, or null if absent) and the answer with the block removed.
({String? reasoning, String answer}) splitReasoning(String raw) {
  final closed = RegExp(
    r'<think>([\s\S]*?)</think>',
    caseSensitive: false,
  ).firstMatch(raw);
  if (closed != null) {
    final reasoning = closed.group(1)!.trim();
    final answer = raw.replaceRange(closed.start, closed.end, '').trim();
    return (reasoning: reasoning.isEmpty ? null : reasoning, answer: answer);
  }
  // Unclosed <think> (truncated stream): everything after the tag is thought.
  final open = RegExp(r'<think>', caseSensitive: false).firstMatch(raw);
  if (open != null) {
    final reasoning = raw.substring(open.end).trim();
    final answer = raw.substring(0, open.start).trim();
    return (reasoning: reasoning.isEmpty ? null : reasoning, answer: answer);
  }
  return (reasoning: null, answer: raw);
}

/// The [AiMessage.intent] of a user message that was spoken.
const kSpokenIntent = 'voice';

/// The [AiMessage.intent] of a user message from a phone without the
/// permission to run the agent.
const kPhoneIntent = 'phone';

/// The [AiMessage.intent] of a user message written while the agent was
/// working: it belongs to that run, it does not open a turn of its own.
const kMidRunIntent = 'mid-run';

/// User message. [filesPaths] sono gli allegati (file e immagini) del
/// messaggio: il bubble li mostra — un invio con allegati che appare
/// come solo testo mentirebbe su cosa è partito. [spoken]: detto a voce.
/// [unreadImages]: le immagini che nessun modello ha letto, e perché.
AiMessage userMessage(
  String content, {
  List<String>? filesPaths,
  bool spoken = false,
  bool fromPhone = false,
  bool midRun = false,
  Map<String, UnreadImageReason>? unreadImages,
}) => AiMessage(
  id: newMessageId(),
  role: 'user',
  content: content,
  timestamp: DateTime.now(),
  filesPaths: filesPaths,
  intent: midRun
      ? kMidRunIntent
      : spoken
      ? kSpokenIntent
      : fromPhone
      ? kPhoneIntent
      : null,
  unreadImages: unreadImages,
);

/// Assistant message
AiMessage assistantMessage(
  String content, {
  String? codeSnippet,
  List<String>? filesPaths,
  String? agentId,
  String? intent,
  List<String>? actions,
  String? reasoning,
  AnswerStats? stats,
  AgentTaskRecord? task,
  List<Map<String, Object?>>? toolArgs,
}) => AiMessage(
  id: newMessageId(),
  role: 'assistant',
  content: content,
  timestamp: DateTime.now(),
  codeSnippet: codeSnippet,
  filesPaths: filesPaths,
  agentId: agentId,
  intent: intent,
  actions: actions,
  reasoning: reasoning,
  stats: stats,
  task: task,
  toolArgs: toolArgs,
);

/// Error message. [task]: on the report of an agent run that failed.
AiMessage errorMessage(String content, {AgentTaskRecord? task}) => AiMessage(
  id: newMessageId(),
  role: 'assistant',
  content: content,
  timestamp: DateTime.now(),
  isError: true,
  task: task,
);

var _messageSeq = 0;

/// A message id that is unique even for messages made in the same
/// millisecond. Ids were the millisecond timestamp: a question and the
/// reply that replaced its streaming placeholder could share one, and
/// finalizing the reply (or deleting a message) removed the question too.
String newMessageId() =>
    '${DateTime.now().millisecondsSinceEpoch}-${_messageSeq++}';
