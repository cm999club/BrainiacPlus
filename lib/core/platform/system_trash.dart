import 'dart:io';

import '../services/windows_metrics.dart' show windowsPowerShellPath;
import 'host_os_kind.dart';

/// One way of moving a path to the trash: a program, its arguments and what
/// it needs in the environment. The path goes in the environment where the
/// arguments are a script, so no quote in a folder's name can end it.
typedef TrashCommand = ({
  String exe,
  List<String> args,
  Map<String, String> env,
});

/// The ways to move [path] to the desktop's trash on [os], in the order to
/// try them. Empty where there is none.
///
/// - Linux: `gio trash` (GNOME, KDE, Xfce share the same trash).
/// - macOS: `/usr/bin/trash`, there since macOS 15; before, the Finder.
/// - Windows: the Recycle Bin through the .NET call Explorer's own delete
///   ends in.
List<TrashCommand> trashCommands(
  HostOs os,
  String path, {
  required Map<String, String> environment,
}) => switch (os) {
  HostOs.linux => [
    (exe: 'gio', args: ['trash', path], env: const {}),
  ],
  HostOs.macos => [
    (exe: '/usr/bin/trash', args: [path], env: const {}),
    (
      exe: '/usr/bin/osascript',
      args: const [
        '-e',
        'tell application "Finder" to delete '
            '(POSIX file (system attribute "BP_TRASH_PATH") as alias)',
      ],
      env: {'BP_TRASH_PATH': path},
    ),
  ],
  HostOs.windows => [
    (
      exe: windowsPowerShellPath(environment),
      args: const [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        r"$ErrorActionPreference = 'Stop'; "
            'Add-Type -AssemblyName Microsoft.VisualBasic; '
            r'$p = $env:BP_TRASH_PATH; '
            r'if (Test-Path -LiteralPath $p -PathType Container) { '
            '[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory('
            r"$p, 'OnlyErrorDialogs', 'SendToRecycleBin') } else { "
            '[Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile('
            r"$p, 'OnlyErrorDialogs', 'SendToRecycleBin') }",
      ],
      env: {'BP_TRASH_PATH': path},
    ),
  ],
  _ => const [],
};

/// Moves [path] to the trash, never a permanent delete. False when no way
/// worked: the folder is then still where it was.
Future<bool> moveToSystemTrash(String path, {HostOs? os}) async {
  final commands = trashCommands(
    os ?? hostOsFrom(Platform.operatingSystem),
    path,
    environment: Platform.environment,
  );
  for (final c in commands) {
    try {
      final r = await Process.run(
        c.exe,
        c.args,
        environment: c.env,
      ).timeout(const Duration(seconds: 30));
      if (r.exitCode == 0) return true;
    } on Exception {
      // Not there, or no answer: the next way, if there is one.
    }
  }
  return false;
}
