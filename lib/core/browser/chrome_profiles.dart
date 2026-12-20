import 'dart:convert';
import 'dart:io';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Quale browser della famiglia Chrome possiede un profilo.
enum ChromeFlavor {
  chrome('Chrome', '.config/google-chrome'),
  chromium('Chromium', '.config/chromium');

  /// Il nome che vede la persona.
  final String label;

  /// La cartella dei dati utente su Linux, relativa alla home.
  final String userDataDir;

  const ChromeFlavor(this.label, this.userDataDir);

  /// La cartella dei dati utente su [platform] (`Platform.operatingSystem`),
  /// relativa alla home: su macOS sta in `Library/Application Support`, su
  /// Windows in `AppData/Local` (la cartella `User Data`). Percorsi standard,
  /// non provati su un Mac né su un PC Windows.
  String dataDirOn(String platform) => switch ((platform, this)) {
    ('macos', ChromeFlavor.chrome) =>
      'Library/Application Support/Google/Chrome',
    ('macos', ChromeFlavor.chromium) => 'Library/Application Support/Chromium',
    ('windows', ChromeFlavor.chrome) => 'AppData/Local/Google/Chrome/User Data',
    ('windows', ChromeFlavor.chromium) => 'AppData/Local/Chromium/User Data',
    _ => userDataDir,
  };
}

/// Un profilo del Chrome di tutti i giorni, come lo elenca la card «Dove
/// lavoro?» (spec 2026-11-18 browser integrato, §3).
///
/// Porta solo ciò che serve per riconoscerlo: nome, email dell'account
/// Google collegato e cartella. Password e cronologia non si leggono
/// mai; i cookie solo per i siti che la persona sceglie in «Importa gli
/// accessi da Chrome» (`chrome_logins.dart`), e il loro valore lo decifra il
/// runner, mai Dart.
class ChromeProfile {
  final ChromeFlavor flavor;

  /// La sottocartella del profilo (`Default`, `Profile 1`, …): è quello che
  /// Chrome vuole in `--profile-directory`.
  final String directory;

  /// Il nome che la persona ha dato al profilo.
  final String name;

  /// L'email dell'account Google collegato; null se il profilo non ha fatto
  /// l'accesso a Chrome.
  final String? email;

  /// Il nome dell'account Google (`gaia_name`), se c'è.
  final String? accountName;

  /// L'immagine dell'account Google che Chrome tiene nella cartella del
  /// profilo (`gaia_picture_file_name`, di solito «Google Profile
  /// Picture.png»): percorso assoluto, solo se c'è come file vero e
  /// piccolo. null: la card mostra le iniziali.
  final String? picture;

  /// Il colore del profilo (`profile_highlight_color`, altrimenti
  /// `default_avatar_fill_color`), ARGB, per le iniziali.
  final int? color;

  const ChromeProfile({
    required this.flavor,
    required this.directory,
    required this.name,
    this.email,
    this.accountName,
    this.picture,
    this.color,
  });

  /// La riga della card: «Mario — mario@gmail.com (Chrome, Profile 1)».
  String get label {
    final who = email == null ? name : '$name — $email';
    return '$who (${flavor.label}, $directory)';
  }

  @override
  bool operator ==(Object other) =>
      other is ChromeProfile &&
      other.flavor == flavor &&
      other.directory == directory &&
      other.name == name &&
      other.email == email &&
      other.accountName == accountName &&
      other.picture == picture &&
      other.color == color;

  @override
  int get hashCode =>
      Object.hash(flavor, directory, name, email, accountName, picture, color);

  @override
  String toString() => 'ChromeProfile($label)';
}

/// Legge i profili dal file `Local State` di Chrome e Chromium.
///
/// Dart puro, solo lettura. Un file assente, illeggibile o rovinato vale
/// «nessun profilo»: la card offre comunque il Chrome di BrainiacPlus.
class ChromeProfiles {
  /// La home dell'utente; null = `$HOME`.
  final String? home;

