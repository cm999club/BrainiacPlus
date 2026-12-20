// Testo ostile della pagina contro ogni regola (DEV B+ dopo il tredicesimo
// giro): le RegExp di Dart fanno backtracking, e una pagina sceglie titolo,
// indirizzo, nomi, valori e testo. Ogni regola che tocca testo della pagina
// ha qui un input da circa 200 KB costruito contro di lei, e deve finire
// sotto un secondo. Tutto gira nell'isolate dell'interfaccia.
import 'package:brainiac_plus/core/browser/browser_backend.dart';
import 'package:brainiac_plus/core/browser/compact_page.dart';
import 'package:brainiac_plus/core/browser/snapshot_nodes.dart';
import 'package:flutter_test/flutter_test.dart';

const _pw = kBrowserBackendPlaywright;
const _dt = kBrowserBackendChromeDevtools;

/// Circa 200 KB.
const _size = 200 * 1024;

String _fill(String unit, {int size = _size}) =>
    unit * (size ~/ unit.length + 1);

/// Un megabyte: per i cicli, dove un costo quadratico a 200 KB sta ancora
/// sotto il secondo ma a un mega no.
const _mega = 1024 * 1024;

void _fast(String what, void Function() run) {
  final clock = Stopwatch()..start();
  run();
  clock.stop();
  expect(clock.elapsed, lessThan(const Duration(seconds: 1)), reason: what);
}

/// Una lettura di Playwright con [body] nel blocco dell'albero.
String _pwRead(String body, {String title = 'T', String url = 'https://x/'}) =>
    '### Page\n- Page URL: $url\n- Page Title: $title\n### Snapshot\n'
    '```yaml\n$body\n```';

SnapshotNode _field(String name, {String value = ''}) => SnapshotNode(
  indent: 0,
  role: 'textbox',
  ref: 'e1',
  name: name,
  attrs: {if (value.isNotEmpty) 'value': value},
);

