import 'dart:io';

import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/webview/chrome_logins.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _profile = ChromeProfile(
  flavor: ChromeFlavor.chrome,
  directory: 'Default',
  name: 'Persona',
);

ChromeCookieRow _row(String host, {int expires = 0, String name = 'sid'}) =>
    ChromeCookieRow(
      host: host,
      name: name,
      path: '/',
      expires: expires,
      secure: true,
      httpOnly: true,
      sameSite: 1,
      encrypted: Uint8List.fromList([118, 49, 49, 1, 2, 3]),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('il sito di un host', () {
    test('sottodomini e punto iniziale', () {
      expect(chromeSiteOf('.mail.google.com'), 'google.com');
      expect(chromeSiteOf('github.com'), 'github.com');
      expect(chromeSiteOf('.www.bbc.co.uk'), 'bbc.co.uk');
      expect(chromeSiteOf('127.0.0.1'), '127.0.0.1');
      expect(chromeSiteOf('localhost'), 'localhost');
    });
  });

  group('i siti di un profilo', () {
    final now = DateTime.utc(2026, 12, 6);
    final future = chromeMicros(DateTime.utc(2027));
    final past = chromeMicros(DateTime.utc(2025));
    final jar = ChromeCookieJar(
      profile: _profile,
      metaVersion: 24,
      rows: [
        _row('.github.com', expires: future),
        _row('github.com', expires: 0, name: 'user_session'),
        _row('.google.com', expires: future),
        _row('.vecchio.test', expires: past),
      ],
    );

    test('contano i cookie vivi, i più ricchi prima', () {
      expect(jar.sites(now: now), const [
        ChromeLoginSite('github.com', 2),
        ChromeLoginSite('google.com', 1),
      ]);
    });

    test('si importano solo le righe dei siti scelti', () {
      final rows = jar.rowsFor({'github.com'}, now: now);
      expect(rows.map((r) => r.name), ['sid', 'user_session']);
    });

    test('al runner vanno le righe cifrate, mai un valore in chiaro', () async {
      MethodCall? sent;
      const name = 'test/browser_logins';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel(name), (call) async {
            sent = call;
            return {'imported': 2, 'failed': 0};
          });
      final result = await const BrowserLoginsChannel(
        MethodChannel(name),
      ).import(jar, {'github.com'}, now: now);
      expect(result.imported, 2);
      final args = sent!.arguments as Map;
      expect(args['application'], 'chrome');
      expect(args['metaVersion'], 24);
      final cookies = (args['cookies'] as List).cast<Map>();
      expect(cookies, hasLength(2));
      expect(cookies.first['encrypted'], isA<Uint8List>());
      expect(cookies.first['value'], '');
    });

    test('nessun sito scelto: il runner non si chiama', () async {
      final result = await const BrowserLoginsChannel(
        MethodChannel('test/never'),
      ).import(jar, {}, now: now);
      expect(result.imported, 0);
    });
  });

  group('la lettura del profilo', () {
    late Directory home;

    setUp(() => home = Directory.systemTemp.createTempSync('chrome-home-'));
    tearDown(() => home.deleteSync(recursive: true));

    Future<String> makeDb(String rel) async {
      final path = '${home.path}/.config/google-chrome/Default/$rel';
      Directory(path).parent.createSync(recursive: true);
      sqfliteFfiInit();
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('CREATE TABLE meta (key TEXT, value TEXT)');
      await db.insert('meta', {'key': 'version', 'value': '24'});
      await db.execute(
        'CREATE TABLE cookies (host_key TEXT, name TEXT, path TEXT, '
        'expires_utc INTEGER, is_secure INTEGER, is_httponly INTEGER, '
        'samesite INTEGER, encrypted_value BLOB, value TEXT)',
      );
      await db.insert('cookies', {
        'host_key': '.github.com',
        'name': 'user_session',
        'path': '/',
        'expires_utc': 0,
        'is_secure': 1,
        'is_httponly': 1,
        'samesite': 1,
        'encrypted_value': Uint8List.fromList([118, 49, 48, 9, 9]),
        'value': '',
      });
      await db.close();
      return path;
    }

    test('legge Network/Cookies da una copia e lascia stare il file', () async {
      final path = await makeDb('Network/Cookies');
      final before = File(path).lastModifiedSync();
      final jar = await ChromeCookieReader(home: home.path).read(_profile);
      expect(jar.metaVersion, 24);
      expect(jar.rows.single.host, '.github.com');
      expect(jar.rows.single.encrypted, [118, 49, 48, 9, 9]);
      expect(jar.rows.single.secure, isTrue);
      expect(File(path).lastModifiedSync(), before);
    });

    test('un profilo senza cookie lo dice', () async {
      expect(
        () => ChromeCookieReader(home: home.path).read(_profile),
        throwsA(isA<ChromeLoginsUnavailable>()),
      );
    });
  });
}
