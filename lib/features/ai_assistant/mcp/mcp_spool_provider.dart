import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../controllers/background_agents_provider.dart';
import '../models/task_origin.dart';
import '../services/background_agent_queue.dart';
import '../controllers/chat_sessions_controller.dart'
    show chatSessionsDirProvider;
import 'mcp_spool.dart';

/// La cartella dove il server MCP deposita le richieste di task.
///
/// Accanto allo stato dell'app, perché è stato dell'app: il server, che è
/// un altro processo, ricostruisce lo stesso percorso a mano (non ha
/// `path_provider`).
final mcpSpoolDirProvider = Provider<Future<Directory> Function()>((ref) {
  final resolveDir = ref.watch(chatSessionsDirProvider);
  return () async => Directory('${(await resolveDir()).path}/mcp-spool');
});

/// Svuota la buca all'avvio e a ogni richiesta che arriva.
///
/// Tenuto vivo dalla shell, come gli altri sync: l'app è l'unica che può
/// accodare davvero, perché la coda vive nella sua memoria e riscrive il
/// proprio file a ogni cambiamento.
///
/// Due inneschi, e servono entrambi: il drenaggio all'avvio raccoglie ciò
/// che è arrivato mentre l'app era chiusa, il watch raccoglie ciò che
/// arriva mentre è aperta. Senza il primo le richieste resterebbero lì
/// fino a un riavvio; senza il secondo bisognerebbe riavviare per ogni
/// richiesta.
final mcpSpoolDrainProvider = Provider<void>((ref) {
  if (Platform.environment['FLUTTER_TEST'] == 'true') return;

  StreamSubscription<FileSystemEvent>? watch;
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    watch?.cancel();
  });

  void drain(Directory dir) {
    if (disposed) return;
    final result = McpSpool(dir).drain(
      // `read`, non `watch`: la coda non va ricostruita, va usata.
      spoolEnqueueFor(ref.read(backgroundAgentQueueProvider.notifier)),
    );
    if (result.isEmpty) return;
    for (final reason in result.rejected) {
      debugPrint('[mcp-spool] scartata $reason');
    }
    if (result.enqueued.isNotEmpty) {
      debugPrint(
        '[mcp-spool] accodati ${result.enqueued.length} task in plan mode',
      );
    }
  }

  unawaited(() async {
    final dir = await ref.read(mcpSpoolDirProvider)();
    if (disposed) return;
    try {
      dir.createSync(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('[mcp-spool] cartella non creabile: $e');
      return;
    }

    drain(dir);
    try {
      // Un file appena creato può essere ancora a metà scrittura: una
      // richiesta illeggibile finirebbe in rejected/ per un errore di
      // tempismo, non di contenuto. Si ridrena dopo una pausa breve.
      watch = dir.watch(events: FileSystemEvent.create).listen((_) {
        Timer(const Duration(milliseconds: 300), () => drain(dir));
      });
    } on FileSystemException catch (e) {
      // Senza inotify resta il drenaggio all'avvio: meno comodo, non
      // rotto.
      debugPrint('[mcp-spool] watch non disponibile: $e');
    }
  }());
});

/// How the spool hands an external program's request to the queue: as a
/// program's work, which stays on the local engine even in a cloud project
/// (spec 2026-11-20-cloud-engine-keys, §6.5).
SpoolEnqueue spoolEnqueueFor(BackgroundAgentQueue queue) =>
    (prompt, {projectPath, planMode = false}) => queue.enqueue(
      prompt,
      projectPath: projectPath,
      planMode: planMode,
      origin: TaskOrigin.mcp,
    );
