import 'dart:io';

import 'host_os_kind.dart';

/// The program that listens on a port, as the system names it.
typedef PortOwner = ({int pid, String command});

/// The pid in the answer of `netstat -ano -p TCP` (Windows). The state is
/// written in the system's language, so a listener is known by its other
/// end, which is nobody's: `0.0.0.0:0`.
int? pidInNetstat(String out, int port) {
  for (final line in out.split('\n')) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length >= 5 &&
        f[0].toUpperCase() == 'TCP' &&
        f[1].endsWith(':$port') &&
        (f[2] == '0.0.0.0:0' || f[2] == '[::]:0')) {
      return int.tryParse(f.last);
    }
  }
  return null;
}

/// The pid in the answer of `ss -Hltnp` (Linux without `lsof`).
int? pidInSs(String out) =>
    int.tryParse(RegExp(r'pid=(\d+)').firstMatch(out)?.group(1) ?? '');

Future<String> _ask(String program, List<String> args) async {
  try {
    return '${(await Process.run(program, args)).stdout}';
  } on ProcessException {
    return '';
  }
}

/// Who listens on [port]; null when nobody does, or the system does not say
/// (another person's program).
Future<PortOwner?> portOwner(int port, {HostOs? os}) async {
  final host = os ?? hostOsFrom(Platform.operatingSystem);
  final int? found;
  if (host == HostOs.windows) {
    found = pidInNetstat(await _ask('netstat', ['-ano', '-p', 'TCP']), port);
  } else {
    final out = await _ask('lsof', [
      '-nP',
      '-iTCP:$port',
      '-sTCP:LISTEN',
      '-t',
    ]);
    found =
        int.tryParse(out.trim().split('\n').first) ??
        (host == HostOs.linux
            ? pidInSs(await _ask('ss', ['-Hltnp', 'sport = :$port']))
            : null);
  }
  if (found == null || found <= 0) return null;
  final name = host == HostOs.windows
      ? RegExp('"([^"]+)"')
            .firstMatch(
              await _ask('tasklist', [
                '/FI',
                'PID eq $found',
                '/FO',
                'CSV',
                '/NH',
              ]),
            )
            ?.group(1)
      : (await _ask('ps', ['-p', '$found', '-o', 'command='])).trim();
  return (pid: found, command: name == null || name.isEmpty ? '$found' : name);
}

/// Ends the program [owner] and waits for its port; true when it is free.
/// Asked of the person first, always: it may be anything.
Future<bool> freePort(int port, PortOwner owner) async {
  // Never this app: one of its own servers is on that port.
  if (owner.pid == pid) return false;
  if (Platform.isWindows) {
    await _ask('taskkill', ['/PID', '${owner.pid}', '/T', '/F']);
  } else {
    Process.killPid(owner.pid);
  }
  for (var i = 0; i < 20; i++) {
    final now = await portOwner(port);
    if (now == null) return true;
    // Someone else took it at once (a service that restarts by itself).
    if (now.pid != owner.pid) return false;
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  return false;
}
