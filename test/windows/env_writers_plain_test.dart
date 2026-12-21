// The `.env` writers in plain mode, on a real Windows machine (the
// windows-build workflow): no dd and no descriptors there, dart:io with a
// check before. Skipped elsewhere, where the protected writers run.
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/cloud/project_env_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late String dir;
  final sep = Platform.pathSeparator;

  setUp(() {
    dir = Directory.systemTemp
        .createTempSync('env_plain')
        .resolveSymbolicLinksSync();
  });
  tearDown(() {
    try {
      Directory(dir).deleteSync(recursive: true);
    } on FileSystemException {
      // Still held for a moment.
    }
  });

  group('plain writers', () {
    test('append creates the file, then adds to its end', () async {
      await appendFileNoFollow(dir, '.gitignore', '.env\n');
      await appendFileNoFollow(dir, '.gitignore', '.env.age\n');
      expect(await readFileNoFollow(dir, '.gitignore'), '.env\n.env.age\n');
    });

    test('nothing there reads as null', () async {
      expect(await readFileNoFollow(dir, '.gitignore'), isNull);
    });

    test('a file is replaced whole, and no temporary file stays', () async {
      await replaceFileSafely(dir, '.env', 'A=1\n', mode: 0x180);
      await replaceFileSafely(dir, '.env', 'A=2\n', mode: 0x180);
      expect(File('$dir$sep.env').readAsStringSync(), 'A=2\n');
      expect(Directory(dir).listSync().length, 1);
    });

    test('a temporary name already taken is refused', () async {
      File('$dir$sep.env${brainiacTempMark}x').writeAsStringSync('theirs');
      await expectLater(
        replaceFileSafely(dir, '.env', 'A=1\n', mode: 0x180, tempSuffix: 'x'),
        throwsA(isA<FileSystemException>()),
      );
      expect(File('$dir$sep.env').existsSync(), isFalse);
    });

    test('the project .env is written and read back', () async {
      await writeProjectEnv(dir, ProjectEnvFile.parse('KEY=value\n'));
      expect(readProjectEnvForWrite(dir).serialize(), 'KEY=value\n');
    });
  }, skip: !Platform.isWindows ? 'only on Windows' : false);
}
