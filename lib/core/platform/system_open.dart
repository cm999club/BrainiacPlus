import 'dart:io';

import 'host_os.dart';

/// The command that opens [target] (a folder, a file or a URL) with the
/// system's default app: `open` on macOS, `explorer.exe` on Windows,
/// `xdg-open` elsewhere. [target] is one list element, never part of a
/// shell line (no `cmd /c start`, whose parser reads `&` and `^`).
(String, List<String>) systemOpenCommand(HostOs os, String target) =>
    switch (os) {
      HostOs.macos => ('open', [target]),
      HostOs.windows => ('explorer.exe', [target]),
      _ => ('xdg-open', [target]),
    };

/// Opens [target] with the system's default app, detached. Never throws:
/// false when the command could not start.
Future<bool> openWithSystem(String target, {HostOs? os}) async {
  final (cmd, args) = systemOpenCommand(
    os ?? hostOsFrom(Platform.operatingSystem),
    target,
  );
  try {
    await Process.start(cmd, args, mode: ProcessStartMode.detached);
    return true;
  } on Object {
    return false;
  }
}
