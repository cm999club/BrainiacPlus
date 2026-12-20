import 'dart:io';

/// The user's home folder from [env] (the process environment by default):
/// `HOME`, or `USERPROFILE` where `HOME` is not set (Windows), or null when
/// neither is.
///
/// Windows has no `HOME`: reading only that put `.brainiac`, the tokens and
/// the projects folder at the root of the drive, in the app's own folder or
/// in a folder literally named `~`. Every reader of the home folder goes
/// through here (guard: test/core/platform/user_home_guard_test.dart).
String? userHomeFrom(Map<String, String> env) {
  final home = env['HOME'];
  if (home != null && home.isNotEmpty) return home;
  final profile = env['USERPROFILE'];
  if (profile != null && profile.isNotEmpty) return profile;
  return null;
}

/// [userHomeFrom] for this process.
String? userHomeDir() => userHomeFrom(Platform.environment);

/// The separator between folders in `PATH`: `;` on Windows, `:` elsewhere.
String pathListSeparator({bool? windows}) =>
    (windows ?? Platform.isWindows) ? ';' : ':';

/// The folders of a `PATH` value, empty entries dropped.
List<String> splitPathList(String path, {bool? windows}) => path
    .split(pathListSeparator(windows: windows))
    .where((d) => d.isNotEmpty)
    .toList();

/// The name `PATH` has in this process's environment: Windows keeps `Path`
/// as often as `PATH`, and a child given both would see two different lists.
String pathVariableName([Map<String, String>? env]) {
  final e = env ?? Platform.environment;
  for (final key in e.keys) {
    if (key.toUpperCase() == 'PATH') return key;
  }
  return 'PATH';
}
