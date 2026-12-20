import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/services/outgoing_scrub.dart';
import '../../ai_assistant/threads/project_thread.dart';
import '../../ai_assistant/threads/project_threads_controller.dart';
import 'phone_session_api.dart' show PhoneApiError;

/// I thread di un progetto come li vede il telefono (spec
/// 2026-12-02-project-threads, fase 4): `threads.list`, `threads.get`,
/// `threads.message`, `threads.resolve`.
///
/// Il progetto arriva già controllato da chi chiama (uno dei progetti del
/// PC); qui si controlla che il thread sia suo. Lo stato viene solo da
/// [threadStateOf], come nel pannello del PC e nello strumento `threads`.
/// Titolo, obiettivo e riassunti escono da [scrubOutgoing]: li scrive il
/// modello, e possono contenere quello che ha letto.
class PhoneThreads {
  PhoneThreads({
    required this.controller,
    required this.tasks,
    required this.cancel,
  });

  final ProjectThreadsController controller;

  /// I compiti che la coda conosce adesso.
  final List<BackgroundTask> Function() tasks;

  /// Ferma un compito della coda (il giro di un thread fermato).
  final void Function(String taskId) cancel;

  /// Un riassunto oltre questa lunghezza si taglia: il telefono ne mostra
  /// poche righe.
  static const maxSummary = 600;

  /// Quanti giri al massimo racconta `threads.get`, i più recenti.
  static const maxRounds = 20;

  Map<String, BackgroundTask> _byId() => {for (final t in tasks()) t.id: t};

  /// `threads.list`: i thread del progetto, prima quelli aperti.
  Future<Map<String, Object?>> list(String projectPath) async {
    await controller.load(projectPath);
    final byId = _byId();
    ThreadState stateOf(ProjectThread t) =>
        threadStateOf(t, byId[t.latestTaskId]);
    final threads = sortThreads(controller.current.of(projectPath), stateOf);
    return {
      'threads': [
        for (final t in threads)
          _row(t, stateOf(t), byId[t.latestTaskId], projectPath),
      ],
      // Una lista che non si legge non è vuota: il telefono lo dice.
      'unreadable': controller.current.unreadable.contains(projectPath),
    };
  }

  /// `threads.get`: un thread con i suoi giri che la coda ricorda ancora.
  Future<Map<String, Object?>> get(String projectPath, Object? id) async {
    final thread = await _thread(projectPath, id);
    final byId = _byId();
    final rounds = thread.taskIds.length > maxRounds
        ? thread.taskIds.sublist(thread.taskIds.length - maxRounds)
        : thread.taskIds;
    return {
      'thread': {
        ..._row(
          thread,
          threadStateOf(thread, byId[thread.latestTaskId]),
          byId[thread.latestTaskId],
          projectPath,
        ),
        'goal': _text(thread.goal, projectPath, ThreadTextMax.goal),
        'rounds': [
          for (final (i, taskId) in rounds.indexed)
            _round(
              thread.taskIds.length - rounds.length + i + 1,
              byId[taskId],
              projectPath,
            ),
        ],
      },
    };
  }

  /// `threads.message`: un giro nuovo con [text]. Il chiamante ha già
  /// controllato che il telefono possa far lavorare l'agente.
  Future<Map<String, Object?>> message(
    String projectPath,
    Object? id,
    Object? text,
  ) async {
    if (text is! String) {
      throw const PhoneApiError('badText', 'Il messaggio non è testo.');
    }
    final thread = await _thread(projectPath, id);
    try {
      await controller.message(thread.id, text);
    } on ThreadRefusal catch (e) {
      throw PhoneApiError('refused', e.message);
    }
    return get(projectPath, thread.id);
  }

  /// `threads.resolve`: «Accetta» (accepted) o «Ferma». Fermare un thread
  /// col giro in corso ferma anche il giro, come sul PC.
  Future<Map<String, Object?>> resolve(
    String projectPath,
    Object? id,
    Object? accepted,
  ) async {
    if (accepted is! bool) {
      throw const PhoneApiError(
        'badParams',
        'Manca la scelta: accettare o fermare.',
      );
    }
    final thread = await _thread(projectPath, id);
    final task = _byId()[thread.latestTaskId];
    if (accepted && threadStateOf(thread, task) != ThreadState.reviewReady) {
      throw const PhoneApiError(
        'refused',
        'Si accetta solo un thread che ha finito il giro.',
      );
    }
    if (!accepted && task != null && task.isActive) cancel(task.id);
    try {
      await controller.resolve(thread.id, accepted: accepted);
    } on ThreadRefusal catch (e) {
      throw PhoneApiError('refused', e.message);
    }
    return get(projectPath, thread.id);
  }

  Future<ProjectThread> _thread(String projectPath, Object? id) async {
    if (id is! String || !isThreadId(id)) {
      throw const PhoneApiError('badThread', 'Questo non è un thread.');
    }
    await controller.load(projectPath);
    final thread = controller.current.find(id);
    // Un thread di un altro progetto non si raggiunge da questo.
    if (thread == null || thread.projectPath != projectPath) {
      throw const PhoneApiError(
        'badThread',
        'Il thread non c\'è in questo progetto.',
      );
    }
    return thread;
  }

  Map<String, Object?> _row(
    ProjectThread t,
    ThreadState state,
    BackgroundTask? task,
    String projectPath,
  ) {
    final summary = task?.summary?.trim();
    return {
      'id': t.id,
      'title': _text(t.title, projectPath, ThreadTextMax.title),
      'goal': _text(t.goal, projectPath, ThreadTextMax.goalPreview),
      'state': state.name,
      'rounds': t.taskIds.length,
      'updatedAt': t.updatedAt.toUtc().toIso8601String(),
      'summary': summary == null || summary.isEmpty
          ? null
          : _text(summary, projectPath, maxSummary),
      'canMessage': state != ThreadState.working,
      'canAccept': state == ThreadState.reviewReady,
      'canStop': state.isOpen,
    };
  }

  Map<String, Object?> _round(
    int number,
    BackgroundTask? task,
    String projectPath,
  ) {
    final summary = task?.summary?.trim();
    return {
      'number': number,
      // La coda dimentica i compiti vecchi: un giro senza compito non ha più
      // stato né riassunto, ma resta contato.
      'status': task?.status.name,
      'summary': summary == null || summary.isEmpty
          ? null
          : _text(summary, projectPath, maxSummary),
    };
  }

  static String _text(String raw, String projectPath, int max) {
    final clean = scrubOutgoing(raw, projectPath: projectPath);
    return clean.length <= max ? clean : '${clean.substring(0, max - 1)}…';
  }
}

/// Quanto testo di un thread va al telefono.
abstract final class ThreadTextMax {
  static const title = kThreadTitleMax;
  static const goalPreview = 240;
  static const goal = kThreadTextMax;
}
