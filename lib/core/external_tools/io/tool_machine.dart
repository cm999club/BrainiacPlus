import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../services/process_runner.dart';
import '../external_tools.dart';

/// How a change ended: ok, and what to show the person.
typedef ToolOutcome = ({bool ok, String message});

/// Reads the installed versions from files, and moves the ones that live in
/// a Python environment or in a compose file. Fixed argument lists, no
/// shell; a version is checked ([isToolVersion]) before it becomes one.
class ToolMachine {
  const ToolMachine({ProcessRunner runner = const KillOnTimeoutProcessRunner()})
    : _runner = runner;

  final ProcessRunner _runner;

  /// The version of [package] in the environment at [venv], from the names
  /// of its folders: no Python starts. The same on every system: Windows
  /// keeps them in `Lib\site-packages`, the others in
  /// `lib/python3.X/site-packages`.
  Future<String?> venvVersion(String venv, String package) async {
    final folders = <Directory>[
      Directory(p.join(venv, 'Lib', 'site-packages')),
    ];
    try {
      final lib = Directory(p.join(venv, 'lib'));
      if (await lib.exists()) {
        await for (final d in lib.list(followLinks: false)) {
          if (p.basename(d.path).startsWith('python')) {
            folders.add(Directory(p.join(d.path, 'site-packages')));
          }
        }
      }
      for (final f in folders) {
        if (!await f.exists()) continue;
        final names = await f
            .list(followLinks: false)
            .map((e) => p.basename(e.path))
            .toList();
        final v = distInfoVersion(names, package);
        if (v != null) return v;
      }
    } on FileSystemException {
      // Unreadable: the page says the version is not known.
    }
    return null;
  }

  /// The text of [path]; null when it is not there or not readable.
  Future<String?> read(String path) async {
    try {
      final f = File(path);
      return await f.exists() ? await f.readAsString() : null;
    } on Object {
      return null;
    }
  }

  /// What [program] answers to `--version` («obscura 0.3.0»), when its first
  /// word is [name]; null without it, or without a version.
  Future<String?> saysVersion(String? program, String name) async {
    if (program == null) return null;
    try {
      final r = await _runner.run(program, const [
        '--version',
      ], timeout: const Duration(seconds: 10));
      final words = r.stdout.trim().split(RegExp(r'\s+'));
      return words.length > 1 && words.first == name && isToolVersion(words[1])
          ? words[1]
          : null;
    } on Object {
      return null;
    }
  }

  /// `pip install` of [packages] (`name==version`) with [python], then
  /// [after] (a tool's own setup).
  Future<ToolOutcome> pipInstall(
    String python,
    List<String> packages, {
    String? after,
  }) async {
    for (final pkg in packages) {
      if (!pkg.contains('==') || !isToolVersion(splitPin(pkg).version)) {
        return (ok: false, message: 'Versione non valida: $pkg');
      }
    }
    try {
      final r = await _runner.run(python, [
        '-I',
        '-m',
        'pip',
        'install',
        '--no-input',
        '--disable-pip-version-check',
        ...packages,
      ], timeout: const Duration(minutes: 20));
      if (!r.ok) return (ok: false, message: _tail(r.combined));
      if (after != null) {
        final s = await _runner.run(
          after,
          const [],
          timeout: const Duration(minutes: 20),
        );
        if (!s.ok) return (ok: false, message: _tail(s.combined));
      }
      return (ok: true, message: '');
    } on Object catch (e) {
      return (ok: false, message: '$e');
    }
  }

  /// Brings Blood's compiler [version] beside the ones [blood] has and makes
  /// it the one in use where a project does not name its own. Judged by what
  /// [blood] answers after: one installed elsewhere does not follow.
  Future<ToolOutcome> moveBlood(String blood, String version) async {
    if (!isToolVersion(version)) {
      return (ok: false, message: 'Versione non valida: $version');
    }
    try {
      for (final verb in const ['install', 'default']) {
        final r = await _runner.run(blood, [
          'toolchain',
          verb,
          version,
        ], timeout: const Duration(minutes: 30));
        if (!r.ok) return (ok: false, message: _tail(r.combined));
      }
    } on Object catch (e) {
      return (ok: false, message: '$e');
    }
    final now = await saysVersion(blood, 'blood');
    return now == version
        ? (ok: true, message: '')
        : (
            ok: false,
            message:
                'La $version è installata, ma $blood è ancora la '
                '${now ?? '?'}: non è quello di ~/.blood.',
          );
  }

  /// Puts [image] where [from] is in the compose file [path], only if its
  /// first line is [header] (a file of the person's stays as it is), and
  /// starts it with [docker]. If Docker refuses, the old file comes back.
  Future<ToolOutcome> moveImage({
    required String docker,
    required String path,
    required String header,
    required String from,
    required String image,
  }) async {
    final file = File(path);
    if (await FileSystemEntity.isLink(path)) {
      return (ok: false, message: '$path è un link: non lo tocco.');
    }
    final String before;
    try {
      before = await file.readAsString();
    } on Object catch (e) {
      return (ok: false, message: '$e');
    }
    if (const LineSplitter().convert(before).firstOrNull?.trim() != header) {
      return (
        ok: false,
        message: '$path non è stato scritto dall\'app: non lo tocco.',
      );
    }
    if (!before.contains(from)) {
      return (ok: false, message: '$from non è più in $path.');
    }
    try {
      await _replace(file, before.replaceAll(from, image));
      final r = await _runner.run(docker, [
        'compose',
        '-f',
        path,
        'up',
        '-d',
      ], timeout: const Duration(minutes: 20));
      if (r.ok) return (ok: true, message: '');
      await _replace(file, before);
      return (ok: false, message: _tail(r.combined));
    } on Object catch (e) {
      await _replace(file, before);
      return (ok: false, message: '$e');
    }
  }

  /// Through a temporary beside it, renamed over it.
  static Future<void> _replace(File f, String text) async {
    final tmp = File('${f.path}.tmp-${DateTime.now().microsecondsSinceEpoch}');
    await tmp.create(exclusive: true);
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(f.path);
  }

  static String _tail(String text, {int lines = 12}) {
    final all = const LineSplitter().convert(text.trim());
    return all.length <= lines
        ? all.join('\n')
        : all.sublist(all.length - lines).join('\n');
  }
}
