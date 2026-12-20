import 'host_os.dart';

/// The fixed directories where BrainiacPlus looks for a command-line tool,
/// in order. On macOS Homebrew comes first: `/opt/homebrew/bin` on Apple
/// Silicon, `/usr/local/bin` on Intel. The environment's `PATH` is never
/// read: a tampered `PATH` must not choose which binary runs.
List<String> toolSearchDirs(HostOs os) => switch (os) {
  HostOs.macos => const [
    '/opt/homebrew/bin',
    '/usr/local/bin',
    '/usr/bin',
    '/bin',
  ],
  // Windows has no fixed tool folders like these: every tool reads as
  // missing, and the pages say so, rather than guessing from PATH.
  HostOs.windows => const [],
  _ => const ['/usr/bin', '/usr/local/bin', '/bin'],
};

/// The absolute path of the tool [name] on [os], or null when none of
/// [toolSearchDirs] has it. A [name] that is empty or holds a `/` is
/// refused: it is a bare command name or nothing.
String? locateTool(
  String name, {
  required HostOs os,
  required bool Function(String path) exists,
}) {
  if (name.isEmpty || name.contains('/')) return null;
  for (final dir in toolSearchDirs(os)) {
    final path = '$dir/$name';
    if (exists(path)) return path;
  }
  return null;
}
