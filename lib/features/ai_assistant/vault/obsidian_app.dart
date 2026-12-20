import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/platform/host_os.dart';
import '../../../core/platform/system_open.dart';

// Obsidian, from the app's side (F6 spec §9.1, §9.3, D10, §16 commit 19):
// whether it is installed (a handler of obsidian://), whether it is the
// Flatpak (for the folder check of §3.1), whether it knows the vault (its
// registry, read and never written), the URIs that open a note or a Bases
// view, and the launchers. None of them throws at the screen that asked:
// a launch that fails is logged and answers false.
//
// Not pure Dart (D20): it reaches url_launcher and Riverpod. The purity
// guard lists it with vault_sync.dart and vault_settings.dart.

/// What Obsidian's registry says of a vault.
enum ObsidianVaultKnown {
  /// A vault of the registry is the folder, or holds it.
  yes,

  /// The registry was read: no vault of it is the folder or holds it.
  no,

  /// «Non lo so»: no registry, or one that does not read (§9.2 then offers
  /// «Prova comunque»).
  unknown,
}

/// Where the system's Flatpaks export their `.desktop` files.
const String flatpakSystemExports = '/var/lib/flatpak/exports';

/// Obsidian's registries (§9.1): the Flatpak's (verified) — unless
/// [flatpak] is false —, `${XDG_CONFIG_HOME:-~/.config}` (deb, AppImage)
/// and the Snap's. A relative `XDG_CONFIG_HOME` is ignored, as the XDG base
/// directory spec says.
List<String> obsidianRegistryPaths({
  required String home,
  Map<String, String> environment = const {},
  bool flatpak = true,
}) {
  final xdg = environment['XDG_CONFIG_HOME'];
  final config = xdg != null && p.isAbsolute(xdg)
      ? xdg
      : p.join(home, '.config');
  return [
    if (flatpak)
      p.join(
        home,
        '.var',
        'app',
        'md.obsidian.Obsidian',
        'config',
        'obsidian',
        'obsidian.json',
      ),
    p.join(config, 'obsidian', 'obsidian.json'),
    p.join(
      home,
      'snap',
      'obsidian',
      'current',
      '.config',
      'obsidian',
      'obsidian.json',
    ),
  ];
}

/// Whether Obsidian knows the vault at [vault]: every registry of
/// [obsidianRegistryPaths] that exists is read — only read (D10). Yes when
/// one of them knows it; no only when every one of them reads and does
/// not; otherwise — none, or one that does not read —
/// [ObsidianVaultKnown.unknown]. Removing a build leaves its registry
/// (`apt remove` and an AppImage never touch `~/.config`), so the first
/// one there may be another Obsidian's than the one in use. The Flatpak's
/// counts only while the Flatpak is installed ([isFlatpakObsidian], with
/// [environment]; [systemExports] the system's exports): `flatpak
/// uninstall` keeps `~/.var/app` too.
ObsidianVaultKnown obsidianKnowsVault(
  String vault, {
  required String home,
  Map<String, String> environment = const {},
  String systemExports = flatpakSystemExports,
}) {
  var no = false;
  var unreadable = false;
  for (final path in obsidianRegistryPaths(
    home: home,
    environment: environment,
    flatpak: isFlatpakObsidian(
      home: home,
      environment: environment,
      systemExports: systemExports,
    ),
  )) {
    if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
      continue;
    }
    final ObsidianVaultKnown known;
    try {
      known = obsidianRegistryKnows(File(path).readAsStringSync(), vault);
    } on FileSystemException {
      unreadable = true;
      continue;
    }
    switch (known) {
      case ObsidianVaultKnown.yes:
        return ObsidianVaultKnown.yes;
      case ObsidianVaultKnown.no:
        no = true;
      case ObsidianVaultKnown.unknown:
        unreadable = true;
    }
  }
  return no && !unreadable ? ObsidianVaultKnown.no : ObsidianVaultKnown.unknown;
}

/// What a registry's [text] says of [vault]: yes when a vault's path,
/// normalised, is the folder or an ancestor of it — compared as strings,
/// as Obsidian does (§1.4), so `/a/b` never holds `/a/bc`. Entries without
/// an absolute path are skipped; a text that is not the registry's shape
/// is [ObsidianVaultKnown.unknown].
ObsidianVaultKnown obsidianRegistryKnows(String text, String vault) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return ObsidianVaultKnown.unknown;
  }
  if (json is! Map) return ObsidianVaultKnown.unknown;
  final vaults = json['vaults'];
  if (vaults == null) return ObsidianVaultKnown.no;
  if (vaults is! Map) return ObsidianVaultKnown.unknown;
  final target = p.normalize(vault);
  for (final entry in vaults.values) {
    if (entry is! Map) continue;
    final path = entry['path'];
    if (path is! String || !p.isAbsolute(path)) continue;
    final known = p.normalize(path);
    if (known == target || p.isWithin(known, target)) {
      return ObsidianVaultKnown.yes;
    }
  }
  return ObsidianVaultKnown.no;
}

