import 'dart:io';

import 'emulator_controller.dart' show RunProcess;
import 'phone_device.dart' show isUsableSerial;
import 'phone_process.dart';

/// Which installed packages `pm list packages` shows: `-3` third party,
/// `-s` system, no flag for all.
enum PackageScope {
  thirdParty(['-3']),
  system(['-s']),
  all([]);

  const PackageScope(this.flags);

  final List<String> flags;
}

final _packageName = RegExp(
  r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$',
);

/// Whether [name] is a dotted Android package name (`com.example.app`). Only
/// such names go to adb: anything else (a dash, a space, a shell character,
/// a single segment) is refused before a command runs.
bool isValidPackageName(String name) => _packageName.hasMatch(name);

/// The lines `pm` prints as `package:VALUE`, with the prefix removed. Other
/// lines (daemon chatter, errors, blanks) are skipped.
Iterable<String> _packageLines(String output) sync* {
  for (final raw in output.split('\n')) {
    final line = raw.trim();
    if (!line.startsWith('package:')) continue;
    final value = line.substring('package:'.length).trim();
    if (value.isNotEmpty) yield value;
  }
}

/// Package names from `pm list packages` output, in the order adb printed
/// them.
List<String> parsePackageList(String output) => _packageLines(output).toList();

/// The packages whose name contains [filter], ignoring case. The filter is
/// plain text: `.` and `*` match only themselves. A blank filter keeps all.
List<String> filterPackages(Iterable<String> packages, String filter) {
  final needle = filter.trim().toLowerCase();
  if (needle.isEmpty) return packages.toList();
  return [
    for (final p in packages)
      if (p.toLowerCase().contains(needle)) p,
  ];
}

/// Package management for one physical phone, over adb: list, launch,
/// force-stop and the install path.
///
/// Every command is an argument list with the serial passed as `-s SERIAL`
/// and the package passed as one argument; nothing goes through a shell on
/// this side. A package name that is not valid is refused before adb runs.
/// The calls never throw: a failure answers false, or an empty list.
class PhoneApps {
  final String serial;
  final String adb;
  final RunProcess _run;

  PhoneApps({required this.serial, this.adb = 'adb', RunProcess? run})
    : _run = run ?? Process.run {
    if (!isUsableSerial(serial)) {
      throw ArgumentError.value(serial, 'serial', 'not a usable adb serial');
    }
  }

  Future<ProcessResult?> _shell(List<String> args) async {
    try {
      return await withAdbTimeout(
        () => _run(adb, ['-s', serial, 'shell', ...args]),
      );
    } catch (_) {
      return null;
    }
  }

  /// The installed packages in [scope], narrowed by [filter] (substring, any
  /// case). The filter is applied here, not sent to adb.
  Future<List<String>> listPackages(
    PackageScope scope, {
    String filter = '',
  }) async {
    final r = await _shell(['pm', 'list', 'packages', ...scope.flags]);
    if (r == null || r.exitCode != 0) return const [];
    return filterPackages(parsePackageList('${r.stdout}'), filter);
  }

  /// Opens the app [package] the way its launcher icon does: `monkey -p PKG
  /// -c android.intent.category.LAUNCHER 1`. True only when monkey exited 0
  /// and injected its one event; an app with no launcher activity is false.
  Future<bool> launch(String package) async {
    if (!isValidPackageName(package)) return false;
    final r = await _shell([
      'monkey',
      '-p',
      package,
      '-c',
      'android.intent.category.LAUNCHER',
      '1',
    ]);
    if (r == null || r.exitCode != 0) return false;
    final out = '${r.stdout}';
    return out.contains('Events injected: 1') &&
        !out.contains('No activities found');
  }

  /// Stops the running processes of [package] (`am force-stop`). True when adb
  /// exited 0.
  Future<bool> forceStop(String package) async {
    if (!isValidPackageName(package)) return false;
    final r = await _shell(['am', 'force-stop', package]);
    return r != null && r.exitCode == 0;
  }

  /// The APK paths [package] is installed from (`pm path`), one per split.
  /// Empty when the package is not installed or adb does not answer.
  Future<List<String>> pmPath(String package) async {
    if (!isValidPackageName(package)) return const [];
    final r = await _shell(['pm', 'path', package]);
    if (r == null || r.exitCode != 0) return const [];
    return _packageLines('${r.stdout}').toList();
  }
}
