import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

/// Le id che il resto dell'app usa come chiavi (nome del server MCP,
/// chiave dello stato, `ai.storyteller.<id>`): l'ordine è quello delle
/// card e decide chi vince un'estensione contesa.
const _ids = [
  'photocraft',
  'vectorcraft',
  'filmcraft',
  'lightcraft',
  'pdfcraft',
  'effectcraft',
  'designcraft',
  'wordcraft',
  'soundcraft',
  'deckcraft',
  'cadcraft',
  'gridcraft',
];

void main() {
  group('catalogo', () {
    test('12 app, in ordine, con nomi ed etichette', () {
      expect(craftSuite.map((a) => a.id), orderedEquals(_ids));
      expect(
        craftSuite.map((a) => a.name),
        orderedEquals([
          'PhotoCraft',
          'VectorCraft',
          'FilmCraft',
          'LightCraft',
          'PdfCraft',
          'EffectCraft',
          'DesignCraft',
          'WordCraft',
          'SoundCraft',
          'DeckCraft',
          'CADCraft',
          'GridCraft',
        ]),
      );
      expect(craftSuite.first.labelIt, 'Fotoritocco');
      expect(craftSuite.last.labelIt, 'Fogli di calcolo');
      for (final app in craftSuite) {
        expect(app.labelIt.trim(), isNotEmpty, reason: app.id);
        expect(app.repo, 'storytold/${app.id}', reason: app.id);
        expect(app.kind, CraftAppKind.app, reason: app.id);
      }
    });

    test('il catalogo completo è la suite più il launcher, in coda', () {
      expect(craftCatalogue, hasLength(13));
      expect(craftCatalogue.take(12), orderedEquals(craftSuite));
      expect(craftCatalogue.last, same(craftLauncher));
      expect(craftLauncher.kind, CraftAppKind.launcher);
      expect(craftLauncher.repo, 'storytold/craft-launcher');
      expect(craftLauncher.extensions, isEmpty);
    });

    test(
      'id univoche, minuscole, al più 11 caratteri (tranne il launcher)',
      () {
        // 11 caratteri tengono «mcp__<id>__<tool>» entro i 64 dei nomi tool.
        final ids = craftCatalogue.map((a) => a.id).toList();
        expect(ids.toSet(), hasLength(ids.length));
        for (final app in craftSuite) {
          expect(app.id.length, lessThanOrEqualTo(11), reason: app.id);
          expect(app.id, matches(RegExp(r'^[a-z]+$')), reason: app.id);
        }
        expect(craftLauncher.id, 'artcraft-launcher');
      },
    );

    test('flatpakId e cliName derivano dall\'id', () {
      final photo = craftSuite.first;
      expect(photo.flatpakId, 'ai.storyteller.photocraft');
      expect(photo.cliName, 'photocraft-cli');
      expect(craftLauncher.flatpakId, 'ai.storyteller.artcraft-launcher');
    });

    test('estensioni minuscole, senza punto', () {
      for (final app in craftSuite) {
        for (final ext in app.extensions) {
          expect(ext, matches(RegExp(r'^[a-z0-9]+$')), reason: app.id);
        }
      }
    });

    test('ogni app ha un profilo MCP con allowlist, il launcher no', () {
      for (final app in craftSuite) {
        final mcp = app.mcp;
        expect(mcp, isNotNull, reason: app.id);
        expect(mcp!.allowedTools, isNotEmpty, reason: app.id);
        expect(
          mcp.allowedTools.toSet(),
          hasLength(mcp.allowedTools.length),
          reason: app.id,
        );
        for (final tool in mcp.allowedTools) {
          // Il nome che il modello vede deve stare nei 64 caratteri.
          expect(
            'mcp__${app.id}__$tool'.length,
            lessThanOrEqualTo(64),
            reason: '${app.id}/$tool',
          );
        }
      }
      expect(craftLauncher.mcp, isNull);
    });

    test('solo vectorcraft ha argomenti MCP fissi, ed è --headless', () {
      // Senza, la CLI cerca prima la GUI su 127.0.0.1:7979. Nessun flag di
      // root: la CLI ne accetta una sola e BrainiacPlus ne ha due.
      final extra = {for (final a in craftSuite) a.id: a.mcp!.extraArgs};
      expect(extra, {
        'photocraft': <String>[],
        'vectorcraft': ['--headless'],
        'filmcraft': <String>[],
        'lightcraft': <String>[],
        'pdfcraft': <String>[],
        'effectcraft': <String>[],
        'designcraft': <String>[],
        'wordcraft': <String>[],
        'soundcraft': <String>[],
        'deckcraft': <String>[],
        'cadcraft': <String>[],
        'gridcraft': <String>[],
      });
    });
  });

  group('craftAppById', () {
    test('trova per id senza badare alle maiuscole, launcher compreso', () {
      expect(craftAppById('gridcraft')?.name, 'GridCraft');
      expect(craftAppById('PHOTOCRAFT')?.id, 'photocraft');
      expect(craftAppById('CadCraft')?.name, 'CADCraft');
      expect(craftAppById('ArtCraft-Launcher'), same(craftLauncher));
    });

    test('un id che non c\'è è null', () {
      expect(craftAppById('inkscape'), isNull);
      expect(craftAppById(''), isNull);
      // Il nome non è l'id: «ArtCraft Launcher» ha uno spazio.
      expect(craftAppById('ArtCraft Launcher'), isNull);
    });
  });

  group('craftAppForFile', () {
    test('sceglie l\'app dall\'estensione', () {
      expect(craftAppForFile('/home/u/Immagini/foto.png')?.id, 'photocraft');
      expect(craftAppForFile('/home/u/Immagini/scatto.dng')?.id, 'lightcraft');
      expect(
        craftAppForFile('/home/u/Documenti/contratto.pdf')?.id,
        'pdfcraft',
      );
      expect(craftAppForFile('logo.svg')?.id, 'vectorcraft');
      expect(craftAppForFile('bilancio.xlsx')?.id, 'gridcraft');
    });

    test('il formato di progetto di un\'app porta a quell\'app', () {
      // Dichiarati dal MimeType del .desktop (o dall'help della CLI): senza,
      // `apps open` non saprebbe quale app aprire per questi file.
      expect(craftAppForFile('/home/u/copertina.pcraft')?.id, 'photocraft');
      expect(craftAppForFile('/home/u/brano.scraft')?.id, 'soundcraft');
      expect(craftAppForFile('/home/u/relazione.deckcraft')?.id, 'deckcraft');
      expect(craftAppForFile('/home/u/logo.vectorcraft')?.id, 'vectorcraft');
      expect(craftAppForFile('/home/u/montaggio.fcproj')?.id, 'filmcraft');
      expect(craftAppForFile('/home/u/titoli.ecproj')?.id, 'effectcraft');
      expect(craftAppForFile('/home/u/COPERTINA.PCRAFT')?.id, 'photocraft');
    });

    test('l\'estensione in maiuscolo vale come in minuscolo', () {
      expect(craftAppForFile('/home/u/IMG_0001.PNG')?.id, 'photocraft');
      expect(craftAppForFile('/home/u/DSC_0042.NEF')?.id, 'lightcraft');
    });

    test('conta solo l\'ultimo punto del nome del file', () {
      expect(
        craftAppForFile('/home/u/foto.vacanze/v2.1/scatto.finale.PNG')?.id,
        'photocraft',
      );
      // Il punto nella cartella non è un'estensione del file.
      expect(craftAppForFile('/home/u/foto.vacanze/LEGGIMI'), isNull);
    });

    test('senza estensione o con una sconosciuta è null', () {
      expect(craftAppForFile('Makefile'), isNull);
      expect(craftAppForFile('/home/u/.bashrc'), isNull);
      expect(craftAppForFile('archivio.'), isNull);
      expect(craftAppForFile('/home/u/archivio.zip'), isNull);
      expect(craftAppForFile(''), isNull);
    });

    test('nessuna estensione è di due app: un file porta a una sola, e '
        'l\'ordine del catalogo non decide niente', () {
      final owner = <String, String>{};
      for (final app in craftCatalogue) {
        for (final ext in app.extensions) {
          final other = owner[ext];
          expect(
            other,
            isNull,
            reason: '.$ext è di $other e di ${app.id}: a quale va il file?',
          );
          owner[ext] = app.id;
          expect(craftAppForFile('f.$ext'), same(app), reason: ext);
        }
      }
    });
  });

  group('resolveCraftApp', () {
    CraftApp found(String q) => (resolveCraftApp(q) as CraftAppFound).app;

    test('esatto, poi case-insensitive, poi prefisso', () {
      expect(found('gridcraft').id, 'gridcraft');
      expect(found('GridCraft').id, 'gridcraft');
      expect(found('GRIDCRAFT').id, 'gridcraft');
      expect(found('cadcraft').name, 'CADCraft');
      expect(found('grid').id, 'gridcraft');
      expect(found('  Photo ').id, 'photocraft');
    });

    test('l\'ambiguità è un errore che nomina i candidati', () {
      final match = resolveCraftApp('d');

      expect(match, isA<CraftAppAmbiguous>());
      expect(
        (match as CraftAppAmbiguous).candidates.map((a) => a.id),
        orderedEquals(['designcraft', 'deckcraft']),
      );
    });

    test('vuoto o sconosciuto è non trovato', () {
      expect(resolveCraftApp(''), isA<CraftAppNotFound>());
      expect(resolveCraftApp('   '), isA<CraftAppNotFound>());
      expect(resolveCraftApp('gimp'), isA<CraftAppNotFound>());
    });

    test('il launcher non è un\'app da aprire', () {
      expect(resolveCraftApp('artcraft-launcher'), isA<CraftAppNotFound>());
      expect(resolveCraftApp('ArtCraft Launcher'), isA<CraftAppNotFound>());
      expect(resolveCraftApp('artcraft'), isA<CraftAppNotFound>());
    });
  });

  group('parseFlatpakList', () {
    // Righe vere di `flatpak list --app --columns=application,version,installation`
    // (flatpak 1.16.6): separate da tab, senza intestazione fuori dal tty.
    const sample =
        'ai.storyteller.artcraft-launcher\t0.3.2\tuser\n'
        'ai.storyteller.cadcraft\t0.6.2\tuser\n'
        'ai.storyteller.gridcraft\t0.6.1\tuser\n'
        'ai.storyteller.photocraft\t0.8.2\tuser\n'
        'ai.storyteller.vectorcraft\t0.10.0\tuser\n'
        'io.github.nozwock.Packet.Devel\t0.6.1\tsystem\n';

    test('tiene solo le app della suite, con chiave l\'id', () {
      final installed = parseFlatpakList(sample);

      expect(
        installed.keys,
        unorderedEquals([
          'artcraft-launcher',
          'cadcraft',
          'gridcraft',
          'photocraft',
          'vectorcraft',
        ]),
      );
      expect(installed['vectorcraft']!.version, '0.10.0');
      expect(installed['vectorcraft']!.installation, 'user');
      expect(installed['artcraft-launcher']!.version, '0.3.2');
    });

    test('un ai.storyteller.* che non è nel catalogo resta fuori', () {
      final installed = parseFlatpakList(
        'ai.storyteller.musiccraft\t0.1.0\tuser\n'
        'ai.storyteller\t1.0\tuser\n',
      );

      expect(installed, isEmpty);
    });

    test('se c\'è sia in user sia in system vince user', () {
      // L'ordine di flatpak non è garantito: vale in entrambi i versi.
      final systemFirst = parseFlatpakList(
        'ai.storyteller.photocraft\t0.7.0\tsystem\n'
        'ai.storyteller.photocraft\t0.8.2\tuser\n',
      );
      final userFirst = parseFlatpakList(
        'ai.storyteller.photocraft\t0.8.2\tuser\n'
        'ai.storyteller.photocraft\t0.7.0\tsystem\n',
      );

      for (final installed in [systemFirst, userFirst]) {
        expect(installed['photocraft']!.version, '0.8.2');
        expect(installed['photocraft']!.installation, 'user');
      }
    });

    test('solo system resta system', () {
      final installed = parseFlatpakList(
        'ai.storyteller.pdfcraft\t0.7.1\tsystem\n',
      );

      expect(installed['pdfcraft']!.installation, 'system');
    });

    test('righe vuote, spazi in coda e CRLF non contano', () {
      final installed = parseFlatpakList(
        '\n'
        '   \n'
        'ai.storyteller.gridcraft\t0.6.1\tuser   \r\n'
        '  ai.storyteller.wordcraft\t0.6.1\tuser\t\n'
        '\n',
      );

      expect(installed.keys, unorderedEquals(['gridcraft', 'wordcraft']));
      expect(installed['gridcraft']!.installation, 'user');
      expect(installed['wordcraft']!.version, '0.6.1');
    });

    test('una colonna mancante non rompe il parse', () {
      final installed = parseFlatpakList('ai.storyteller.soundcraft\t0.6.1\n');

      expect(installed['soundcraft']!.version, '0.6.1');
      expect(installed['soundcraft']!.installation, '');
    });

    test('output vuoto è una mappa vuota', () {
      expect(parseFlatpakList(''), isEmpty);
    });
  });
}
