import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:path/path.dart' as p;

import '../setup/io/setup_process.dart';
import '../setup/io/zip_entry.dart';
import '../setup/setup_files.dart';
import 'package_service.dart';
import 'tool_downloads.dart';

/// Brings a tool of `kToolDownloads` into the person's folder on Linux, and
/// on a Mac the ones with a file for it:
/// the maker's archive, checked against its SHA-256, unpacked in a folder
/// of its own and linked in `~/.local/bin`, where terminals and the app
/// look. No administrator, and nothing the person put there is touched.
class ToolDownloadInstaller {
  ToolDownloadInstaller({
    required this.home,
    bool? arm,
    bool? mac,
    SetupProcessRunner run = runSetupProcess,
    SetupFetcher fetch = fetchSetupFile,
  }) : arm =
           arm ??
           const [Abi.linuxArm64, Abi.macosArm64].contains(Abi.current()),
       mac = mac ?? Platform.isMacOS,
       _run = run,
       _fetch = fetch;

  final String home;
  final bool arm;
  final bool mac;
  final SetupProcessRunner _run;
  final SetupFetcher _fetch;

  String _in(String relative) => p.joinAll([home, ...relative.split('/')]);
  String get _bin => _in('.local/bin');
  String get _tools => _in(kToolsFolder);

  /// The version of [id] the app brought here, read from where its link
  /// points; null when it is somebody else's, or missing.
  String? versionHere(String id) {
    final tool = toolDownloadFor(id);
    if (tool == null || tool.programs.isEmpty) return null;
    final link = Link(p.join(_bin, tool.programs.keys.first));
    if (!link.existsSync()) return null;
    final target = link.targetSync();
    if (!p.isWithin(_tools, target)) return null;
    final folder = p.split(p.relative(target, from: _tools)).first;
    final prefix = '${tool.id}-';
    return folder.startsWith(prefix) ? folder.substring(prefix.length) : null;
  }

  /// Installs every one of [ids], one after the other.
  Future<PackageActionResult> install(
    Iterable<String> ids, {
    void Function(double? done)? onProgress,
    SetupCancel? cancel,
  }) async {
    final done = <String>[];
    try {
      for (final id in ids) {
        final tool = toolDownloadFor(id);
        if (tool == null) throw SetupFailure('Non conosco «$id».');
        await _one(tool, onProgress ?? (_) {}, cancel);
        done.add('${tool.name} ${tool.version}');
      }
    } on SetupCancelled {
      return const PackageActionResult(
        ok: false,
        message: 'Annullato: non ho installato niente.',
      );
    } on SetupFailure catch (e) {
      return PackageActionResult(ok: false, message: e.message);
    } on FileSystemException catch (e) {
      return PackageActionResult(
        ok: false,
        message:
            'Non riesco a scrivere in ${e.path ?? home}: '
            '${e.osError?.message ?? e.message}.',
      );
    } on ProcessException catch (e) {
      return PackageActionResult(
        ok: false,
        message: 'Non riesco ad avviare ${e.executable}.',
      );
    }
    return PackageActionResult(
      ok: true,
      message: done.length == 1
          ? '${done.single} installato.'
          : 'Installati: ${done.join(', ')}.',
    );
  }

  Future<void> _one(
    ToolDownload tool,
    void Function(double? done) report,
    SetupCancel? cancel,
  ) async {
    final file = tool.fileFor(arm: arm, mac: mac);
    if (file == null) {
      throw SetupFailure('${tool.name} non c\'è per questo processore.');
    }
    // Everything that would stop it, before a download of minutes.
    for (final program in tool.programs.keys) {
      _refuseForeign(program);
    }
    final place = _in(tool.place);
    if (tool.folder != null &&
        tool.archive != ToolArchive.rustup &&
        FileSystemEntity.typeSync(place, followLinks: false) !=
            FileSystemEntityType.notFound) {
      // The version is here, whole: what is missing is that it is the one
      // in use.
      if (tool.links.isNotEmpty) return _ownLinks(tool);
      throw SetupFailure('$place c\'è già: non lo tocco.');
    }
    await _refuseFullDisk(file);

    report(0);
    // Under its own name: rustup-init reads it to know what it is.
    final work = p.join(_tools, '.lavoro', '${tool.id}-${tool.version}');
    await _folder(work);
    final archive = p.join(work, p.basename(Uri.parse(file.url).path));
    await _fetch(
      file,
      archive,
      cancel: cancel,
      onProgress: (have, total) => report(total == null ? null : have / total),
    );
    // Unpacking has no percentage.
    report(null);
    cancel?.check();
    if (tool.archive == ToolArchive.rustup) {
      await _rustup(archive, cancel);
    } else {
      await _unpack(tool, archive, place, cancel);
      await _link(tool, place);
      await _ownLinks(tool);
    }
    await Directory(work).delete(recursive: true);
  }

