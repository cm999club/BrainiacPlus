/// The ArtCraft feed on demand, and installing the Launcher when it is
/// missing. Updates of the apps are the Launcher's job (user decision,
/// 2026-11-15): BrainiacPlus never installs an app itself.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/services/process_runner.dart';
import 'craft_download.dart';
import 'craft_launcher_discovery.dart';
import 'craft_launcher_files.dart';

/// The feed the Launcher reads: every app's latest version and checksums in
/// one answer. Not the GitHub API, so no 60-an-hour limit. Its detached
/// signature (`.sig`) is not checked: the trust is HTTPS to this host.
final Uri craftFeedUrl = Uri.https('getartcraft.com', '/launcher-catalog.toml');

class CraftFeedClient {
  CraftFeedClient({CraftHttpText? getText})
    : _getText = getText ?? craftHttpGetText;

  final CraftHttpText _getText;

  /// One GET. Throws [CraftNetworkException] on a network failure or an
  /// answer with no app in it.
  Future<Map<String, CraftLatest>> fetch() async {
    final feed = parseLauncherFeed(await _getText(craftFeedUrl));
    if (feed.isEmpty) {
      throw const CraftNetworkException(
        'Il feed di ArtCraft non ha risposto con un elenco di app.',
      );
    }
    return feed;
  }
}

class CraftLauncherInstallResult {
  const CraftLauncherInstallResult.ok(this.message, this.path) : ok = true;
  const CraftLauncherInstallResult.failed(this.message)
    : ok = false,
      path = null;

  final bool ok;
  final String message;

  /// The installed AppImage.
  final String? path;
}

final _safeVersion = RegExp(r'^[0-9][0-9A-Za-z.+~_-]*$');

/// Downloads the Launcher's AppImage named by the feed, checks it against
/// the feed's SHA-256, puts it in `~/Applications` (0755) and, when there is
/// no menu entry yet, writes one. Never touches an existing entry: the
/// Launcher keeps its own up to date.
class CraftLauncherInstaller {
  CraftLauncherInstaller({
    required CraftLauncherDiscovery discovery,
    CraftDownloader? download,
    Future<String> Function(File file)? sha256,
    Future<Directory> Function()? createTemp,
    ProcessRunner? runner,
  }) : _discovery = discovery,
       _download = download ?? craftHttpDownload,
       _sha256 = sha256 ?? craftSha256OfFile,
       _createTemp = createTemp ?? craftPrivateTemp,
       _runner = runner ?? const SystemProcessRunner();

  final CraftLauncherDiscovery _discovery;
  final CraftDownloader _download;
  final Future<String> Function(File file) _sha256;
  final Future<Directory> Function() _createTemp;
  final ProcessRunner _runner;

  Future<CraftLauncherInstallResult> install(
    CraftLatest latest, {
    void Function(double? fraction)? onProgress,
  }) async {
    final asset = latest.linuxAppImage;
    if (asset == null || !_safeVersion.hasMatch(latest.version)) {
      return const CraftLauncherInstallResult.failed(
        'Il feed di ArtCraft non offre il Launcher per Linux x86_64.',
      );
    }
    final label = 'ArtCraft Launcher ${latest.version}';
    final name = 'artcraft-launcher-${latest.version}-linux-x86_64.AppImage';
    final target = p.join(_discovery.applicationsDir, name);
    // It goes into a desktop entry's Exec between double quotes.
    if (RegExp(r'["\\`$]').hasMatch(target)) {
      return CraftLauncherInstallResult.failed(
        'Il percorso $target non si può scrivere in una voce di menu.',
      );
    }

    final Directory dir;
    try {
      dir = await _createTemp();
    } on FileSystemException catch (e) {
      return CraftLauncherInstallResult.failed(
        'Non riesco a creare una cartella temporanea: ${e.message}',
      );
    }
    try {
      final file = File(p.join(dir.path, 'artcraft-launcher.AppImage'));
      try {
        await _download(
          asset.url,
          file,
          onProgress: (received, total) {
            final size = total ?? (asset.size > 0 ? asset.size : null);
            onProgress?.call(
              size == null || size <= 0
                  ? null
                  : (received / size).clamp(0.0, 1.0).toDouble(),
            );
          },
        );
      } on Exception catch (e) {
        return CraftLauncherInstallResult.failed(
          'Download di $label non riuscito: $e',
        );
      }
      onProgress?.call(null);
      final String actual;
      try {
        actual = (await _sha256(file)).trim().toLowerCase();
      } on Exception catch (e) {
        final why = e is FileSystemException ? e.message : '$e';
        return CraftLauncherInstallResult.failed(
          'Non riesco a verificare il file scaricato di $label: $why',
        );
      }
      if (actual != asset.sha256) {
        return CraftLauncherInstallResult.failed(
          'Il file scaricato di $label non corrisponde alla somma SHA-256 '
          'del feed di ArtCraft: non lo installo.',
        );
      }
      // Executable before it takes its name: a failure leaves nothing that
      // looks like an installed Launcher.
      final part = File('$target.part');
      Future<CraftLauncherInstallResult> failed(String why) async {
        try {
          if (part.existsSync()) await part.delete();
        } on FileSystemException {
          // Nothing more to do.
        }
        return CraftLauncherInstallResult.failed(why);
      }

      try {
        await Directory(_discovery.applicationsDir).create(recursive: true);
        await file.copy(part.path);
      } on FileSystemException catch (e) {
        return await failed('Non riesco a scrivere $target: ${e.message}');
      }
      ProcessRunResult r;
      try {
        r = await _runner.run('/bin/chmod', ['755', part.path]);
      } on Exception catch (e) {
        r = ProcessRunResult.failed('$e');
      }
      if (!r.ok) {
        return await failed(
          'Non riesco a rendere eseguibile $target: ${r.combined}',
        );
      }
      try {
        await part.rename(target);
      } on FileSystemException catch (e) {
        return await failed('Non riesco a scrivere $target: ${e.message}');
      }
      _writeDesktopEntry(target);
      return CraftLauncherInstallResult.ok(
        '$label installato e verificato.',
        target,
      );
    } finally {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Already gone.
      }
    }
  }

  void _writeDesktopEntry(String exec) {
    final entry = File(_discovery.launcherDesktopEntry);
    if (entry.existsSync()) return;
    try {
      entry.parent.createSync(recursive: true);
      entry.writeAsStringSync(
        '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=ArtCraft Launcher\n'
        'Comment=Install, update and launch the Craft App Suite\n'
        'Exec="$exec"\n'
        'Icon=ai.storyteller.artcraft-launcher\n'
        'Terminal=false\n'
        'StartupNotify=true\n'
        'StartupWMClass=artcraft-launcher\n'
        'Categories=Utility;PackageManager;\n',
      );
    } on FileSystemException {
      // The AppImage is there and runs: the menu entry is a convenience.
    }
  }
}
