// The tools the app unpacks itself on Linux: tar, chmod and links are real,
// only the download is made up. A Mac and Windows never use it.
@TestOn('linux')
library;

import 'dart:io';

import 'package:brainiac_plus/core/platform/tool_download_installer.dart';
import 'package:brainiac_plus/core/platform/tool_downloads.dart';
import 'package:brainiac_plus/core/setup/io/setup_process.dart';
import 'package:brainiac_plus/core/setup/setup_files.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late String home;
  late List<String> asked;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tool-dl-');
    home = '${tmp.path}/home';
    Directory(home).createSync();
    asked = [];
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// An archive like the maker's: one folder with the tool inside.
  Future<void> archive(
    String path,
    Map<String, String> files, {
    bool flat = false,
  }) async {
    final src = Directory('${tmp.path}/src')..createSync();
    for (final MapEntry(:key, :value) in files.entries) {
      File('${src.path}/tool-1/$key')
        ..createSync(recursive: true)
        ..writeAsStringSync(value);
      Process.runSync('/bin/chmod', ['755', '${src.path}/tool-1/$key']);
    }
    final r = Process.runSync('tar', [
      '-czf',
      path,
      '-C',
      flat ? '${src.path}/tool-1' : src.path,
      if (flat) ...files.keys else 'tool-1',
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    src.deleteSync(recursive: true);
  }

  ToolDownloadInstaller installer(
    Map<String, String> files, {
    bool arm = false,
    int freeKb = 1 << 40,
    bool flat = false,
    bool mac = false,
  }) => ToolDownloadInstaller(
    home: home,
    arm: arm,
    mac: mac,
    fetch: (file, path, {onProgress, cancel}) async {
      asked.add(file.url);
      onProgress?.call(1, 2);
      await archive(path, files, flat: flat);
      onProgress?.call(2, 2);
    },
    run:
        (
          exe,
          args, {
          stdin,
          environment,
          workingDirectory,
          onLine,
          cancel,
          timeout,
        }) async {
          if (exe == (mac ? '/bin/df' : '/usr/bin/df')) {
            return (exitCode: 0, tail: 'head\n/dev/x 1 1 $freeKb 1% /');
          }
          return runSetupProcess(exe, args, environment: environment);
        },
  );

  const go = {'bin/go': '#!/bin/sh\necho go', 'bin/gofmt': '#!/bin/sh\n'};

  test('unpacks, links the commands, and says its version', () async {
    final steps = <double?>[];
    final i = installer(go);
    final r = await i.install(['go'], onProgress: steps.add);
    expect(r.ok, isTrue, reason: r.message);
    expect(steps, [0, .5, 1, null]);
    final version = kToolDownloads['go']!.version;
    expect(
      Link('$home/.local/bin/go').targetSync(),
      '$home/$kToolsFolder/go-$version/bin/go',
    );
    expect(i.versionHere('go'), version);
    expect(Process.runSync('$home/.local/bin/go', []).stdout, 'go\n');
    // Nothing of the work stays.
    expect(Directory('$home/$kToolsFolder/.lavoro').listSync(), isEmpty);
  });

  test('a newer version takes the place of the old one', () async {
    final old = File('$home/$kToolsFolder/go-1.0/bin/go')
      ..createSync(recursive: true);
    Directory('$home/$kToolsFolder/go-mine').createSync();
    Directory('$home/.local/bin').createSync(recursive: true);
    Link('$home/.local/bin/go').createSync(old.path);
    final i = installer(go);
    expect(i.versionHere('go'), '1.0');
    expect((await i.install(['go'])).ok, isTrue);
    expect(i.versionHere('go'), kToolDownloads['go']!.version);
    expect(old.existsSync(), isFalse);
    // Not a name the app gives.
    expect(Directory('$home/$kToolsFolder/go-mine').existsSync(), isTrue);
  });

  test('a command the person put there stays, before any download', () async {
    final mine = File('$home/.local/bin/go')
      ..createSync(recursive: true)
      ..writeAsStringSync('mine');
    final i = installer(go);
    final r = await i.install(['go']);
    expect(r.ok, isFalse);
    expect(r.message, contains('lo lascio'));
    expect(asked, isEmpty);
    expect(mine.readAsStringSync(), 'mine');
    expect(i.versionHere('go'), isNull);
  });

  test('an archive with no folder around its files', () async {
    final i = installer({
      'obscura': '#!/bin/sh\necho obscura',
      'obscura-worker': '#!/bin/sh\n',
    }, flat: true);
    final r = await i.install(['obscura']);
    expect(r.ok, isTrue, reason: r.message);
    final tool = kToolDownloads['obscura']!;
    expect(i.versionHere('obscura'), tool.version);
    expect(Process.runSync('$home/.local/bin/obscura', []).stdout, 'obscura\n');
    // Its helper stays beside it, not among the person's commands.
    expect(File('$home/${tool.place}/obscura-worker').existsSync(), isTrue);
    expect(Link('$home/.local/bin/obscura-worker').existsSync(), isFalse);
  });

  group('a language that keeps its versions side by side', () {
    const files = {'blood': '#!/bin/sh\necho blood', 'blood-dev': ''};
    final version = kToolDownloads['blood']!.version;
    String target(String link) => Link('$home/.blood/$link').targetSync();

    test('is laid out as its own installer does', () async {
      final r = await installer(files, flat: true).install(['blood']);
      expect(r.ok, isTrue, reason: r.message);
      expect(target('default'), 'toolchains/v$version');
      expect(Process.runSync('$home/.blood/bin/blood', []).stdout, 'blood\n');
      expect(target('bin/blood-dev'), '../default/blood-dev');
      final mode = Directory(
        '$home/.blood/toolchains/v$version',
      ).statSync().mode;
      expect(mode & 0x12, 0, reason: 'nobody else may write in it');
    });

    test('an older one stays beside it, a newer one stays in use', () async {
      final old = Directory('$home/.blood/toolchains/v0.0.1')
        ..createSync(recursive: true);
      final link = Link('$home/.blood/default')
        ..createSync('toolchains/v0.0.1');
      expect(
        (await installer(files, flat: true).install(['blood'])).ok,
        isTrue,
      );
      expect(old.existsSync(), isTrue);
      expect(target('default'), 'toolchains/v$version');

      // Ours is here already: nothing to download.
      asked.clear();
      link
        ..deleteSync()
        ..createSync('toolchains/v999.0.0');
      final again = await installer(files, flat: true).install(['blood']);
      expect(again.ok, isTrue, reason: again.message);
      expect(asked, isEmpty);
      expect(target('default'), 'toolchains/v999.0.0');
    });

    test('a Mac has its own archive, one with Intel has none', () async {
      final intel = await installer(files, mac: true).install(['blood']);
      expect(intel.message, contains('questo processore'));
      expect(asked, isEmpty);
      final r = await installer(
        files,
        flat: true,
        mac: true,
        arm: true,
      ).install(['blood']);
      expect(r.ok, isTrue, reason: r.message);
      expect(asked.single, contains('macos-arm64'));
    });
  });

  test('a Flutter folder of the person stays', () async {
    Directory('$home/flutter').createSync();
    final r = await installer(const {}).install(['flutter']);
    expect(r.ok, isFalse);
    expect(r.message, contains('non lo tocco'));
    expect(asked, isEmpty);
  });

  test('an archive that is not what it should be installs nothing', () async {
    final r = await installer({'bin/other': ''}).install(['go']);
    expect(r.ok, isFalse);
    expect(r.message, contains('non è come atteso'));
    expect(Link('$home/.local/bin/go').existsSync(), isFalse);
  });

  test('no room, no build for this processor: said before', () async {
    final full = await installer(go, freeKb: 1000).install(['go']);
    expect(full.message, startsWith('Non c\'è spazio'));
    final arm = await installer(go, arm: true).install(['blender']);
    expect(arm.message, contains('questo processore'));
    expect(asked, isEmpty);
  });

  test('never through a link', () async {
    Directory('${tmp.path}/elsewhere').createSync();
    Directory('$home/.local').createSync();
    Link('$home/.local/share').createSync('${tmp.path}/elsewhere');
    final r = await installer(go).install(['go']);
    expect(r.ok, isFalse);
    expect(r.message, contains('è un link'));
    expect(Directory('${tmp.path}/elsewhere').listSync(), isEmpty);
  });

  test('npm puts global commands where the app looks', () async {
    final r = await installer({
      'bin/node': '',
      'bin/npm': '',
      'bin/npx': '',
      'lib/node_modules/npm/package.json': '{}',
    }).install(['npm']);
    expect(r.ok, isTrue, reason: r.message);
    final place = '$home/${kToolDownloads['node']!.place}';
    expect(
      File('$place/lib/node_modules/npm/npmrc').readAsStringSync(),
      'prefix=\${HOME}/.local\n',
    );
  });

  test('every download is https, with a fingerprint and a size', () {
    for (final t in kToolDownloads.values) {
      for (final SetupFile f in [t.x64, ?t.arm, ?t.macArm]) {
        expect(f.url, startsWith('https://'), reason: t.id);
        expect(f.sha256, matches(RegExp(r'^[0-9a-f]{64}$')), reason: t.id);
        expect(f.bytes, greaterThan(0), reason: t.id);
      }
    }
  });
}
