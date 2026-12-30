import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../../core/platform/user_home.dart';
import '../ai_assistant/mcp/mcp_server_config.dart';
import 'craft_mcp.dart';
import 'craft_suite.dart';
import 'craft_window_doors.dart';

/// Whether an agent is at work inside the open window of [app].
///
/// A Craft window that lets agents in (the person's own switch, off by
/// default) writes its port in `agent-connection.json`. The file alone
/// proves nothing: PhotoCraft can keep the session apart with the window
/// open. So this asks the kernel for a connection to that port, made or
/// just closed. Any doubt is a «no»: the card then says nothing.
///
/// Linux only, as the Craft apps are here.
Future<bool> craftWindowInUse(
  CraftApp app, {
  String? home,
  String procNetTcp = '/proc/net/tcp',
}) async {
  final base = home ?? userHomeDir();
  if (base == null) return false;
  try {
    final ports = {
      ?_opened['$base ${app.id}']?.port,
      for (final flatpak in const [true, false])
        if (craftDoorOf(app, flatpak: flatpak) case final door?)
          ?await _portIn(
            File(
              p.join(
                CraftWindowPermission(
                  app,
                  door,
                  home: base,
                  flatpak: flatpak,
                ).folder,
                'agent-connection.json',
              ),
            ),
          ),
    };
    if (ports.isEmpty) return false;
    final table = await File(procNetTcp).readAsLines();
    return ports.any((port) => connectedOnLoopback(table, port));
  } on FileSystemException {
    return false;
  }
}

Future<int?> _portIn(File file) async {
  try {
    final data = jsonDecode(await file.readAsString());
    if (data case {'port': final int port} when port > 0 && port < 65536) {
      return port;
    }
  } on FileSystemException {
    // No window lets agents in.
  } on FormatException {
    // Half written: the next call reads it again.
  }
  return null;
}

/// Whether [table] (the lines of `/proc/net/tcp`) has a connection towards
/// [port] on 127.0.0.1, open (`01`) or closed a moment ago (`06`).
bool connectedOnLoopback(List<String> table, int port) {
  final to = '0100007F:${port.toRadixString(16).toUpperCase().padLeft(4, '0')}';
  return table.any((line) {
    final cols = line.trim().split(RegExp(r'\s+'));
    return cols.length > 3 &&
        cols[2] == to &&
        (cols[3] == '01' || cols[3] == '06');
  });
}

/// Where [config] works: in the open window of its app when the person lets
/// agents in, otherwise exactly as it is.
///
/// Two things must be true: agents may use the window, and the folder left
/// to them holds at least one of the project folders [config] has. One is
/// enough, so nobody has to hand over the whole home to cover them all; a
/// file outside it is refused by the app, and `agent_folders` says why. A
/// closed app is opened here with those folders only: from the menu the
/// sandbox of a Flatpak sees little more than Documents and Pictures.
///
/// Most apps publish a port and a token, and their command line finds them
/// when it is given the very same folders. The others take agents only in a
/// window started for that ([_ownWindow]).
Future<McpServerConfig> craftAtWindow(
  McpServerConfig config, {
  String? home,
  String procNetTcp = '/proc/net/tcp',
  Future<void> Function(List<String> command, Map<String, String> env) open =
      _open,
  Future<Set<String>> Function() running = runningPrograms,
  Duration patience = const Duration(seconds: 15),
}) async {
  final way = _wayInto(config, home);
  if (way == null) return config;
  try {
    final leave = await way.permission.read();
    final roots = [
      if (leave != null)
        for (final root in way.roots)
          if ([leave.read, leave.write].every((f) => _holds(f, root))) root,
    ];
    if (leave == null || roots.isEmpty) return config;
    final command = await way.command(roots);
    if (command == null) return config;

    Future<T?> waitFor<T>(Future<T?> Function() look) async {
      final waited = Stopwatch()..start();
      T? seen;
      while ((seen = await look()) == null && waited.elapsed < patience) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      return seen;
    }

    if (way.permission.door.join case final join?) {
      final window = await _ownWindow(
        way,
        listening: (port) => _listening(port, procNetTcp),
        running: running,
        start: (port, token) async {
          await open([...command, '--control', '$port'], token);
          return await waitFor(
                () async => await _listening(port, procNetTcp) ? true : null,
              ) !=
              null;
        },
      );
      if (window == null) return config;
      return config.copyWith(
        args: [
          ...config.args.take(config.args.indexOf('mcp')),
          for (final arg in join) arg.replaceAll('PORT', '${window.port}'),
          if (way.permission.door.roots) ..._folders(leave),
        ],
        env: {...config.env, ...window.token},
      );
    }

    final settings = way.permission.folder;
    var window = await _windowAt(settings, procNetTcp);
    if (window == null) {
      await open(command, const {});
      window = await waitFor(() => _windowAt(settings, procNetTcp));
    }
    if (window == null) return config;
    final upToMcp = config.args.take(config.args.indexOf('mcp') + 1);
    // PhotoCraft does not find its window when it is a Flatpak: it is told
    // the port and the token file the window published.
    if (way.app.id == 'photocraft') {
      return config.copyWith(
        args: [
          ...upToMcp,
          '--bridge',
          '127.0.0.1:${window.port}',
          '--control-token-file',
          window.tokenFile,
        ],
      );
    }
    return config.args.contains(_readRoot)
        ? config.copyWith(args: [...upToMcp, ..._folders(leave)])
        : config;
  } on IOException {
    return config;
  }
}

