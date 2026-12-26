import 'package:path/path.dart' as p;

import 'host_os_kind.dart';

/// How to start `npx`: the program and the arguments before npx's own.
typedef NpxLaunch = ({String executable, List<String> prefix});

/// `npx` on the person's PATH ([pathEnv]; Node is often under `~/.nvm`),
/// or null without Node. On Windows `npx` is a `.cmd`, which only a shell
/// runs: the app runs `node.exe` with npm's own `npx-cli.js` beside it
/// instead, so no shell reads the arguments.
NpxLaunch? findNpx({
  required HostOs os,
  required String pathEnv,
  required bool Function(String path) exists,
}) {
  final windows = os == HostOs.windows;
  final style = windows ? p.windows : p.posix;
  for (final dir in pathEnv.split(windows ? ';' : ':')) {
    if (dir.isEmpty || !style.isAbsolute(dir)) continue;
    if (windows) {
      final node = '$dir\\node.exe';
      final cli = '$dir\\node_modules\\npm\\bin\\npx-cli.js';
      if (exists(node) && exists(cli)) {
        return (executable: node, prefix: [cli]);
      }
      continue;
    }
    final f = p.posix.join(dir, 'npx');
    if (exists(f)) return (executable: f, prefix: const []);
  }
  return null;
}
