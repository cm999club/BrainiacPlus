/// The programs the app hands a secret to (`age`, `age-keygen` and `dd`
/// get it on stdin) or asks about a key file (`stat`, `chmod`) come from
/// folders only root writes (post-merge review vault-6). Found through
/// PATH, the first program of that name would run: on this machine PATH
/// starts with ~/.local/bin, which any run, `pip` or `npm` can write.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../platform/host_os_kind.dart';
import 'tool_env.dart';

/// System folders, written only by root and the package manager.
const List<String> kTrustedBinDirs = ['/usr/bin', '/bin', '/usr/local/bin'];

/// Where Homebrew puts programs on an Apple Silicon Mac. The person owns
/// it, not root: a program there is taken only under the Mac rule of
/// [statSaysOwnerOnly] (user's choice of 2026-12-21). On an Intel Mac
/// Homebrew uses `/usr/local/bin`, already in [kTrustedBinDirs].
const List<String> kMacBrewBinDirs = ['/opt/homebrew/bin'];

/// The folders [trustedTool] searches on [os].
List<String> trustedBinDirsFor(HostOs os) => os == HostOs.macos
    ? const [...kTrustedBinDirs, ...kMacBrewBinDirs]
    : kTrustedBinDirs;

/// The only programs [trustedTool] finds on Windows (user's choice of
/// 2026-12-21): Windows has no folder «only root writes» and no `stat` to
/// ask, so the app takes these few from the places their installers use
/// and nothing else by that road.
const Set<String> kWindowsTrustedNames = {
  'git',
  'git-lfs',
  'ssh',
  'ssh-keygen',
  'ssh-keyscan',
  'gh',
  'age',
  'age-keygen',
};

