import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/cloud/project_env_store.dart';
import 'package:brainiac_plus/core/services/trusted_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

String _mode(String path) =>
    (FileStat.statSync(path).mode & 0x1ff).toRadixString(8);

void main() {
  late Directory project;

  setUp(() {
    project = Directory.systemTemp.createTempSync('env_store');
  });
  tearDown(() => project.deleteSync(recursive: true));

  group('writeProjectEnv', () {
    test('un .env nuovo nasce solo del suo proprietario (600)', () async {
      await writeProjectEnv(
        project.path,
        ProjectEnvFile.empty.withValue('ANTHROPIC_API_KEY', 'sk-ant-test-a'),
      );
      final file = projectEnvFile(project.path);
      expect(file.readAsStringSync(), 'ANTHROPIC_API_KEY=sk-ant-test-a\n');
      expect(_mode(file.path), '600');
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    });

    test('un .env che esiste tiene i suoi permessi', () async {
      final file = projectEnvFile(project.path)..writeAsStringSync('A=1\n');
      Process.runSync('chmod', ['644', file.path]);
      await writeProjectEnv(
        project.path,
        readProjectEnvSync(project.path).withValue('A', '2'),
      );
      expect(file.readAsStringSync(), 'A=2\n');
      expect(_mode(file.path), '644');
    });
  });

  test('readProjectEnvSync: senza file è vuoto', () {
    expect(readProjectEnvSync(project.path).entries, isEmpty);
  });

  // Review of e788f740, evr5-fuzz-non-utf8-env-read-empty: one byte that is
  // not UTF-8 (a Latin-1 accent saved by Notepad) left the .env empty for
  // every reader, while node reads every variable, the byte as U+FFFD.
  test('un byte che non è UTF-8 si legge come lo legge node', () {
    projectEnvFile(project.path).writeAsBytesSync([
      ...'# perch'.codeUnits, 0xE9, 0x0A, // é in Latin-1
      ...'ANTHROPIC_API_KEY=sk-ant-test-latin1\n'.codeUnits,
      ...'CITY=Forl'.codeUnits, 0xEC, 0x0A,
      ...'# l'.codeUnits, 0x92, ...'ultima\n'.codeUnits, // ’ in cp1252
    ]);
    final env = readProjectEnvSync(project.path);
    expect(env.valueOf('ANTHROPIC_API_KEY'), 'sk-ant-test-latin1');
    expect(env.valueOf('CITY'), 'Forl�');
    expect(
      ProjectKeyReader(project.path).keyFor('ANTHROPIC_API_KEY'),
      'sk-ant-test-latin1',
    );
    // A writer still refuses it: writing it back would turn those bytes
    // into U+FFFD for good.
    expect(
      () => readProjectEnvForWrite(project.path),
      throwsA(isA<ProjectEnvUnreadable>()),
    );
  });

  group('ProjectKeyReader', () {
    test('legge la chiave, e la rilegge quando il file cambia', () async {
      final file = projectEnvFile(project.path)
        ..writeAsStringSync('ANTHROPIC_API_KEY=sk-ant-test-old\n');
      final reader = ProjectKeyReader(project.path);
      expect(reader.keyFor('ANTHROPIC_API_KEY'), 'sk-ant-test-old');

      // La persona cambia la chiave a metà run (Review Focus 1): un'altra
      // dimensione e un'altra data di modifica.
      file.writeAsStringSync('ANTHROPIC_API_KEY=sk-ant-test-newer-key\n');
      file.setLastModifiedSync(DateTime.now().add(const Duration(seconds: 2)));
      expect(reader.keyFor('ANTHROPIC_API_KEY'), 'sk-ant-test-newer-key');
    });

    test('senza .env, o senza la variabile, non c\'è chiave', () {
      final reader = ProjectKeyReader(project.path);
      expect(reader.keyFor('ANTHROPIC_API_KEY'), isNull);
      projectEnvFile(project.path).writeAsStringSync('ALTRO=1\n');
      expect(reader.keyFor('ANTHROPIC_API_KEY'), isNull);
    });

    test('un valore vuoto non è una chiave', () {
      projectEnvFile(project.path).writeAsStringSync('ANTHROPIC_API_KEY=\n');
      expect(ProjectKeyReader(project.path).keyFor('ANTHROPIC_API_KEY'), null);
    });

    test('l\'ambiente del processo non conta mai', () {
      // La chiave viene solo dal .env del progetto: un'ANTHROPIC_API_KEY
      // esportata nella shell di BrainiacPlus non accende nulla.
      final reader = ProjectKeyReader(project.path);
      expect(reader.keyFor('PATH'), isNull);
      expect(Platform.environment['PATH'], isNotNull);
    });
  });

  test('il file temporaneo nasce già privato', () async {
    String? mode;
    await writeProjectEnv(
      project.path,
      ProjectEnvFile.empty.withValue('ANTHROPIC_API_KEY', 'sk-ant-test-b'),
      onTemp: (tmp) => mode = _mode(tmp.path),
    );
    expect(mode, '600');
  });

  /// The temporary files a write left in the project.
  List<String> leftovers() => [
    for (final e in project.listSync())
      if (p.basename(e.path).startsWith(projectEnvTempPrefix))
        p.basename(e.path),
  ];

  // Security review of 2026-11-23, R1: the temporary file gets a new
  // random name, is created only where nothing is (never through a link),
  // with its final mode from the first moment, and is written through the
  // file that was created: nothing opens its path a second time.
  group('il file temporaneo', () {
    late Directory outside;
    setUp(() => outside = Directory.systemTemp.createTempSync('env_tmp_out'));
    tearDown(() => outside.deleteSync(recursive: true));

    test('un collegamento al suo posto non riceve niente', () async {
      final loot = File('${outside.path}/loot')..writeAsStringSync('prima\n');
      final planted = Link('${project.path}/${projectEnvTempPrefix}prova')
        ..createSync(loot.path);
      await expectLater(
        writeProjectEnv(
          project.path,
          ProjectEnvFile.empty.withValue('ANTHROPIC_API_KEY', 'sk-ant-test-r1'),
          tempSuffix: 'prova',
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(loot.readAsStringSync(), 'prima\n');
      expect(FileSystemEntity.isLinkSync(planted.path), isTrue);
      expect(projectEnvFile(project.path).existsSync(), isFalse);
    });

    test(
      'scambiato con un collegamento prima della rinomina: si ferma',
      () async {
        final loot = File('${outside.path}/loot')..writeAsStringSync('prima\n');
        await expectLater(
          writeProjectEnv(
            project.path,
            ProjectEnvFile.empty.withValue(
              'ANTHROPIC_API_KEY',
              'sk-ant-test-r1',
            ),
            onTemp: (tmp) {
              tmp.deleteSync();
              Link(tmp.path).createSync(loot.path);
            },
          ),
          throwsA(isA<FileSystemException>()),
        );
        expect(loot.readAsStringSync(), 'prima\n');
      },
    );

    test('nasce col modo del .env che sostituisce', () async {
      final file = projectEnvFile(project.path)..writeAsStringSync('A=1\n');
      Process.runSync('chmod', ['644', file.path]);
      String? mode;
      await writeProjectEnv(
        project.path,
        readProjectEnvSync(project.path).withValue('A', '2'),
        onTemp: (tmp) => mode = _mode(tmp.path),
      );
      expect(mode, '644');
      expect(_mode(file.path), '644');
      expect(file.readAsStringSync(), 'A=2\n');
    });

    test('ogni scrittura ne usa uno nuovo, e non ne resta nessuno', () async {
      final names = <String>[];
      for (final value in ['1', '2']) {
        await writeProjectEnv(
          project.path,
          ProjectEnvFile.empty.withValue('A', value),
          onTemp: (tmp) => names.add(p.basename(tmp.path)),
        );
      }
      expect(names.toSet(), hasLength(2));
      expect(names.every((n) => n.startsWith(projectEnvTempPrefix)), isTrue);
      expect(leftovers(), isEmpty);
    });

    test('una scrittura fallita non lascia file temporanei', () async {
      await expectLater(
        writeProjectEnv(
          project.path,
          ProjectEnvFile.empty.withValue('ANTHROPIC_API_KEY', 'sk-ant-test-d'),
          onTemp: (_) => throw const FileSystemException('disco pieno'),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(leftovers(), isEmpty);
    });
  });

  // Security review of 2026-11-23, R7: a .env with another name (a hard
  // link to a shared file) is refused like a symbolic link: a write would
  // give this project a copy and leave the shared file behind.
  test('un .env collegamento fisico: chi scrive si ferma', () async {
    final outside = Directory.systemTemp.createTempSync('env_hard');
    addTearDown(() => outside.deleteSync(recursive: true));
    final shared = File('${outside.path}/shared.env')
      ..writeAsStringSync('SHARED=1\n');
    final file = projectEnvFile(project.path);
    Process.runSync('ln', [shared.path, file.path]);
    String inode(String path) =>
        (Process.runSync('stat', [
                  ...(Platform.isMacOS ? ['-f', '%i'] : ['-c', '%i']),
                  path,
                ]).stdout
                as String)
            .trim();
    await expectLater(
      refuseHardLinkedEnv(project.path),
      throwsA(isA<ProjectEnvIsHardLink>()),
    );
    await expectLater(
      writeProjectEnv(
        project.path,
        readProjectEnvSync(project.path).withValue('A', '2'),
      ),
      throwsA(isA<ProjectEnvIsHardLink>()),
    );
    expect(shared.readAsStringSync(), 'SHARED=1\n');
    expect(inode(file.path), inode(shared.path));
  });

  test('un .env con un nome solo, o nessun .env, si scrive', () async {
    await refuseHardLinkedEnv(project.path);
    projectEnvFile(project.path).writeAsStringSync('A=1\n');
    await refuseHardLinkedEnv(project.path);
  });

  // F8 with R1's names (and W5a, W5b): .env.tmp is not the writer's any
  // more. Whatever sits there stays as it is, and the .env is written.
  group('.env.tmp resta com\'è', () {
    late File file;
    setUp(
      () => file = projectEnvFile(project.path)..writeAsStringSync('A=1\n'),
    );

    Future<void> write() => writeProjectEnv(
      project.path,
      readProjectEnvSync(project.path).withValue('A', '2'),
    );

    test('una cartella con dentro dei file', () async {
      final folder = Directory('${project.path}/.env.tmp')..createSync();
      final notes = File('${folder.path}/notes.txt')..writeAsStringSync('mie');
      await write();
      expect(notes.readAsStringSync(), 'mie');
      expect(file.readAsStringSync(), 'A=2\n');
    });

    test('una cartella vuota', () async {
      final folder = Directory('${project.path}/.env.tmp')..createSync();
      await write();
      expect(folder.existsSync(), isTrue);
      expect(file.readAsStringSync(), 'A=2\n');
    });

    test('un collegamento che non porta a niente', () async {
      final missing = '${project.path}/../manca-${p.basename(project.path)}';
      final link = Link('${project.path}/.env.tmp')..createSync(missing);
      await write();
      expect(FileSystemEntity.isLinkSync(link.path), isTrue);
      expect(File(missing).existsSync(), isFalse);
      expect(file.readAsStringSync(), 'A=2\n');
    });

    test('un collegamento a un file del progetto', () async {
      final readme = File('${project.path}/README.md')
        ..writeAsStringSync('# Leggimi\n');
      Link('${project.path}/.env.tmp').createSync(readme.path);
      await write();
      expect(readme.readAsStringSync(), '# Leggimi\n');
      expect(FileSystemEntity.isLinkSync(file.path), isFalse);
      expect(file.readAsStringSync(), 'A=2\n');
    });
  });

  // Security review of 2026-11-23, F5: a .env that is a link is neither
  // replaced by a copy nor written through.
  group('un .env collegamento', () {
    late Directory outside;
    setUp(() => outside = Directory.systemTemp.createTempSync('env_shared'));
    tearDown(() => outside.deleteSync(recursive: true));

    test('chi scrive si ferma e sa dove punta', () async {
      final shared = File('${outside.path}/shared.env')
        ..writeAsStringSync('A=1\n');
      final link = Link(projectEnvFile(project.path).path)
        ..createSync(shared.path);
      expect(
        () => readProjectEnvForWrite(project.path),
        throwsA(
          isA<ProjectEnvIsLink>().having(
            (e) => e.target,
            'target',
            shared.path,
          ),
        ),
      );
      await expectLater(
        writeProjectEnv(project.path, ProjectEnvFile.parse('A=2\n')),
        throwsA(isA<ProjectEnvIsLink>()),
      );
      expect(shared.readAsStringSync(), 'A=1\n');
      expect(FileSystemEntity.isLinkSync(link.path), isTrue);
    });

    test('anche quando non porta a niente', () async {
      final missing = '${outside.path}/manca.env';
      Link(projectEnvFile(project.path).path).createSync(missing);
      expect(
        () => readProjectEnvForWrite(project.path),
        throwsA(isA<ProjectEnvIsLink>()),
      );
      await expectLater(
        writeProjectEnv(project.path, ProjectEnvFile.parse('A=2\n')),
        throwsA(isA<ProjectEnvIsLink>()),
      );
      expect(File(missing).existsSync(), isFalse);
    });
  });

  // The live .env is touched only by the rename (security review of
  // 2026-11-23, F1): a write that fails half-way keeps the old file whole.
  test('una scrittura fallita lascia il .env di prima com\'era', () async {
    const before = 'PORT=3000\nANTHROPIC_API_KEY=sk-ant-test-old\n';
    final file = projectEnvFile(project.path)..writeAsStringSync(before);
    await expectLater(
      writeProjectEnv(
        project.path,
        readProjectEnvSync(
          project.path,
        ).withValue('ANTHROPIC_API_KEY', 'sk-ant-test-new'),
        onTemp: (_) => throw const FileSystemException('disco pieno'),
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(file.readAsStringSync(), before);
    expect(File('${file.path}.tmp').existsSync(), isFalse);
  });
  // Review of 7a8aa9c6, vault-1-temp-leftovers: the temporary files have
  // random names, so one left behind was never found again.
  group('i file temporanei di una scrittura', () {
    List<String> temps(String name) => [
      for (final e in project.listSync())
        if (p.basename(e.path).startsWith('$name$brainiacTempMark'))
          p.basename(e.path),
    ];

    tearDown(() => debugTrustedBinDirs = null);

    test(
      'un dd che si ferma a metà non lascia il suo',
      () async {
        final bin = Directory(p.join(project.path, 'bin'))..createSync();
        final dd = File(p.join(bin.path, 'dd'))
          ..writeAsStringSync('#!/bin/sh\n/usr/bin/dd "\$@"\nexit 1\n');
        Process.runSync('chmod', ['755', dd.path]);
        debugTrustedBinDirs = [bin.path];
        await expectLater(
          replaceFileSafely(project.path, '.env.age', 'cipher', mode: 0x1a4),
          throwsA(isA<FileSystemException>()),
        );
        expect(temps('.env.age'), isEmpty);
        expect(File(p.join(project.path, '.env.age')).existsSync(), isFalse);
      },
      skip: Platform.isMacOS
          ? 'no dd on macOS: the app writes through its own descriptor'
          : false,
    );

    test('quelli lasciati da un crash vanno alla scrittura dopo', () async {
      final old = File(p.join(project.path, '.env.age${brainiacTempMark}old'))
        ..writeAsStringSync('cipher');
      old.setLastModifiedSync(
        DateTime.now().subtract(const Duration(minutes: 5)),
      );
      final fresh = File(
        p.join(project.path, '.env.age${brainiacTempMark}fresh'),
      )..writeAsStringSync('cipher');
      final outside = File(p.join(project.path, 'outside'))
        ..writeAsStringSync('keep');
      Link(
        p.join(project.path, '.env.age${brainiacTempMark}link'),
      ).createSync(outside.path);
      await replaceFileSafely(project.path, '.env.age', 'new', mode: 0x1a4);
      expect(old.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
      // A link was never one of ours: it stays, and nothing goes through.
      expect(
        FileSystemEntity.isLinkSync(
          p.join(project.path, '.env.age${brainiacTempMark}link'),
        ),
        isTrue,
      );
      expect(outside.readAsStringSync(), 'keep');
      expect(File(p.join(project.path, '.env.age')).readAsStringSync(), 'new');
    });
  });
}