  /// A command of the same name the app did not put there stays: the person
  /// chose it.
  void _refuseForeign(String program) {
    final path = p.join(_bin, program);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return;
    if (type == FileSystemEntityType.link &&
        p.isWithin(_tools, Link(path).targetSync())) {
      return;
    }
    throw SetupFailure(
      '$path c\'è già e non l\'ha messo BrainiacPlus: lo lascio com\'è.',
    );
  }

  /// The archive and what comes out of it, about four times as much.
  Future<void> _refuseFullDisk(SetupFile file) async {
    final df = await _run(mac ? '/bin/df' : '/usr/bin/df', ['-Pk', home]);
    final cells = df.tail.split('\n').last.trim().split(RegExp(r'\s+'));
    final free = df.exitCode == 0 && cells.length > 3
        ? int.tryParse(cells[3])
        : null;
    if (free == null) return;
    final need = file.bytes * 5;
    if (free * 1024 >= need) return;
    String gb(int bytes) =>
        (bytes / 1e9).toStringAsFixed(1).replaceAll('.', ',');
    throw SetupFailure(
      'Non c\'è spazio: servono circa ${gb(need)} GB, ne restano '
      '${gb(free * 1024)}.',
    );
  }

  /// Creates [dir] inside the home, never through a link.
  Future<void> _folder(String dir) async {
    for (var d = dir; p.isWithin(home, d); d = p.dirname(d)) {
      if (FileSystemEntity.isLinkSync(d)) {
        throw SetupFailure('$d è un link: non ci scrivo.');
      }
    }
    await Directory(dir).create(recursive: true);
  }

