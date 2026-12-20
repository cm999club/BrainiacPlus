/// Desktop entries and icon themes: how Linux names and draws an app.
///
/// Files of other programs are data: a desktop entry is only read for its
/// name and icon, never for what it runs.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// What the menu shows for an app.
class DesktopEntry {
  const DesktopEntry({this.name, this.icon, this.hidden = false});

  /// `Name[it]` when there is one, else `Name`.
  final String? name;

  /// `Icon=`: a theme name or an absolute path.
  final String? icon;

  /// `NoDisplay=true` or `Hidden=true`: not an app the person opens.
  final bool hidden;
}

/// The `[Desktop Entry]` group of [text]; null when it has none.
DesktopEntry? parseDesktopEntry(String text) {
  var inMain = false;
  var seen = false;
  String? name;
  String? nameIt;
  String? icon;
  var hidden = false;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('[')) {
      inMain = line == '[Desktop Entry]';
      if (inMain) seen = true;
      continue;
    }
    if (!inMain) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final key = line.substring(0, eq).trim();
    final value = line.substring(eq + 1).trim();
    switch (key) {
      case 'Name':
        name = value;
      case 'Name[it]':
        nameIt = value;
      case 'Icon':
        icon = value;
      case 'NoDisplay' || 'Hidden':
        if (value == 'true') hidden = true;
    }
  }
  if (!seen) return null;
  final shown = (nameIt?.isNotEmpty ?? false) ? nameIt : name;
  return DesktopEntry(
    name: (shown?.isEmpty ?? true) ? null : shown,
    icon: (icon?.isEmpty ?? true) ? null : icon,
    hidden: hidden,
  );
}

bool _isFileOnDisk(String path) =>
    FileSystemEntity.typeSync(path) == FileSystemEntityType.file;

final _iconName = RegExp(r'^[A-Za-z0-9._+-]+$');

/// Finds the file of an icon name the way the desktop does, simplified:
/// the themes in order, the biggest size first, PNG before SVG, then the
/// pixmaps.
class IconResolver {
  IconResolver({
    required this.themeRoots,
    this.pixmaps = const [],
    bool Function(String path)? isFile,
  }) : _isFile = isFile ?? _isFileOnDisk;

  /// This machine's: the desktop theme (Yaru on Ubuntu), hicolor, Adwaita,
  /// the user's own icons and Flatpak's exports.
  /// [root] prefixes every path (tests build a fake filesystem there).
  factory IconResolver.system({String? home, String root = ''}) {
    final h = home ?? userHomeDir() ?? '';
    String r(String abs) => root.isEmpty ? abs : p.join(root, abs.substring(1));
    return IconResolver(
      themeRoots: [
        r(p.join(h, '.local/share/icons/hicolor')),
        r('/usr/share/icons/Yaru'),
        r('/usr/share/icons/hicolor'),
        r(p.join(h, '.local/share/flatpak/exports/share/icons/hicolor')),
        r('/var/lib/flatpak/exports/share/icons/hicolor'),
        r('/usr/share/icons/Adwaita'),
      ],
      pixmaps: [r('/usr/share/pixmaps')],
    );
  }

  final List<String> themeRoots;
  final List<String> pixmaps;
  final bool Function(String path) _isFile;
  final _cache = <String, String?>{};

  static const _sizes = [
    '256x256',
    '512x512',
    '128x128',
    '96x96',
    '64x64',
    '48x48',
  ];

  /// The icon's file, or null.
  String? resolve(String icon) =>
      _cache.putIfAbsent(icon, () => _resolve(icon));

  String? _resolve(String icon) {
    if (p.isAbsolute(icon)) {
      // Only formats the views can draw; `/a/../b` as the OS would read it.
      final path = p.normalize(icon);
      final ext = p.extension(path).toLowerCase();
      if ((ext == '.png' || ext == '.svg') && _isFile(path)) return path;
      // `/usr/share/pixmaps/python3.14.xpm`: try the theme by its name.
      icon = p.basenameWithoutExtension(path);
    }
    if (!_iconName.hasMatch(icon) || icon.startsWith('.')) return null;
    final ext = p.extension(icon).toLowerCase();
    final base = ext == '.png' || ext == '.svg'
        ? icon.substring(0, icon.length - ext.length)
        : icon;
    for (final root in themeRoots) {
      for (final size in _sizes) {
        final png = p.join(root, size, 'apps', '$base.png');
        if (_isFile(png)) return png;
      }
      final svg = p.join(root, 'scalable', 'apps', '$base.svg');
      if (_isFile(svg)) return svg;
    }
    for (final dir in pixmaps) {
      for (final e in const ['.png', '.svg']) {
        final f = p.join(dir, '$base$e');
        if (_isFile(f)) return f;
      }
    }
    return null;
  }
}
