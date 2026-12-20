import 'dart:io';

import 'package:brainiac_plus/core/services/desktop/gnome_extension.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// gsettings and gnome-extensions as a list in memory.
class _FakeShell {
  _FakeShell({this.enabled = const []});

  List<String> enabled;

  /// A Wayland shell that has not read the folder yet refuses by name.
  bool knowsExtension = true;
  bool userExtensionsOff = false;
  final calls = <String>[];

  Future<ProcessResult> run(String tool, List<String> args) async {
    calls.add('$tool ${args.join(' ')}');
    if (tool == 'gsettings' && args.last == 'disable-user-extensions') {
      return ProcessResult(0, 0, '$userExtensionsOff\n', '');
    }
    if (tool == 'gsettings' && args.first == 'get') {
      final value = enabled.isEmpty
          ? '@as []'
          : '[${enabled.map((u) => "'$u'").join(', ')}]';
      return ProcessResult(0, 0, '$value\n', '');
    }
    if (tool == 'gsettings' && args.first == 'set') {
      enabled = [
        for (final m in RegExp(r"'([^']*)'").allMatches(args.last)) m.group(1)!,
      ];
      return ProcessResult(0, 0, '', '');
    }
    if (tool == 'gnome-extensions') {
      if (!knowsExtension) return ProcessResult(0, 1, '', 'does not exist');
      if (args.first == 'enable' && !enabled.contains(args.last)) {
        enabled = [...enabled, args.last];
      }
      if (args.first == 'disable') {
        enabled = [
          for (final u in enabled)
            if (u != args.last) u,
        ];
      }
      return ProcessResult(0, 0, '', '');
    }
    return ProcessResult(0, 127, '', '');
  }
}

