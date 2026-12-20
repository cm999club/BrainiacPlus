import 'dart:io';

import 'package:flutter/services.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// I login del Chrome della persona portati nella finestra di BrainiacPlus,
/// sito per sito (spec 2026-12-06-chrome-logins-design, scelta della
/// persona del 2026-12-06).
///
/// Qui si legge solo la copia del database `Cookies` di un profilo: i siti,
/// quanti cookie hanno, e le righe **ancora cifrate** come Chrome le ha
/// scritte. Decifrarle è del runner (`linux/runner/browser_logins.cc`), che
/// prende la chiave dal portachiavi e le passa a WebKit: i valori dei cookie
/// non passano mai da Dart, né arrivano al modello. Si legge solo quando la
/// persona apre «Importa i login da Chrome».

/// Una riga della tabella `cookies` di Chrome.
class ChromeCookieRow {
  /// `host_key`: `.github.com` vale per i sottodomini, `github.com` no.
  final String host;
  final String name;
  final String path;

  /// `expires_utc`, microsecondi dal 1601-01-01; 0 = cookie di sessione.
  final int expires;
  final bool secure;
  final bool httpOnly;

  /// -1 non detto, 0 nessuna, 1 lax, 2 strict.
  final int sameSite;

  /// `encrypted_value`, col prefisso `v10`/`v11`.
  final Uint8List encrypted;

  /// `value`: vuoto in ogni Chrome recente (il valore sta in [encrypted]).
  final String value;

  const ChromeCookieRow({
    required this.host,
    required this.name,
    required this.path,
    required this.expires,
    required this.secure,
    required this.httpOnly,
    required this.sameSite,
    required this.encrypted,
    this.value = '',
  });

  /// [now] in microsecondi Chrome ([chromeMicros]).
  bool expiredAt(int now) => expires != 0 && expires <= now;

  Map<String, Object?> toChannel() => {
    'host': host,
    'name': name,
    'path': path,
    'expires': expires,
    'secure': secure,
    'httpOnly': httpOnly,
    'sameSite': sameSite,
    'encrypted': encrypted,
    'value': value,
  };
}

/// Microsecondi dal 1601-01-01, l'orologio dei cookie di Chrome.
int chromeMicros(DateTime when) =>
    when.toUtc().microsecondsSinceEpoch + 11644473600 * 1000000;

/// I suffissi a due pezzi più comuni: `bbc.co.uk` è un sito, `co.uk` no.
const _twoPartSuffixes = {
  'co.uk',
  'org.uk',
  'ac.uk',
  'gov.uk',
  'com.br',
  'com.au',
  'net.au',
  'co.jp',
  'co.in',
  'co.nz',
  'co.za',
  'com.mx',
  'com.ar',
  'com.tr',
  'com.cn',
  'com.hk',
  'com.sg',
  'co.kr',
  'gov.it',
};

/// Il sito di un `host_key`: `.mail.google.com` → `google.com`. Un
/// indirizzo IP o `localhost` resta com'è.
String chromeSiteOf(String host) {
  var h = host.trim().toLowerCase();
  while (h.startsWith('.')) {
    h = h.substring(1);
  }
  if (h.isEmpty || InternetAddress.tryParse(h) != null) return h;
  final labels = h.split('.');
  if (labels.length <= 2) return h;
  final lastTwo = labels.sublist(labels.length - 2).join('.');
  final keep = _twoPartSuffixes.contains(lastTwo) ? 3 : 2;
  return labels.sublist(labels.length - keep).join('.');
}

/// Un sito del profilo, come lo mostra la scheda.
class ChromeLoginSite {
  final String site;
  final int cookies;
  const ChromeLoginSite(this.site, this.cookies);

  @override
  bool operator ==(Object other) =>
      other is ChromeLoginSite &&
      other.site == site &&
      other.cookies == cookies;

  @override
  int get hashCode => Object.hash(site, cookies);

  @override
  String toString() => 'ChromeLoginSite($site, $cookies)';
}

/// I cookie letti da un profilo, con la versione del database (dalla 24
/// il valore decifrato comincia con l'impronta dell'host: il runner la
/// toglie).
class ChromeCookieJar {
  final ChromeProfile profile;
  final int metaVersion;
  final List<ChromeCookieRow> rows;

  const ChromeCookieJar({
    required this.profile,
    required this.metaVersion,
    required this.rows,
  });

  /// I siti con almeno un cookie non scaduto, dal più ricco; a parità in
  /// ordine alfabetico.
  List<ChromeLoginSite> sites({DateTime? now}) {
    final at = chromeMicros(now ?? DateTime.now());
    final counts = <String, int>{};
    for (final r in rows) {
      if (r.expiredAt(at)) continue;
      final site = chromeSiteOf(r.host);
      if (site.isEmpty) continue;
      counts[site] = (counts[site] ?? 0) + 1;
    }
    final list = [
      for (final e in counts.entries) ChromeLoginSite(e.key, e.value),
    ];
    list.sort((a, b) {
      final byCount = b.cookies.compareTo(a.cookies);
      return byCount != 0 ? byCount : a.site.compareTo(b.site);
    });
    return list;
  }

