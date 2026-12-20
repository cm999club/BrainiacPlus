import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Registra cosa è stato eseguito e risponde con l'esito che il test vuole.
class FakeRunner implements ProcessRunner {
  FakeRunner(this.result);

  ProcessRunResult result;
  String? executable;
  List<String>? args;
  Duration? timeout;
  int calls = 0;

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls++;
    this.executable = executable;
    this.args = args;
    this.timeout = timeout;
    return result;
  }
}

/// Registra cosa sarebbe partito, senza aprire nessuna finestra.
class FakeStarter {
  String? executable;
  List<String>? args;
  int calls = 0;

  /// Se non è null, l'avvio lo lancia come farebbe Process.start.
  Object? error;

  Future<void> start(String executable, List<String> args) async {
    calls++;
    this.executable = executable;
    this.args = args;
    final e = error;
    if (e != null) throw e;
  }
}

/// Un flatpak che non risponde in tempo.
class _TimeoutRunner implements ProcessRunner {
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => throw TimeoutException('flatpak list', timeout);
}

const _listOutput =
    'ai.storyteller.gridcraft\t0.8.2\tuser\n'
    'ai.storyteller.photocraft\t0.9.0\tuser\n'
    'org.mozilla.firefox\t131.0\tsystem\n';

const _gridInstalled = {
  'gridcraft': CraftInstall(version: '0.8.2', installation: 'user'),
};

final gridcraft = craftAppById('gridcraft')!;

