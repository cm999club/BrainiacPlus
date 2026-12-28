import 'dart:io';

import 'package:path/path.dart' as p;

/// The GNOME Shell extension that puts BrainiacPlus in the top bar
/// (linux/gnome-extension): where its files are in the bundle, where the
/// shell wants them, and how it is switched on.
///
/// The app installs it for the person and nobody else: only inside
/// `~/.local/share/gnome-shell/extensions/<uuid>`, never as root. It copies
/// the files it knows and removes only those.
const kGnomeExtensionUuid = 'brainiacplus@cm999club.com';

/// What the shell loads, and the pictures the extension draws.
const kGnomeExtensionFiles = [
  'metadata.json',
  'extension.js',
  'core.js',
  'core_paint.js',
  'core_sight.js',
  'core-brain.png',
  'core-idle.png',
  'core-greet.png',
  'core-think.png',
  'core-divine.png',
  'hands.js',
  'agent_marks.js',
  'stylesheet.css',
  'icon.png',
];

enum GnomeExtensionState {
  /// No GNOME Shell here, or a bundle without the extension.
  unavailable,
  notInstalled,

  /// Installed, and the bundle carries different files.
  outdated,
  installed,
}

class GnomeExtensionStatus {
  const GnomeExtensionStatus({
    required this.state,
    this.enabled = false,
    this.userExtensionsOff = false,
  });

  final GnomeExtensionState state;

  /// The person's settings list it among the enabled extensions. The shell
  /// loads a new one only at the next login on Wayland: enabled is not
  /// «drawn in the bar».
  final bool enabled;

  /// GNOME's own switch for every extension of the person
  /// (`disable-user-extensions`): on, the shell loads none of them, ours
  /// included. The app says so and leaves the switch to the person.
  final bool userExtensionsOff;

  bool get present =>
      state == GnomeExtensionState.installed ||
      state == GnomeExtensionState.outdated;
}

typedef GnomeToolRunner =
    Future<ProcessResult> Function(String tool, List<String> arguments);

class GnomeExtension {
  GnomeExtension({
    required this.bundleDir,
    required this.installDir,
    GnomeToolRunner? run,
    bool Function()? hasShell,
  }) : _run = run ?? _runTool,
       _hasShell = hasShell ?? _shellInstalled;

  /// The extension as this build carries it.
  final String bundleDir;

  /// The shell's folder for it, in the person's home.
  final String installDir;

  final GnomeToolRunner _run;
  final bool Function() _hasShell;

  /// For the app as it runs: the bundle next to the executable, the
  /// person's data folder.
  factory GnomeExtension.forThisApp({
    Map<String, String>? environment,
    String? executable,
  }) {
    final env = environment ?? Platform.environment;
    final home = env['HOME'] ?? '';
    final xdg = env['XDG_DATA_HOME'];
    final data = xdg != null && p.isAbsolute(xdg)
        ? xdg
        : p.join(home, '.local', 'share');
    return GnomeExtension(
      bundleDir: p.join(
        p.dirname(executable ?? Platform.resolvedExecutable),
        'data',
        'gnome-extension',
        kGnomeExtensionUuid,
      ),
      installDir: p.join(
        data,
        'gnome-shell',
        'extensions',
        kGnomeExtensionUuid,
      ),
    );
  }

  static const _tools = {
    'gsettings': ['/usr/bin/gsettings', '/bin/gsettings'],
    'gnome-extensions': ['/usr/bin/gnome-extensions', '/bin/gnome-extensions'],
  };

  // By path, never by name: a program of the same name earlier in the PATH
  // is not the system's.
  static Future<ProcessResult> _runTool(String tool, List<String> args) async {
    for (final path in _tools[tool] ?? const <String>[]) {
      if (File(path).existsSync()) return Process.run(path, args);
    }
    return ProcessResult(0, 127, '', '$tool: not found');
  }

  static bool _shellInstalled() =>
      File('/usr/bin/gnome-shell').existsSync() ||
      File('/bin/gnome-shell').existsSync();

  bool get _bundled => kGnomeExtensionFiles.every(
    (name) => File(p.join(bundleDir, name)).existsSync(),
  );

