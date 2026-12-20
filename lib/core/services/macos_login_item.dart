import 'dart:io';

import 'linux_desktop_integration.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The launchd label of BrainiacPlus, also the plist's file name.
const macLaunchAgentLabel = 'com.cm999club.brainiacplus';

String _xml(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// The LaunchAgent that starts [executablePath] at login.
String launchAgentPlist(String executablePath) =>
    '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$macLaunchAgentLabel</string>
  <key>ProgramArguments</key>
  <array>
    <string>${_xml(executablePath)}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
''';

/// Starts BrainiacPlus at login on macOS with a file in
/// `~/Library/LaunchAgents/`, the Mac twin of [LinuxDesktopIntegration]'s
/// autostart: every write is read back, and a plist that points at another
/// binary does not count as on. No `launchctl load`: launchd reads the
/// folder at the next login. Never throws.
class MacLoginItem {
  MacLoginItem({
    required Directory? Function() launchAgentsDir,
    required String Function() executablePath,
  }) : _dir = launchAgentsDir,
       _exe = executablePath;

  /// The real one: `$HOME/Library/LaunchAgents` and this process's binary.
  factory MacLoginItem.forThisUser() => MacLoginItem(
    launchAgentsDir: () {
      final home = userHomeDir();
      return home == null || home.isEmpty
          ? null
          : Directory('$home/Library/LaunchAgents');
    },
    executablePath: () => Platform.resolvedExecutable,
  );

  final Directory? Function() _dir;
  final String Function() _exe;

  File? get _file {
    final dir = _dir();
    return dir == null ? null : File('${dir.path}/$macLaunchAgentLabel.plist');
  }

  static const _noHome = LinuxAutostartResult(
    outcome: LinuxAutostartOutcome.failed,
    message: 'Non trovo la cartella home: avvio automatico non disponibile.',
  );

  /// True only when the plist exists and starts this very binary.
  bool isEnabled() {
    final file = _file;
    if (file == null) return false;
    try {
      return file.existsSync() &&
          file.readAsStringSync() == launchAgentPlist(_exe());
    } on FileSystemException {
      return false;
    }
  }

  LinuxAutostartResult enable() {
    final file = _file;
    if (file == null) return _noHome;
    try {
      file.parent.createSync(recursive: true);
      final content = launchAgentPlist(_exe());
      file.writeAsStringSync(content);
      if (file.readAsStringSync() != content) {
        return const LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.failed,
          message: 'Scritto il LaunchAgent ma la rilettura non corrisponde.',
        );
      }
      return const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.enabledVerified,
        message: 'Avvio automatico attivo e verificato.',
      );
    } on Object catch (e) {
      return LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.failed,
        message: 'Non riesco a scrivere il LaunchAgent: $e',
      );
    }
  }

  LinuxAutostartResult disable() {
    final file = _file;
    if (file == null) return _noHome;
    try {
      if (file.existsSync()) file.deleteSync();
      if (file.existsSync()) {
        return const LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.failed,
          message: 'Il LaunchAgent esiste ancora dopo la cancellazione.',
        );
      }
      return const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.disabledVerified,
        message: 'Avvio automatico spento.',
      );
    } on Object catch (e) {
      return LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.failed,
        message: 'Non riesco a rimuovere il LaunchAgent: $e',
      );
    }
  }

  /// Makes the disk match [desired]; a stale plist is rewritten.
  LinuxAutostartResult sync(bool desired) {
    if (!desired) return disable();
    if (isEnabled()) {
      return const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.enabledVerified,
        message: 'Avvio automatico attivo e verificato.',
      );
    }
    return enable();
  }
}