void main() {
  group('unavailableReason', () {
    test('fuori da Linux dice che non è il posto giusto', () {
      final service = CraftSuiteService(
        runner: FakeRunner(const ProcessRunResult.ok('')),
        isLinux: false,
        pathExists: (_) => true,
      );

      expect(service.unavailableReason, contains('Linux'));
    });

    test('senza flatpak nomina il percorso che ha cercato', () {
      final asked = <String>[];
      final service = CraftSuiteService(
        runner: FakeRunner(const ProcessRunResult.ok('')),
        isLinux: true,
        flatpakPath: '/opt/flatpak/bin/flatpak',
        pathExists: (path) {
          asked.add(path);
          return false;
        },
      );

      // Senza Flatpak le AppImage del Launcher si aprono lo stesso: non è
      // un blocco di tutta la suite, solo dei Flatpak.
      expect(service.unavailableReason, isNull);
      expect(
        service.flatpakMissingReason,
        contains('/opt/flatpak/bin/flatpak'),
      );
      expect(asked, ['/opt/flatpak/bin/flatpak']);
    });

    test('con flatpak presente non c\'è niente da dire', () {
      final service = CraftSuiteService(
        runner: FakeRunner(const ProcessRunResult.ok('')),
        isLinux: true,
        pathExists: (_) => true,
      );

      expect(service.unavailableReason, isNull);
    });
  });

  group('installed', () {
    late FakeRunner runner;
    late CraftSuiteService service;

    setUp(() {
      runner = FakeRunner(const ProcessRunResult.ok(_listOutput));
      service = CraftSuiteService(
        runner: runner,
        isLinux: true,
        pathExists: (_) => true,
      );
    });

    test('una sola chiamata a flatpak list, col percorso assoluto', () async {
      final installed = await service.installed();

      expect(runner.calls, 1);
      expect(runner.executable, '/usr/bin/flatpak');
      expect(runner.args, [
        'list',
        '--app',
        '--columns=application,version,installation',
      ]);
      expect(runner.timeout, const Duration(seconds: 20));
      // Firefox non è della suite: resta fuori.
      expect(installed.keys, unorderedEquals(['gridcraft', 'photocraft']));
      expect(installed['gridcraft']!.version, '0.8.2');
      expect(installed['gridcraft']!.installation, 'user');
    });

    test(
      'un exit diverso da 0 è un errore con quello che flatpak ha detto',
      () async {
        runner.result = const ProcessRunResult(
          exitCode: 1,
          stdout: 'Looking for matches…',
          stderr: 'error: No installations found',
        );

        await expectLater(
          service.installed(),
          throwsA(
            isA<CraftSuiteException>().having(
              (e) => e.message,
              'message',
              allOf(
                contains('codice 1'),
                contains('Looking for matches…'),
                contains('No installations found'),
              ),
            ),
          ),
        );
      },
    );

    test('un flatpak che non risponde è lo stesso tipo di errore', () async {
      final slow = CraftSuiteService(
        runner: _TimeoutRunner(),
        isLinux: true,
        pathExists: (_) => true,
      );

      // A parole, non il «TimeoutException after 0:00:20.000000» di Dart.
      await expectLater(
        slow.installed(),
        throwsA(
          isA<CraftSuiteException>().having(
            (e) => e.message,
            'message',
            'flatpak non ha risposto entro 20 secondi.',
          ),
        ),
      );
    });

    test('non disponibile: mappa vuota, e flatpak non parte', () async {
      final offLinux = CraftSuiteService(
        runner: runner,
        isLinux: false,
        pathExists: (_) => true,
      );

      expect(await offLinux.installed(), isEmpty);
      expect(runner.calls, 0);
    });
  });

  group('launch', () {
    late FakeRunner runner;
    late FakeStarter starter;
    late List<String> checked;
    late bool regular;
    late CraftSuiteService service;

    setUp(() {
      runner = FakeRunner(const ProcessRunResult.ok(_listOutput));
      starter = FakeStarter();
      checked = [];
      regular = true;
      service = CraftSuiteService(
        runner: runner,
        startDetached: starter.start,
        isLinux: true,
        pathExists: (_) => true,
        // I percorsi di questo gruppo non esistono su disco: la risoluzione
        // dei collegamenti li lascia come sono (quella vera è in «i default
        // veri»).
        resolvePath: (path) => path,
        isRegularFile: (path) {
          checked.add(path);
          return regular;
        },
      );
    });

    test('senza file: flatpak run <id>, staccato', () async {
      final result = await service.launch(gridcraft, installed: _gridInstalled);

      expect(result.ok, isTrue);
      expect(result.message, 'Aperta GridCraft');
      expect(starter.calls, 1);
      expect(starter.executable, '/usr/bin/flatpak');
      expect(starter.args, ['run', 'ai.storyteller.gridcraft']);
      expect(checked, isEmpty);
    });

    test(
      'più file insieme: tutti tra una coppia di @@, una finestra',
      () async {
        final result = await service.launch(
          gridcraft,
          files: ['/abs/a.xlsx', '/abs/b.csv'],
          installed: _gridInstalled,
        );

        expect(result.ok, isTrue);
        expect(result.message, 'Aperta GridCraft con 2 file');
        expect(starter.calls, 1);
        expect(starter.args, [
          'run',
          '--file-forwarding',
          'ai.storyteller.gridcraft',
          '@@',
          '/abs/a.xlsx',
          '/abs/b.csv',
          '@@',
        ]);
        expect(checked, ['/abs/a.xlsx', '/abs/b.csv']);
      },
    );

    test('con file: --file-forwarding e il percorso tra @@', () async {
      final result = await service.launch(
        gridcraft,
        file: '/abs/x.xlsx',
        installed: _gridInstalled,
      );

      expect(result.ok, isTrue);
      expect(result.message, 'Aperta GridCraft con x.xlsx');
      expect(starter.args, [
        'run',
        '--file-forwarding',
        'ai.storyteller.gridcraft',
        '@@',
        '/abs/x.xlsx',
        '@@',
      ]);
      expect(checked, ['/abs/x.xlsx']);
    });

    test('un percorso relativo diventa assoluto e normalizzato', () async {
      final expected = p.join(p.current, 'conti.xlsx');

      final result = await service.launch(
        gridcraft,
        file: 'fogli/../conti.xlsx',
        installed: _gridInstalled,
      );

      expect(result.ok, isTrue);
      expect(checked, [expected]);
      expect(starter.args, [
        'run',
        '--file-forwarding',
        'ai.storyteller.gridcraft',
        '@@',
        expected,
        '@@',
      ]);
    });

    test('flatpak e il controllo ricevono il percorso risolto', () async {
      final resolved = CraftSuiteService(
        runner: runner,
        startDetached: starter.start,
        isLinux: true,
        pathExists: (_) => true,
        resolvePath: (path) {
          expect(path, '/abs/ultimo.xlsx');
          return '/dati/conti.xlsx';
        },
        isRegularFile: (path) {
          checked.add(path);
          return true;
        },
      );

      final result = await resolved.launch(
        gridcraft,
        file: '/abs/ultimo.xlsx',
        installed: _gridInstalled,
      );

      expect(result.ok, isTrue);
      expect(checked, ['/dati/conti.xlsx']);
      expect(starter.args, [
        'run',
        '--file-forwarding',
        'ai.storyteller.gridcraft',
        '@@',
        '/dati/conti.xlsx',
        '@@',
      ]);
      expect(result.message, 'Aperta GridCraft con ultimo.xlsx');
    });

    test('la mappa passata basta: flatpak list non parte', () async {
      // Se il runner venisse chiamato, questo esito farebbe fallire l'avvio.
      runner.result = const ProcessRunResult.failed('non dovevi chiamarmi');

      final result = await service.launch(gridcraft, installed: _gridInstalled);

      expect(result.ok, isTrue);
      expect(runner.calls, 0);
      expect(starter.calls, 1);
    });

    test('senza mappa legge le app installate da sé', () async {
      final result = await service.launch(gridcraft);

      expect(result.ok, isTrue);
      expect(runner.calls, 1);
      expect(starter.args, ['run', 'ai.storyteller.gridcraft']);
    });

    test('il Launcher si apre senza file', () async {
      final result = await service.launch(
        craftLauncher,
        installed: const {
          'artcraft-launcher': CraftInstall(
            version: '0.3.2',
            installation: 'user',
          ),
        },
      );

      expect(result.ok, isTrue);
      expect(starter.args, ['run', 'ai.storyteller.artcraft-launcher']);
    });

    group('rifiuti: niente parte', () {
      test('app non installata', () async {
        final result = await service.launch(
          gridcraft,
          installed: const {
            'photocraft': CraftInstall(version: '0.9.0', installation: 'user'),
          },
        );

        expect(result.ok, isFalse);
        // Col passo successivo, come la scheda: il modello sa cosa dire.
        expect(
          result.message,
          'GridCraft non è installata. Si installa dall\'ArtCraft Launcher.',
        );
        expect(starter.calls, 0);
      });

      test(
        'il Launcher non installato si installa da qui, non parte',
        () async {
          final result = await service.launch(
            craftLauncher,
            installed: const {},
          );

          expect(result.ok, isFalse);
          expect(
            result.message,
            'ArtCraft Launcher non è installata. '
            'Si installa da qui, con «Installa il Launcher».',
          );
          expect(starter.calls, 0);
        },
      );

      test('un file che non c\'è, o non è un file normale', () async {
        regular = false;

        final result = await service.launch(
          gridcraft,
          file: '/abs/manca.xlsx',
          installed: _gridInstalled,
        );

        expect(result.ok, isFalse);
        expect(result.message, contains('/abs/manca.xlsx'));
        expect(starter.calls, 0);
      });

      test(
        'un percorso che non si risolve è un rifiuto, non un\'eccezione',
        () async {
          final missing = CraftSuiteService(
            runner: runner,
            startDetached: starter.start,
            isLinux: true,
            pathExists: (_) => true,
            resolvePath: (path) => throw const PathNotFoundException(
              '/abs/manca.xlsx',
              OSError('No such file or directory', 2),
            ),
            isRegularFile: (path) {
              checked.add(path);
              return true;
            },
          );

          final result = await missing.launch(
            gridcraft,
            file: '/abs/fogli/../manca.xlsx',
            installed: _gridInstalled,
          );

          expect(result.ok, isFalse);
          expect(result.message, contains('/abs/manca.xlsx'));
          expect(checked, isEmpty);
          expect(starter.calls, 0);
        },
      );

      test(
        'il Launcher non apre file, e il file non si guarda nemmeno',
        () async {
          final result = await service.launch(
            craftLauncher,
            file: '/abs/x.xlsx',
            installed: const {
              'artcraft-launcher': CraftInstall(
                version: '0.3.2',
                installation: 'user',
              ),
            },
          );

          expect(result.ok, isFalse);
          expect(result.message, contains('ArtCraft Launcher'));
          expect(checked, isEmpty);
          expect(starter.calls, 0);
        },
      );

      test('servizio non disponibile: né list né avvio', () async {
        final offLinux = CraftSuiteService(
          runner: runner,
          startDetached: starter.start,
          isLinux: false,
          pathExists: (_) => true,
        );

        final result = await offLinux.launch(gridcraft);

        expect(result.ok, isFalse);
        expect(result.message, contains('Linux'));
        expect(runner.calls, 0);
        expect(starter.calls, 0);
      });

      test('se flatpak list fallisce non si avvia niente', () async {
        runner.result = const ProcessRunResult.failed('error: boom');

        final result = await service.launch(gridcraft);

        expect(result.ok, isFalse);
        expect(result.message, contains('error: boom'));
        expect(starter.calls, 0);
      });
    });

    test(
      'un avvio che lancia diventa un messaggio, non un\'eccezione',
      () async {
        starter.error = const ProcessException(
          '/usr/bin/flatpak',
          ['run', 'ai.storyteller.gridcraft'],
          'Permission denied',
          13,
        );

        final result = await service.launch(
          gridcraft,
          installed: _gridInstalled,
        );

        expect(result.ok, isFalse);
        expect(result.message, startsWith('Avvio non riuscito: '));
        expect(result.message, contains('Permission denied'));
      },
    );

    test('un Error è un bug: non si traveste da avvio fallito', () async {
      starter.error = StateError('bug');

      await expectLater(
        service.launch(gridcraft, installed: _gridInstalled),
        throwsStateError,
      );
    });
  });

  group('i default veri', () {
    late Directory dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('craft_suite_service_');
    });

    tearDown(() {
      dir.deleteSync(recursive: true);
    });

    test('una cartella non è un file da aprire, un file sì', () async {
      final starter = FakeStarter();
      final service = CraftSuiteService(
        startDetached: starter.start,
        isLinux: true,
        pathExists: (_) => true,
      );
      final sheet = File(p.join(dir.path, 'conti.xlsx'))..writeAsStringSync('');

      final onDir = await service.launch(
        gridcraft,
        file: dir.path,
        installed: _gridInstalled,
      );
      final onFile = await service.launch(
        gridcraft,
        file: sheet.path,
        installed: _gridInstalled,
      );

      expect(onDir.ok, isFalse);
      expect(onFile.ok, isTrue);
      expect(starter.calls, 1);
    });

    group('collegamenti simbolici', () {
      late FakeStarter starter;
      late CraftSuiteService service;

      setUp(() {
        starter = FakeStarter();
        service = CraftSuiteService(
          startDetached: starter.start,
          isLinux: true,
          pathExists: (_) => true,
        );
      });

      // Il portale dei documenti esporta l'inode del file vero sotto il nome
      // del file vero: se flatpak riceve il nome del collegamento, l'app trova
      // «No such file or directory» e un salvataggio non arriva all'host.
      test('un collegamento a un file arriva a flatpak già risolto', () async {
        final sheet = File(p.join(dir.path, 'conti.xlsx'))
          ..writeAsStringSync('');
        final link = Link(p.join(dir.path, 'ultimo.xlsx'))
          ..createSync(sheet.path);
        final real = sheet.resolveSymbolicLinksSync();

        final result = await service.launch(
          gridcraft,
          file: link.path,
          installed: _gridInstalled,
        );

        expect(result.ok, isTrue);
        expect(starter.args, [
          'run',
          '--file-forwarding',
          'ai.storyteller.gridcraft',
          '@@',
          real,
          '@@',
        ]);
        // Il messaggio parla del file che l'utente ha nominato.
        expect(result.message, 'Aperta GridCraft con ultimo.xlsx');
      });

      test('un collegamento di collegamenti arriva al file vero', () async {
        final sheet = File(p.join(dir.path, 'conti.xlsx'))
          ..writeAsStringSync('');
        Link(p.join(dir.path, 'uno.xlsx')).createSync(sheet.path);
        final two = Link(p.join(dir.path, 'due.xlsx'))
          ..createSync(p.join(dir.path, 'uno.xlsx'));

        final result = await service.launch(
          gridcraft,
          file: two.path,
          installed: _gridInstalled,
        );

        expect(result.ok, isTrue);
        expect(starter.args![4], sheet.resolveSymbolicLinksSync());
      });

      test('«cartella-collegata/../file» segue il sistema, non la '
          'normalizzazione del testo', () async {
        // lavoro/ponte -> altrove/sotto, quindi lavoro/ponte/../b.xlsx è
        // altrove/b.xlsx. Normalizzato a parole sarebbe lavoro/b.xlsx, che
        // non esiste.
        final elsewhere = Directory(p.join(dir.path, 'altrove'))
          ..createSync(recursive: true);
        Directory(p.join(elsewhere.path, 'sotto')).createSync();
        final sheet = File(p.join(elsewhere.path, 'b.xlsx'))
          ..writeAsStringSync('');
        final work = Directory(p.join(dir.path, 'lavoro'))..createSync();
        Link(
          p.join(work.path, 'ponte'),
        ).createSync(p.join(elsewhere.path, 'sotto'));

        final result = await service.launch(
          gridcraft,
          file: '${work.path}/ponte/../b.xlsx',
          installed: _gridInstalled,
        );

        expect(result.ok, isTrue);
        expect(starter.args![4], sheet.resolveSymbolicLinksSync());
      });

      test('un collegamento a una cartella non è un file da aprire', () async {
        final folder = Directory(p.join(dir.path, 'fogli'))..createSync();
        final link = Link(p.join(dir.path, 'scorciatoia'))
          ..createSync(folder.path);

        final result = await service.launch(
          gridcraft,
          file: link.path,
          installed: _gridInstalled,
        );

        expect(result.ok, isFalse);
        expect(result.message, contains(link.path));
        expect(starter.calls, 0);
      });

      test('un collegamento rotto o in giro tondo si rifiuta', () async {
        final broken = Link(p.join(dir.path, 'rotto.xlsx'))
          ..createSync(p.join(dir.path, 'non-esiste.xlsx'));
        final a = Link(p.join(dir.path, 'a.xlsx'))
          ..createSync(p.join(dir.path, 'b.xlsx'));
        Link(p.join(dir.path, 'b.xlsx')).createSync(a.path);

        final onBroken = await service.launch(
          gridcraft,
          file: broken.path,
          installed: _gridInstalled,
        );
        final onLoop = await service.launch(
          gridcraft,
          file: a.path,
          installed: _gridInstalled,
        );

        expect(onBroken.ok, isFalse);
        expect(onBroken.message, contains(broken.path));
        expect(onLoop.ok, isFalse);
        expect(onLoop.message, contains(a.path));
        expect(starter.calls, 0);
      });
    });

    test('un eseguibile che non c\'è è un messaggio', () async {
      final service = CraftSuiteService(
        isLinux: true,
        flatpakPath: p.join(dir.path, 'flatpak'),
        // Il controllo di disponibilità passa: si vuole arrivare all'avvio.
        pathExists: (_) => true,
      );

      final result = await service.launch(gridcraft, installed: _gridInstalled);

      expect(result.ok, isFalse);
      expect(result.message, startsWith('Avvio non riuscito: '));
    });

    test('l\'avvio non aspetta che l\'app si chiuda', () async {
      // Un «flatpak» che resta aperto 5 secondi, come una finestra.
      final fake = File(p.join(dir.path, 'flatpak'))
        ..writeAsStringSync('#!/bin/sh\nexec sleep 5\n');
      Process.runSync('chmod', ['755', fake.path]);
      final service = CraftSuiteService(isLinux: true, flatpakPath: fake.path);
      final clock = Stopwatch()..start();

      final result = await service.launch(gridcraft, installed: _gridInstalled);

      expect(result.ok, isTrue);
      expect(clock.elapsed, lessThan(const Duration(seconds: 4)));
    });
  });
}