  Future<void> _must(
    String what,
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    SetupCancel? cancel,
  }) async {
    final r = await _run(
      executable,
      args,
      environment: environment,
      cancel: cancel,
      timeout: const Duration(minutes: 30),
    );
    if (r.exitCode != 0) {
      throw SetupFailure(
        '$what: ${r.tail.isEmpty ? 'codice ${r.exitCode}' : r.tail}',
      );
    }
  }

  Future<void> _unpack(
    ToolDownload tool,
    String archive,
    String place,
    SetupCancel? cancel,
  ) async {
    // Beside its place, renamed only when whole.
    final part = Directory('$place.part');
    if (part.existsSync()) {
      // Blood's own library comes in folders nobody may write in.
      if (tool.links.isNotEmpty) {
        await _must('chmod', '/bin/chmod', ['-R', 'u+w', part.path]);
      }
      await part.delete(recursive: true);
    }
    await _folder(part.path);
    if (tool.archive == ToolArchive.wheel) {
      final bytes = await File(archive).readAsBytes();
      for (final MapEntry(key: name, value: inside) in tool.programs.entries) {
        final program = readZipEntry(bytes, '/scripts/$name');
        if (program == null) {
          throw SetupFailure('Il pacchetto di ${tool.name} non è come atteso.');
        }
        final to = p.join(part.path, inside);
        await File(to).writeAsBytes(program, flush: true);
        await _must('chmod', '/bin/chmod', ['755', to]);
      }
    } else {
      final tar = [
        '/usr/bin/tar',
        '/bin/tar',
        '/usr/local/bin/tar',
      ].firstWhere((t) => File(t).existsSync(), orElse: () => '');
      if (tar.isEmpty) {
        throw const SetupFailure('Manca tar: non posso aprire l\'archivio.');
      }
      if (tool.archive == ToolArchive.tarXz &&
          !File('/usr/bin/xz').existsSync()) {
        throw const SetupFailure(
          'Manca xz per aprire l\'archivio: installa «xz-utils» (o «xz») e '
          'riprova.',
        );
      }
      await _must('${tool.name} non si apre', tar, [
        tool.archive == ToolArchive.tarXz ? '-xJf' : '-xzf',
        archive,
        if (!tool.flat) '--strip-components=1',
        '--no-same-owner',
        '-C',
        part.path,
      ], cancel: cancel);
    }
    for (final inside in tool.programs.values) {
      if (!File(p.join(part.path, inside)).existsSync()) {
        throw SetupFailure('Il pacchetto di ${tool.name} non è come atteso.');
      }
    }
    if (tool.links.isNotEmpty) {
      // Blood refuses a toolchain others could write in, and the archive
      // takes the person's umask.
      await _must('chmod', '/bin/chmod', ['-R', 'go-w', part.path]);
    }
    if (tool.id == 'node') {
      // `npm install -g` puts its commands in ~/.local/bin, not in a
      // versioned folder no PATH knows.
      await File(
        p.join(part.path, 'lib', 'node_modules', 'npm', 'npmrc'),
      ).writeAsString('prefix=\${HOME}/.local\n');
    }
    // The same version again: this one is whole, that one may not be.
    final old = Directory(place);
    if (tool.folder == null && old.existsSync()) {
      await old.delete(recursive: true);
    }
    await part.rename(place);
  }

  Future<void> _link(ToolDownload tool, String place) async {
    if (tool.programs.isEmpty) return;
    await _folder(_bin);
    for (final MapEntry(key: name, value: inside) in tool.programs.entries) {
      _refuseForeign(name);
      final path = p.join(_bin, name);
      // Made beside and renamed: the command is never missing for a moment.
      final fresh = Link('$path.brainiac-new');
      if (FileSystemEntity.isLinkSync(fresh.path)) fresh.deleteSync();
      await fresh.create(p.join(place, inside));
      await fresh.rename(path);
    }
    // The versions this one replaces, which nothing points to any more.
    final named = RegExp('^${RegExp.escape(tool.id)}-\\d[\\d.]*\$');
    for (final d in Directory(_tools).listSync(followLinks: false)) {
      if (d is Directory &&
          d.path != place &&
          named.hasMatch(p.basename(d.path))) {
        await d.delete(recursive: true);
      }
    }
  }

  /// The links of [ToolDownload.links]. One that is there stays, unless it
  /// names an older version than this: the person asked for this one, and
  /// the older stays installed beside it.
  Future<void> _ownLinks(ToolDownload tool) async {
    for (final MapEntry(key: name, value: target) in tool.links.entries) {
      final path = _in(name);
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type != FileSystemEntityType.notFound) {
        if (type != FileSystemEntityType.link) continue;
        final now = Link(path).targetSync();
        if (!_olderVersion(p.basename(now), p.basename(target))) continue;
      }
      await _folder(p.dirname(path));
      final fresh = Link('$path.brainiac-new');
      if (FileSystemEntity.isLinkSync(fresh.path)) fresh.deleteSync();
      await fresh.create(target);
      await fresh.rename(path);
    }
  }

  /// Whether [a] and [b] are both `v1.2.3` and [a] comes first.
  static bool _olderVersion(String a, String b) {
    final shape = RegExp(r'^v(\d+)\.(\d+)\.(\d+)$');
    final x = shape.firstMatch(a);
    final y = shape.firstMatch(b);
    if (x == null || y == null) return false;
    for (var i = 1; i <= 3; i++) {
      final d = int.parse(x.group(i)!) - int.parse(y.group(i)!);
      if (d != 0) return d < 0;
    }
    return false;
  }

  Future<void> _rustup(String program, SetupCancel? cancel) async {
    await _must('chmod', '/bin/chmod', ['755', program]);
    await _must(
      'Rust non si è installato',
      program,
      const [
        '-y',
        // The person's shell files stay as they are: the app looks in
        // ~/.cargo/bin by itself.
        '--no-modify-path',
        '--default-toolchain',
        'stable',
        '--profile',
        'default',
      ],
      environment: {
        'RUSTUP_INIT_SKIP_PATH_CHECK': 'yes',
        'CARGO_HOME': _in('.cargo'),
        'RUSTUP_HOME': _in('.rustup'),
      },
      cancel: cancel,
    );
  }
}
