import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:flutter_test/flutter_test.dart';

String _localState({
  required Map<String, Object?> cache,
  List<String>? order,
  Map<String, Object?> extra = const {},
}) => jsonEncode({
  'profile': {
    'info_cache': cache,
    'profiles_order': ?order,
    'last_used': 'Default',
  },
  ...extra,
});

void main() {
  group('parseLocalState', () {
    test('legge nome, email e account, nell\'ordine di Chrome', () {
      final text = _localState(
        cache: {
          'Default': {
            'name': 'Mario',
            'user_name': 'mario@gmail.com',
            'gaia_name': 'Mario Rossi',
          },
          'Profile 3': {'name': 'Lavoro', 'user_name': 'mario@azienda.it'},
        },
        order: ['Profile 3', 'Default'],
      );

      final profiles = ChromeProfiles.parseLocalState(
        text,
        ChromeFlavor.chrome,
      );

      expect(profiles, const [
        ChromeProfile(
          flavor: ChromeFlavor.chrome,
          directory: 'Profile 3',
          name: 'Lavoro',
          email: 'mario@azienda.it',
        ),
        ChromeProfile(
          flavor: ChromeFlavor.chrome,
          directory: 'Default',
          name: 'Mario',
          email: 'mario@gmail.com',
          accountName: 'Mario Rossi',
        ),
      ]);
    });

    test('un profilo senza accesso a Chrome non ha email', () {
      final text = _localState(
        cache: {
          'Profile 1': {'name': 'Ospite', 'user_name': '', 'gaia_name': ''},
        },
      );

      final p = ChromeProfiles.parseLocalState(text, ChromeFlavor.chromium);

      expect(p.single.email, isNull);
      expect(p.single.accountName, isNull);
      expect(p.single.label, 'Ospite (Chromium, Profile 1)');
    });

    test('la riga della card mostra nome, email, browser e cartella', () {
      const p = ChromeProfile(
        flavor: ChromeFlavor.chrome,
        directory: 'Default',
        name: 'Mario',
        email: 'mario@gmail.com',
      );
      expect(p.label, 'Mario — mario@gmail.com (Chrome, Default)');
    });

    test('senza profiles_order ordina per cartella', () {
      final text = _localState(
        cache: {
          'Profile 2': {'name': 'B'},
          'Default': {'name': 'A'},
        },
      );

      final dirs = ChromeProfiles.parseLocalState(
        text,
        ChromeFlavor.chrome,
      ).map((p) => p.directory);

      expect(dirs, ['Default', 'Profile 2']);
    });

    test(
      'profiles_order con voci sconosciute o mancanti non perde profili',
      () {
        final text = _localState(
          cache: {
            'Default': {'name': 'A'},
            'Profile 1': {'name': 'B'},
          },
          order: ['Profile 9', 'Profile 1'],
        );

        final dirs = ChromeProfiles.parseLocalState(
          text,
          ChromeFlavor.chrome,
        ).map((p) => p.directory);

        expect(dirs, ['Profile 1', 'Default']);
      },
    );

    test('salta voci senza nome, non mappe e cartelle che escono', () {
      final text = _localState(
        cache: {
          'Default': {'name': '  '},
          'Profile 1': 'rotto',
          '../evil': {'name': 'X'},
          'a/b': {'name': 'Y'},
          'Profile 2': {'name': 'Buono', 'user_name': 42},
        },
      );

      final p = ChromeProfiles.parseLocalState(text, ChromeFlavor.chrome);

      expect(p.map((e) => e.directory), ['Profile 2']);
      expect(p.single.email, isNull);
    });

    test('non legge nient\'altro del file (cookie, password)', () {
      final text = _localState(
        cache: {
          'Default': {
            'name': 'A',
            'user_name': 'a@b.it',
            'gaia_id': '123',
            'avatar_icon': 'x',
          },
        },
        extra: {
          'os_crypt': {'encrypted_key': 'SEGRETO'},
        },
      );

      final p = ChromeProfiles.parseLocalState(text, ChromeFlavor.chrome);

      expect(p.single.toString(), isNot(contains('SEGRETO')));
      expect(p.single.toString(), isNot(contains('123')));
    });

    for (final bad in [
      '',
      'non json',
      '[]',
      '{"profile": 1}',
      '{"profile": {}}',
    ]) {
      test('testo rovinato «$bad» vale nessun profilo', () {
        expect(
          ChromeProfiles.parseLocalState(bad, ChromeFlavor.chrome),
          isEmpty,
        );
      });
    }
  });

  group('list', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('chrome_home'));
    tearDown(() => home.deleteSync(recursive: true));

    void write(ChromeFlavor flavor, String text) {
      final f = File('${home.path}/${flavor.userDataDir}/Local State');
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(text);
    }

    test('unisce Chrome e Chromium, prima Chrome', () {
      write(
        ChromeFlavor.chromium,
        _localState(
          cache: {
            'Default': {'name': 'Cr'},
          },
        ),
      );
      write(
        ChromeFlavor.chrome,
        _localState(
          cache: {
            'Default': {'name': 'Ch'},
          },
        ),
      );

      final p = ChromeProfiles(home: home.path).list();

      expect(p.map((e) => '${e.flavor.name}:${e.name}'), [
        'chrome:Ch',
        'chromium:Cr',
      ]);
    });

    test('nessun browser installato: lista vuota', () {
      expect(ChromeProfiles(home: home.path).list(), isEmpty);
    });

    test('un file rovinato non nasconde l\'altro browser', () {
      write(ChromeFlavor.chrome, '{rotto');
      write(
        ChromeFlavor.chromium,
        _localState(
          cache: {
            'Default': {'name': 'Cr'},
          },
        ),
      );

      expect(ChromeProfiles(home: home.path).list().single.name, 'Cr');
    });

    test('l\'immagine dell\'account e il colore del profilo', () {
      write(
        ChromeFlavor.chrome,
        _localState(
          cache: {
            'Default': {
              'name': 'Mario',
              'gaia_picture_file_name': 'Google Profile Picture.png',
              // Chrome li salva come interi con segno.
              'profile_highlight_color': -14654801,
            },
            'Profile 1': {
              'name': 'Senza',
              'gaia_picture_file_name': 'Google Profile Picture.png',
              'default_avatar_fill_color': 0,
            },
            'Profile 2': {
              'name': 'Furbo',
              'gaia_picture_file_name': '../../segreto.png',
            },
          },
        ),
      );
      final dir = '${home.path}/.config/google-chrome';
      File('$dir/Default/Google Profile Picture.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      // Un link al posto dell'immagine non si segue.
      Directory('$dir/Profile 1').createSync(recursive: true);
      Link(
        '$dir/Profile 1/Google Profile Picture.png',
      ).createSync('$dir/Default/Google Profile Picture.png');

      final p = ChromeProfiles(home: home.path).list();

      expect(p[0].picture, '$dir/Default/Google Profile Picture.png');
      expect(p[0].color, 0xFF2062AF);
      expect(p[1].picture, isNull);
      expect(p[1].color, isNull);
      expect(p[2].picture, isNull);
    });
  });

  test('la cartella dei profili cambia col sistema', () {
    expect(
      const ChromeProfiles(
        home: '/Users/x',
        platform: 'macos',
      ).localStateFile(ChromeFlavor.chrome).path,
      '/Users/x/Library/Application Support/Google/Chrome/Local State',
    );
    expect(
      const ChromeProfiles(
        home: r'C:\Users\x',
        platform: 'windows',
      ).localStateFile(ChromeFlavor.chrome).path,
      r'C:\Users\x/AppData/Local/Google/Chrome/User Data/Local State',
    );
    expect(
      const ChromeProfiles(
        home: '/home/x',
        platform: 'linux',
      ).localStateFile(ChromeFlavor.chromium).path,
      '/home/x/.config/chromium/Local State',
    );
  });
}
