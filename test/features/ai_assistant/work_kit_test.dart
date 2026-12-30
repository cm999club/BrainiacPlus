import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/work_kit.dart';
import 'package:flutter_test/flutter_test.dart';

const _full = WorkKit(
  servers: [
    KitServer(name: 'My Agenda!', tools: ['read'], mode: KitServerMode.ask),
    KitServer(name: 'calendar', mode: KitServerMode.auto),
  ],
  whatsapp: KitWhatsapp(chats: [(id: 'g@g.us', name: 'Group')], write: true),
  skills: [KitSkill.project('a', '/p'), KitSkill.prompt('b', 'calendar')],
  owner: 'Evenings',
);

void main() {
  test('a kit comes back from JSON as it was', () {
    final json = jsonEncode(_full);
    final back = WorkKit.fromJson(jsonDecode(json))!;
    expect(jsonEncode(back), json);
    expect(back.readable, isTrue);
    expect(WorkKit.fromJson(null), isNull);
  });

  test('a kit that does not read lets nothing through', () {
    for (final bad in <Object?>[
      'text',
      const <String, Object?>{},
      const {'version': 2},
      const {
        'version': 1,
        'servers': [
          {'name': 'x', 'mode': 'whatever'},
        ],
      },
      const {
        'version': 1,
        'servers': [
          {'name': ' ', 'mode': 'auto'},
        ],
      },
      const {
        'version': 1,
        'whatsapp': {'chats': 'all', 'write': true},
      },
      const {
        'version': 1,
        'skills': [
          {'name': 'x'},
        ],
      },
    ]) {
      final kit = WorkKit.fromJson(bad)!;
      expect(kit.readable, isFalse, reason: '$bad');
      expect(kit.isEmpty, isFalse);
      expect(kit.allowsServer('x'), isFalse);
      expect(kit.allowsTool('x', 'y'), isFalse);
      // Saved again, it does not turn into an empty choice.
      expect(WorkKit.fromJson(kit.toJson())!.readable, isFalse);
    }
  });

  test('only the chosen servers and tools, by slug', () {
    expect(_full.allowsTool('My-Agenda-', 'read'), isTrue);
    expect(_full.allowsTool('My-Agenda-', 'delete'), isFalse);
    expect(_full.allowsTool('calendar', 'anything'), isTrue);
    expect(_full.allowsServer('other'), isFalse);
    expect(_full.modeOf('calendar'), KitServerMode.auto);
    expect(_full.modeOf('other'), isNull);
  });

  test('skills alone leave the servers as they were', () {
    const kit = WorkKit(skills: [KitSkill.project('a', '/p')]);
    expect(kit.limitsServers, isFalse);
    expect(kit.allowsServer('any'), isTrue);
    expect(kit.builtInTools, isNull);
  });

  test('beside other people\'s messages no tool can carry them out', () {
    final tools = _full.builtInTools!;
    for (final t in [
      ToolType.run,
      ToolType.fetch,
      ToolType.search,
      ToolType.github,
      ToolType.remember,
      ToolType.schedule,
    ]) {
      expect(tools, isNot(contains(t)));
    }
    expect(tools, containsAll([ToolType.readFile, ToolType.mcp]));
  });

  test('the queue\'s file keeps the kit, and refuses a broken one', () {
    final task = BackgroundTask(
      id: 'bgtask:1',
      prompt: 'x',
      status: TaskStatus.queued,
      planMode: false,
      projectPath: null,
      createdAt: DateTime(2026, 12, 30),
      kit: _full,
    );
    final json = jsonDecode(jsonEncode(task.toJson())) as Map<String, dynamic>;
    expect(jsonEncode(BackgroundTask.fromJson(json).kit), jsonEncode(_full));
    json['kit'] = 'broken';
    expect(BackgroundTask.fromJson(json).kit!.readable, isFalse);
  });
}
