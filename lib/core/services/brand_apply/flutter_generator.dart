import 'dart:convert';
import 'dart:typed_data';

import '../../../features/ai_assistant/services/project_identity_service.dart';
import '../logo_raster.dart';
import '../project_kind.dart';
import '../project_manifest.dart';
import '../stack_detector.dart';
import 'brand_generator.dart';
import 'project_probe.dart';

/// The recipes whose projects are Flutter apps. `library.dart` is not one:
/// a Dart library has no theme and no icon.
const Set<String> _flutterAppRecipes = {
  'mobile.flutter',
  'desktop.flutter',
  'game.flame',
};

/// A Flutter app: a recipe that makes one, or an adopted (or older) project
/// whose kind is Flutter and that has platform folders; without a manifest,
/// the stack found on disk says the same.
bool _isFlutterApp(ProjectManifest? manifest, DetectedStack? stack) {
  if (manifest != null) {
    if (_flutterAppRecipes.contains(manifest.recipe)) return true;
    return manifest.recipe != 'library.dart' &&
        manifest.kind == ProjectKind.flutter &&
        manifest.targets.isNotEmpty;
  }
  return stack != null &&
      stack.kind == ProjectKind.flutter &&
      stack.targets.isNotEmpty;
}

// ---------------------------------------------------------------------------
// Theme

/// `lib/brand/brand_tokens.dart`: the identity's nine colours as `const
/// Color`, a Material 3 `ColorScheme` per scheme grown from the primary with
/// the identity's surface and text, and a `ThemeData` per scheme with the
/// font family. The project wires it (`MaterialApp(theme: BrandTokens.light())`)
/// — that is code of the user's, handed to the agent as a brief.
class FlutterThemeGenerator extends BrandGenerator {
  const FlutterThemeGenerator();

  @override
  String get id => 'flutter.theme';

  @override
  String get label => 'Tema Flutter';

  @override
  List<String> get consumes => identityFieldsByGenerator['flutter.theme']!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _isFlutterApp(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) async {
    final path = identityTokenFiles[id]!;
    final planned = planOwnedText(
      inputs.probe,
      path,
      _source(inputs.identity),
      recorded: inputs.identity.applied.containsKey(id),
    );
    return KitProposal(
      changes: [if (planned.change != null) planned.change!],
      notes: [if (planned.note != null) planned.note!],
    );
  }

  static String _source(ProjectIdentity id) {
    final light = id.schemes != ColorSchemes.dark;
    final dark = id.schemes != ColorSchemes.light;
    final family = id.fonts.body ?? id.fonts.display;
    final font = family == null
        ? ''
        : '    fontFamily: ${_dartString(family)},\n';

    String color(BrandColor c) => 'Color(0xFF${c.hex.substring(1)})';
    String scheme(String mode) =>
        '''
  /// Material 3 colours grown from [primary], with the identity's surface and
  /// text.
  static ColorScheme ${mode}Scheme() => ColorScheme.fromSeed(
    seedColor: primary,
    brightness: Brightness.$mode,
    surface: surface${_cap(mode)},
    onSurface: text${_cap(mode)},
  );
''';
    String theme(String mode) =>
        '''
  static ThemeData $mode() => ThemeData(
    colorScheme: ${mode}Scheme(),
    scaffoldBackgroundColor: background${_cap(mode)},
$font  );
''';

    final b = StringBuffer()
      ..writeln(kitDartHeader)
      ..writeln()
      ..writeln("import 'package:flutter/material.dart';")
      ..writeln()
      ..writeln(
        '/// The project\'s colours and themes, from '
        '.brainiac/identity.json.',
      )
      ..writeln('class BrandTokens {')
      ..writeln('  const BrandTokens._();')
      ..writeln()
      ..writeln('  static const Color primary = ${color(id.primary)};');
    if (id.secondary == null) {
      b
        ..writeln()
        ..writeln('  /// Not set in the identity: the primary.');
    }
    b.writeln(
      '  static const Color secondary = ${color(id.secondary ?? id.primary)};',
    );
    if (id.accent == null) {
      b
        ..writeln()
        ..writeln('  /// Not set in the identity: the primary.');
    }
    b
      ..writeln(
        '  static const Color accent = ${color(id.accent ?? id.primary)};',
      )
      ..writeln(
        '  static const Color backgroundLight = ${color(id.background.light)};',
      )
      ..writeln(
        '  static const Color backgroundDark = ${color(id.background.dark)};',
      )
      ..writeln(
        '  static const Color surfaceLight = ${color(id.surface.light)};',
      )
      ..writeln('  static const Color surfaceDark = ${color(id.surface.dark)};')
      ..writeln('  static const Color textLight = ${color(id.text.light)};')
      ..writeln('  static const Color textDark = ${color(id.text.dark)};');
    if (light) {
      b
        ..writeln()
        ..write(scheme('light'))
        ..writeln()
        ..write(theme('light'));
    }
    if (dark) {
      b
        ..writeln()
        ..write(scheme('dark'))
        ..writeln()
        ..write(theme('dark'));
    }
    b.writeln('}');
    return b.toString();
  }

