/// Whether a port answers from the whole network, read from the kernel's
/// socket tables (spec 2026-11-20-images-settings, «Creare immagini»:
/// ComfyUI has no password, so listening on 0.0.0.0 or :: lets anyone on
/// the LAN or the tailnet run workflows).
///
/// Pure Dart: the tables arrive as text (`io/port_exposure_reader.dart`
/// reads them). Only listening sockets are seen: a port that iptables
/// alone publishes is not.
library;

import 'dart:convert';

/// `0A` in the `st` column: LISTEN.
const _listen = '0A';

/// Whether [port] listens on every interface: `0.0.0.0` in
/// [procNetTcp] (procfs's `net/tcp`) or `::` in [procNetTcp6] (its
/// `net/tcp6`). The loopback (`127.0.0.1`, `::1`) is not every
/// interface.
bool listensEverywhere(String procNetTcp, String procNetTcp6, int port) {
  final hexPort = port.toRadixString(16).toUpperCase().padLeft(4, '0');
  return _listensAt(procNetTcp, '00000000:$hexPort') ||
      _listensAt(procNetTcp6, '${'0' * 32}:$hexPort');
}

/// Whether a line of [table] has [local] as its local address in LISTEN.
bool _listensAt(String table, String local) {
  for (final line in const LineSplitter().convert(table)) {
    final fields = line.trim().split(RegExp(r'\s+'));
    // «sl: local remote st …»
    if (fields.length < 4) continue;
    if (fields[1].toUpperCase() == local &&
        fields[3].toUpperCase() == _listen) {
      return true;
    }
  }
  return false;
}

/// A `ports:` entry of a compose file: an optional host address, the host
/// port, the container port, an optional protocol.
final _portMapping = RegExp(
  r'''^\s*-\s*["']?(?:(\[[^\]]*\]|[0-9.]+):)?(\d+):\d+(?:/(?:tcp|udp))?["']?\s*(?:#.*)?$''',
);

/// Whether the compose file [composeYaml] publishes [port] of the host on
/// every interface: a short `ports:` entry with that host port and no
/// address, or `0.0.0.0` or `[::]`. `127.0.0.1:8188:8188` is the loopback;
/// a bare `"8188"` gets a random host port; a comment is no entry. The
/// long syntax is not read: then the file is not named as the cause.
bool composePublishesEverywhere(String composeYaml, int port) {
  for (final line in const LineSplitter().convert(composeYaml)) {
    final m = _portMapping.firstMatch(line);
    if (m == null || int.tryParse(m.group(2)!) != port) continue;
    final host = m.group(1);
    if (host == null || host == '0.0.0.0' || host == '[::]') return true;
  }
  return false;
}