/// Where [name] may be on Windows, in the order tried: Git for Windows
/// (`cmd`, `mingw64\bin`, `usr\bin`) and the GitHub CLI under the Program
/// Files folders, which only an administrator writes, then the folder where
/// winget links the programs it installs for the person (age). Empty for a
/// name outside [kWindowsTrustedNames].
List<String> windowsTrustedCandidates(String name, Map<String, String> env) {
  if (!kWindowsTrustedNames.contains(name)) return const [];
  String? v(String key) {
    for (final MapEntry(key: k, :value) in env.entries) {
      if (k.toUpperCase() == key.toUpperCase() && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  final roots = <String>{
    ?v('ProgramFiles'),
    ?v('ProgramW6432'),
    ?v('ProgramFiles(x86)'),
    r'C:\Program Files',
  };
  final local = v('LOCALAPPDATA');
  return [
    for (final root in roots) ...[
      '$root\\Git\\cmd\\$name.exe',
      '$root\\Git\\mingw64\\bin\\$name.exe',
      '$root\\Git\\usr\\bin\\$name.exe',
      '$root\\GitHub CLI\\$name.exe',
    ],
    if (local != null) '$local\\Microsoft\\WinGet\\Links\\$name.exe',
  ];
}

/// For tests: the folders [trustedTool] searches when it is given none, in
/// place of [kTrustedBinDirs], taken without the owner check (a test's
/// temporary folder is its own); and, past the test's own HOME and PATH,
/// the only folders [untrustedCopyOf] looks in, so that what the machine
/// has installed changes no test. Null in the app.
List<String>? debugTrustedBinDirs;

/// The path of [name] in the first of [dirs] that holds it as a program
/// only root can change; null when none does, or when [name] is not a plain
/// program name. A link there counts (`/usr/bin/dd` may point into
/// coreutils), but the file it reaches, every folder above that file, and
/// [dirs]' folder itself must be root's and writable by root alone (review
/// of 7a8aa9c6, vault-6-missing-and-link-trust): «only root writes there»
/// is checked, not assumed. [rootOnly] answers that for a list of paths;
/// by default `/usr/bin/stat` reads owner and mode.
String? trustedTool(
  String name, {
  List<String>? dirs,
  bool Function(List<String> paths)? rootOnly,
}) {
  if (name.isEmpty || name.contains('/') || name == '.' || name == '..') {
    return null;
  }
  final forTest = dirs == null ? debugTrustedBinDirs : null;
  final os = hostOsFrom(Platform.operatingSystem);
  if (os == HostOs.windows && dirs == null && forTest == null) {
    for (final path in windowsTrustedCandidates(name, Platform.environment)) {
      if (FileSystemEntity.typeSync(path) == FileSystemEntityType.file) {
        return path;
      }
    }
    return null;
  }
  final check = rootOnly ?? (forTest != null ? (_) => true : _rootOnly);
  for (final dir in dirs ?? forTest ?? trustedBinDirsFor(os)) {
    final path = '$dir/$name';
    if (FileSystemEntity.typeSync(path) != FileSystemEntityType.file) continue;
    final String real;
    try {
      real = File(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      continue;
    }
    if (check([dir, ..._withFolders(real)])) return path;
  }
  return null;
}

/// [path] and every folder above it, up to `/`.
List<String> _withFolders(String path) {
  final out = <String>[];
  for (var at = path; ; at = p.dirname(at)) {
    out.add(at);
    if (p.dirname(at) == at) return out;
  }
}

/// The answers of [_rootOnly], by the paths asked: a folder root owns does
/// not change owner while the app runs.
final Map<String, bool> _rootOnlyAnswers = {};

/// Whether each of [paths] is owned by root and writable by no group and no
/// other user, as `/usr/bin/stat` reads it (links followed). stat runs by
/// its absolute path: a /usr/bin that root does not hold leaves nothing on
/// this machine to trust anyway.
///
/// A stat that does not start (a ProcessException: EAGAIN, a full process
/// table) answers false without being remembered: the next call asks again
/// (final review of fix/run-sandbox-credentials, I2).
bool _rootOnly(List<String> paths) {
  final key = paths.join('\u0000');
  final known = _rootOnlyAnswers[key];
  if (known != null) return known;
  final os = hostOsFrom(Platform.operatingSystem);
  final ProcessResult r;
  try {
    r = (debugRootOnlyRunSync ?? Process.runSync)('/usr/bin/stat', [
      ...rootOnlyStatArgs(os),
      ...paths,
    ]);
  } on ProcessException {
    return false;
  }
  final lines = '${r.stdout}'.trim().split('\n');
  if (r.exitCode != 0 || lines.length != paths.length) {
    return _rootOnlyAnswers[key] = false;
  }
  if (lines.every(statSaysRootOnly)) return _rootOnlyAnswers[key] = true;
  if (os != HostOs.macos) return _rootOnlyAnswers[key] = false;
  // Homebrew: the person's own folders. Without their uid nothing passes,
  // and the answer is not remembered.
  final me = _ownUid();
  if (me == null) return false;
  // Only inside Homebrew's own trees: a folder of the person's anywhere
  // else (a temporary one, ~/bin) stays untrusted, as on Linux.
  for (var i = 0; i < paths.length; i++) {
    if (statSaysRootOnly(lines[i])) continue;
    if (!inMacBrewTree(paths[i]) || !statSaysOwnerOnly(lines[i], me)) {
      return _rootOnlyAnswers[key] = false;
    }
  }
  return _rootOnlyAnswers[key] = true;
}

/// Homebrew's trees on a Mac: `/opt/homebrew` (Apple Silicon) and
/// `/usr/local` (Intel). The person's own folders pass the Mac rule only
/// there.
const List<String> kMacBrewTrees = ['/opt/homebrew', '/usr/local'];

/// True when [path] is one of [kMacBrewTrees] or inside one.
bool inMacBrewTree(String path) =>
    kMacBrewTrees.any((t) => path == t || path.startsWith('$t/'));

/// The uid of the person running the app, from `/usr/bin/id -u`; null when
/// it cannot be asked.
int? _ownUid() {
  if (_ownUidAnswer != null) return _ownUidAnswer;
  try {
    final r = (debugRootOnlyRunSync ?? Process.runSync)('/usr/bin/id', ['-u']);
    if (r.exitCode != 0) return null;
    return _ownUidAnswer = int.tryParse('${r.stdout}'.trim());
  } on ProcessException {
    return null;
  }
}

int? _ownUidAnswer;

/// The arguments that make `/usr/bin/stat` print «uid mode» (octal) for
/// each path, links followed. GNU and uutils take `-c '%u %a'`; the stat of
/// macOS is BSD's and takes `-f '%u %Lp'` for the same two numbers. Without
/// this branch every tool read as untrusted on a Mac, `chmod` included, so
/// no private file there was ever narrowed to its owner.
List<String> rootOnlyStatArgs(HostOs os) => os == HostOs.macos
    ? const ['-L', '-f', '%u %Lp', '--']
    : const ['-L', '-c', '%u %a', '--'];

/// For tests: runs `/usr/bin/stat` for [_rootOnly] in place of
/// `Process.runSync`. Null in the app.
ProcessResult Function(String executable, List<String> arguments)?
debugRootOnlyRunSync;

/// Whether one line of `stat -c '%u %a'` says root owns the path and only
/// root can write it: uid 0, and no write bit for the group (0o020) or the
/// others (0o002). Its own function so each part has its test (review of
/// 90b28ea0, vault2-owner-check-coverage).
bool statSaysRootOnly(String line) {
  final parts = line.trim().split(' ');
  if (parts.length != 2 || parts.first != '0') return false;
  final mode = int.tryParse(parts[1], radix: 8);
  return mode != null && mode & 0x10 == 0 && mode & 0x02 == 0;
}

/// The Mac rule (user's choice of 2026-12-21, for Homebrew): a line of
/// `stat` passes when the path is root's or [uid]'s own, with no write bit
/// for the group or the others. A folder another account or the `admin`
/// group can write still fails, so an Intel Homebrew left group-writable
/// stays untrusted. What it gives up against root-only: a program running
/// as the person can replace the tool; on a Mac the agent's commands
/// already run without a sandbox.
bool statSaysOwnerOnly(String line, int uid) {
  final parts = line.trim().split(' ');
  if (parts.length != 2) return false;
  final owner = int.tryParse(parts.first);
  if (owner == null || (owner != 0 && owner != uid)) return false;
  final mode = int.tryParse(parts[1], radix: 8);
  return mode != null && mode & 0x10 == 0 && mode & 0x02 == 0;
}

/// The arguments that make `/usr/bin/stat` print how many names (hard
/// links) a file has: `-c %h` for GNU, `-f %l` for the BSD stat of macOS.
List<String> hardLinkStatArgs(HostOs os) =>
    os == HostOs.macos ? const ['-f', '%l', '--'] : const ['-c', '%h', '--'];

/// Where a copy of [name] is that [trustedTool] did not take: the first of
/// PATH ([path], the app's by default), the per-user toolchain folders
/// ([toolDirs]: ~/go/bin, ~/.cargo/bin…), the usual other install folders
/// (nix, linuxbrew, snap), and the system folders themselves, where a copy
/// root does not hold is refused, that holds it. Never run: for words only,
/// so a tool that reads as missing on purpose says why (reviews of 7a8aa9c6,
/// vault-6, and of 90b28ea0, vault2-age-note-path). [env] stands for the
/// environment (HOME, PATH) in tests, and [debugTrustedBinDirs] for the
/// machine's own folders.
String? untrustedCopyOf(String name, {String? path, Map<String, String>? env}) {
  final e = env ?? Platform.environment;
  final home = e['HOME'] ?? '';
  final forTest = debugTrustedBinDirs;
  final search = [
    ...(path ?? e['PATH'] ?? '').split(':'),
    ...toolDirs(env: e),
    if (home.isNotEmpty) ...['$home/.nix-profile/bin', '$home/.linuxbrew/bin'],
    if (forTest == null) ...[
      '/nix/var/nix/profiles/default/bin',
      '/home/linuxbrew/.linuxbrew/bin',
      '/snap/bin',
    ],
    ...forTest ?? kTrustedBinDirs,
  ];
  final trusted = trustedTool(name);
  for (final dir in search) {
    if (dir.isEmpty) continue;
    final candidate = '$dir/$name';
    if (candidate != trusted &&
        FileSystemEntity.typeSync(candidate) == FileSystemEntityType.file) {
      return candidate;
    }
  }
  return null;
}

/// Why `gh` reads as missing although one is installed (review of
/// 90b28ea0, publish-8854): the values of the .env go only to a gh in the
/// system folders. Null when [trustedTool] finds one, or none is anywhere.
String? untrustedGhNote({String? path, Map<String, String>? env}) {
  if (trustedTool('gh') != null) return null;
  final found = untrustedCopyOf('gh', path: path, env: env);
  if (found == null) return null;
  return "C'è $found, ma i valori del .env partono solo con un gh delle "
      'cartelle di sistema (${kTrustedBinDirs.join(', ')}), che root '
      'tiene: in un\'altra cartella potrebbe averlo messo chiunque ci '
      'scriva. Installa gh con apt (il collegamento a GitHub resta).';
}

/// `chmod MODE PATH` with the chmod [trustedTool] finds (review of
/// 7a8aa9c6, merge-5): a chmod planted earlier on PATH that does nothing
/// would leave a private file readable by others. False when there is
/// none, or it fails.
Future<bool> trustedChmod(String path, String mode) async {
  final chmod = trustedTool('chmod');
  if (chmod == null) return false;
  try {
    return (await Process.run(chmod, [mode, path])).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// [trustedChmod], waiting.
bool trustedChmodSync(String path, String mode) {
  final chmod = trustedTool('chmod');
  if (chmod == null) return false;
  try {
    return Process.runSync(chmod, [mode, path]).exitCode == 0;
  } on ProcessException {
    return false;
  }
}