  static String _cap(String s) => s[0].toUpperCase() + s.substring(1);
}

/// [value] as a single-quoted Dart string literal.
String _dartString(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r');
  return "'$escaped'";
}

// ---------------------------------------------------------------------------
// Icons

const String _androidRes = 'android/app/src/main/res';

/// The launcher icon sizes by density.
const Map<String, int> _launcherSizes = {
  'mdpi': 48,
  'hdpi': 72,
  'xhdpi': 96,
  'xxhdpi': 144,
  'xxxhdpi': 192,
};

/// The Android launcher icons and the web icons and manifest of a Flutter app,
/// from the PNG logo. The launcher icons go to the name the app's
/// AndroidManifest.xml gives them (`android:icon`, and `android:roundIcon`
/// when it is another mipmap), `ic_launcher` when it gives none the Kit can
/// use (see [_launcherNames]). The adaptive icon of an Android project is the
/// developer's (foreground and background layers): when one is there for a
/// name, its launcher PNGs are left alone and a note says so. So are they
/// when a density folder already holds that icon in another format
/// (`<name>.webp`, …; see [_otherFormats]). Linux gets no icon.
///
/// `web/manifest.json` is data the user keeps other things in: only `name`,
/// `short_name`, `theme_color` and `background_color` are set, the rest is
/// read and written back as it was.
class FlutterIconsGenerator extends BrandGenerator {
  const FlutterIconsGenerator();

  @override
  String get id => 'flutter.icons';

  @override
  String get label => 'Icone Flutter';

