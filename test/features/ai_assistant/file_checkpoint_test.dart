import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/file_checkpoint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  late Directory store;
  setUp(() {
    project = Directory.systemTemp.createTempSync('cp_project');
    store = Directory(
      '${Directory.systemTemp.createTempSync('cp_store').path}/run1',
    );
  });
  tearDown(() {
    project.deleteSync(recursive: true);
    if (store.parent.existsSync()) store.parent.deleteSync(recursive: true);
  });

  test('an agent run is undone: edits reverted to the ORIGINAL, created '
      'files removed, untouched files left alone', () async {
    final existing = File('${project.path}/a.dart')..writeAsStringSync('v0');
    final untouched = File('${project.path}/keep.dart')
      ..writeAsStringSync('mine');
    final exec = AgentToolExecutor(
      workspaceRoot: project.path,
      runCommand: (_) async => ProcessRunResult.ok(''),
    );
    final checkpoint = FileCheckpoint(id: 'run1', store: store);
    exec.checkpoint = checkpoint;

    await exec.execute(
      const AgentToolCall(
        tool: ToolType.editFile,
        path: 'a.dart',
        oldText: 'v0',
        newText: 'v1',
      ),
    );
    await exec.execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'a.dart',
        content: 'v2',
      ),
    );
    await exec.execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'new/b.dart',
        content: 'created',
      ),
    );
    expect(existing.readAsStringSync(), 'v2');
    expect(checkpoint.length, 2);
    expect(File('${store.path}/manifest.json').existsSync(), isTrue);

    final touched = await checkpoint.restore();
    expect(touched, hasLength(2));
    expect(existing.readAsStringSync(), 'v0');
    expect(File('${project.path}/new/b.dart').existsSync(), isFalse);
    expect(untouched.readAsStringSync(), 'mine');
    expect(store.existsSync(), isFalse);
  });

  test('plan mode writes nothing, so it records nothing', () async {
    File('${project.path}/a.dart').writeAsStringSync('v0');
    final exec = AgentToolExecutor(
      workspaceRoot: project.path,
      runCommand: (_) async => ProcessRunResult.ok(''),
      readOnly: true,
    );
    final checkpoint = FileCheckpoint(id: 'run1', store: store);
    exec.checkpoint = checkpoint;
    await exec.execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'a.dart',
        content: 'x',
      ),
    );
    expect(checkpoint.isEmpty, isTrue);
  });

  group('load from disk (undo after an app restart)', () {
    test('a saved checkpoint reloads and restores like the original', () async {
      final a = File('${project.path}/a.dart')..writeAsStringSync('v0');
      final b = File('${project.path}/b.dart');
      final first = FileCheckpoint(id: 'run1', store: store);
      await first.capture(a);
      await first.capture(b);
      a.writeAsStringSync('v1');
      b.writeAsStringSync('new');

      // A new process: only the folder is known.
      final loaded = await FileCheckpoint.load(store);
      expect(loaded, isNotNull);
      expect(loaded!.id, 'run1');
      expect(loaded.length, 2);

      await loaded.restore();
      expect(a.readAsStringSync(), 'v0');
      expect(b.existsSync(), isFalse);
    });

    test('no folder, or no manifest: null', () async {
      expect(await FileCheckpoint.load(store), isNull);
      store.createSync(recursive: true);
      expect(await FileCheckpoint.load(store), isNull);
    });

    test('a corrupt manifest is null, never a partial restore', () async {
      store.createSync(recursive: true);
      File('${store.path}/manifest.json').writeAsStringSync('{"files": 3');
      expect(await FileCheckpoint.load(store), isNull);
    });
  });

  test(
    'a restore that breaks half-way says each file it put back and '
    'names the project file it could not write; what is done stays done',
    () async {
      final a = File('${project.path}/a.dart')..writeAsStringSync('v0');
      final sub = Directory('${project.path}/sub')..createSync();
      final b = File('${sub.path}/b.dart')..writeAsStringSync('w0');
      final checkpoint = FileCheckpoint(id: 'run1', store: store);
      await checkpoint.capture(a);
      await checkpoint.capture(b);
      a.writeAsStringSync('v1');
      // Al posto della cartella di b, un file: b non si rimette.
      sub.deleteSync(recursive: true);
      File(sub.path).writeAsStringSync('not a folder');

      final heard = <String>[];
      await expectLater(
        checkpoint.restore(onRestored: heard.add),
        throwsA(
          isA<FileSystemException>().having((e) => e.path, 'path', b.path),
        ),
      );
      expect(heard, [a.path]);
      expect(a.readAsStringSync(), 'v0');
      // Il punto di ripristino resta, per riprovare.
      expect(store.existsSync(), isTrue);
    },
  );
}