  Future<GnomeExtensionStatus> read() async {
    if (!_hasShell() || !_bundled) {
      return const GnomeExtensionStatus(state: GnomeExtensionState.unavailable);
    }
    if (!File(p.join(installDir, 'metadata.json')).existsSync()) {
      return const GnomeExtensionStatus(
        state: GnomeExtensionState.notInstalled,
      );
    }
    return GnomeExtensionStatus(
      state: _sameFiles()
          ? GnomeExtensionState.installed
          : GnomeExtensionState.outdated,
      enabled: (await _enabledList()).contains(kGnomeExtensionUuid),
      userExtensionsOff: await _userExtensionsOff(),
    );
  }

  Future<bool> _userExtensionsOff() async {
    final result = await _run('gsettings', [
      'get',
      'org.gnome.shell',
      'disable-user-extensions',
    ]);
    return result.exitCode == 0 && '${result.stdout}'.trim() == 'true';
  }

  bool _sameFiles() {
    for (final name in kGnomeExtensionFiles) {
      final installed = File(p.join(installDir, name));
      if (!installed.existsSync()) return false;
      final a = File(p.join(bundleDir, name)).readAsBytesSync();
      final b = installed.readAsBytesSync();
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
    }
    return true;
  }

  Future<List<String>> _enabledList() async {
    final result = await _run('gsettings', [
      'get',
      'org.gnome.shell',
      'enabled-extensions',
    ]);
    if (result.exitCode != 0) return const [];
    return [
      for (final m in RegExp(r"'([^']*)'").allMatches('${result.stdout}'))
        m.group(1)!,
    ];
  }

  Future<bool> _writeEnabledList(List<String> uuids) async {
    final value = uuids.isEmpty
        ? '@as []'
        : '[${uuids.map((u) => "'$u'").join(', ')}]';
    final result = await _run('gsettings', [
      'set',
      'org.gnome.shell',
      'enabled-extensions',
      value,
    ]);
    return result.exitCode == 0;
  }

  /// A folder of the person's, not a link somebody left in its place.
  String? _linkRefusal() {
    for (final path in [installDir, p.dirname(installDir)]) {
      if (FileSystemEntity.isLinkSync(path)) return '$path is a link';
    }
    return null;
  }

  /// Copies the files and switches the extension on. Null when done, else
  /// what went wrong.
  Future<String?> install() async {
    if (!_bundled) return 'the extension is not in this build';
    final refusal = _linkRefusal();
    if (refusal != null) return refusal;
    try {
      Directory(installDir).createSync(recursive: true);
      for (final name in kGnomeExtensionFiles) {
        // Whole or not at all: the shell never reads half a file.
        final target = p.join(installDir, name);
        final temp = File('$target.new');
        temp.writeAsBytesSync(
          File(p.join(bundleDir, name)).readAsBytesSync(),
          flush: true,
        );
        temp.renameSync(target);
      }
    } on FileSystemException catch (e) {
      return e.message;
    }
    return enable();
  }

  /// Switches it on. A shell that has not seen the folder yet (Wayland
  /// reads it at login) refuses by name: the settings list is written
  /// instead, and the shell finds it there when it starts.
  Future<String?> enable() async {
    final asked = await _run('gnome-extensions', [
      'enable',
      kGnomeExtensionUuid,
    ]);
    if (asked.exitCode == 0) return null;
    final list = await _enabledList();
    if (list.contains(kGnomeExtensionUuid)) return null;
    return await _writeEnabledList([...list, kGnomeExtensionUuid])
        ? null
        : 'gsettings refused';
  }

  /// Switches it off and takes its files away. Only the files the app put
  /// there; the folder goes only if nothing else is left in it.
  Future<String?> remove() async {
    await _run('gnome-extensions', ['disable', kGnomeExtensionUuid]);
    final list = await _enabledList();
    if (list.contains(kGnomeExtensionUuid)) {
      await _writeEnabledList([
        for (final u in list)
          if (u != kGnomeExtensionUuid) u,
      ]);
    }
    final refusal = _linkRefusal();
    if (refusal != null) return refusal;
    try {
      for (final name in kGnomeExtensionFiles) {
        final file = File(p.join(installDir, name));
        if (file.existsSync()) file.deleteSync();
      }
      final dir = Directory(installDir);
      if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
    } on FileSystemException catch (e) {
      return e.message;
    }
    return null;
  }
}