  @override
  List<String> get consumes => identityFieldsByGenerator['flutter.icons']!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => _isFlutterApp(manifest, stack);

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) async {
    final probe = inputs.probe;
    final logo = inputs.logo;
    final identity = inputs.identity;
    final changes = <FileChange>[];
    final notes = <String>[];

    // A path that is, or sits under, a symbolic link is not the Kit's to
    // touch: one note for the link, no file proposed under it.
    final linkNotes = <String>{};
    bool usable(String path) {
      final note = linkNote(probe, path);
      if (note != null) linkNotes.add(note);
      return note == null;
    }

    Future<void> addIcon(String path, Future<Uint8List> Function() make) async {
      if (!usable(path)) return;
      changes.add(
        FileChange.bytes(path, await make(), existed: probe.exists(path)),
      );
    }

    final hasAndroid = usable(_androidRes) && probe.exists(_androidRes);
    final hasWeb = usable('web') && probe.exists('web');

    if (logo == null) {
      if (hasAndroid || hasWeb) {
        notes.add(noPngLogoNote);
      }
    } else {
      if (hasAndroid) {
        final launcher = _launcherNames(probe);
        notes.addAll(launcher.notes);
        for (final name in launcher.names) {
          if (_hasAdaptiveIcon(probe, name)) {
            notes.add(
              'Icona adattiva presente (adaptive icon): $name.png non '
              'toccati. Aggiorna a mano foreground e background in '
              'mipmap-anydpi.',
            );
            continue;
          }
          final others = _otherFormats(probe, name);
          if (others.isNotEmpty) {
            final found = [
              for (final e in others.entries)
                '${e.key} in ${e.value.join(', ')}',
            ].join('; ');
            notes.add(
              'Icona già in un altro formato — $found: $name.png non '
              'scritti, perché Android rifiuta due risorse con lo stesso '
              'nome nella stessa cartella. Sostituisci a mano quei file, o '
              'toglili e riapplica il Kit.',
            );
            continue;
          }
          for (final entry in _launcherSizes.entries) {
            await addIcon(
              '$_androidRes/mipmap-${entry.key}/$name.png',
              () => LogoRaster.resized(logo, entry.value),
            );
          }
        }
      }
      if (hasWeb) {
        final primary = identity.primary.color;
        await addIcon('web/favicon.png', () => LogoRaster.resized(logo, 32));
        await addIcon(
          'web/icons/Icon-192.png',
          () => LogoRaster.resized(logo, 192),
        );
        await addIcon(
          'web/icons/Icon-512.png',
          () => LogoRaster.resized(logo, 512),
        );
        await addIcon(
          'web/icons/Icon-maskable-192.png',
          () => LogoRaster.padded(logo, 192, primary),
        );
        await addIcon(
          'web/icons/Icon-maskable-512.png',
          () => LogoRaster.padded(logo, 512, primary),
        );
      }
    }

    if (hasWeb && usable(_manifestPath) && probe.exists(_manifestPath)) {
      final original = probe.read(_manifestPath);
      final edit = original == null ? null : _editManifest(original, identity);
      if (edit == null) {
        notes.add(
          'web/manifest.json non è un oggetto JSON che so leggere: non l\'ho '
          'toccato.',
        );
      } else {
        // Already right (edit == original) is still a change: «identico».
        changes.add(FileChange.text(_manifestPath, edit, previous: original));
      }
    }

    if (probe.exists('linux')) {
      notes.add(
        'Linux: nessuna icona generata — l\'icona della finestra si imposta '
        'nel codice del runner (linux/runner/my_application.cc).',
      );
    }
    return KitProposal(changes: changes, notes: [...notes, ...linkNotes]);
  }

  /// An adaptive icon (`<name>.xml` in any `mipmap-anydpi*` folder:
  /// `mipmap-anydpi`, `-v26`, `-v33`, …) is the developer's — foreground and
  /// background layers — and the launcher PNGs of [name] behind it are not
  /// replaced.
  static bool _hasAdaptiveIcon(ProjectProbe probe, String name) => probe
      .list(_androidRes)
      .where((folder) => folder.startsWith('mipmap-anydpi'))
      .any((folder) => probe.exists('$_androidRes/$folder/$name.xml'));

  /// The files in the density folders the Kit writes to that are the
  /// resource [name] in another format (`<name>.webp`, `.jpg`, `.9.png`,
  /// `.xml`, …: Android names a resource by the file name up to the first
  /// dot), by file name, with the folders that hold each. A `<name>.png`
  /// beside one would not build — the resource merger rejects two files with
  /// the same name in one folder — so [name] is left alone when any is there:
  /// writing the other densities would show the brand on some devices only.
  static Map<String, List<String>> _otherFormats(
    ProjectProbe probe,
    String name,
  ) {
    final found = <String, List<String>>{};
    for (final density in _launcherSizes.keys) {
      final folder = 'mipmap-$density';
      for (final file in probe.list('$_androidRes/$folder')) {
        if (file != '$name.png' && file.split('.').first == name) {
          found.putIfAbsent(file, () => []).add(folder);
        }
      }
    }
    return found;
  }
}

const String _androidManifest = 'android/app/src/main/AndroidManifest.xml';

/// The launcher icon of `flutter create`, and the name the Kit falls back to
/// when the manifest gives none it can use.
const String _flutterLauncher = 'ic_launcher';

/// A launcher icon the app takes from its own `mipmap` folders: the name
/// after `@mipmap/`, as an Android resource file may have it (lowercase
/// letters, digits, `_`) — so it is never a path either.
final RegExp _mipmapReference = RegExp(r'^@mipmap/([a-z0-9_]+)$');

