import 'dart:io';

/// One line of `adb devices -l`.
class AdbDevice {
  final String serial;

  /// device | offline | unauthorized | …
  final String state;
  final String? model;

  const AdbDevice(this.serial, this.state, {this.model});

  bool get isEmulator => serial.startsWith('emulator-');
  bool get ready => state == 'device';

  /// The emulator's console port (`emulator-5554` → 5554), or null.
  int? get consolePort =>
      isEmulator ? int.tryParse(serial.substring('emulator-'.length)) : null;

  String get label => model?.replaceAll('_', ' ') ?? serial;
}

/// Parses `adb devices -l`. Header, blank lines and daemon chatter
/// («* daemon started successfully») are skipped.
List<AdbDevice> parseAdbDevices(String output) {
  final devices = <AdbDevice>[];
  for (final raw in output.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('*') || line.startsWith('List of')) {
      continue;
    }
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length < 2) continue;
    final model = RegExp(r'\bmodel:(\S+)').firstMatch(line)?.group(1);
    devices.add(AdbDevice(parts[0], parts[1], model: model));
  }
  return devices;
}

/// The Android `applicationId` of a Flutter project, read from
/// `android/app/build.gradle(.kts)`, falling back to the manifest's
/// `package` attribute. Needed to open the app after a fast install.
String? androidApplicationId(String projectPath) {
  for (final name in ['build.gradle.kts', 'build.gradle']) {
    final f = File('$projectPath/android/app/$name');
    if (!f.existsSync()) continue;
    final m = RegExp(
      r'''applicationId\s*=?\s*["']([\w.]+)["']''',
    ).firstMatch(f.readAsStringSync());
    if (m != null) return m.group(1);
  }
  final manifest = File(
    '$projectPath/android/app/src/main/AndroidManifest.xml',
  );
  if (manifest.existsSync()) {
    final m = RegExp(
      r'''package\s*=\s*["']([\w.]+)["']''',
    ).firstMatch(manifest.readAsStringSync());
    if (m != null) return m.group(1);
  }
  return null;
}

/// Where the Android SDK lives: ANDROID_SDK_ROOT / ANDROID_HOME, then the
/// usual folders (this machine keeps it in ~/DEV). Null when none has an
/// emulator binary.
String? androidSdkRoot({
  Map<String, String>? env,
  bool Function(String)? exists,
}) {
  final e = env ?? Platform.environment;
  final has = exists ?? (p) => File(p).existsSync();
  final home = e['HOME'] ?? '';
  final candidates = [
    e['ANDROID_SDK_ROOT'],
    e['ANDROID_HOME'],
    '$home/DEV',
    '$home/Android/Sdk',
    '$home/Android/sdk',
  ];
  for (final c in candidates) {
    if (c == null || c.isEmpty) continue;
    if (has('$c/emulator/emulator')) return c;
  }
  return null;
}
