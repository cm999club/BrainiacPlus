// «Strumenti esterni» on a real Windows machine (the windows-build workflow): the
// version read from a real Python environment, a real pip move there and
// back, and a compose file replaced on disk. Skipped elsewhere.
import 'dart:io';

import 'package:brainiac_plus/core/external_tools/io/tool_machine.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('external_tools'));
  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Still held for a moment.
    }
  });

  group('on a real Windows machine', () {
    test('a Python tool moves up and comes back', () async {
      const runner = KillOnTimeoutProcessRunner();
      const machine = ToolMachine();
      final venv = p.join(dir.path, 'venv');
      final made = await runner.run('python', [
        '-m',
        'venv',
        venv,
      ], timeout: const Duration(minutes: 3));
      expect(made.ok, isTrue, reason: made.combined);
      expect(await machine.venvVersion(venv, 'pip'), isNotNull);
      final python = p.join(venv, 'Scripts', 'python.exe');
      for (final v in ['1.16.0', '1.17.0', '1.16.0']) {
        final moved = await machine.pipInstall(python, ['six==$v']);
        expect(moved.ok, isTrue, reason: moved.message);
        expect(await machine.venvVersion(venv, 'six'), v);
      }
    }, timeout: const Timeout(Duration(minutes: 8)));

    test('a compose file is replaced, and put back on a refusal', () async {
      const machine = ToolMachine();
      final file = File(p.join(dir.path, 'compose.yml'))
        ..writeAsStringSync('# ours\nimage: a/b:1\n');
      final refused = await machine.moveImage(
        docker: p.join(dir.path, 'no-docker'),
        path: file.path,
        header: '# ours',
        from: 'a/b:1',
        image: 'a/b:2',
      );
      expect(refused.ok, isFalse);
      expect(file.readAsStringSync(), '# ours\nimage: a/b:1\n');
      expect(dir.listSync(), hasLength(1));
    });
  }, skip: Platform.isWindows ? false : 'Windows only');
}
