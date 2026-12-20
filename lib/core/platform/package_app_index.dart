/// Which installed packages are apps, with the name and icon the desktop
/// shows for them: apt through its desktop entries (and AppStream's cached
/// icons), snap through snapd's entries, Flatpak through its exports.
///
/// One `dpkg-query -S` call; the rest is reading small files. Every path is
/// prefixed by [PackageAppIndexer.root], so tests build a fake filesystem.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../services/process_runner.dart';
import 'app_icon_lookup.dart';
import 'package_service.dart' show PackageInfo;
import 'package:brainiac_plus/core/platform/user_home.dart';

class PackageAppMeta {
  const PackageAppMeta({this.title, this.iconPath, this.isApp = false});
  final String? title;
  final String? iconPath;
  final bool isApp;
}

class PackageAppIndex {
  const PackageAppIndex(this._byKey);
  static const empty = PackageAppIndex({});

  final Map<String, PackageAppMeta> _byKey;

  /// `gimp:amd64` (as `dpkg -l` writes it) finds `gimp`'s entry.
  PackageAppMeta? of(String source, String name) =>
      _byKey['$source:$name'] ?? _byKey['$source:${name.split(':').first}'];

  /// [packages] with their names, icons and app flag where known.
  List<PackageInfo> apply(List<PackageInfo> packages) => [
    for (final pkg in packages)
      switch (of(pkg.source, pkg.name)) {
        null => pkg,
        final m => pkg.withApp(
          title: m.title,
          iconPath: m.iconPath,
          isApp: m.isApp || pkg.isApp,
        ),
      },
  ];
}

class PackageAppIndexer {
  PackageAppIndexer({
    this.root = '',
    String? home,
    ProcessRunner? runner,
    IconResolver? icons,
  }) : home = home ?? userHomeDir() ?? '',
       _runner = runner ?? const SystemProcessRunner(),
       _icons = icons ?? IconResolver.system(home: home, root: root);

  final String root;
  final String home;
  final ProcessRunner _runner;
  final IconResolver _icons;

  String _r(String abs) => root.isEmpty ? abs : p.join(root, abs.substring(1));

  /// The real path of a root-prefixed one.
  String _real(String path) =>
      root.isEmpty ? path : '/${p.relative(path, from: root)}';

  List<String> _desktopFiles(String dir) {
    try {
      return [
        for (final e in Directory(_r(dir)).listSync())
          if (e is File && e.path.endsWith('.desktop')) e.path,
      ]..sort();
    } on FileSystemException {
      return const [];
    }
  }

  DesktopEntry? _entry(String path) {
    try {
      return parseDesktopEntry(File(path).readAsStringSync());
    } on FileSystemException {
      return null;
    }
  }

  String? _icon(String? icon) {
    if (icon == null) return null;
    return _icons.resolve(p.isAbsolute(icon) ? _r(icon) : icon);
  }

  Future<PackageAppIndex> build() async {
    final out = <String, PackageAppMeta>{};

    void add(String key, DesktopEntry e) {
      final prev = out[key];
      // A visible entry beats a hidden one; the first visible one wins.
      if (prev != null && (prev.isApp || e.hidden)) return;
      out[key] = PackageAppMeta(
        title: e.name,
        iconPath: _icon(e.icon),
        isApp: !e.hidden,
      );
    }

    // apt: which package owns each menu entry, one dpkg-query call.
    final aptEntries = _desktopFiles('/usr/share/applications');
    if (aptEntries.isNotEmpty) {
      final owners = await _owners([for (final f in aptEntries) _real(f)]);
      for (final f in aptEntries) {
        final e = _entry(f);
        if (e == null) continue;
        for (final pkg in owners[_real(f)] ?? const <String>[]) {
          add('apt:$pkg', e);
        }
      }
    }
    // AppStream's cached icons: `<package>_<name>.png`, for packages with
    // no menu entry of their own (fonts, plugins, add-ons).
    for (final icon in _appStreamIcons()) {
      final pkg = p.basename(icon).split('_').first;
      final key = 'apt:$pkg';
      final prev = out[key];
      if (prev?.iconPath != null) continue;
      out[key] = PackageAppMeta(
        title: prev?.title,
        iconPath: icon,
        isApp: prev?.isApp ?? false,
      );
    }

    // snap: `<snap>_<app>.desktop`.
    for (final f in _desktopFiles('/var/lib/snapd/desktop/applications')) {
      final e = _entry(f);
      if (e == null) continue;
      add('snap:${p.basename(f).split('_').first}', e);
    }

    // Flatpak: `<app id>.desktop` in the user's and the system's exports.
    for (final dir in [
      p.join(home, '.local/share/flatpak/exports/share/applications'),
      '/var/lib/flatpak/exports/share/applications',
    ]) {
      for (final f in _desktopFiles(dir)) {
        final e = _entry(f);
        if (e == null) continue;
        add('flatpak:${p.basenameWithoutExtension(f)}', e);
      }
    }
    return PackageAppIndex(out);
  }

