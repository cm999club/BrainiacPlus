/// The OpenAI chat request the transport builds, as an Anthropic Messages
/// request (spec 2026-11-20-cloud-engine-keys, §6.6). Pure Dart, no IO.
///
/// - Leading `system` messages become the `system` field. A later one
///   stays a mid-conversation system message where the API takes one (after
///   a `user` turn, and last or followed by an `assistant` turn); otherwise
///   it goes into the next `user` turn as text.
/// - Turns of the same role in a row are one turn; empty turns drop; a
///   conversation that starts with the assistant gets a minimal user turn.
/// - Images given as data URIs become base64 image blocks.
/// - Tools become `{name, description, input_schema}`, and the choice is
///   always `auto`: forced tool use is a 400 on the Claude 5.5 models.
/// - Sampling and the other OpenAI keys Claude does not take never leave;
///   only the native keys of the capability table's column pass.
library;

import 'cloud_provider.dart';

/// A translated request: the Messages body and the beta headers it needs.
class AnthropicRequest {
  const AnthropicRequest(this.body, this.betas);

  final Map<String, Object?> body;
  final List<String> betas;
}

/// The native keys the capability table's Anthropic column writes: the
/// only keys of the OpenAI body that pass as they are.
const Set<String> kAnthropicPassthroughKeys = {'thinking', 'output_config'};

const Set<String> _imageTypes = {
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
};

final RegExp _dataUri = RegExp(r'^data:([^;,]+)(;base64)?,(.*)$', dotAll: true);

const String _systemNote = '[Istruzione di sistema] ';

const Map<String, Object?> _summarizedThinking = {
  'type': 'adaptive',
  'display': 'summarized',
};

class _Turn {
  _Turn(this.role, this.blocks, {this.systemText});

  /// `user`, `assistant` or `system`.
  final String role;
  final List<Map<String, Object?>> blocks;

  /// The text of a mid-conversation system message.
  String? systemText;
}

Map<String, Object?> _text(String t) => {'type': 'text', 'text': t};

Map<String, Object?> _image(String url) {
  final m = _dataUri.firstMatch(url);
  if (m == null) {
    if (url.startsWith('https://') || url.startsWith('http://')) {
      return {
        'type': 'image',
        'source': {'type': 'url', 'url': url},
      };
    }
    return _text('[immagine non supportata]');
  }
  final media = m.group(1)!.trim().toLowerCase();
  if (m.group(2) == null || !_imageTypes.contains(media)) {
    return _text('[immagine non supportata: $media]');
  }
  return {
    'type': 'image',
    'source': {'type': 'base64', 'media_type': media, 'data': m.group(3)!},
  };
}

/// The blocks of one OpenAI content: a string or a list of parts.
List<Map<String, Object?>> _blocks(Object? content, {required bool images}) {
  if (content is String) {
    return content.trim().isEmpty ? [] : [_text(content)];
  }
  if (content is! List) return [];
  final out = <Map<String, Object?>>[];
  for (final part in content) {
    if (part is! Map) continue;
    if (part['type'] == 'text' && part['text'] is String) {
      final t = part['text'] as String;
      if (t.trim().isNotEmpty) out.add(_text(t));
    } else if (images && part['type'] == 'image_url') {
      final url = part['image_url'] is Map ? part['image_url']['url'] : null;
      if (url is String) out.add(_image(url));
    }
  }
  return out;
}

String _plainText(Object? content) {
  if (content is String) return content;
  if (content is List) {
    return [
      for (final p in content)
        if (p is Map && p['type'] == 'text' && p['text'] is String) p['text'],
    ].join('\n');
  }
  return '';
}

