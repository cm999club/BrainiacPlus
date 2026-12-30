import 'dart:io';

import 'package:path/path.dart' as p;

import 'craft_mcp.dart';
import 'craft_suite.dart';

/// Runs [executable] in [workingDirectory]; `Process.run` but for the tests.
typedef CraftRun =
    Future<ProcessResult> Function(
      String executable,
      List<String> arguments,
      String workingDirectory,
    );

Future<ProcessResult> _run(String exe, List<String> args, String dir) =>
    Process.run(
      exe,
      args,
      workingDirectory: dir,
    ).timeout(const Duration(minutes: 2));

/// The command line of an app the Launcher installed as an AppImage.
///
/// The agent talks to `<app>-cli`, which sits inside the AppImage; opening
/// the AppImage only starts the window (two apps of twelve take `--cli`).
/// So the one file is taken out, once per version, with the AppImage's own
/// `--appimage-extract`, which needs no FUSE. It lives in `~/.brainiac`:
/// there a command of the agent cannot rewrite it.
class CraftAppImageCli {
  CraftAppImageCli({
    required this.home,
    CraftRun run = _run,
    String bwrap = kCraftBwrap,
  }) : _runner = run,
       _bwrap = bwrap;

  final String home;
  final CraftRun _runner;
  final String _bwrap;

  static final _busy = <String, Future<CraftLaunch>>{};

  /// How to start the server of [app] from [install], taking the command
  /// line out when it is missing or of another version. Throws [StateError]
  /// with the reason, for the person.
  Future<CraftLaunch> prepare(CraftApp app, CraftInstall install) {
    final folder = p.join(home, '.brainiac', 'craft_cli', app.id);
    return _busy[folder] ??= _prepare(app, install, folder).whenComplete(() {
      _busy.remove(folder);
    });
  }

  Future<CraftLaunch> _prepare(
    CraftApp app,
    CraftInstall install,
    String folder,
  ) async {
    if (!File(_bwrap).existsSync()) {
      throw StateError(
        'serve bubblewrap, che tiene l\'agente nelle cartelle dei progetti: '
        'installa il pacchetto «bubblewrap» e riprova',
      );
    }
    final image = File(install.path!);
    final cli = File(p.join(folder, app.cliName));
    final programs = [
      if (app.mcp?.cliNeedsApp ?? false) File(p.join(folder, app.id)),
      cli,
    ];
    final stamp = File(p.join(folder, 'from'));
    try {
      final stat = image.statSync();
      if (stat.type != FileSystemEntityType.file) {
        throw StateError('non trovo ${image.path}');
      }
      final now =
          '${image.path}\n${stat.size}\n${stat.modified.millisecondsSinceEpoch}';
      if (programs.any((f) => !f.existsSync()) ||
          !stamp.existsSync() ||
          stamp.readAsStringSync() != now) {
        Directory(folder).createSync(recursive: true);
        for (final program in programs) {
          await _takeOut(image.path, folder, program);
        }
        stamp.writeAsStringSync(now);
      }
    } on FileSystemException catch (e) {
      throw StateError('${e.message}: ${e.path}');
    }
    return CraftLaunch.appImage(
      cli: cli.path,
      home: home,
      agents: p.join(_documents(), 'ArtCraft', 'Agents', app.name),
      hidden: [
        // The bus, the keyring and the SSH agents; then the other disks.
        for (final dir in const ['/run/user', '/mnt', '/media'])
          if (FileSystemEntity.typeSync(dir, followLinks: false) ==
              FileSystemEntityType.directory)
            dir,
      ],
      version: install.version,
    );
  }

  Future<void> _takeOut(String image, String folder, File program) async {
    final inside = 'usr/bin/${p.basename(program.path)}';
    final work = Directory(folder).createTempSync('new-');
    try {
      final r = await _runner(image, ['--appimage-extract', inside], work.path);
      final out = p.join(work.path, 'squashfs-root', inside);
      if (r.exitCode != 0 ||
          FileSystemEntity.typeSync(out, followLinks: false) !=
              FileSystemEntityType.file) {
        throw StateError('dentro ${p.basename(image)} non trovo $inside');
      }
      // Over the old one: a server still running keeps its own.
      File(out).renameSync(program.path);
    } on ProcessException catch (e) {
      throw StateError('${p.basename(image)} non parte: ${e.message}');
    } finally {
      work.deleteSync(recursive: true);
    }
  }

  /// The person's documents folder, by its name in their language.
  String _documents() {
    final usual = p.join(home, 'Documents');
    try {
      final line = RegExp(r'^XDG_DOCUMENTS_DIR="(.+)"', multiLine: true)
          .firstMatch(
            File(p.join(home, '.config', 'user-dirs.dirs')).readAsStringSync(),
          );
      final dir = line?.group(1)!.replaceFirst(r'$HOME', home);
      return dir == null || !p.isAbsolute(dir) ? usual : p.normalize(dir);
    } on FileSystemException {
      return usual;
    }
  }
}
