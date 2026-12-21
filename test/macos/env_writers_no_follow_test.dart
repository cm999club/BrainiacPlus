// The link-refusing reads and appends behind the project's `.gitignore`
// and `.env`: GNU dd on Linux, the app's own descriptors on macOS (BSD dd
// lacks the flags). The same promises on both, tried on the machine under
// test; the macos-build workflow runs this folder on a real Mac.
import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/project_env_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late String dir;

  setUp(() {
    dir = Directory.systemTemp
        .createTempSync('env_writers')
        .resolveSymbolicLinksSync();
  });
  tearDown(() => Directory(dir).deleteSync(recursive: true));

  test('append creates the file, then adds to its end', () async {
    await appendFileNoFollow(dir, '.gitignore', '.env\n');
    await appendFileNoFollow(dir, '.gitignore', '.env.age\n');
    expect(File('$dir/.gitignore').readAsStringSync(), '.env\n.env.age\n');
    expect(await readFileNoFollow(dir, '.gitignore'), '.env\n.env.age\n');
  });

  test('nothing there reads as null', () async {
    expect(await readFileNoFollow(dir, '.gitignore'), isNull);
  });

  test('a link is neither read nor written through', () async {
    File('$dir/secret').writeAsStringSync('AGE-SECRET');
    Link('$dir/.gitignore').createSync('$dir/secret');
    await expectLater(
      readFileNoFollow(dir, '.gitignore'),
      throwsA(isA<FileSystemException>()),
    );
    await expectLater(
      appendFileNoFollow(dir, '.gitignore', 'x\n'),
      throwsA(isA<FileSystemException>()),
    );
    expect(File('$dir/secret').readAsStringSync(), 'AGE-SECRET');
  });
}