/// What the person can be told, and asked, about the window of an app.
class CraftWindowAccess {
  const CraftWindowAccess({
    required this.folder,
    required this.allowed,
    this.fenced = true,
    this.ownWindow = false,
  });

  /// The folder left to agents, or the one to leave them.
  final String folder;
  final bool allowed;

  /// Whether the window keeps agents inside [folder].
  final bool fenced;

  /// Whether agents get only a window BrainiacPlus opens, not one that is
  /// open already.
  final bool ownWindow;
}

/// Whether agents work in the window of the app of [config]. Null for an app
/// that can not, or that has no project folder.
Future<CraftWindowAccess?> craftWindowAccess(
  McpServerConfig config, {
  String? home,
}) async {
  final way = _wayInto(config, home);
  if (way == null || way.roots.isEmpty) return null;
  final door = way.permission.door;
  try {
    final leave = await way.permission.read();
    final allowed =
        leave != null &&
        way.roots.any(
          (root) => _holds(leave.read, root) && _holds(leave.write, root),
        );
    return CraftWindowAccess(
      folder: allowed ? leave.write : way.roots.first,
      allowed: allowed,
      fenced: door.fenced,
      ownWindow: door.join != null,
    );
  } on IOException {
    return null;
  }
}

/// The app was open: it would not read its new settings, and could write its
/// old ones over them.
class CraftAppOpen implements Exception {
  const CraftAppOpen();
}

/// Lets agents use the window of the app of [config], with [folder] as the
/// one they open and save in, or keeps them out when it is null. Only ever
/// on the person's click: it is their permission, written where the app
/// keeps it, because most apps have no page to choose the folder and some
/// have no switch at all.
///
/// Throws [CraftAppOpen], [FormatException] or [IOException].
Future<void> letAgentsUseWindow(
  McpServerConfig config,
  String? folder, {
  String? home,
  Future<Set<String>> Function() running = runningPrograms,
}) async {
  final way = _wayInto(config, home);
  if (way == null) return;
  if (way.permission.door.join == null &&
      (await running()).contains(way.app.id)) {
    throw const CraftAppOpen();
  }
  await way.permission.write(folder);
}

/// The names of the programs running now, sandboxed ones included. The
/// window of an app is `<id>`; its command line, which an agent may be using,
/// is `<id>-cli` and does not count.
Future<Set<String>> runningPrograms() async {
  final names = <String>{};
  await for (final entry in Directory('/proc').list(followLinks: false)) {
    if (int.tryParse(p.basename(entry.path)) == null) continue;
    try {
      names.add((await File(p.join(entry.path, 'comm')).readAsString()).trim());
    } on FileSystemException {
      // Gone meanwhile.
    }
  }
  return names;
}

const _grant = '--filesystem=';
const _readRoot = '--automation-read-root';

List<String> _folders(CraftLeave leave) => [
  _readRoot,
  leave.read,
  '--automation-write-root',
  leave.write,
];

bool _holds(String folder, String root) =>
    p.equals(folder, root) || p.isWithin(folder, root);

/// An app, how agents get into it, and the project folders of its server.
class _Way {
  const _Way(this.app, this.permission, this.roots, this.cli);

  final CraftApp app;
  final CraftWindowPermission permission;
  final List<String> roots;

