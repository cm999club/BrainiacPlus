import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final example = RegExp(r'Example arguments: (\{.*?\})(?: —|$)');

  Map<String, String> descriptions() => {
    for (final t in AgentToolSchemas.all)
      (t['function'] as Map)['name'] as String:
          (t['function'] as Map)['description'] as String,
  };

  test('the tools whose arguments go wrong most carry one example', () {
    final d = descriptions();
    for (final name in ['read_file', 'grep', 'edit_file', 'run']) {
      expect(d[name], contains('Example arguments: {'), reason: name);
    }
  });

  test('every example is JSON with only the arguments of its tool', () {
    for (final t in AgentToolSchemas.all) {
      final f = t['function'] as Map;
      final match = example.firstMatch(f['description'] as String);
      if (match == null) continue;
      final args = jsonDecode(match.group(1)!) as Map<String, dynamic>;
      final known = ((f['parameters'] as Map)['properties'] as Map).keys;
      expect(known, containsAll(args.keys), reason: '${f['name']}');
      final required = ((f['parameters'] as Map)['required'] as List);
      expect(args.keys, containsAll(required), reason: '${f['name']}');
    }
  });
}