/// The mipmap names of the launcher icons the app shows, read from the
/// `<application>` of `android/app/src/main/AndroidManifest.xml`:
/// `android:icon` (flutter_launcher_icons makes it `@mipmap/launcher_icon`)
/// and, when it names another mipmap, `android:roundIcon`, whose PNGs the
/// Kit writes too (same logo, same sizes) so the round slot shows the brand
/// as well.
///
/// When the manifest is missing, cannot be read, has no `android:icon`, or
/// names something that is not a mipmap of the app (`@drawable/…`, a Gradle
/// placeholder, a framework icon), the icon keeps Flutter's name,
/// `ic_launcher`, and a note says why. A `roundIcon` that is not a mipmap is
/// left alone, with a note. The manifest is the user's: read, never written.
({List<String> names, List<String> notes}) _launcherNames(ProjectProbe probe) {
  const path = _androidManifest;
  String fallback(String why) =>
      '$why: le icone Android si chiamano $_flutterLauncher.png, il nome di '
      'Flutter, e l\'app le mostra solo se il manifest dice '
      '@mipmap/$_flutterLauncher.';

  if (!probe.exists(path)) {
    return (names: [_flutterLauncher], notes: [fallback('$path non c\'è')]);
  }
  final text = probe.isLink(path) ? null : probe.read(path);
  if (text == null) {
    return (names: [_flutterLauncher], notes: [fallback('$path non si legge')]);
  }
  final attributes = _applicationAttributes(text) ?? const {};
  final notes = <String>[];
  final iconValue = attributes['android:icon']?.trim();
  var icon = iconValue == null
      ? null
      : _mipmapReference.firstMatch(iconValue)?.group(1);
  if (iconValue == null) {
    notes.add(fallback('$path non ha android:icon sull\'elemento application'));
  } else if (icon == null) {
    notes.add(
      fallback('$path: android:icon è «$iconValue», non un\'icona @mipmap/'),
    );
  }
  icon ??= _flutterLauncher;

  final names = [icon];
  final roundValue = attributes['android:roundIcon']?.trim();
  if (roundValue != null) {
    final round = _mipmapReference.firstMatch(roundValue)?.group(1);
    if (round == null) {
      notes.add(
        '$path: android:roundIcon è «$roundValue», non un\'icona @mipmap/: '
        'l\'icona tonda non è toccata.',
      );
    } else if (round != icon) {
      names.add(round);
    }
  }
  return (names: names, notes: notes);
}

/// The attributes of the first `<application>` start tag in [xml] (an
/// AndroidManifest.xml), by qualified name (`android:icon`); null when there
/// is none, or its attributes do not read as `name="value"` pairs. Tolerant
/// of attributes over several lines, spaces around `=`, single or double
/// quotes; comments are skipped, so an application commented out is not it.
Map<String, String>? _applicationAttributes(String xml) {
  final text = xml.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  final start = RegExp(r'<application(?=[\s/>])').firstMatch(text);
  if (start == null) return null;
  final attribute = RegExp(
    r'''\s*([^\s=/>"']+)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  final end = RegExp(r'\s*/?>');
  final attributes = <String, String>{};
  var at = start.end;
  while (end.matchAsPrefix(text, at) == null) {
    final match = attribute.matchAsPrefix(text, at);
    if (match == null) return null;
    attributes[match.group(1)!] = match.group(2) ?? match.group(3)!;
    at = match.end;
  }
  return attributes;
}

const String _manifestPath = 'web/manifest.json';

/// [original] (the text of a web manifest) with `name`, `short_name`,
/// `theme_color` and `background_color` set from [id]; [original] itself when
/// they already are; null when it is not a JSON object. Everything else is
/// parsed and written back with the same indentation, line ends and final
/// newline, in the same key order.
String? _editManifest(String original, ProjectIdentity id) {
  // A byte order mark is not JSON: set aside to parse, put back to write.
  final bom = original.startsWith(utf8Bom);
  final body = bom ? original.substring(utf8Bom.length) : original;
  final Map<String, dynamic> decoded;
  try {
    final json = jsonDecode(body);
    if (json is! Map<String, dynamic>) return null;
    decoded = json;
  } on FormatException {
    return null;
  }

  final wanted = <String, String>{
    'name': id.name,
    'short_name': _shortName(id.name),
    'theme_color': id.primary.hex,
    'background_color': id.primary.hex,
  };
  if (wanted.entries.every((e) => decoded[e.key] == e.value)) return original;
  decoded.addAll(wanted);

  final indent = RegExp(
    r'^[ \t]+(?=")',
    multiLine: true,
  ).firstMatch(body)?.group(0);
  var text = JsonEncoder.withIndent(indent).convert(decoded);
  final crlf = body.contains('\r\n');
  if (crlf) text = text.replaceAll('\n', '\r\n');
  if (body.endsWith('\n')) text += crlf ? '\r\n' : '\n';
  return bom ? '$utf8Bom$text' : text;
}

/// The label under a launcher icon has room for about 12 characters: the
/// name when it fits, else as many whole words as do, else its first 12.
String _shortName(String name) {
  final words = name.trim().split(RegExp(r'\s+'));
  final full = words.join(' ');
  if (full.runes.length <= 12) return full;
  var short = '';
  for (final word in words) {
    final next = short.isEmpty ? word : '$short $word';
    if (next.runes.length > 12) break;
    short = next;
  }
  if (short.isNotEmpty) return short;
  return String.fromCharCodes(words.first.runes.take(12));
}
