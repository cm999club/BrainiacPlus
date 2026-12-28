import 'package:brainiac_plus/features/ai_assistant/tool_activity/operation_words.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String line(String tool, [Map<String, Object?> args = const {}]) =>
      describeOperation(tool, args).line;

  test('a runner shows the command, not itself', () {
    expect(
      line('command_run', {
        'id': 'object.createEllipse',
        'params': {'x': 480, 'y': 120},
      }),
      'object create ellipse · x 480 · y 120',
    );
    expect(line('execute', {'command': 'page_add'}), 'page add');
    expect(line('command_run'), 'command run');
  });

  test('code says its Blender operators, its comment or its first line', () {
    String code(String c) => describeOperation('run', {'code': c}).target;
    expect(
      code('import bpy\nbpy.ops.mesh.cube_add()\nbpy.ops.mesh.cube_add()'),
      'mesh.cube_add',
    );
    expect(
      code(
        [for (final o in 'abcde'.split('')) 'bpy.ops.object.$o()'].join('\n'),
      ),
      'object.a, object.b, object.c +2',
    );
    expect(code('import bpy\n# Moves the lamp\nx = 1'), 'Moves the lamp');
    expect(code('import bpy\nx = 1'), 'x = 1');
    expect(code('import bpy'), 'import bpy');
  });

  test('the name wins, then up to four plain values', () {
    expect(line('open', {'size': 3, 'path': 'a.svg'}), 'open · a.svg');
    expect(
      line('go', {'a': 1, 'b': true, 'c': [], 'd': 'x', 'e': 2, 'f': 3}),
      'go · a 1 · b true · d x · e 2',
    );
  });

  test('a secret argument never shows, a long one is cut', () {
    expect(
      line('login', {'user': 'ada', 'password': 'p', 'apiKey': 'k'}),
      'login · user ada',
    );
    final cut = describeOperation('open', {'path': 'x' * 300}).target;
    expect(cut.length, lessThanOrEqualTo(90));
    expect(cut, endsWith('…'));
  });
}
