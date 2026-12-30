import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/platform/user_home.dart';
import '../ai_assistant/mcp/mcp_server_config.dart';
import 'craft_mcp.dart';
import 'craft_suite.dart';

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
  final settings = [
    p.join(base, '.var', 'app', app.flatpakId, 'config', app.id),
    p.join(base, '.config', app.id),
  ];
  try {
    final ports = {
      for (final dir in settings)
        ?await _portIn(File(p.join(dir, 'agent-connection.json'))),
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
/// Two things must be true, both set by the person in the app itself:
/// agents may use the window, and the folders it leaves them hold at least
/// one of the project folders [config] has. One is enough, so nobody has to
/// hand over the whole home to cover them all; a file outside it is refused
/// by the app, and `agent_folders` says why. A closed app is opened here
/// with those folders only: from the menu its sandbox sees only Documents
/// and Pictures.
///
/// DesignCraft finds its window by itself. PhotoCraft does not when it is a
/// Flatpak, so it is told the port and the token file the window published.
/// Only these two, the ones tried in their real windows (2026-12-29).
Future<McpServerConfig> craftAtWindow(
  McpServerConfig config, {
  String? home,
  String procNetTcp = '/proc/net/tcp',
  Future<void> Function(List<String> args) open = _openFlatpak,
  Duration patience = const Duration(seconds: 15),
}) async {
  final base = home ?? userHomeDir();
  final app = _windowedApp(config);
  if (base == null || app == null) return config;
  final settings = _settingsOf(app, base);
  try {
    final roots = await _leftToAgents(app, settings, _rootsOf(config));
    if (roots.isEmpty) return config;
    var window = await _windowAt(settings, procNetTcp);
    if (window == null) {
      await open([
        'run',
        for (final root in roots) '$_grant$root',
        app.flatpakId,
      ]);
      final waited = Stopwatch()..start();
      while (window == null && waited.elapsed < patience) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        window = await _windowAt(settings, procNetTcp);
      }
    }
    if (window == null || app.id != 'photocraft') return config;
    return config.copyWith(
      args: [
        ...config.args.take(config.args.indexOf('mcp') + 1),
        '--bridge',
        '127.0.0.1:${window.port}',
        '--control-token-file',
        window.tokenFile,
      ],
    );
  } on IOException {
    return config;
  }
}

/// The project folder to leave to agents in the app of [config], when its
/// window is closed to them and the work stays out of sight. Null when the
/// window takes them, and for an app that has no such window here.
Future<String?> craftFolderToAllow(
  McpServerConfig config, {
  String? home,
}) async {
  final base = home ?? userHomeDir();
  final app = _windowedApp(config);
  final roots = _rootsOf(config);
  if (base == null || app == null || roots.isEmpty) return null;
  try {
    final left = await _leftToAgents(app, _settingsOf(app, base), roots);
    return left.isEmpty ? roots.first : null;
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
/// one they open and save in. Only ever on the person's click: it is their
/// permission, written where the app keeps it, because PhotoCraft 0.24 and
/// DesignCraft 0.23 have no page to choose the folder. Every other setting
/// stays as it is; a file that can not be read is left alone.
///
/// Throws [CraftAppOpen], [FormatException] or [IOException].
Future<void> letAgentsUseWindow(
  McpServerConfig config,
  String folder, {
  String? home,
  Future<Set<String>> Function() running = _runningFlatpaks,
}) async {
  final base = home ?? userHomeDir();
  final app = _windowedApp(config);
  if (base == null || app == null) return;
  if ((await running()).contains(app.flatpakId)) throw const CraftAppOpen();
  final photo = app.id == 'photocraft';
  final file = File(
    p.join(_settingsOf(app, base), photo ? 'preferences.json' : 'agents.json'),
  );
  final json = await file.exists()
      ? jsonDecode(await file.readAsString())
      : <String, Object?>{};
  final old = photo && json is Map ? json['integrations'] ?? const {} : json;
  if (json is! Map || old is! Map) {
    throw const FormatException('unexpected settings');
  }
  final agents = {
    ...old,
    'connectAgents': true,
    'allowAgentControl': true,
    'readRoot': folder,
    'writeRoot': folder,
  };
  await file.parent.create(recursive: true);
  final part = File('${file.path}.tmp');
  await part.writeAsString(
    const JsonEncoder.withIndent(
      '  ',
    ).convert(photo ? {...json, 'integrations': agents} : agents),
    flush: true,
  );
  await part.rename(file.path);
}

Future<Set<String>> _runningFlatpaks() async {
  final ps = await Process.run(kFlatpakPath, ['ps', '--columns=application']);
  if (ps.exitCode != 0) throw ProcessException(kFlatpakPath, const ['ps']);
  return {for (final line in '${ps.stdout}'.split('\n')) line.trim()};
}

const _grant = '--filesystem=';

CraftApp? _windowedApp(McpServerConfig config) {
  final app = craftAppById(config.name);
  return app != null &&
          const {'designcraft', 'photocraft'}.contains(app.id) &&
          config.command == kFlatpakPath &&
          isCraftServer(config)
      ? app
      : null;
}

String _settingsOf(CraftApp app, String home) =>
    p.join(home, '.var', 'app', app.flatpakId, 'config', app.id);

List<String> _rootsOf(McpServerConfig config) => [
  for (final arg in config.args)
    if (arg.startsWith(_grant)) arg.substring(_grant.length),
];

Future<void> _openFlatpak(List<String> args) async {
  await Process.start(kFlatpakPath, args, mode: ProcessStartMode.detached);
}

/// The [roots] inside the folders the person leaves to agents in the app's
/// settings; none while their switch is off. No folder chosen means the
/// app's own one under Documents, which holds no project.
Future<List<String>> _leftToAgents(
  CraftApp app,
  String settings,
  List<String> roots,
) async {
  final photo = app.id == 'photocraft';
  final file = File(
    p.join(settings, photo ? 'preferences.json' : 'agents.json'),
  );
  if (!await file.exists()) return const [];
  final Object? json;
  try {
    json = jsonDecode(await file.readAsString());
  } on FormatException {
    return const [];
  }
  final agents = photo && json is Map ? json['integrations'] : json;
  // A missing `allowAgentControl` is a yes for the apps (tried 2026-12-30).
  if (agents
      case {
        'connectAgents': true,
        'readRoot': final String read,
        'writeRoot': final String write,
      }
      when agents['allowAgentControl'] != false &&
          p.isAbsolute(read) &&
          p.isAbsolute(write)) {
    return [
      for (final root in roots)
        if ([
          read,
          write,
        ].every((folder) => p.equals(folder, root) || p.isWithin(folder, root)))
          root,
    ];
  }
  return const [];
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
      final at =
          '0100007F:${port.toRadixString(16).toUpperCase().padLeft(4, '0')}';
      final listening = (await File(procNetTcp).readAsLines()).any((line) {
        final cols = line.trim().split(RegExp(r'\s+'));
        return cols.length > 3 && cols[1] == at && cols[3] == '0A';
      });
      if (listening) return (port: port, tokenFile: token);
    }
  } on FormatException {
    // Half written: the next look reads it again.
  }
  return null;
}
