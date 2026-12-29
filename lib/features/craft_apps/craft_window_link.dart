import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/platform/user_home.dart';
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
