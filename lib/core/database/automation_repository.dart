import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../../features/automation/models/automation.dart';
import '../../features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Repository for persisting Automation objects to SQLite
class AutomationRepository {
  static Database? _database;

  static Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  /// Il database su cui lavorare al posto del file nella home: nei test uno
  /// in memoria, con lo schema di [createTables]. Così il controller si
  /// prova con le sue scritture vere, senza toccare le automazioni
  /// dell'utente.
  ///
  /// Niente modo di tornare al file, di proposito: un test che lo
  /// rimettesse a null lascerebbe a una lettura ancora in volo il database
  /// vero, e una correzione al caricamento finirebbe lì.
  @visibleForTesting
  static void useDatabase(Database db) => _database = db;

  /// Su desktop sqflite non ha un'implementazione di piattaforma: senza
  /// questo, `getDatabasesPath()` lancia MissingPluginException e il
  /// database non si apre nemmeno — quindi ogni automazione «salvata»
  /// spariva prima di arrivare all'SQL.
  ///
  /// Sta qui e non in `main.dart` perché quel file è locked, e perché
  /// questo è comunque il posto giusto: rende il repository collaudabile
  /// senza avviare l'app.
  static var _ffiReady = false;

  static void ensureDesktopDatabase() {
    if (_ffiReady) return;
    if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    _ffiReady = true;
  }

  /// Dove vive il database, ancorato alla home.
  ///
  /// Su desktop il default di sqflite ffi è
  /// `.dart_tool/sqflite_common_ffi/databases`, cioè **relativo alla
  /// cartella da cui l'app è stata lanciata**: le automazioni sparirebbero
  /// avviando l'app da un'altra directory. È lo stesso errore che
  /// `agent_workspace` ha già fatto una volta (projects_provider.dart), e
  /// la stessa correzione: ancorare a $XDG_DATA_HOME, come errors.log.
  @visibleForTesting
  static Future<String> resolveDatabasePath() async {
    final env = Platform.environment;
    final base =
        env['XDG_DATA_HOME'] ??
        (userHomeFrom(env) != null
            ? '${userHomeFrom(env)}/.local/share'
            : null);
    if (base != null) {
      final dir = Directory('$base/brainiac_plus');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return join(dir.path, 'brainiac_automations_v2.db');
    }
    // Senza home: si torna al default della piattaforma, che è comunque
    // meglio di niente.
    return join(await getDatabasesPath(), 'brainiac_automations_v2.db');
  }

  static Future<Database> _initDatabase() async {
    // Sotto `flutter test` il file nella home è quello dell'utente: un test
    // che monta la dashboard con l'area accesa lo apriva, e le correzioni
    // del caricamento potevano scriverci. Un test sceglie il suo con
    // [useDatabase]; chi non lo fa trova un errore, non le automazioni vere.
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      throw StateError(
        'Nei test il database delle automazioni si sceglie con useDatabase.',
      );
    }
    ensureDesktopDatabase();
    final path = await resolveDatabasePath();