  /// Le righe dei siti scelti, senza le scadute.
  List<ChromeCookieRow> rowsFor(Set<String> sites, {DateTime? now}) {
    final at = chromeMicros(now ?? DateTime.now());
    return [
      for (final r in rows)
        if (!r.expiredAt(at) && sites.contains(chromeSiteOf(r.host))) r,
    ];
  }
}

/// Non si legge: il profilo non ha cookie, o il file non si apre.
class ChromeLoginsUnavailable implements Exception {
  final String message;
  const ChromeLoginsUnavailable(this.message);
  @override
  String toString() => message;
}

/// Legge il database `Cookies` di un profilo da una copia privata, così
/// Chrome può restare aperto e il file vero non si tocca.
class ChromeCookieReader {
  /// La home dell'utente; null = `$HOME`.
  final String? home;

  const ChromeCookieReader({this.home});

  String get _home => home ?? userHomeDir() ?? '';

  /// `Network/Cookies` nei Chrome dal 96, `Cookies` prima.
  File? cookiesFile(ChromeProfile profile) {
    final dir = '$_home/${profile.flavor.userDataDir}/${profile.directory}';
    for (final rel in const ['Network/Cookies', 'Cookies']) {
      final f = File('$dir/$rel');
      if (f.existsSync()) return f;
    }
    return null;
  }

  Future<ChromeCookieJar> read(ChromeProfile profile) async {
    final source = cookiesFile(profile);
    if (source == null) {
      throw ChromeLoginsUnavailable(
        'Il profilo «${profile.name}» non ha cookie da importare.',
      );
    }
    final tmp = await Directory.systemTemp.createTemp('brainiac-cookies-');
    try {
      await Process.run('/usr/bin/chmod', ['700', tmp.path]);
      final copy = '${tmp.path}/Cookies';
      await source.copy(copy);
      for (final side in const ['-wal', '-journal']) {
        final f = File('${source.path}$side');
        if (f.existsSync()) await f.copy('$copy$side');
      }
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(copy);
      try {
        return ChromeCookieJar(
          profile: profile,
          metaVersion: await _metaVersion(db),
          rows: await _rows(db),
        );
      } finally {
        await db.close();
      }
    } on DatabaseException catch (e) {
      throw ChromeLoginsUnavailable('Il database dei cookie non si apre: $e');
    } finally {
      await tmp.delete(recursive: true);
    }
  }

  static Future<int> _metaVersion(Database db) async {
    final meta = await db.rawQuery(
      "SELECT value FROM meta WHERE key = 'version'",
    );
    if (meta.isEmpty) return 0;
    return int.tryParse('${meta.first['value']}') ?? 0;
  }

  static Future<List<ChromeCookieRow>> _rows(Database db) async {
    final rows = await db.rawQuery(
      'SELECT host_key, name, path, expires_utc, is_secure, is_httponly, '
      'samesite, encrypted_value, value FROM cookies',
    );
    return [
      for (final r in rows)
        ChromeCookieRow(
          host: '${r['host_key'] ?? ''}',
          name: '${r['name'] ?? ''}',
          path: '${r['path'] ?? '/'}',
          expires: (r['expires_utc'] as int?) ?? 0,
          secure: r['is_secure'] == 1,
          httpOnly: r['is_httponly'] == 1,
          sameSite: (r['samesite'] as int?) ?? -1,
          encrypted: switch (r['encrypted_value']) {
            final Uint8List b => b,
            final List<int> b => Uint8List.fromList(b),
            _ => Uint8List(0),
          },
          value: '${r['value'] ?? ''}',
        ),
    ];
  }
}

/// Com'è andato un import.
class ChromeLoginsImport {
  final int imported;
  final int failed;
  const ChromeLoginsImport({required this.imported, required this.failed});
}

/// Il canale col runner: le righe cifrate vanno, tornano solo i conti.
class BrowserLoginsChannel {
  final MethodChannel _channel;

  const BrowserLoginsChannel([
    this._channel = const MethodChannel('brainiac/browser_logins'),
  ]);

  Future<ChromeLoginsImport> import(
    ChromeCookieJar jar,
    Set<String> sites, {
    DateTime? now,
  }) async {
    final rows = jar.rowsFor(sites, now: now);
    if (rows.isEmpty) return const ChromeLoginsImport(imported: 0, failed: 0);
    final reply = await _channel.invokeMapMethod<String, Object?>('import', {
      'application': jar.profile.flavor == ChromeFlavor.chrome
          ? 'chrome'
          : 'chromium',
      'metaVersion': jar.metaVersion,
      'cookies': [for (final r in rows) r.toChannel()],
    });
    return ChromeLoginsImport(
      imported: (reply?['imported'] as int?) ?? 0,
      failed: (reply?['failed'] as int?) ?? 0,
    );
  }
}
