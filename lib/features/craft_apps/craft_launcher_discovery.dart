/// Reads what the ArtCraft Launcher left on this machine: its catalogue,
/// the AppImages it installed, the versions it knows, where the Launcher
/// itself is, and the apps' icons. Local files only, no network, no
/// process: cheap enough to run on every refresh.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/services/toolchain_probe.dart' show compareVersions;
import 'craft_launcher_files.dart';
import 'craft_suite.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Where the Launcher is and how far it got.
class CraftLauncherInfo {
  const CraftLauncherInfo({required this.path, required this.version});

  /// The executable (an AppImage, or whatever its desktop entry runs).
  final String path;

  /// '0.19.2'; '' when nothing says.
  final String version;
}

/// One reading of the Launcher's files.
class CraftLauncherSnapshot {
  const CraftLauncherSnapshot({
    required this.catalogue,
    this.appImages = const {},
    this.latest = const {},
    this.feed = const {},
    this.feedAt,
    this.launcher,
    this.icons = const {},
  });

  /// The apps written here, enriched, then the Launcher's own, then the
  /// Launcher ([mergeCraftCatalogue]).
  final List<CraftApp> catalogue;

  /// AppImages the Launcher installed whose file is still there.
  final Map<String, CraftInstall> appImages;

  /// App id → latest version the Launcher knows (feed, then its GitHub
  /// cache for apps the feed does not carry).
  final Map<String, String> latest;

  /// The feed itself: checksums for the files it lists.
  final Map<String, CraftLatest> feed;

  /// When the Launcher last wrote the feed; null when there is none, or
  /// none that can be read ([latest] may then hold only its old GitHub
  /// cache, which says nothing about «up to date»).
  final DateTime? feedAt;

  /// The native Launcher; null when there is none (a Flatpak one is seen by
  /// `flatpak list`).
  final CraftLauncherInfo? launcher;

  /// App id → a PNG icon on disk.
  final Map<String, String> icons;
}

final _launcherAppImage = RegExp(
  r'^artcraft-launcher-([0-9][0-9A-Za-z.+~_-]*)-linux-x86_64\.AppImage$',
);

class CraftLauncherDiscovery {
  CraftLauncherDiscovery({String? home}) : home = home ?? userHomeDir() ?? '';

  final String home;

  String _at(String rel) => p.join(home, rel);

  String get _dataDir => _at('.local/share/artcraft-launcher');
  String get _cacheDir => _at('.cache/artcraft-launcher');
  String get _userApps => _at('.local/share/applications');
  String get _flatpakApps =>
      _at('.local/share/flatpak/exports/share/applications');
  String get _applications => _at('Applications');

  /// The launcher's desktop entry; tests and the installer write it here.
  String get launcherDesktopEntry =>
      p.join(_userApps, 'ai.storyteller.artcraft-launcher.desktop');

  /// Where a launcher BrainiacPlus installs goes.
  String get applicationsDir => _applications;

  String? _text(String path) {
    try {
      final f = File(path);
      return f.existsSync() ? f.readAsStringSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  static bool _isFile(String path) =>
      FileSystemEntity.typeSync(path) == FileSystemEntityType.file;

  CraftLauncherSnapshot read() {
    final catalogText = _text(p.join(_cacheDir, 'launcher-catalog.json'));
    final catalogue = mergeCraftCatalogue(
      catalogText == null ? const [] : parseLauncherCatalog(catalogText),
    );

    final installedText = _text(p.join(_dataDir, 'installed.json'));
    final appImages = <String, CraftInstall>{
      if (installedText != null)
        for (final e in parseLauncherInstalled(installedText).entries)
          if (_isFile(e.value.path!)) e.key: e.value,
    };

    final feedPath = p.join(_cacheDir, 'feed.json');
    final feedText = _text(feedPath);
    final feed = feedText == null
        ? const <String, CraftLatest>{}
        : parseLauncherFeed(feedText);
    DateTime? feedAt;
    if (feed.isNotEmpty) {
      try {
        feedAt = File(feedPath).lastModifiedSync();
      } on FileSystemException {
        feedAt = null;
      }
    }
    final releasesText = _text(p.join(_cacheDir, 'releases.json'));
    final latest = <String, String>{
      if (releasesText != null)
        ...parseLauncherReleases(releasesText, catalogue),
      for (final e in feed.entries) e.key: e.value.version,
    };

    return CraftLauncherSnapshot(
      catalogue: catalogue,
      appImages: appImages,
      latest: latest,
      feed: feed,
      feedAt: feedAt,
      launcher: _launcher(),
      icons: _icons(catalogue),
    );
  }

  /// Its desktop entry first (the Launcher keeps it pointing at itself as it
  /// updates), then the newest `artcraft-launcher-*.AppImage` in
  /// `~/Applications`.
  CraftLauncherInfo? _launcher() {
    final entry = _text(launcherDesktopEntry);
    final exec = entry == null ? null : desktopExecPath(entry);
    // `v0.19.2` on the first line, a timestamp on the second.
    String? version = _text(
      p.join(_dataDir, 'self-update.txt'),
    )?.trim().split('\n').first.trim().replaceFirst(RegExp('^v'), '');
    if (version != null && !RegExp(r'^[0-9][0-9.]*$').hasMatch(version)) {
      version = null;
    }
    // Only a Launcher binary: an entry that runs `flatpak run …` or `env …`
    // would make another program «the Launcher».
    final execName = exec == null ? '' : p.basename(exec);
    final isLauncherBinary =
        execName.endsWith('.AppImage') || execName == 'artcraft-launcher';
    if (exec != null &&
        isLauncherBinary &&
        p.isAbsolute(exec) &&
        _isFile(exec)) {
      final named = _launcherAppImage.firstMatch(p.basename(exec))?.group(1);
      return CraftLauncherInfo(path: exec, version: version ?? named ?? '');
    }
    String? bestPath;
    var bestVersion = '';
    try {
      for (final e in Directory(_applications).listSync()) {
        final v = _launcherAppImage.firstMatch(p.basename(e.path))?.group(1);
        if (v == null || !_isFile(e.path)) continue;
        if (bestPath == null || compareVersions(v, bestVersion) > 0) {
          bestPath = e.path;
          bestVersion = v;
        }
      }
    } on FileSystemException {
      return null;
    }
    if (bestPath == null) return null;
    return CraftLauncherInfo(path: bestPath, version: bestVersion);
  }

  Map<String, String> _icons(List<CraftApp> catalogue) {
    const sizes = ['128x128', '256x256', '64x64', '512x512'];
    final roots = [
      _at('.local/share/icons/hicolor'),
      _at('.local/share/flatpak/exports/share/icons/hicolor'),
    ];
    final out = <String, String>{};
    for (final app in catalogue) {
      search:
      for (final root in roots) {
        for (final size in sizes) {
          final path = p.join(root, size, 'apps', '${app.flatpakId}.png');
          if (_isFile(path)) {
            out[app.id] = path;
            break search;
          }
        }
      }
    }
    return out;
  }

  /// The directories whose changes mean «the Launcher did something»: its
  /// own, the two menus it writes entries to, and `~/Applications`. Only
  /// those that exist (inotify cannot watch a missing directory).
  List<String> watchDirs() => [
    for (final d in [
      _dataDir,
      _cacheDir,
      _userApps,
      _flatpakApps,
      _applications,
    ])
      if (Directory(d).existsSync()) d,
  ];
}
