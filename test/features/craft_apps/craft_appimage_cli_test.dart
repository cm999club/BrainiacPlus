// Taking the command line out of an AppImage. The AppImage is a script that
// behaves like one: Linux and macOS only, as the apps themselves.
@TestOn('!windows')
library;

import 'dart:io';

import 'package:brainiac_plus/features/craft_apps/craft_appimage_cli.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory home;
  late File image;
  late int runs;
  final app = craftAppById('gridcraft')!;

  /// Like `--appimage-extract <path>`: the file under `squashfs-root`.
  Future<ProcessResult> extract(String exe, List<String> args, String dir) {
    runs++;
    expect(exe, image.path);
    expect(args, ['--appimage-extract', 'usr/bin/gridcraft-cli']);
    File(p.join(dir, 'squashfs-root', args.last))
      ..createSync(recursive: true)
      ..writeAsStringSync(image.readAsStringSync());
    return Future.value(ProcessResult(1, 0, '', ''));
  }

  CraftAppImageCli tool({CraftRun? run, String? bwrap}) => CraftAppImageCli(
    home: home.path,
    run: run ?? extract,
    bwrap: bwrap ?? image.path,
  );

  Future<CraftLaunch> prepare([CraftAppImageCli? t]) => (t ?? tool()).prepare(
    app,
    CraftInstall(
      version: '0.20.0',
      installation: 'user',
      kind: CraftInstallKind.appImage,
      path: image.path,
    ),
  );

  setUp(() {
    runs = 0;
    home = Directory.systemTemp.createTempSync('craft_cli_');
    addTearDown(() => home.deleteSync(recursive: true));
    image = File(p.join(home.path, 'GridCraft.AppImage'))
      ..writeAsStringSync('one');
  });

  test('takes it out once per version', () async {
    final launch = await prepare();
    expect(
      launch.cli,
      p.join(home.path, '.brainiac/craft_cli/gridcraft/gridcraft-cli'),
    );
    expect(File(launch.cli!).readAsStringSync(), 'one');
    await prepare();
    expect(runs, 1);

    image.writeAsStringSync('the new one');
    await prepare();
    expect(runs, 2);
    expect(File(launch.cli!).readAsStringSync(), 'the new one');
    // Nothing of the work is left behind.
    expect(File(launch.cli!).parent.listSync(), hasLength(2));
  });

  test('two at once share the work', () async {
    await Future.wait([prepare(), prepare()]);
    expect(runs, 1);
  });

  test('the folder of the agents, by the name of the person\'s '
      'documents', () async {
    expect(
      (await prepare()).agents,
      p.join(home.path, 'Documents/ArtCraft/Agents/GridCraft'),
    );
    File(p.join(home.path, '.config', 'user-dirs.dirs'))
      ..createSync(recursive: true)
      ..writeAsStringSync('XDG_DOCUMENTS_DIR="\$HOME/Documenti"\n');
    expect(
      (await prepare()).agents,
      p.join(home.path, 'Documenti/ArtCraft/Agents/GridCraft'),
    );
  });

  test('says why it cannot, and keeps the one it had', () async {
    final had = (await prepare()).cli!;
    image.writeAsStringSync('broken');
    await expectLater(
      prepare(tool(run: (_, _, _) async => ProcessResult(1, 1, '', ''))),
      throwsStateError,
    );
    expect(File(had).readAsStringSync(), 'one');
    // Not taken for done: the next time it tries again.
    await prepare();
    expect(File(had).readAsStringSync(), 'broken');

    await expectLater(
      prepare(tool(bwrap: p.join(home.path, 'none'))),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'why',
          contains('bubblewrap'),
        ),
      ),
    );
    image.deleteSync();
    await expectLater(prepare(), throwsStateError);
  });
}
