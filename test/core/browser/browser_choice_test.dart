import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  late BrowserChoiceStore store;

  setUp(() {
    home = Directory.systemTemp.createTempSync('browser_choice');
    store = BrowserChoiceStore(home: home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  const everyday = EverydayChrome(
    flavor: ChromeFlavor.chrome,
    directory: 'Profile 1',
  );
  const dedicated = BrainiacChrome(profileId: 'mario-gmail-com');

  test('senza file nessuna scelta', () {
    expect(store.read('/p'), isNull);
    expect(store.read(null), isNull);
  });

  test('scrive e rilegge per progetto e per la chat libera', () {
    expect(store.write('/progetti/a', everyday), isTrue);
    expect(store.write(null, dedicated), isTrue);

    final again = BrowserChoiceStore(home: home.path);
    expect(again.read('/progetti/a'), everyday);
    expect(again.read(null), dedicated);
    expect(again.read(''), dedicated);
    expect(again.read('/progetti/b'), isNull);
  });

  test('il file sta in ~/.brainiac/browser.json, con schema', () {
    store.write('/p', everyday);
    final json = jsonDecode(
      File('${home.path}/.brainiac/browser.json').readAsStringSync(),
    );
    expect(json, {
      'schema': 1,
      'choices': {
        '/p': {
          'mode': 'everyday',
          'flavor': 'chrome',
          'directory': 'Profile 1',
        },
      },
    });
  });

  test('una nuova scelta sostituisce la vecchia, forget la toglie', () {
    store.write('/p', everyday);
    store.write('/p', dedicated);
    expect(store.read('/p'), dedicated);

    store.forget('/p');
    expect(store.read('/p'), isNull);
  });

  group('file rovinati valgono nessuna scelta', () {
    void raw(String text) {
      store.file.parent.createSync(recursive: true);
      store.file.writeAsStringSync(text);
    }

    test('non JSON', () {
      raw('{rotto');
      expect(store.read('/p'), isNull);
    });

    test('schema diverso', () {
      raw(
        jsonEncode({
          'schema': 2,
          'choices': {'/p': everyday.toJson()},
        }),
      );
      expect(store.read('/p'), isNull);
    });

    test('voci non valide si scartano, le buone restano', () {
      raw(
        jsonEncode({
          'schema': 1,
          'choices': {
            '/a': {'mode': 'brainiac', 'profile': '../../etc'},
            '/b': {'mode': 'everyday', 'flavor': 'firefox', 'directory': 'D'},
            '/c': {'mode': 'everyday', 'flavor': 'chrome', 'directory': '../x'},
            '/d': {'mode': 'boh'},
            '/e': dedicated.toJson(),
          },
        }),
      );
      expect(store.read('/a'), isNull);
      expect(store.read('/b'), isNull);
      expect(store.read('/c'), isNull);
      expect(store.read('/d'), isNull);
      expect(store.read('/e'), dedicated);
    });
  });

  test('una scrittura impossibile risponde false senza eccezioni', () {
    File('${home.path}/.brainiac').writeAsStringSync('non una cartella');
    expect(store.write('/p', everyday), isFalse);
  });

  group('BrainiacChrome.idFrom', () {
    test('da email a id di cartella', () {
      expect(BrainiacChrome.idFrom('Mario@Gmail.com'), 'mario-gmail-com');
    });

    test('vuoto o solo simboli', () {
      expect(BrainiacChrome.idFrom(''), 'profilo');
      expect(BrainiacChrome.idFrom('@@@'), 'profilo');
    });

    test('lungo: tagliato e sempre valido', () {
      final id = BrainiacChrome.idFrom('${'a' * 39}-${'b' * 20}');
      expect(id.length, lessThanOrEqualTo(40));
      expect(BrainiacChrome.isValidId(id), isTrue);
    });

    test('isValidId rifiuta percorsi e maiuscole', () {
      expect(BrainiacChrome.isValidId('../x'), isFalse);
      expect(BrainiacChrome.isValidId('Mario'), isFalse);
      expect(BrainiacChrome.isValidId('-a'), isFalse);
      expect(BrainiacChrome.isValidId('a'), isTrue);
    });
  });

  group('il Chrome di tutti i giorni', () {
    test('il flag è acceso dalla fase 1.5', () {
      expect(kEverydayChromeReady, isTrue);
      expect(browserChoiceUsable(everyday), isTrue);
    });

    test('col flag spento: solo i Chrome di BrainiacPlus', () {
      expect(browserChoiceUsable(dedicated, everydayReady: false), isTrue);
      expect(browserChoiceUsable(everyday, everydayReady: false), isFalse);
    });

    test(
      'con il collegamento pronto il Chrome di tutti i giorni è usabile',
      () {
        expect(browserChoiceUsable(everyday, everydayReady: true), isTrue);
        expect(browserChoiceUsable(dedicated, everydayReady: true), isTrue);
      },
    );
  });
}