void main() {
  group('snapshot_nodes: le righe di Playwright', () {
    test('_pwAttr: una riga con migliaia di attributi', () {
      _fast('attributi', () {
        parseSnapshotNodes(_pwRead('- button "x"${_fill(' [a]')}'), _pw);
      });
    });

    test('_pwQuotedKey: una chiave fra apici fatta di apici', () {
      _fast('apici', () {
        parseSnapshotNodes(_pwRead("- '${_fill("''")}'"), _pw);
        parseSnapshotNodes(_pwRead("- '${_fill("a'")}"), _pw);
      });
    });

    test('_pwQuotedKey: apici a migliaia e un separatore di riga dopo', () {
      // DEV B+ su c3533134, page-text-dos-2: con `(.*)$` ogni coppia `''`
      // era un punto da cui ripartire.
      // Sotto i 64 KB a cui si taglia una riga, perché il separatore resti.
      final pairs = "''" * 30000;
      _fast('separatori', () {
        parseSnapshotNodes(_pwRead("- '$pairs'\rX"), _pw);
        parseSnapshotNodes(_pwRead("- '$pairs'\u2028X"), _pw);
      });
    });

    test('_pwLine: spazi senza trattino, e ruoli lunghissimi', () {
      _fast('spazi', () {
        parseSnapshotNodes(_pwRead(_fill(' ')), _pw);
        parseSnapshotNodes(_pwRead('- ${_fill('a-')}'), _pw);
      });
    });

    test('un nome con escape a migliaia', () {
      _fast('escape', () {
        parseSnapshotNodes(_pwRead('- button "${_fill(r'\"')}"'), _pw);
        parseSnapshotNodes(_pwRead('- button "${_fill(r'\u00')}"'), _pw);
      });
    });

    test('_pwUrl: righe di indirizzo lunghissime o a migliaia', () {
      _fast('url', () {
        parseSnapshotNodes(_pwRead('- link "a"\n  - /url: ${_fill('x')}'), _pw);
        parseSnapshotNodes(_pwRead(_fill('  - /url: x\n')), _pw);
      });
    });

    test('_pwHeader e _pwStatus: titolo, indirizzo e stato enormi', () {
      _fast('testata', () {
        snapshotHeader(
          _pwRead('- button "x"', title: _fill('a '), url: _fill('?a=')),
          _pw,
        );
        snapshotHeader(
          '### Page\n- HTTP status: ${_fill('4 ')}\n- Page status: '
          '${_fill(' x')}',
          _pw,
        );
      });
    });
  });

  group('i cicli, a un megabyte', () {
    test('_pwAttr: gli attributi si leggono senza copiare la riga', () {
      _fast('attributi', () {
        parseSnapshotNodes(
          _pwRead('- button "x"${_fill(' [a]', size: _mega)}'),
          _pw,
        );
      });
    });

    test('_pwUrl: un indirizzo cerca il suo link solo vicino', () {
      _fast('url', () {
        parseSnapshotNodes(
          _pwRead(_fill('- link "a"\n- /url: x\n', size: _mega)),
          _pw,
        );
      });
    });

    test('un menu di 300.000 opzioni con la scelta in fondo', () {
      final nodes = [
        const SnapshotNode(indent: 0, role: 'combobox', ref: 'e1', name: 'C'),
        for (var k = 0; k < 300000; k++)
          SnapshotNode(
            indent: 2,
            role: 'option',
            name: 'o$k',
            attrs: {if (k == 299999) 'selected': ''},
          ),
      ];
      late String out;
      _fast('menu', () {
        out = compactNodes(nodes, (
          title: 't',
          url: 'https://x/',
          status: '',
        ), maxChars: 12000);
      });
      expect(out, contains('= "o299999"'));
    });

    // DEV B+, r18 (R18-MASK-NAME-RULES-FREEZE): le regole dei nomi segreti
    // girano su ogni campo di testo, con RegExp Unicode fino a 512 unità per
    // nome: 28.000 campi col nome di 256 emoji costavano 9,6 s a lettura.
    // Ogni regola vuole una lettera: un nome senza lettere non le prova.
    test('nomi di campo senza lettere: le regole dei segreti non girano', () {
      final emoji = '😀' * 256;
      final fields = [
        for (var k = 0; k < 28000; k++)
          SnapshotNode(indent: 0, role: 'textbox', ref: 'e$k', name: emoji),
      ];
      _fast('campi', () => markPasswords(fields, refs: const {}));
      expect(secretByName(emoji), isFalse);
      expect(secretByName('${'😀' * 10} password'), isTrue);
    });

    test(
      'testo di sole emoji: lettura ed etichette non scorrono la RegExp',
      () {
        // DEV B+, r17 (R17-FREEZE-LETTERLESS-TEXT): `[\p{L}\p{N}]` su un testo
        // senza lettere scorre tutta la stringa, un carattere alla volta con le
        // proprietà Unicode: 50.000 paragrafi di emoji tenevano ferma l'app
        // 7 s a ogni lettura (il testo coperto, «•••» ed emoji, è sempre così).
        final emoji = '😀🎉' * 58;
        final paragraphs = [
          for (var k = 0; k < 30000; k++)
            SnapshotNode(indent: 0, role: 'paragraph', name: emoji),
        ];
        _fast('lettura', () {
          compactNodes(paragraphs, (
            title: 't',
            url: 'https://x/',
            status: '',
          ), maxChars: 12000);
        });
        final buttons = [
          for (var k = 0; k < 30000; k++)
            SnapshotNode(
              indent: 0,
              role: 'button',
              ref: 'e$k',
              name: '',
              inline: emoji,
            ),
        ];
        _fast('etichette', () {
          for (var i = 0; i < buttons.length; i++) {
            elementLabel(buttons, i);
          }
        });
      },
    );

    test('la lettura compatta su un albero profondissimo', () {
      final deep = [
        for (var i = 0; i < 40000; i++)
          SnapshotNode(
            indent: i,
            role: i.isEven ? 'textbox' : 'option',
            ref: 'e$i',
            name: 'a',
          ),
      ];
      _fast('profondo', () {
        compactNodes(deep, (
          title: 't',
          url: 'https://x/',
          status: '',
        ), maxChars: 12000);
      });
    });
  });

  group('i tagli prima delle regole', () {
    test('indirizzo, titolo e testo grezzo da 20 MB: i tagli tengono', () {
      // DEV B+ su c3533134: i tagli si potevano togliere coi test verdi.
      // Senza, queste righe costano 7,7-9,6 s ciascuna (misura del
      // 2026-11-22); con, meno di 100 ms.
      final big = 'a=1&' * (5 * 1024 * 1024);
      _fast('query', () => compactUrl('https://x.example/p?$big'));
      _fast('frammento', () => compactUrl('https://x.example/p#$big'));
      _fast('percorso', () => compactUrl('https://x.example/p;$big'));
      _fast('titolo', () => compactTitle('?$big'));
      _fast('testo grezzo', () => maskSecretParams('?$big'));
    });

    test('un ref più lungo di 32 caratteri non è un ref', () {
      expect(isEngineRef('e${'1' * 40}', _pw), isFalse);
      expect(isEngineRef('${'1' * 40}_1', _dt), isFalse);
      expect(isEngineRef('f3e21', _pw), isTrue);
      expect(isEngineRef('12_345', _dt), isTrue);
    });

    test('il taglio di un\'etichetta lunga non crea parole da segreto', () {
      // DEV B+ su 641da6f4: inizio e fine uniti da uno spazio facevano di
      // «Pakis|tan» un «tan», e un campo normale diventava segreto.
      final tail = 'tan, India e Nepal: ${'scrivi qui il tuo messaggio ' * 9}';
      final cut = tail.substring(0, 256);
      final name = '${'Raccontaci il viaggio, ' * 13}ad esempio Pakis$cut';
      expect(name.length, greaterThan(512));
      expect(name.substring(name.length - 256), startsWith('tan, India'));
      expect(secretByName(name), isFalse);
      // Una parola vera in fondo resta.
      expect(secretByName('${'Raccontaci il viaggio, ' * 30} il PIN'), isTrue);
    });

    test('un\'etichetta lunghissima con la parola in fondo resta segreta', () {
      final n = markPasswords([_field('${'Inserisci qui ' * 100}la password')]);
      expect(n.single.password, isTrue);
      final head = markPasswords([_field('Password ${'di accesso ' * 100}')]);
      expect(head.single.password, isTrue);
    });
  });

  group('snapshot_nodes: le righe di Chrome DevTools', () {
    test('_dtLine e _space: una riga uid lunghissima', () {
      _fast('uid', () {
        parseSnapshotNodes('uid=1_1 ${_fill(' ')}', _dt);
        parseSnapshotNodes('uid=1_1 button "${_fill('a ')}"', _dt);
        parseSnapshotNodes('${_fill(' ')}uid=1_1 button', _dt);
      });
    });

    test('attributi a migliaia letti da destra', () {
      _fast('attributi', () {
        parseSnapshotNodes('uid=1_1 button "x"${_fill(' a="x"')}', _dt);
        parseSnapshotNodes('uid=1_1 button "x${_fill(' z="')}', _dt);
      });
    });

    test('_dtUid: righe di seguito a migliaia', () {
      _fast('seguito', () {
        parseSnapshotNodes('uid=1_1 StaticText "a\n${_fill('x\n')}"', _dt);
        snapshotHeader('uid=1_1 RootWebArea "${_fill('t')}"', _dt);
      });
    });
  });

  group('snapshot_nodes: etichette, valori, ref, separatori', () {
    test('_passwordName: etichette costruite contro ogni ramo', () {
      for (final unit in [
        'codice ${'x' * 30} ',
        'nr. ',
        'numero di ',
        'numero della carta ',
        'one time ',
        'o-',
        'carta ',
        'parola d',
      ]) {
        _fast(unit, () => markPasswords([_field(_fill(unit))]));
      }
    });

    test('valori coperti a centinaia contro un mega di testo', () {
      // Quindicesimo giro: la copertura era valori × nodi × lunghezza; con
      // 150 campi nascosti ogni lettura bloccava l'app 12-38 s.
      final nodes = [
        for (var k = 0; k < 150; k++)
          SnapshotNode(
            indent: 0,
            role: 'textbox',
            ref: 'p$k',
            name: 'PIN',
            attrs: {'value': '${'a' * 250}b$k'},
          ),
        for (var k = 0; k < 150; k++)
          SnapshotNode(indent: 0, role: 'paragraph', name: 'a' * 8000),
      ];
      _fast('copertura', () => markPasswords(nodes));
      // E troppi valori in un documento: si copre tutto, in fretta.
      final many = [
        for (var k = 0; k < 2000; k++)
          SnapshotNode(
            indent: 0,
            role: 'textbox',
            ref: 'p$k',
            name: 'PIN',
            attrs: {'value': '${'v' * 60}$k'},
          ),
        const SnapshotNode(indent: 0, role: 'button', ref: 'b', name: 'Paga'),
      ];
      late List<SnapshotNode> out;
      _fast('troppi', () => out = markPasswords(many));
      expect(out.last.name, isNot('Paga'));
    });

    test('valori corti contro un testo non ASCII: veloce come in ASCII', () {
      // DEV B+, R16-DOS-SCRUB-NONASCII: a ogni fine di un valore corto la
      // copertura guarda i caratteri vicini, e per uno non ASCII faceva una
      // String e una RegExp Unicode. 8 milioni di «·» fermavano la lettura
      // 2,6 s, da 5 a 10 volte più che lo stesso testo in ASCII.
      List<SnapshotNode> page(String c) => [
        for (final (k, v) in [c * 3, c * 4, c * 5].indexed)
          SnapshotNode(
            indent: 0,
            role: 'textbox',
            ref: 'p$k',
            name: 'PIN',
            attrs: {'value': v},
          ),
        for (var k = 0; k < 250; k++)
          SnapshotNode(indent: 0, role: 'paragraph', name: c * 8000),
      ];
      Duration best(String c) {
        final nodes = page(c);
        var out = const Duration(days: 1);
        for (var run = 0; run < 3; run++) {
          final clock = Stopwatch()..start();
          markPasswords(nodes);
          if (clock.elapsed < out) out = clock.elapsed;
        }
        return out;
      }

      final ascii = best('a');
      for (final c in ['·', 'é', 'ж']) {
        expect(
          best(c),
          lessThan(ascii * 2.5 + const Duration(milliseconds: 50)),
          reason: '$c contro ASCII ${ascii.inMilliseconds} ms',
        );
      }
    });

    test(
      'cento schede costruite contro le chiavi: titolo e indirizzo veloci',
      () {
        // DEV B+, R16-DOS-TABS-MASK: ogni scheda copriva titolo, percorso,
        // query e frammento su 4.096 caratteri ciascuno, coppia per coppia:
        // 12-17 ms a scheda, e cento schede tenevano ferma l'app 1,2 s.
        final p = '${'ABc' * 20}PIN=3,5&';
        final q = _fill(p, size: 64 * 1024);
        final url = 'https://x.example/${p * 200}?$q#$q';
        final title = '?$q';
        final clock = Stopwatch()..start();
        for (var k = 0; k < 100; k++) {
          compactTitle(title);
          compactUrl(url);
        }
        clock.stop();
        expect(clock.elapsed, lessThan(const Duration(milliseconds: 300)));
      },
      // Un budget stretto, a freddo: misura il carico della macchina, non il
      // codice, e sta fuori dalla porta (DEV B+, r17, TABS-BUDGET-FLAKY). La
      // guardia nella porta è quella delle duemila schede.
      tags: ['perf'],
    );

    test('_bulletsOnly: un valore di soli pallini', () {
      _fast('pallini', () => markPasswords([_field('x', value: _fill('•'))]));
    });

    test('_pwRefShape e _dtRefShape: un ref enorme', () {
      _fast('ref', () {
        isEngineRef('e${_fill('1')}', _pw);
        isEngineRef('${_fill('1')}_1', _dt);
      });
    });

    test('_lineBreaks: separatori di riga a migliaia', () {
      _fast('separatori', () => lineSafe(_fill('\u2028\r')));
    });
  });

  group('compact_page', () {
    test('_word, _spaces e _bidi: nomi e testo enormi nella lettura', () {
      final nodes = [
        SnapshotNode(indent: 0, role: 'text', name: _fill('a \u202E ')),
        SnapshotNode(indent: 0, role: 'link', ref: 'e2', name: _fill('\t ')),
        _field(_fill('b'), value: _fill('c ')),
      ];
      _fast('lettura', () {
        compactNodes(nodes, (
          title: _fill('t '),
          url: 'https://x/${_fill('a')}',
          status: _fill('s '),
        ), maxChars: 12000);
      });
    });

    test('_urlParam: delimitatori e coppie a migliaia', () {
      for (final unit in ['?a', '&', ';a=', 'a=b&', '?=', '#a=1;']) {
        _fast(unit, () => maskSecretParams(_fill(unit)));
      }
      _fast('senza uguale', () => maskSecretParams('?${_fill('a')}'));
    });

    test('F3: valori annidati, codificati o rotti a migliaia', () {
      for (final unit in [
        '?n=/c?a=%2F%3F',
        'n=%252F%253Fa%253D1&',
        '#/r?a=1;',
        '%=?',
      ]) {
        _fast(unit, () => maskSecretParams(_fill(unit)));
      }
      _fast('un valore enorme', () {
        maskSecretParams('?n=${_fill('%25')}');
        maskSecretParams('?n=${_fill('%=?')}');
        maskSecretParams('?n=${_fill('%2525%253D')}');
      });
      _fast('url', () {
        compactUrl('https://x/?${_fill('n=%252F%253Fa%253D1&')}', max: 5000);
        compactUrl('https://x/#${_fill('/r?a=1;')}', max: 5000);
        compactUrl('https://x/?n=${_fill('%=?')}', max: 5000);
      });
    });

    test('_camel e _secretKey: chiavi lunghe in camelCase', () {
      _fast('camel', () {
        compactUrl('https://x/?${_fill('aB')}=1');
        compactUrl('https://x/?${_fill('verifCode')}=1');
        compactUrl('https://x/p${_fill(';userPin=1')}', max: 5000);
        compactTitle(_fill('?smsTan=1 '));
      });
    });

    test('oneLine e stripBidi su testo enorme', () {
      _fast('una riga', () {
        oneLine(_fill('a\n \u2066'), 200);
        stripBidi(_fill('\u202Ea'));
      });
    });
  });
}
