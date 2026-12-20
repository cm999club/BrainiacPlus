/// What a 400/422 from a chat-completions backend means, read from its body
/// before any parameter is blamed for it.
///
/// A backend refuses a request for three different reasons that used to
/// look the same: the prompt is larger than its context (an overflow: no
/// parameter is at fault, the caller has to send less), a parameter it does
/// not know or support (it names the key, or the feature: «does not support
/// tools»), or something it does not say. Pure Dart: the transport reads the
/// body, this decides.
library;

import '../services/local_ai_presets.dart';
import 'request_mapper.dart' show ParamGroup;

/// The verdict on a refused request.
sealed class Rejection {
  const Rejection();
}

/// The prompt exceeds the backend's context window. Nothing is at fault in
/// the request's parameters: nothing is dropped, nothing is remembered.
final class ContextOverflow extends Rejection {
  /// How many tokens the prompt had, when the backend said.
  final int? promptTokens;

  /// How many tokens the context holds, when the backend said.
  final int? contextTokens;

  const ContextOverflow({this.promptTokens, this.contextTokens});

  @override
  String toString() =>
      'ContextOverflow(prompt: $promptTokens, context: $contextTokens)';
}

/// The body names a key (or a feature) the request carried: those groups
/// are at fault, and a backend that said so once will say so again.
final class NamedParams extends Rejection {
  /// The groups the body blames: never empty, always among those sent.
  final Set<ParamGroup> groups;

  /// The sent keys the body names; a group blamed by its word alone («does
  /// not support thinking») contributes every key it sent.
  final Set<String> keys;

  const NamedParams({required this.groups, required this.keys});

  @override
  String toString() =>
      'NamedParams(${groups.map((g) => g.name).join(', ')}: '
      '${keys.join(', ')})';
}

/// A 400 whose body names nothing the request carried.
final class Anonymous extends Rejection {
  const Anonymous();

  @override
  String toString() => 'Anonymous';
}

/// A group of request parameters the transport gave up because a backend
/// refused the request, as `OllamaService.onParamsRejected` reports it: a
/// refusal is never silent (spec 2026-10-20-model-params, «Rifiuti»).
///
/// Two kinds. The backend named a key it was sent ([remembered] true): the
/// group is left out from now on for that `(url, model)`, until the user
/// asks to try again. The backend said 400 and nothing else ([remembered]
/// false): groups are given up one at a time for that request only, and the
/// next request sends them again.
final class ParamRejection {
  const ParamRejection({
    required this.at,
    required this.url,
    required this.model,
    required this.groups,
    required this.keys,
    required this.remembered,
  });

  final DateTime at;

  /// The backend that refused, as the attempt addressed it.
  final String url;
  final String model;

  /// What was given up.
  final Set<ParamGroup> groups;

  /// The keys of those groups the request carried: the ones the body named,
  /// or, for a mute 400, every key of the group.
  final Set<String> keys;

  /// Whether the backend named it, and it is left out from now on.
  final bool remembered;

  /// One sentence for the user.
  String describe() {
    final who = LocalAiPresets.labelForUrl(url);
    if (remembered) {
      final time =
          '${at.hour.toString().padLeft(2, '0')}:'
          '${at.minute.toString().padLeft(2, '0')}';
      return '$who ha rifiutato ${keys.join(', ')} alle $time: ora '
          '${keys.length == 1 ? 'lo omette' : 'li omette'}.';
    }
    return '$who ha risposto 400 senza dire perché: inviata senza '
        '${groups.map(_words).join(', ')}, solo questa volta.';
  }

  static String _words(ParamGroup g) => switch (g) {
    ParamGroup.extra => 'il JSON extra',
    ParamGroup.thinking => 'gli interruttori del ragionamento',
    ParamGroup.extensions => 'le chiavi estese del motore',
    ParamGroup.tools => 'le chiamate native agli strumenti',
  };

  @override
  String toString() =>
      'ParamRejection($url, ${groups.map((g) => g.name).join('+')}, '
      '${remembered ? 'remembered' : 'this request only'})';
}

/// How much of a body is read: an error message fits, a stray HTML page
/// does not matter past there.
const int kRejectionBodyChars = 4096;

/// Reads a refused request. Null for any status but 400 and 422: a 500 is
/// a server fault, a 404 a missing route or model, never a refusal.
///
/// [sent] is what the request carried, by group: a body that names one of
/// those keys blames its group; a key that was not sent does not count.
/// The order of the checks matters — an overflow message is looked for
/// first, so «tokens» in it can never be mistaken for a parameter.
Rejection? classifyRejection({
  required int? status,
  required String body,
  required Map<ParamGroup, Set<String>> sent,
}) {
  if (status != 400 && status != 422) return null;
  final text = body.length > kRejectionBodyChars
      ? body.substring(0, kRejectionBodyChars)
      : body;
  return _overflow(text) ?? _named(text, sent) ?? const Anonymous();
}

/// llama-server b11081: «request (70112 tokens) exceeds the available
/// context size (65536 tokens), try increasing it».
final _llamaNumbers = RegExp(
  r'request \((\d+) tokens\) exceeds the available context size \((\d+) '
  r'tokens\)',
  caseSensitive: false,
);