  /// The command line taken out of the AppImage; null for a Flatpak.
  final String? cli;

  /// What opens the window on [seen]. Null when the AppImage is not known.
  Future<List<String>?> command(List<String> seen) async {
    final cli = this.cli;
    if (cli == null) {
      return [
        kFlatpakPath,
        'run',
        for (final root in seen) '$_grant$root',
        app.flatpakId,
      ];
    }
    // Written next to it by `craft_appimage_cli.dart`, first the AppImage.
    final from = File(p.join(p.dirname(cli), 'from'));
    if (!await from.exists()) return null;
    final image = (await from.readAsLines()).firstOrNull ?? '';
    return p.isAbsolute(image) && await File(image).exists() ? [image] : null;
  }
}

_Way? _wayInto(McpServerConfig config, String? home) {
  final base = home ?? userHomeDir();
  final app = craftAppById(config.name);
  if (base == null || app == null || !isCraftServer(config)) return null;
  final flatpak = config.command == kFlatpakPath;
  final door = craftDoorOf(app, flatpak: flatpak);
  if (door == null) return null;
  return _Way(
    app,
    CraftWindowPermission(app, door, home: base, flatpak: flatpak),
    flatpak
        ? [
            for (final arg in config.args)
              if (arg.startsWith(_grant)) arg.substring(_grant.length),
          ]
        : _boxedRoots(config.args),
    flatpak
        ? null
        : config.args.firstWhere(
            (a) => a.endsWith('/${app.id}/${app.cliName}'),
          ),
  );
}

/// The project folders in the arguments of bubblewrap: the binds after the
/// one of the app's own agents folder, which follows its `--dir`.
List<String> _boxedRoots(List<String> args) {
  final dir = args.indexOf('--dir');
  if (dir < 0) return const [];
  final roots = <String>[];
  for (
    var i = dir + 5;
    i + 2 < args.length && args[i] == '--bind-try';
    i += 3
  ) {
    roots.add(args[i + 1]);
  }
  return roots;
}

/// The windows opened here for agents, by home and app. Only in memory: with
/// BrainiacPlus closed nobody else gets their token.
final _opened = <String, ({int port, Map<String, String> token})>{};

/// The window of an app that takes agents only when started for them. One
/// the person opened has no port, and a second one beside it could write
/// over the same settings: then the work stays out of sight.
Future<({int port, Map<String, String> token})?> _ownWindow(
  _Way way, {
  required Future<bool> Function(int port) listening,
  required Future<Set<String>> Function() running,
  required Future<bool> Function(int port, Map<String, String> token) start,
}) async {
  final key = '${way.permission.home} ${way.app.id}';
  final open = _opened[key];
  if (open != null && await listening(open.port)) return open;
  _opened.remove(key);
  if ((await running()).contains(way.app.id)) return null;
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  final random = Random.secure();
  // In the environment, never in the arguments: those anyone can read.
  final token = {
    '${way.app.id.toUpperCase()}_CONTROL_TOKEN': [
      for (var i = 0; i < 32; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join(),
  };
  if (!await start(port, token)) return null;
  return _opened[key] = (port: port, token: token);
}

Future<void> _open(List<String> command, Map<String, String> env) async {
  await Process.start(
    command.first,
    command.sublist(1),
    environment: env,
    mode: ProcessStartMode.detached,
  );
}

Future<bool> _listening(int port, String procNetTcp) async {
  final at = '0100007F:${port.toRadixString(16).toUpperCase().padLeft(4, '0')}';
  return (await File(procNetTcp).readAsLines()).any((line) {
    final cols = line.trim().split(RegExp(r'\s+'));
    return cols.length > 3 && cols[1] == at && cols[3] == '0A';
  });
}

/// The window that takes agents now. The file outlives a crash, so the port
/// must still be listening; the token must be the app's own file.
Future<({int port, String tokenFile})?> _windowAt(
  String settings,
  String procNetTcp,
) async {
  final file = File(p.join(settings, 'agent-connection.json'));
  if (!await file.exists()) return null;
  try {
    final data = jsonDecode(await file.readAsString());
    if (data case {
      'port': final int port,
      'tokenFile': final String token,
    } when port > 0 && port < 65536 && p.isWithin(settings, token)) {
      if (await _listening(port, procNetTcp)) {
        return (port: port, tokenFile: token);
      }
    }
  } on FormatException {
    // Half written: the next look reads it again.
  }
  return null;
}