void main() {
  late Directory root;
  late String bundle;
  late String install;

  setUp(() {
    root = Directory.systemTemp.createTempSync('gnome_ext_test');
    bundle = p.join(root.path, 'bundle', kGnomeExtensionUuid);
    install = p.join(root.path, 'home', 'extensions', kGnomeExtensionUuid);
    Directory(bundle).createSync(recursive: true);
    for (final name in kGnomeExtensionFiles) {
      File(p.join(bundle, name)).writeAsStringSync('v1 $name');
    }
  });

  tearDown(() => root.deleteSync(recursive: true));

  GnomeExtension ext(_FakeShell shell, {bool hasShell = true}) =>
      GnomeExtension(
        bundleDir: bundle,
        installDir: install,
        run: shell.run,
        hasShell: () => hasShell,
      );

  test('without GNOME Shell there is nothing to offer', () async {
    final shell = _FakeShell();
    final status = await ext(shell, hasShell: false).read();
    expect(status.state, GnomeExtensionState.unavailable);
    expect(shell.calls, isEmpty);
  });

  test('a bundle without the files offers nothing', () async {
    File(p.join(bundle, 'extension.js')).deleteSync();
    final status = await ext(_FakeShell()).read();
    expect(status.state, GnomeExtensionState.unavailable);
  });

  test('install copies the four files and switches it on', () async {
    final shell = _FakeShell(enabled: ['other@example.org']);
    final x = ext(shell);
    expect((await x.read()).state, GnomeExtensionState.notInstalled);

    expect(await x.install(), isNull);

    for (final name in kGnomeExtensionFiles) {
      expect(File(p.join(install, name)).readAsStringSync(), 'v1 $name');
    }
    expect(
      Directory(install).listSync().map((e) => p.basename(e.path)).toSet(),
      kGnomeExtensionFiles.toSet(),
    );
    final status = await x.read();
    expect(status.state, GnomeExtensionState.installed);
    expect(status.enabled, isTrue);
    expect(shell.enabled, ['other@example.org', kGnomeExtensionUuid]);
  });

  test('a shell that has not seen the folder: the list is written', () async {
    final shell = _FakeShell(enabled: ['other@example.org'])
      ..knowsExtension = false;
    expect(await ext(shell).install(), isNull);
    expect(shell.enabled, ['other@example.org', kGnomeExtensionUuid]);
  });

  test('a newer bundle makes the installed one outdated', () async {
    final shell = _FakeShell();
    final x = ext(shell);
    await x.install();
    File(p.join(bundle, 'extension.js')).writeAsStringSync('v2');

    expect((await x.read()).state, GnomeExtensionState.outdated);
    expect(await x.install(), isNull);
    expect((await x.read()).state, GnomeExtensionState.installed);
    expect(File(p.join(install, 'extension.js')).readAsStringSync(), 'v2');
  });

  test('installed and switched off is said', () async {
    final shell = _FakeShell();
    final x = ext(shell);
    await x.install();
    shell.enabled = [];
    final status = await x.read();
    expect(status.state, GnomeExtensionState.installed);
    expect(status.enabled, isFalse);
  });

  test('GNOME\'s switch for every user extension is reported', () async {
    final shell = _FakeShell();
    final x = ext(shell);
    await x.install();
    expect((await x.read()).userExtensionsOff, isFalse);
    shell.userExtensionsOff = true;
    final status = await x.read();
    expect(status.userExtensionsOff, isTrue);
    expect(status.enabled, isTrue);
  });

  test('remove takes only its files and leaves the others listed', () async {
    final shell = _FakeShell(enabled: ['other@example.org']);
    final x = ext(shell);
    await x.install();
    File(p.join(install, 'mine.txt')).writeAsStringSync('keep');

    expect(await x.remove(), isNull);

    expect(shell.enabled, ['other@example.org']);
    expect(File(p.join(install, 'mine.txt')).existsSync(), isTrue);
    for (final name in kGnomeExtensionFiles) {
      expect(File(p.join(install, name)).existsSync(), isFalse);
    }
  });

  test('remove deletes the folder when nothing else is in it', () async {
    final shell = _FakeShell()..knowsExtension = false;
    final x = ext(shell);
    await x.install();
    expect(await x.remove(), isNull);
    expect(Directory(install).existsSync(), isFalse);
    expect(shell.enabled, isEmpty);
    expect((await x.read()).state, GnomeExtensionState.notInstalled);
  });

  test('a link in place of the folder is refused', () async {
    final elsewhere = Directory(p.join(root.path, 'elsewhere'))..createSync();
    Directory(p.dirname(install)).createSync(recursive: true);
    Link(install).createSync(elsewhere.path);

    final shell = _FakeShell();
    expect(await ext(shell).install(), contains('is a link'));
    expect(elsewhere.listSync(), isEmpty);
    expect(shell.enabled, isEmpty);
    expect(await ext(shell).remove(), contains('is a link'));
  });

  test('forThisApp: bundle beside the executable, the person\'s data', () {
    final x = GnomeExtension.forThisApp(
      environment: {'HOME': '/home/me'},
      executable: '/opt/brainiac/brainiac_plus',
    );
    expect(
      x.bundleDir,
      '/opt/brainiac/data/gnome-extension/$kGnomeExtensionUuid',
    );
    expect(
      x.installDir,
      '/home/me/.local/share/gnome-shell/extensions/$kGnomeExtensionUuid',
    );
    final y = GnomeExtension.forThisApp(
      environment: {'HOME': '/home/me', 'XDG_DATA_HOME': '/data'},
      executable: '/opt/brainiac/brainiac_plus',
    );
    expect(y.installDir, '/data/gnome-shell/extensions/$kGnomeExtensionUuid');
  });

  test('the bundle carries every file the app installs', () {
    final cmake = File('linux/CMakeLists.txt').readAsStringSync();
    expect(cmake, contains('set(GNOME_EXTENSION_UUID "$kGnomeExtensionUuid")'));
    for (final name in kGnomeExtensionFiles) {
      expect(cmake, contains('/$name"'), reason: name);
    }
    for (final name in kGnomeExtensionFiles.where((n) => n != 'icon.png')) {
      expect(
        File('linux/gnome-extension/$kGnomeExtensionUuid/$name').existsSync(),
        isTrue,
      );
    }
  });
}
