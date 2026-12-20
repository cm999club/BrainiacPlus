/// La buca delle lettere fra un client MCP esterno e la coda di
/// BrainiacPlus.
///
/// Il server MCP è un processo a sé: non può mettere un task nella coda
/// scrivendo `background_tasks.json`, perché `BackgroundAgentQueue`
/// rilegge quel file **una volta** all'avvio e poi lo riscrive a ogni
/// cambiamento — una scrittura da fuori verrebbe sovrascritta e mai
/// eseguita. Passa quindi da qui: un file per richiesta in una cartella
/// che l'app sorveglia e svuota.
///
/// Il formato vive in questo file, usato da **entrambi** i lati: chi
/// scrive la richiesta e chi la drena leggono la stessa classe, così non
/// possono divergere su un nome di campo.
library;

import 'dart:convert';
import 'dart:io';

/// Una richiesta di task arrivata da un client esterno.
class McpSpoolRequest {
  /// Cosa si chiede all'agente.
  final String prompt;

  /// Il progetto su cui lavorare, o null per la sandbox globale.
  final String? projectPath;

  /// Quando il client l'ha scritta.
  final DateTime requestedAt;

  /// Chi l'ha chiesta, per il registro: il nome del client MCP.
  final String source;

  const McpSpoolRequest({
    required this.prompt,
    required this.requestedAt,
    this.projectPath,
    this.source = 'mcp',
  });

  Map<String, Object?> toJson() => {
    'prompt': prompt,
    'projectPath': projectPath,
    'requestedAt': requestedAt.toIso8601String(),
    'source': source,
  };

  /// Null quando il file non è una richiesta valida: un prompt vuoto o
  /// una data illeggibile non diventano un task silenziosamente sbagliato.
  static McpSpoolRequest? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final prompt = decoded['prompt'];
      if (prompt is! String || prompt.trim().isEmpty) return null;
      final at = DateTime.tryParse(decoded['requestedAt']?.toString() ?? '');
      if (at == null) return null;
      final project = decoded['projectPath'];
      return McpSpoolRequest(
        prompt: prompt,
        projectPath: project is String && project.trim().isNotEmpty
            ? project
            : null,
        requestedAt: at,
        source: decoded['source']?.toString() ?? 'mcp',
      );
    } catch (_) {
      return null;
    }
  }
}

/// Esito di un drenaggio, da raccontare invece di indovinare.
class McpSpoolDrain {
  /// Gli id dei task accodati, uno per richiesta valida.
  final List<String> enqueued;

  /// I file scartati, col motivo: restano su disco in `rejected/` perché
  /// una richiesta buttata in silenzio è un task che non parte e nessuno
  /// sa perché.
  final List<String> rejected;

  const McpSpoolDrain({this.enqueued = const [], this.rejected = const []});

  bool get isEmpty => enqueued.isEmpty && rejected.isEmpty;
}

/// Firma della funzione che accoda davvero. Iniettata: il drenaggio si
/// prova senza una coda viva.
typedef SpoolEnqueue =
    String Function(String prompt, {String? projectPath, bool planMode});

/// Scrive e svuota la buca delle lettere.
class McpSpool {
  /// La cartella con le richieste in attesa.
  final Directory dir;

  const McpSpool(this.dir);

  /// Il nome del file: il timestamp davanti tiene l'ordine di arrivo
  /// senza un indice da mantenere.
  static String fileName(DateTime at, [int salt = 0]) =>
      '${at.microsecondsSinceEpoch}${salt == 0 ? '' : '-$salt'}.json';

  Directory get _rejectedDir => Directory('${dir.path}/rejected');

  /// Deposita una richiesta. Usata dal **server MCP**, nell'altro
  /// processo.
  File write(McpSpoolRequest request) {
    dir.createSync(recursive: true);
    var file = File('${dir.path}/${fileName(request.requestedAt)}');
    // Due richieste nello stesso microsecondo sono improbabili ma non
    // impossibili: la seconda non deve sovrascrivere la prima.
    for (var salt = 1; file.existsSync(); salt++) {
      file = File('${dir.path}/${fileName(request.requestedAt, salt)}');
    }
    file.writeAsStringSync(jsonEncode(request.toJson()));
    return file;
  }

  /// Svuota la buca, accodando ogni richiesta valida.
  ///
  /// **Plan mode è forzato, non scelto dal chiamante.** Un task arrivato
  /// da fuori indaga e propone: nell'executor `readOnly` è applicato, e
  /// `write_file` e `run` vengono simulati. Un client esterno non esegue
  /// comandi su questa macchina.
  McpSpoolDrain drain(SpoolEnqueue enqueue) {
    if (!dir.existsSync()) return const McpSpoolDrain();

    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.json'))
            .toList()
          // Ordine di arrivo: il nome porta il timestamp.
          ..sort((a, b) => a.path.compareTo(b.path));

    final enqueuedIds = <String>[];
    final rejected = <String>[];

    for (final file in files) {
      String raw;
      try {
        raw = file.readAsStringSync();
      } catch (e) {
        rejected.add('${file.path}: illeggibile ($e)');
        continue;
      }

      final request = McpSpoolRequest.tryParse(raw);
      if (request == null) {
        rejected.add('${file.path}: non è una richiesta valida');
        _reject(file);
        continue;
      }

      // Il file si sposta PRIMA di accodare: se accodare lancia, la
      // richiesta non resta a ripartire in eterno a ogni avvio.
      _consume(file);
      try {
        enqueuedIds.add(
          enqueue(
            request.prompt,
            projectPath: request.projectPath,
            planMode: true,
          ),
        );
      } catch (e) {
        rejected.add('${file.path}: accodamento fallito ($e)');
      }
    }

    return McpSpoolDrain(enqueued: enqueuedIds, rejected: rejected);
  }

  /// Toglie il file dalla buca. Cancellare è giusto: la richiesta vive
  /// ormai nella coda, che ha la sua persistenza e la sua storia.
  void _consume(File file) {
    try {
      file.deleteSync();
    } catch (_) {
      // Non cancellabile: meglio una richiesta ripetuta in plan mode (che
      // non cambia niente) di un drenaggio che si interrompe.
    }
  }

  /// Mette da parte un file illeggibile invece di cancellarlo: così si
  /// può guardare cosa aveva scritto il client.
  void _reject(File file) {
    try {
      _rejectedDir.createSync(recursive: true);
      file.renameSync('${_rejectedDir.path}/${file.uri.pathSegments.last}');
    } catch (_) {
      // Se non si riesce a spostarlo, si cancella: lasciarlo lì lo
      // farebbe rifiutare a ogni drenaggio, per sempre.
      _consume(file);
    }
  }
}
