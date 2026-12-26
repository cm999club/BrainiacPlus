import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// How to start an MCP server: the executable, the PATH to give it, and
/// whether it must go through the system shell (a Windows `.cmd` or `.bat`,
/// such as `npx.cmd`, that `CreateProcess` does not start by itself).
typedef McpLaunch = ({String executable, String path, bool shell});

/// The extensions Windows tries for a bare command, in order.
const _windowsExtensions = ['.exe', '.cmd', '.bat', '.com'];

/// Finds a bare MCP command that the app's own PATH misses.
///
/// Launched from the desktop menu, the app inherits the session PATH, not
/// the one `.bashrc` builds: Node from nvm, uv/pipx in ~/.local/bin and
/// cargo binaries are all missing, so `npx` failed with "command not found".
/// A bare command not on PATH is looked up in those user folders; the folder
/// that has it is prepended to the child's PATH, because `npx` itself is a
/// `#!/usr/bin/env node` script and needs `node` next to it.
///
/// On macOS an app opened from the Finder gets `/usr/bin:/bin:/usr/sbin:/sbin`
/// only: Homebrew's folders (`/opt/homebrew/bin`, `/usr/local/bin`) are
/// searched too. On Windows `PATH` is split on `;`, a command is tried with
/// `.exe`, `.cmd` and `.bat`, and a `.cmd` or `.bat` is run through the shell.
McpLaunch resolveMcpLaunch(
  String command, {
  Map<String, String>? env,
  bool Function(String path)? isExecutable,
  List<String> Function(String dir)? listDirs,
  HostOs? os,
}) {
  final host = os ?? hostOsFrom(Platform.operatingSystem);
  final windows = host == HostOs.windows;
  final environment = env ?? Platform.environment;
  final exists = isExecutable ?? (p) => File(p).existsSync();
  final list = listDirs ?? _listDirs;
  final path = _pathOf(environment, windows: windows);
  final sep = pathListSeparator(windows: windows);
  final unchanged = (executable: command, path: path, shell: false);

  if (command.contains('/') || (windows && command.contains(r'\'))) {
    return (
      executable: command,
      path: path,
      shell: windows && _isBatch(command),
    );
  }

  /// The file in [dir] that runs [command], or null.
  String? found(String dir) {
    if (!windows) return exists('$dir/$command') ? '$dir/$command' : null;
    final lower = command.toLowerCase();
    final names = _windowsExtensions.any(lower.endsWith)
        ? [command]
        : [for (final ext in _windowsExtensions) '$command$ext'];
    for (final name in names) {
      final candidate = '$dir\\$name';
      if (exists(candidate)) return candidate;
    }
    return null;
  }

  for (final dir in splitPathList(path, windows: windows)) {
    final hit = found(dir);
    if (hit == null) continue;
    // On Linux and macOS the name on PATH starts as it is. On Windows only
    // an .exe does: a .cmd needs the shell, and its full path is clearer.
    if (!windows) return unchanged;
    return (executable: hit, path: path, shell: _isBatch(hit));
  }

  final home = userHomeFrom(environment);
  final candidates = <String>[
    if (host == HostOs.macos) ...['/opt/homebrew/bin', '/usr/local/bin'],
    if (windows) ...[
      if ((environment['APPDATA'] ?? '').isNotEmpty)
        '${environment['APPDATA']}\\npm',
      if ((environment['ProgramFiles'] ?? '').isNotEmpty)
        '${environment['ProgramFiles']}\\nodejs',
      if (home != null) '$home\\.local\\bin',
      if (home != null) '$home\\.cargo\\bin',
    ] else if (home != null && home.isNotEmpty) ...[
      for (final v in (List.of(
        list('$home/.nvm/versions/node'),
      )..sort(_byVersionDesc)))
        '$v/bin',
      '$home/.local/bin',
      '$home/.cargo/bin',
      '$home/.bun/bin',
      '$home/.deno/bin',
    ],
    if (host == HostOs.linux) '/snap/bin',
  ];
  for (final dir in candidates) {
    final hit = found(dir);
    if (hit != null) {
      return (
        executable: hit,
        path: path.isEmpty ? dir : '$dir$sep$path',
        shell: windows && _isBatch(hit),
      );
    }
  }
  return unchanged;
}

/// Whether a server whose command is the bare [command] can start here: the
/// file is on PATH or in one of the folders [resolveMcpLaunch] looks in.
bool findMcpCommand(
  String command, {
  Map<String, String>? env,
  bool Function(String path)? isExecutable,
  List<String> Function(String dir)? listDirs,
  HostOs? os,
}) {
  final host = os ?? hostOsFrom(Platform.operatingSystem);
  final exists = isExecutable ?? (p) => File(p).existsSync();
  final launch = resolveMcpLaunch(
    command,
    env: env,
    isExecutable: exists,
    listDirs: listDirs,
    os: host,
  );
  if (launch.executable != command) return true;
  // Unchanged means «on PATH» on Linux and macOS, or nowhere.
  if (host == HostOs.windows) return false;
  return splitPathList(
    launch.path,
    windows: false,
  ).any((dir) => exists('$dir/$command'));
}

/// PATH from [env]; on Windows the variable is `Path` as often as `PATH`.
String _pathOf(Map<String, String> env, {required bool windows}) {
  if (!windows) return env['PATH'] ?? '';
  for (final MapEntry(:key, :value) in env.entries) {
    if (key.toUpperCase() == 'PATH') return value;
  }
  return '';
}

bool _isBatch(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.cmd') || lower.endsWith('.bat');
}

List<String> _listDirs(String dir) {
  final d = Directory(dir);
  if (!d.existsSync()) return const [];
  return [
    for (final e in d.listSync())
      if (e is Directory) e.path,
  ];
}

/// Newest first by the numbers in the folder name (v24.15.0 > v9.0.0).
int _byVersionDesc(String a, String b) {
  List<int> parts(String s) => RegExp(
    r'\d+',
  ).allMatches(s.split('/').last).map((m) => int.parse(m[0]!)).toList();
  final pa = parts(a), pb = parts(b);
  for (var i = 0; i < pa.length && i < pb.length; i++) {
    if (pa[i] != pb[i]) return pb[i].compareTo(pa[i]);
  }
  return pb.length.compareTo(pa.length);
}
