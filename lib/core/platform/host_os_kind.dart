// Pure Dart: `dart run` tools (the MCP server, the vault preview) reach
// this file, so it must not import Flutter or Riverpod. The provider lives
// in host_os.dart, which re-exports this.

/// The operating system BrainiacPlus runs on, named once.
///
/// Code that behaves differently on macOS or Windows (which command opens a file,
/// which modifier a shortcut uses, where Homebrew lives) takes a [HostOs]
/// instead of reading `Platform` itself, so a test on Linux can ask what
/// the Mac would do.
enum HostOs { linux, macos, windows, android, other }

/// Maps a `Platform.operatingSystem` value to a [HostOs].
HostOs hostOsFrom(String operatingSystem) => switch (operatingSystem) {
  'linux' => HostOs.linux,
  'macos' => HostOs.macos,
  'windows' => HostOs.windows,
  'android' => HostOs.android,
  _ => HostOs.other,
};