/// DS4: «Prompt has 70112 tokens, but the configured context size is 65536
/// tokens».
final _ds4Numbers = RegExp(
  r'prompt has (\d+) tokens, but the configured context size is (\d+) '
  r'tokens',
  caseSensitive: false,
);

/// Anthropic, as the cloud bridge passes it on: «prompt is too long: 250000
/// tokens > 200000 maximum».
final _anthropicNumbers = RegExp(
  r'prompt is too long: (\d+) tokens > (\d+) maximum',
  caseSensitive: false,
);

/// OpenAI and vLLM: «This model's maximum context length is 128000 tokens.
/// However, you requested 130112 tokens (128112 in the messages, …)».
final _openAiContext = RegExp(
  r'maximum context length is (\d+) tokens',
  caseSensitive: false,
);
final _openAiMessages = RegExp(
  r'\((\d+) in the messages',
  caseSensitive: false,
);
final _openAiRequested = RegExp(
  r'requested (\d+) tokens',
  caseSensitive: false,
);

/// The phrases that say «the prompt does not fit», one per backend.
const _overflowMarks = [
  'exceed_context_size_error', // llama-server, the error type
  'exceeds the available context size', // llama-server, the message
  'but the configured context size is', // DS4
  'prompt exceeds context', // DS4, short form
  'context_length_exceeded', // OpenAI, the error code
  'maximum context length', // OpenAI and vLLM, the message
  'prompt is too long', // Anthropic, through the cloud bridge
];

ContextOverflow? _overflow(String text) {
  final lower = text.toLowerCase();
  if (!_overflowMarks.any(lower.contains)) return null;
  for (final pattern in [_llamaNumbers, _ds4Numbers, _anthropicNumbers]) {
    final m = pattern.firstMatch(text);
    if (m != null) {
      return ContextOverflow(
        promptTokens: int.tryParse(m.group(1)!),
        contextTokens: int.tryParse(m.group(2)!),
      );
    }
  }
  final context = _openAiContext.firstMatch(text)?.group(1);
  final prompt =
      _openAiMessages.firstMatch(text)?.group(1) ??
      _openAiRequested.firstMatch(text)?.group(1);
  return ContextOverflow(
    promptTokens: prompt == null ? null : int.tryParse(prompt),
    contextTokens: context == null ? null : int.tryParse(context),
  );
}

/// A key a body can name that lives inside a sent one: `enable_thinking`
/// is the field of `chat_template_kwargs` a backend reads («invalid type
/// for "enable_thinking"»).
const _nestedKeys = {
  ParamGroup.thinking: {'enable_thinking'},
};

/// The phrase a body uses to refuse a whole group without naming a key:
/// «does not support thinking», «does not support tools» (also «tool
/// calling», «tool_calls are not supported»). Anchored on the refusal, never
/// on the bare word: Ollama interpolates the full model name into the
/// message («registry.ollama.ai/library/llama3-groq-tool-use:latest does
/// not support thinking»), and a name that carries «tool» or «thinking» is
/// not a refusal of it.
final _groupPhrases = {
  ParamGroup.thinking: _refusalOf('thinking'),
  ParamGroup.tools: _refusalOf('tools?|tool[ _]?calls?|tool[ _]?calling'),
};

/// A word that continues a model name is not the feature: «groq-tool»,
/// «library/tools», «Thinking-2507».
const _notInName = r'(?<![\w/:.-])';

/// «does not support … `noun`» within one clause, or «`noun` [is|are] not
/// supported».
RegExp _refusalOf(String noun) => RegExp(
  r'\b(?:does not|doesn.t|do not|don.t) support\b[^.\n]{0,24}?'
  '$_notInName(?:$noun)'
  r'\b|'
  '$_notInName(?:$noun)'
  r'\b\s*(?:is|are)?\s*(?:not supported|unsupported)\b',
  caseSensitive: false,
);

NamedParams? _named(String text, Map<ParamGroup, Set<String>> sent) {
  final groups = <ParamGroup>{};
  final keys = <String>{};
  for (final MapEntry(key: group, value: sentKeys) in sent.entries) {
    if (sentKeys.isEmpty) continue;
    final named = {
      for (final key in sentKeys)
        if (_namesKey(text, key)) key,
    };
    final nested = _nestedKeys[group] ?? const <String>{};
    final blamed =
        nested.any((key) => _namesKey(text, key)) ||
        (_groupPhrases[group]?.hasMatch(text) ?? false);
    if (named.isEmpty && !blamed) continue;
    groups.add(group);
    // A group blamed by its word alone («does not support thinking») omits
    // every key it sent.
    keys.addAll(named.isEmpty ? sentKeys : named);
  }
  return groups.isEmpty ? null : NamedParams(groups: groups, keys: keys);
}

/// Whether [text] names [key] as a whole identifier: `tools` in «does not
/// support tools» or «tools[0]», not in «my_tools_x».
bool _namesKey(String text, String key) => RegExp(
  '(?<![A-Za-z0-9_])${RegExp.escape(key)}(?![A-Za-z0-9_])',
  caseSensitive: false,
).hasMatch(text);