/// Where the user's Flatpaks export their `.desktop` files: in the user's
/// installation, which is where Flatpak keeps it — `$FLATPAK_USER_DIR`,
/// else `${XDG_DATA_HOME:-~/.local/share}/flatpak`. Empty or relative, a
/// variable is not set (a relative one, as the XDG base directory spec
/// says).
String flatpakUserExports({
  required String home,
  Map<String, String> environment = const {},
}) {
  String? absolute(String name) {
    final value = environment[name];
    return value != null && p.isAbsolute(value) ? value : null;
  }

  final installation =
      absolute('FLATPAK_USER_DIR') ??
      p.join(
        absolute('XDG_DATA_HOME') ?? p.join(home, '.local', 'share'),
        'flatpak',
      );
  return p.join(installation, 'exports');
}

/// Obsidian is the Flatpak: its exported `.desktop` is there, the user's
/// ([flatpakUserExports], with [environment]) or the system's (§9.1). A
/// dangling link — Obsidian removed — is not.
bool isFlatpakObsidian({
  required String home,
  Map<String, String> environment = const {},
  String systemExports = flatpakSystemExports,
}) {
  const desktop = 'md.obsidian.Obsidian.desktop';
  return [
    flatpakUserExports(home: home, environment: environment),
    systemExports,
  ].any((exports) {
    return File(p.join(exports, 'share', 'applications', desktop)).existsSync();
  });
}

/// The URI that opens [path] — a note, or with [view] a view of a Bases
/// file — in the vault that holds it (§9.3). Built as a string with
/// `Uri.encodeComponent`: `Uri(queryParameters:)` would write a space as
/// `+`, which Obsidian does not decode, and the default vault has one.
/// [path] is the one the user chose, absolute, never resolved.
Uri obsidianOpenUri(String path, {String? view}) => Uri.parse(
  'obsidian://open?path=${Uri.encodeComponent(path)}'
  '${view == null ? '' : '%23${Uri.encodeComponent(view)}'}',
);

/// Obsidian's window of the vaults (§9.2).
final obsidianChooseVaultUri = Uri.parse('obsidian://choose-vault');

/// Opens a URI: with [external], as an external application.
typedef UriOpen = Future<bool> Function(Uri uri, {required bool external});

Future<bool> _openUri(Uri uri, {required bool external}) => launchUrl(
  uri,
  mode: external ? LaunchMode.externalApplication : LaunchMode.platformDefault,
);

void _log(String message) => developer.log(message, name: 'vault');

/// Opens [uri] in Obsidian, as `launchGrafana` does: as an external
/// application, then with the default handler. Never throws: a launch
/// that fails, or that nobody takes, is logged and answers false.
Future<bool> launchObsidian(
  Uri uri, {
  UriOpen open = _openUri,
  void Function(String message) logger = _log,
}) async {
  try {
    if (await open(uri, external: true)) return true;
    if (await open(uri, external: false)) return true;
    logger('obsidian: nobody opens $uri');
  } catch (e) {
    logger('obsidian: cannot open $uri: $e');
  }
  return false;
}

/// Opens a URI in Obsidian: a seam, so no widget test launches anything.
typedef ObsidianLauncher = Future<bool> Function(Uri uri);

final obsidianLauncherProvider = Provider<ObsidianLauncher>(
  (ref) => launchObsidian,
);

/// Whether Obsidian is installed: a handler of `obsidian://` is there
/// (§9.1). A check that throws says no.
Future<bool> obsidianInstalled({
  Future<bool> Function(Uri uri) canLaunch = canLaunchUrl,
}) async {
  try {
    return await canLaunch(Uri.parse('obsidian://open'));
  } catch (e) {
    _log('obsidian: cannot tell whether it is installed: $e');
    return false;
  }
}

/// [obsidianInstalled], asked again whenever a screen that shows it opens
/// again (the card, Agent Runs, the graphs), and by the card left open when
/// the window comes back to the front: Obsidian installed while the app
/// runs is seen without a restart.
final obsidianInstalledProvider = FutureProvider.autoDispose<bool>(
  (ref) => obsidianInstalled(),
);

/// Starts a process: [Process.start], or a fake in the tests.
typedef ProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      ProcessStartMode mode,
    });

/// Opens the folder at [path] in the file manager (`xdg-open`, `open` on
/// macOS) with the path
/// as its one argument, never a shell line (§9.3), detached. A path that is
/// not absolute — or would read as an option — is refused. Never throws.
Future<bool> openFolder(
  String path, {
  ProcessStarter start = Process.start,
  void Function(String message) logger = _log,
}) async {
  if (!p.isAbsolute(path)) {
    logger('vault: not opening a relative folder');
    return false;
  }
  try {
    final (cmd, args) = systemOpenCommand(
      hostOsFrom(Platform.operatingSystem),
      path,
    );
    await start(cmd, args, mode: ProcessStartMode.detached);
    return true;
  } catch (e) {
    logger('vault: cannot open the folder: $e');
    return false;
  }
}

/// Opens a folder: a seam for the card's tests.
final folderOpenerProvider = Provider<Future<bool> Function(String path)>(
  (ref) => openFolder,
);