    return await openDatabase(
      path,
      version: 2,
      onCreate: (db, version) async {
        await _createTables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('DROP TABLE IF EXISTS automations');
          await db.execute('DROP TABLE IF EXISTS automation_logs');
          await _createTables(db);
        }
      },
    );
  }

  /// Il DDL, esposto perché i test lo importino invece di ricopiarlo: una
  /// copia dello schema in un test è un test che si rompe in silenzio
  /// quando lo schema cambia.
  @visibleForTesting
  static Future<void> createTables(Database db) => _createTables(db);

  static Future<void> _createTables(Database db) async {
    // Automations table
    await db.execute('''
      CREATE TABLE automations (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT NOT NULL,
        category TEXT NOT NULL,
        service TEXT NOT NULL,
        preferred_mode TEXT NOT NULL,
        trigger_type TEXT NOT NULL,
        status TEXT NOT NULL,
        config TEXT NOT NULL,
        cron_schedule TEXT,
        next_run TEXT,
        last_run TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        is_active INTEGER NOT NULL,
        is_template INTEGER NOT NULL,
        execution_count INTEGER DEFAULT 0,
        success_count INTEGER DEFAULT 0,
        failure_count INTEGER DEFAULT 0,
        tags TEXT
      )
    ''');

    // Automation logs table
    await db.execute('''
      CREATE TABLE automation_logs (
        id TEXT PRIMARY KEY,
        automation_id TEXT NOT NULL,
        execution_mode TEXT NOT NULL,
        status TEXT NOT NULL,
        start_time TEXT NOT NULL,
        end_time TEXT,
        error_message TEXT,
        result TEXT,
        steps TEXT,
        FOREIGN KEY (automation_id) REFERENCES automations (id) ON DELETE CASCADE
      )
    ''');

    // Create indexes for better performance
    await db.execute(
      'CREATE INDEX idx_automation_category ON automations(category)',
    );
    await db.execute(
      'CREATE INDEX idx_automation_service ON automations(service)',
    );
    await db.execute(
      'CREATE INDEX idx_automation_status ON automations(status)',
    );
    await db.execute(
      'CREATE INDEX idx_automation_active ON automations(is_active)',
    );
    await db.execute(
      'CREATE INDEX idx_logs_automation_id ON automation_logs(automation_id)',
    );
  }

  /// Insert a new automation
  static Future<int> insertAutomation(Automation automation) async {
    final db = await database;
    final map = automation.toMap();

    // SQLite doesn't support nested maps, so we need to serialize config
    map['config'] = _serializeMap(automation.config);

    return await db.insert('automations', map);
  }

  /// Get all automations
  static Future<List<Automation>> getAllAutomations() async {
    final db = await database;
    final maps = await db.query('automations', orderBy: 'created_at DESC');

    return maps.map((map) {
      final modifiedMap = Map<String, dynamic>.from(map);
      modifiedMap['config'] = _deserializeMap(map['config'] as String);
      return Automation.fromMap(modifiedMap);
    }).toList();
  }

  /// Get automations by category
  static Future<List<Automation>> getAutomationsByCategory(
    AutomationCategory category,
  ) async {
    final db = await database;
    final maps = await db.query(
      'automations',
      where: 'category = ?',
      whereArgs: [category.name],
      orderBy: 'created_at DESC',
    );

    return maps.map((map) {
      final modifiedMap = Map<String, dynamic>.from(map);
      modifiedMap['config'] = _deserializeMap(map['config'] as String);
      return Automation.fromMap(modifiedMap);
    }).toList();
  }

  /// Get active automations only
  static Future<List<Automation>> getActiveAutomations() async {
    final db = await database;
    final maps = await db.query(
      'automations',
      where: 'is_active = ? AND is_template = ?',
      whereArgs: [1, 0],
      orderBy: 'created_at DESC',
    );

    return maps.map((map) {
      final modifiedMap = Map<String, dynamic>.from(map);
      modifiedMap['config'] = _deserializeMap(map['config'] as String);
      return Automation.fromMap(modifiedMap);
    }).toList();
  }

  /// Get automation by ID
  static Future<Automation?> getAutomationById(String id) async {
    final db = await database;
    final maps = await db.query(
      'automations',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );

    if (maps.isEmpty) return null;

    final map = Map<String, dynamic>.from(maps.first);
    map['config'] = _deserializeMap(maps.first['config'] as String);
    return Automation.fromMap(map);
  }

  /// Update an automation
  static Future<int> updateAutomation(Automation automation) async {
    final db = await database;
    final map = automation.toMap();
    map['config'] = _serializeMap(automation.config);

    return await db.update(
      'automations',
      map,
      where: 'id = ?',
      whereArgs: [automation.id],
    );
  }

  /// Elimina un'automazione e il suo storico.
  ///
  /// Lo schema dichiara `ON DELETE CASCADE`, ma SQLite applica le chiavi
  /// esterne solo con `PRAGMA foreign_keys` acceso, e qui non lo accende
  /// nessuno: lo storico restava orfano mentre il dialogo prometteva che
  /// spariva. Si cancella a mano, nella stessa transazione: o vanno via
  /// tutti e due, o nessuno.
  static Future<int> deleteAutomation(String id) async {
    final db = await database;
    return db.transaction((txn) async {
      await _deleteLogsFor(txn, id);
      return txn.delete('automations', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Toglie lo storico di un'automazione: tutte le sue esecuzioni.
  static Future<int> deleteLogsFor(String automationId) async {
    final db = await database;
    return _deleteLogsFor(db, automationId);
  }

  static Future<int> _deleteLogsFor(DatabaseExecutor db, String automationId) =>
      db.delete(
        'automation_logs',
        where: 'automation_id = ?',
        whereArgs: [automationId],
      );

  /// Insert automation log
  static Future<int> insertLog(AutomationLog log) async {
    final db = await database;
    final map = log.toMap();
    map['result'] = map['result'] != null ? _serializeMap(map['result']) : null;

    return await db.insert('automation_logs', map);
  }

  /// Get logs for a specific automation
  static Future<List<AutomationLog>> getLogsForAutomation(
    String automationId, {
    int limit = 50,
  }) async {
    final db = await database;
    final maps = await db.query(
      'automation_logs',
      where: 'automation_id = ?',
      whereArgs: [automationId],
      orderBy: 'start_time DESC',
      limit: limit,
    );

    return maps.map((map) {
      final modifiedMap = Map<String, dynamic>.from(map);
      if (map['result'] != null) {
        modifiedMap['result'] = _deserializeMap(map['result'] as String);
      }
      return AutomationLog.fromMap(modifiedMap);
    }).toList();
  }

  /// Get all logs
  static Future<List<AutomationLog>> getAllLogs({int limit = 100}) async {
    final db = await database;
    final maps = await db.query(
      'automation_logs',
      orderBy: 'start_time DESC',
      limit: limit,
    );

    return maps.map(_logFromRow).toList();
  }

  /// L'esecuzione più recente di ogni automazione, una per automazione, in
  /// una query sola: la più recente per ora di partenza e, a pari ora,
  /// l'ultima scritta.
  ///
  /// [getAllLogs] dà le più recenti di tutte insieme: un'automazione oraria
  /// ne riempie cento in quattro giorni, e l'ultima esecuzione di un'altra
  /// (magari l'unica, magari fallita) restava fuori. È questa che dice
  /// com'è andata «l'ultima volta» e se un'automazione è da sistemare.
  ///
  /// Un raggruppamento per automazione, non una sotto-query per riga: con
  /// 20.000 esecuzioni (un'oraria per due anni) la sotto-query correlata
  /// ci metteva 16 secondi, questa 4 millisecondi. E niente funzioni
  /// finestra, che l'SQLite dei vecchi Android non ha.
  static Future<List<AutomationLog>> getLatestLogs() async {
    final db = await database;
    final maps = await db.rawQuery('''
      SELECT * FROM automation_logs
      WHERE rowid IN (
        SELECT MAX(l.rowid)
        FROM automation_logs AS l
        JOIN (
          SELECT automation_id, MAX(start_time) AS newest
          FROM automation_logs
          GROUP BY automation_id
        ) AS m
        ON l.automation_id = m.automation_id AND l.start_time = m.newest
        GROUP BY l.automation_id
      )
    ''');

    return maps.map(_logFromRow).toList();
  }

  /// Una riga di `automation_logs` come esecuzione, con il risultato
  /// riletto dal JSON.
  static AutomationLog _logFromRow(Map<String, Object?> map) {
    final modifiedMap = Map<String, dynamic>.from(map);
    if (map['result'] != null) {
      modifiedMap['result'] = _deserializeMap(map['result'] as String);
    }
    return AutomationLog.fromMap(modifiedMap);
  }

  /// Clear all data (useful for testing)
  static Future<void> clearAll() async {
    final db = await database;
    await db.delete('automation_logs');
    await db.delete('automations');
  }

  /// Get database statistics
  static Future<Map<String, dynamic>> getStats() async {
    final db = await database;

    final totalAutomations =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM automations WHERE is_template = 0',
          ),
        ) ??
        0;

    final activeAutomations =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM automations WHERE is_active = 1 AND is_template = 0',
          ),
        ) ??
        0;

    final totalLogs =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM automation_logs'),
        ) ??
        0;

    final successfulRuns =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM automation_logs WHERE status = ?',
            ['completed'],
          ),
        ) ??
        0;

    return {
      'totalAutomations': totalAutomations,
      'activeAutomations': activeAutomations,
      'totalLogs': totalLogs,
      'successfulRuns': successfulRuns,
      'failedRuns': totalLogs - successfulRuns,
    };
  }

  /// La colonna `config` com'è scritta su disco, esposta perché i test
  /// provino il giro completo invece di fidarsi del formato.
  @visibleForTesting
  static String encodeConfig(Map<String, dynamic> config) =>
      _serializeMap(config);

  @visibleForTesting
  static Map<String, dynamic> decodeConfig(String serialized) =>
      _deserializeMap(serialized);

  /// Helper: Serialize map to JSON string.
  ///
  /// Un valore che JSON non sa scrivere diventa la sua stringa, come faceva
  /// il vecchio formato: meglio un testo che un'automazione non salvata.
  static String _serializeMap(Map<String, dynamic> map) {
    return jsonEncode(map, toEncodable: (value) => value.toString());
  }

  /// Helper: Deserialize JSON string to map.
  ///
  /// Le righe scritte prima del passaggio a JSON usano `chiave:valore|...`:
  /// il fallback le legge ancora. Quel formato perdeva ogni valore con un
  /// `:` dentro — il prompt «Rispondi solo con: ...» spariva alla rilettura
  /// e l'automazione restava senza istruzione. Il JSON non perde niente; per
  /// le righe vecchie si spezza almeno al *primo* `:`, così quei prompt
  /// tornano interi.
  static Map<String, dynamic> _deserializeMap(String serialized) {
    if (serialized.isEmpty) return {};

    final decoded = _tryDecodeJsonMap(serialized);
    if (decoded != null) return decoded;

    final map = <String, dynamic>{};
    final pairs = serialized.split('|');

    for (final pair in pairs) {
      final colon = pair.indexOf(':');
      if (colon > 0) {
        map[pair.substring(0, colon)] = pair.substring(colon + 1);
      }
    }

    return map;
  }

  static Map<String, dynamic>? _tryDecodeJsonMap(String serialized) {
    try {
      final decoded = jsonDecode(serialized);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }
}