  /// `Platform.operatingSystem`; null = questa macchina. Nei test, finto.
  final String? platform;

  const ChromeProfiles({this.home, this.platform});

  String get _home => home ?? userHomeDir() ?? '';

  File localStateFile(ChromeFlavor flavor) => File(
    '$_home/${flavor.dataDirOn(platform ?? Platform.operatingSystem)}/Local State',
  );

  /// Tutti i profili trovati, prima Chrome e poi Chromium, ognuno
  /// nell'ordine in cui Chrome li mostra.
  List<ChromeProfile> list() => [
    for (final flavor in ChromeFlavor.values) ..._read(flavor),
  ];

  List<ChromeProfile> _read(ChromeFlavor flavor) {
    try {
      final file = localStateFile(flavor);
      if (!file.existsSync()) return const [];
      return parseLocalState(
        file.readAsStringSync(),
        flavor,
        dataDir: file.parent.path,
      );
    } catch (_) {
      return const [];
    }
  }

  /// Estrae i profili dal testo di un `Local State`.
  ///
  /// Legge soltanto `profile.info_cache` (`name`, `user_name`, `gaia_name`,
  /// l'immagine e il colore dell'avatar) e `profile.profiles_order`. Un
  /// testo che non è JSON, o una voce senza nome, si salta senza errori.
  /// Con [dataDir] (la cartella di `Local State`) cerca anche l'immagine
  /// dell'account in ogni profilo.
  static List<ChromeProfile> parseLocalState(
    String text,
    ChromeFlavor flavor, {
    String? dataDir,
  }) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return const [];
    }
    if (json is! Map) return const [];
    final profile = json['profile'];
    if (profile is! Map) return const [];
    final cache = profile['info_cache'];
    if (cache is! Map) return const [];

    final found = <String, ChromeProfile>{};
    for (final entry in cache.entries) {
      final dir = entry.key;
      final info = entry.value;
      if (dir is! String || dir.isEmpty || info is! Map) continue;
      if (dir.contains('/') || dir.contains('..')) continue;
      final name = _text(info['name']);
      if (name == null) continue;
      found[dir] = ChromeProfile(
        flavor: flavor,
        directory: dir,
        name: name,
        email: _text(info['user_name']),
        accountName: _text(info['gaia_name']),
        picture: dataDir == null
            ? null
            : _picture(dataDir, dir, _text(info['gaia_picture_file_name'])),
        color:
            _color(info['profile_highlight_color']) ??
            _color(info['default_avatar_fill_color']),
      );
    }

    final order = profile['profiles_order'];
    final ordered = <ChromeProfile>[
      if (order is List)
        for (final dir in order.whereType<String>())
          if (found.containsKey(dir)) found.remove(dir)!,
    ];
    final rest = found.values.toList()
      ..sort((a, b) => a.directory.compareTo(b.directory));
    return [...ordered, ...rest];
  }

  static String? _text(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// L'immagine più grande che la card legge: un avatar di Google è di
  /// pochi KB.
  static const maxPictureBytes = 2 * 1024 * 1024;

  /// `<dataDir>/<dir>/<file>` se è un file vero (non un link), non vuoto e
  /// sotto [maxPictureBytes]; il nome è una voce sola, senza separatori.
  static String? _picture(String dataDir, String dir, String? file) {
    if (file == null || file.contains('/') || file.contains('..')) {
      return null;
    }
    final path = '$dataDir/$dir/$file';
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final size = File(path).lengthSync();
      return size > 0 && size <= maxPictureBytes ? path : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Chrome salva i colori come interi con segno (ARGB a 32 bit).
  static int? _color(Object? value) {
    if (value is! int) return null;
    final argb = value & 0xFFFFFFFF;
    return argb == 0 ? null : argb | 0xFF000000;
  }
}