  /// `dpkg-query -S <files>`: `pkg[, pkg2][:arch]: /path`.
  Future<Map<String, List<String>>> _owners(List<String> files) async {
    final ProcessRunResult r;
    try {
      r = await _runner.run('/usr/bin/dpkg-query', [
        '-S',
        ...files,
      ], timeout: const Duration(seconds: 20));
    } on Exception {
      return const {};
    }
    final out = <String, List<String>>{};
    for (final line in const LineSplitter().convert(r.stdout)) {
      if (line.startsWith('diversion ') || line.startsWith('local diversion')) {
        continue;
      }
      final at = line.lastIndexOf(': /');
      if (at <= 0) continue;
      final path = line.substring(at + 2).trim();
      (out[path] ??= []).addAll([
        for (final raw in line.substring(0, at).split(','))
          if (raw.trim().isNotEmpty) raw.trim().split(':').first,
      ]);
    }
    return out;
  }

  Iterable<String> _appStreamIcons() sync* {
    for (final base in [
      '/var/lib/swcatalog/icons',
      '/var/lib/app-info/icons',
    ]) {
      final dir = Directory(_r(base));
      if (!dir.existsSync()) continue;
      List<FileSystemEntity> origins;
      try {
        origins = dir.listSync();
      } on FileSystemException {
        continue;
      }
      for (final origin in origins) {
        for (final size in const ['128x128', '64x64']) {
          final d = Directory(p.join(origin.path, size));
          if (!d.existsSync()) continue;
          try {
            for (final f in d.listSync()) {
              if (f is File && f.path.endsWith('.png')) yield f.path;
            }
          } on FileSystemException {
            continue;
          }
        }
      }
      return; // app-info is a link to swcatalog on Ubuntu: one is enough.
    }
  }
}

/// `flatpak list --app|--runtime --columns=application,name,version,
/// installation,description`.
List<PackageInfo> parseFlatpakPackages(String stdout, {bool runtime = false}) {
  final out = <PackageInfo>[];
  for (final line in const LineSplitter().convert(stdout)) {
    final cols = line.split('\t');
    if (cols.length < 3 || cols[0].trim().isEmpty) continue;
    final title = cols[1].trim();
    final description = cols.length > 4 ? cols[4].trim() : '';
    out.add(
      PackageInfo(
        name: cols[0].trim(),
        version: cols[2].trim().isEmpty ? '—' : cols[2].trim(),
        description: description.isEmpty ? null : description,
        isInstalled: true,
        source: 'flatpak',
        title: title.isEmpty ? null : title,
        isApp: !runtime,
      ),
    );
  }
  return out;
}

/// `flatpak list` for apps, then runtimes; empty when flatpak is missing or
/// fails (the other sources still show).
Future<List<PackageInfo>> listFlatpakPackages({
  ProcessRunner runner = const SystemProcessRunner(),
  String flatpak = '/usr/bin/flatpak',
}) async {
  if (!File(flatpak).existsSync()) return const [];
  const columns = '--columns=application,name,version,installation,description';
  Future<String> list(String kind) async {
    try {
      final r = await runner.run(flatpak, [
        'list',
        kind,
        columns,
      ], timeout: const Duration(seconds: 20));
      return r.ok ? r.stdout : '';
    } on Exception {
      return '';
    }
  }

  return [
    ...parseFlatpakPackages(await list('--app')),
    ...parseFlatpakPackages(await list('--runtime'), runtime: true),
  ];
}
