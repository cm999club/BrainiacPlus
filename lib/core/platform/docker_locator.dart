import 'dart:io';

import 'host_os_kind.dart';

/// Where the `docker` program can be on [os]: fixed places only, never a
/// name looked up in PATH, because the app hands docker fixed arguments and
/// expects the system's own program.
///
/// Linux: the distribution's package and Docker's own. macOS: the link
/// Docker Desktop makes in /usr/local/bin, Homebrew on Apple Silicon, and
/// the copy inside the Docker Desktop app, which is there even when the
/// link was not made. Windows: Docker Desktop's folder under Program Files.
/// Folders the person can write without a password (`~/.docker/bin`) are
/// left out on purpose.
List<String> dockerCandidates({HostOs? os, Map<String, String>? env}) {
  final host = os ?? hostOsFrom(Platform.operatingSystem);
  final e = env ?? Platform.environment;
  switch (host) {
    case HostOs.macos:
      return const [
        '/usr/local/bin/docker',
        '/opt/homebrew/bin/docker',
        '/Applications/Docker.app/Contents/Resources/bin/docker',
      ];
    case HostOs.windows:
      return <String>{
        for (final key in const ['ProgramFiles', 'ProgramW6432'])
          if ((e[key] ?? '').isNotEmpty)
            '${e[key]}\\Docker\\Docker\\resources\\bin\\docker.exe',
      }.toList();
    case HostOs.linux:
    case HostOs.android:
    case HostOs.other:
      return const ['/usr/bin/docker', '/usr/local/bin/docker'];
  }
}
