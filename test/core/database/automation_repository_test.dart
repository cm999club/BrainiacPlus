import 'dart:io';

import 'package:brainiac_plus/core/database/automation_repository.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Il primo test che tocca davvero il database.
///
/// Non esisteva, ed è precisamente per questo che il modello ha potuto
/// emettere chiavi camelCase contro uno schema snake_case senza che nessuno
/// se ne accorgesse: la suite era verde e nessuna automazione era mai stata
/// scritta su disco.
void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    // Lo schema si IMPORTA, non si ricopia: una copia del DDL in un test è
    // un test che resta verde quando lo schema cambia.
    await AutomationRepository.createTables(db);
    // E il repository lavora su questo, non sul file nella home.
    AutomationRepository.useDatabase(db);
  });

  tearDown(() => db.close());

  Automation sample({
    String id = 'a1',
    String? cron = '0 8 * * *',
    Map<String, dynamic> config = const {'prompt': 'controlla i progetti'},
  }) => Automation(
    id: id,
    name: 'Controllo mattutino',
    description: 'guarda i progetti',
    category: AutomationCategory.development,
    service: ServiceProvider.custom,
    preferredMode: AutomationMode.hybrid,
    triggerType: TriggerType.scheduled,
    status: AutomationStatus.scheduled,
    config: config,
    cronSchedule: cron,
    createdAt: DateTime(2026, 9, 6, 10),
    updatedAt: DateTime(2026, 9, 6, 10),
    executionCount: 3,
    successCount: 2,
    failureCount: 1,
    tags: const ['git', 'test'],
  );

  group('lo schema e il modello parlano la stessa lingua', () {
    test(
      'le chiavi di toMap sono esattamente le colonne di automations',
      () async {
        final columns = (await db.rawQuery(
          'PRAGMA table_info(automations)',
        )).map((r) => r['name'] as String).toSet();

        // Il test che avrebbe fermato il difetto prima dell'utente: se domani
        // qualcuno aggiunge un campo al modello e non alla tabella, va rosso
        // qui invece che in produzione.
        expect(sample().toMap().keys.toSet(), columns);
      },
    );

    test('le chiavi di AutomationLog.toMap sono le colonne dei log', () async {
      final columns = (await db.rawQuery(
        'PRAGMA table_info(automation_logs)',
      )).map((r) => r['name'] as String).toSet();

      final log = AutomationLog(
        id: 'l1',
        automationId: 'a1',
        executionMode: AutomationMode.hybrid,
        status: AutomationStatus.failed,
        startTime: DateTime(2026, 9, 6, 3),
      );

      expect(log.toMap().keys.toSet(), columns);
    });
  });

  group('un\'automazione sopravvive al giro completo', () {
    test('inserita e riletta, con tutti i campi', () async {
      final original = sample();
      // config è una mappa: il repository la serializza prima di scrivere.
      await db.insert('automations', {
        ...original.toMap(),
        'config': '{"prompt":"controlla i progetti"}',
      });

      final rows = await db.query('automations');
      expect(rows, hasLength(1));

      final back = Automation.fromMap({
        ...rows.single,
        'config': original.config,
      });
      expect(back.id, original.id);
      expect(back.name, original.name);
      expect(back.cronSchedule, '0 8 * * *');
      expect(back.preferredMode, AutomationMode.hybrid);
      expect(back.triggerType, TriggerType.scheduled);
      expect(back.status, AutomationStatus.scheduled);
      expect(back.createdAt, DateTime(2026, 9, 6, 10));
      expect(back.isActive, isTrue);
      expect(back.executionCount, 3);
      expect(back.successCount, 2);
      expect(back.failureCount, 1);
      expect(back.tags, ['git', 'test']);
    });

    test('l\'UPDATE trova la riga — è il caso «Edit → Salva»', () async {
      await db.insert('automations', {...sample().toMap(), 'config': '{}'});

      // Prima questo lanciava «no such column: preferredMode», il controller
      // lo catturava e la schermata diceva sempre «Non sono riuscito a
      // salvare le modifiche».
      final changed = await db.update(
        'automations',
        {...sample(cron: '0 21 * * *').toMap(), 'config': '{}'},
        where: 'id = ?',
        whereArgs: ['a1'],
      );

      expect(changed, 1);
      final rows = await db.query('automations');
      expect(rows.single['cron_schedule'], '0 21 * * *');
    });

    test('un cron assente resta assente', () async {
      await db.insert('automations', {
        ...sample(cron: null).toMap(),
        'config': '{}',
      });

      final rows = await db.query('automations');
      expect(rows.single['cron_schedule'], isNull);
    });
  });

  group('la configurazione torna com\'era partita', () {
    test('un prompt con «:» e «|» sopravvive al disco', () async {
      const config = {
        'prompt': 'Rispondi solo con: test automazione ok | niente altro',
        'projectPath': '/home/utente/sviluppo/app',
        'mode': 'hybrid',
      };
      await db.insert('automations', {
        ...sample(config: config).toMap(),
        'config': AutomationRepository.encodeConfig(config),
      });

      final rows = await db.query('automations');
      final back = AutomationRepository.decodeConfig(
        rows.single['config']! as String,
      );

      // Era il difetto visto dall'interfaccia: il prompt con i due punti
      // spariva alla rilettura e l'automazione non faceva più niente.
      expect(back, config);
    });

    test('le righe scritte col vecchio formato si leggono ancora', () {
      final back = AutomationRepository.decodeConfig(
        'prompt:Rispondi solo con: test automazione ok|mode:hybrid|'
        'trigger:manual',
      );

      expect(back, {
        'prompt': 'Rispondi solo con: test automazione ok',
        'mode': 'hybrid',
        'trigger': 'manual',
      });
    });

    test('una configurazione vuota resta vuota', () {
      expect(AutomationRepository.decodeConfig(''), isEmpty);
      expect(
        AutomationRepository.decodeConfig(
          AutomationRepository.encodeConfig(const {}),
        ),
        isEmpty,
      );
    });
  });

  test('una run fallita è rileggibile con la sua ragione', () async {
    await db.insert('automations', {...sample().toMap(), 'config': '{}'});

    final log = AutomationLog(
      id: 'l1',
      automationId: 'a1',
      executionMode: AutomationMode.hybrid,
      status: AutomationStatus.failed,
      startTime: DateTime(2026, 9, 6, 3),
      endTime: DateTime(2026, 9, 6, 3, 0, 8),
      errorMessage: 'Il backend non risponde su 127.0.0.1:8000',
      steps: const ['avvio', 'connessione'],
    );
    await db.insert('automation_logs', {...log.toMap(), 'result': null});

    final rows = await db.query(
      'automation_logs',
      where: 'automation_id = ?',
      whereArgs: ['a1'],
    );
    final back = AutomationLog.fromMap(rows.single);

    // È il foglio dello storico: senza questo giro, mostrava sempre vuoto.
    expect(back.errorMessage, 'Il backend non risponde su 127.0.0.1:8000');
    expect(back.status, AutomationStatus.failed);
    expect(back.duration, const Duration(seconds: 8));
    expect(back.steps, ['avvio', 'connessione']);
  });

  group('eliminare un\'automazione elimina il suo storico', () {
    AutomationLog run(String id, String automationId, int hour) =>
        AutomationLog(
          id: id,
          automationId: automationId,
          executionMode: AutomationMode.hybrid,
          status: AutomationStatus.completed,
          startTime: DateTime(2026, 9, 6, hour),
          result: const {'agentTaskId': 'bgtask:1'},
        );

    Future<void> seedTwo() async {
      await AutomationRepository.insertAutomation(sample(id: 'a1'));
      await AutomationRepository.insertAutomation(sample(id: 'a2'));
      await AutomationRepository.insertLog(run('l1', 'a1', 3));
      await AutomationRepository.insertLog(run('l2', 'a1', 4));
      await AutomationRepository.insertLog(run('l3', 'a2', 5));
    }

    test('deleteAutomation porta via anche le sue esecuzioni, solo le '
        'sue', () async {
      await seedTwo();

      // Il dialogo prometteva «… e il suo storico spariscono»; il CASCADE
      // dello schema non scatta, perché nessuno accende le chiavi esterne.
      final deleted = await AutomationRepository.deleteAutomation('a1');

      expect(deleted, 1);
      expect(
        (await AutomationRepository.getAllAutomations()).map((a) => a.id),
        ['a2'],
      );
      expect(await AutomationRepository.getLogsForAutomation('a1'), isEmpty);
      expect((await AutomationRepository.getAllLogs()).map((l) => l.id), [
        'l3',
      ]);
    });

    test('deleteLogsFor toglie lo storico e lascia l\'automazione', () async {
      await seedTwo();

      final removed = await AutomationRepository.deleteLogsFor('a1');

      expect(removed, 2);
      expect(await AutomationRepository.getLogsForAutomation('a1'), isEmpty);
      expect(
        await AutomationRepository.getLogsForAutomation('a2'),
        hasLength(1),
      );
      expect(
        (await AutomationRepository.getAllAutomations()).map((a) => a.id),
        containsAll(['a1', 'a2']),
      );
    });

    test('eliminare chi non c\'è non tocca niente', () async {
      await seedTwo();

      expect(await AutomationRepository.deleteAutomation('nessuna'), 0);
      expect(await AutomationRepository.getAllLogs(), hasLength(3));
    });
  });

  group('l\'ultima esecuzione di ogni automazione', () {
    AutomationLog run(
      String id,
      String automationId,
      DateTime at, {
      String? error,
    }) => AutomationLog(
      id: id,
      automationId: automationId,
      executionMode: AutomationMode.hybrid,
      status: error == null
          ? AutomationStatus.completed
          : AutomationStatus.failed,
      startTime: at,
      errorMessage: error,
      result: error == null ? const {'agentTaskId': 'bgtask:1'} : null,
    );

    test('una per automazione, la più recente, qualunque sia lo storico '
        'delle altre', () async {
      // Un'automazione oraria con 150 esecuzioni e una che ha fallito una
      // volta sola, prima di tutte: fra le 100 più recenti di tutto lo
      // storico quella fallita non c'è.
      final start = DateTime(2026, 11, 3, 6);
      for (var i = 0; i < 150; i++) {
        await AutomationRepository.insertLog(
          run('oraria-$i', 'oraria', start.subtract(Duration(hours: i))),
        );
      }
      await AutomationRepository.insertLog(
        run('rara-1', 'rara', DateTime(2026, 10, 20, 3), error: 'boom'),
      );
      expect(
        (await AutomationRepository.getAllLogs(
          limit: 100,
        )).map((l) => l.automationId),
        isNot(contains('rara')),
      );

      final latest = await AutomationRepository.getLatestLogs();

      expect(latest.map((l) => l.id), unorderedEquals(['oraria-0', 'rara-1']));
      final rara = latest.singleWhere((l) => l.automationId == 'rara');
      expect(rara.errorMessage, 'boom');
      expect(rara.status, AutomationStatus.failed);
      // Il risultato si rilegge come da getAllLogs: il compito resta.
      expect(latest.singleWhere((l) => l.automationId == 'oraria').result, {
        'agentTaskId': 'bgtask:1',
      });
    });

    test('a pari ora di partenza vince l\'ultima scritta', () async {
      final at = DateTime(2026, 11, 3, 8);
      await AutomationRepository.insertLog(run('prima', 'a1', at));
      await AutomationRepository.insertLog(run('dopo', 'a1', at));
      await AutomationRepository.insertLog(
        run('vecchia', 'a1', DateTime(2026, 11, 3, 7)),
      );

      final latest = await AutomationRepository.getLatestLogs();

      expect(latest.map((l) => l.id), ['dopo']);
    });

    test('senza esecuzioni, nessuna', () async {
      await AutomationRepository.insertAutomation(sample());

      expect(await AutomationRepository.getLatestLogs(), isEmpty);
    });
  });

  group('il database non dipende da dove si è lanciata l\'app', () {
    test(
      'il percorso è ancorato alla home, non alla cartella corrente',
      () async {
        final path = await AutomationRepository.resolveDatabasePath();

        // Il default di sqflite ffi su desktop è
        // `.dart_tool/sqflite_common_ffi/databases`, relativo al CWD: avviare
        // l'app da un'altra cartella avrebbe presentato un database vuoto.
        expect(path, isNot(contains('.dart_tool')));
        expect(path, contains('brainiac_plus'));
        expect(path, endsWith('brainiac_automations_v2.db'));

        final home =
            Platform.environment['XDG_DATA_HOME'] ??
            '${Platform.environment['HOME']}/.local/share';
        expect(path, startsWith(home));
      },
    );

    test('due letture danno lo stesso percorso', () async {
      expect(
        await AutomationRepository.resolveDatabasePath(),
        await AutomationRepository.resolveDatabasePath(),
      );
    });
  });
}