List<Map<String, Object?>> _messages(
  List<Object?> source,
  StringBuffer system,
) {
  var i = 0;
  // Leading system messages: the system field.
  final head = <String>[];
  for (; i < source.length; i++) {
    final m = source[i];
    if (m is! Map || m['role'] != 'system') break;
    final t = _plainText(m['content']);
    if (t.trim().isNotEmpty) head.add(t);
  }
  system.write(head.join('\n\n'));

  // The rest, as turns; consecutive system messages are one.
  final turns = <_Turn>[];
  for (; i < source.length; i++) {
    final m = source[i];
    if (m is! Map) continue;
    final role = m['role'];
    if (role == 'system') {
      final t = _plainText(m['content']);
      if (t.trim().isEmpty) continue;
      if (turns.isNotEmpty && turns.last.role == 'system') {
        turns.last.systemText = '${turns.last.systemText}\n\n$t';
      } else {
        turns.add(_Turn('system', [], systemText: t));
      }
      continue;
    }
    final asAssistant = role == 'assistant';
    final blocks = _blocks(m['content'], images: !asAssistant);
    if (blocks.isEmpty) continue;
    turns.add(_Turn(asAssistant ? 'assistant' : 'user', blocks));
  }

  // A system message stays one only where the API takes it.
  final placed = <_Turn>[];
  String? pending;
  for (var k = 0; k < turns.length; k++) {
    final t = turns[k];
    if (t.role == 'system') {
      final afterUser = placed.isNotEmpty && placed.last.role == 'user';
      final next = k + 1 < turns.length ? turns[k + 1] : null;
      if (afterUser && (next == null || next.role == 'assistant')) {
        placed.add(t);
      } else {
        pending = pending == null
            ? '$_systemNote${t.systemText}'
            : '$pending\n\n$_systemNote${t.systemText}';
      }
      continue;
    }
    if (pending != null && t.role == 'user') {
      t.blocks.insert(0, _text(pending));
      pending = null;
    }
    placed.add(t);
  }
  if (pending != null) placed.add(_Turn('user', [_text(pending)]));

  // Same role in a row: one turn.
  final merged = <_Turn>[];
  for (final t in placed) {
    if (merged.isNotEmpty && t.role != 'system' && merged.last.role == t.role) {
      merged.last.blocks.addAll(t.blocks);
    } else {
      merged.add(t);
    }
  }
  if (merged.isNotEmpty && merged.first.role != 'user') {
    merged.insert(0, _Turn('user', [_text('(inizio)')]));
  }
  return [
    for (final t in merged)
      t.role == 'system'
          ? {'role': 'system', 'content': t.systemText}
          : {'role': t.role, 'content': t.blocks},
  ];
}

List<Map<String, Object?>> _tools(Object? tools) {
  if (tools is! List) return const [];
  return [
    for (final t in tools)
      if (t is Map && t['function'] is Map)
        {
          'name': t['function']['name'],
          if (t['function']['description'] != null)
            'description': t['function']['description'],
          'input_schema':
              t['function']['parameters'] ??
              const {'type': 'object', 'properties': <String, Object?>{}},
        },
  ];
}

List<String> _stops(Object? stop) {
  final raw = stop is String ? [stop] : (stop is List ? stop : const []);
  return [
    for (final s in raw)
      if (s is String && s.trim().isNotEmpty) s,
  ];
}

/// [openAi] as a Messages request. [refusalFallback]: the project's switch
/// is on and the model has the server-side fallback.
AnthropicRequest toAnthropicRequest(
  Map<String, Object?> openAi, {
  required bool refusalFallback,
}) {
  final system = StringBuffer();
  final messages = _messages(
    openAi['messages'] is List ? openAi['messages']! as List : const [],
    system,
  );
  final tools = _tools(openAi['tools']);
  final requested = openAi['max_tokens'] ?? openAi['max_completion_tokens'];
  final maxTokens = requested is num
      ? requested.round().clamp(1, kCloudMaxOutputTokens)
      : kCloudDefaultMaxTokens;
  final stops = _stops(openAi['stop']);

  final body = <String, Object?>{
    'model': openAi['model'],
    'max_tokens': maxTokens,
    if (system.isNotEmpty) 'system': system.toString(),
    'messages': messages,
    if (tools.isNotEmpty) ...{
      'tools': tools,
      'tool_choice': const {'type': 'auto'},
    },
    if (stops.isNotEmpty) 'stop_sequences': stops,
    // The summary of the reasoning, always: the chat shows it as the local
    // models' reasoning, and it costs nothing more (thinking is billed the
    // same whatever is shown).
    'thinking': openAi['thinking'] ?? _summarizedThinking,
    for (final k in kAnthropicPassthroughKeys)
      if (k != 'thinking' && openAi[k] != null) k: openAi[k],
    'cache_control': const {'type': 'ephemeral'},
    if (refusalFallback) 'fallbacks': 'default',
    'stream': true,
  };
  return AnthropicRequest(body, [if (refusalFallback) kAnthropicFallbackBeta]);
}
