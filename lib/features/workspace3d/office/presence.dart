/// Che cosa sta facendo ogni agente dell'ufficio, derivato dalla coda.
///
/// Niente di questo si salva: è letto dalla coda dei compiti in background
/// (adattata in [OfficeTask] da chi possiede la coda) e dal misuratore
/// (la fase della chiamata aperta). È onesto per costruzione: la GPU è una
/// sola, quindi al massimo un agente è «al lavoro», quello del compito
/// attivo. Le parole di ogni stato vengono da una tabella sola,
/// [presenceWords]. Dart puro.
library;

import '../../ai_assistant/models/agent_ref.dart';
import 'failure_words.dart';

enum PresenceKind {
  free,
  queued,
  working,
  waitingForChat,
  needsYou,
  done,
  failed,
  unreadable,
  orphan,
}

class AgentPresence {
  final PresenceKind kind;

  /// Il posto nella fila, 1 = il prossimo; null se non è in fila o se il
  /// suo turno è dentro un compito di squadra.
  final int? queuePosition;

  /// I passi fatti dal compito al lavoro.
  final int? step;

  /// La fase del modello mentre lavora («legge», «pensa», «scrive»…).
  final String? phase;

  /// Una riga in più: l'autopilota, la domanda di «Serve te», l'errore.
  final String? line;

  /// Il compito da cui viene questo stato.
  final String? taskId;

  /// Gli altri compiti dello stesso agente fermi a chiedere alla persona
  /// («Serve te»), oltre a quello di questo stato: un agente al lavoro su
  /// un compito non nasconde mai quello che aspetta te.
  final int alsoNeedsYou;

  /// Il più vecchio di quegli altri compiti; null se non ce ne sono.
  final String? waitingTaskId;

  /// Le domande dell'agente che aspettano la persona in «Serve te» (O2);
  /// 0 per un «Serve te» senza domande strutturate (l'autopilota).
  final int questions;

  const AgentPresence(
    this.kind, {
    this.queuePosition,
    this.step,
    this.phase,
    this.line,
    this.taskId,
    this.alsoNeedsYou = 0,
    this.waitingTaskId,
    this.questions = 0,
  });

  static const free = AgentPresence(PresenceKind.free);

  @override
  bool operator ==(Object other) =>
      other is AgentPresence &&
      other.kind == kind &&
      other.queuePosition == queuePosition &&
      other.step == step &&
      other.phase == phase &&
      other.line == line &&
      other.taskId == taskId &&
      other.alsoNeedsYou == alsoNeedsYou &&
      other.waitingTaskId == waitingTaskId &&
      other.questions == questions;

  @override
  int get hashCode => Object.hash(
    kind,
    queuePosition,
    step,
    phase,
    line,
    taskId,
    alsoNeedsYou,
    waitingTaskId,
    questions,
  );

  /// Copia con [alsoNeedsYou] e [waitingTaskId] nuovi.
  AgentPresence _waiting(int count, String? oldest) => AgentPresence(
    kind,
    queuePosition: queuePosition,
    step: step,
    phase: phase,
    line: line,
    taskId: taskId,
    alsoNeedsYou: count,
    waitingTaskId: oldest,
    questions: questions,
  );

  /// Lo stato del solo compito di [taskId], senza gli altri compiti che
  /// aspettano la persona: per la riga di quel compito, quando quelli si
  /// mostrano a parte.
  AgentPresence get alone => alsoNeedsYou == 0 ? this : _waiting(0, null);

  @override
  String toString() => 'AgentPresence(${presenceWords(this)})';
}

/// Le parole di [p]: l'unica tabella stato → parole dell'ufficio. Le
/// targhette, la striscia «Ufficio», la Scheda e gli annunci la leggono.
String presenceWords(AgentPresence p) {
  final words = _kindWords(p);
  final n = p.alsoNeedsYou;
  if (n <= 0) return words;
  // In «Serve te» sono compiti in più: «altro», «altri».
  final more = p.kind == PresenceKind.needsYou;
  final also = n == 1
      ? 'e 1 ${more ? 'altro ' : ''}compito aspetta te'
      : 'e $n ${more ? 'altri ' : ''}compiti aspettano te';
  return '$words · $also';
}

String _kindWords(AgentPresence p) {
  final line = p.line?.trim();
  final hasLine = line != null && line.isNotEmpty;
  return switch (p.kind) {
    PresenceKind.free => 'Pronto per un compito',
    PresenceKind.queued =>
      p.queuePosition == null ? 'In coda' : 'In coda · n° ${p.queuePosition}',
    PresenceKind.working => [
      'Al lavoro',
      if (p.step != null) 'passo ${p.step}',
      if (p.phase != null && p.phase!.trim().isNotEmpty) p.phase!.trim(),
    ].join(' · '),
    PresenceKind.waitingForChat => 'Aspetta: la chat ha la GPU',
    PresenceKind.needsYou => hasLine ? 'Serve te · ${_need(line)}' : 'Serve te',
    PresenceKind.done => 'Finito',
    PresenceKind.failed => hasLine ? 'Fermo: ${failureWords(line)}' : 'Fermo',
    PresenceKind.unreadable => 'Il file non si legge',
    PresenceKind.orphan => 'Non trovato',
  };
}

/// The short words of [p], from the same table as [presenceWords]: what a
/// tag or a chip of the strip shows whole, never cut, beside a name that
/// may be cut. The full words stay in the Tooltip and for Orca. An agent
/// at work with a task waiting for you says «Serve te» first.
String presenceShort(AgentPresence p) {
  if (p.alsoNeedsYou > 0 && p.kind != PresenceKind.needsYou) {
    final own = _short(AgentPresence(p.kind));
    return 'Serve te · ${own[0].toLowerCase()}${own.substring(1)}';
  }
  return _short(p);
}

String _short(AgentPresence p) => switch (p.kind) {
  PresenceKind.working =>
    p.step == null ? 'Al lavoro' : 'Al lavoro · passo ${p.step}',
  PresenceKind.queued => presenceWords(
    AgentPresence(p.kind, queuePosition: p.queuePosition),
  ),
  PresenceKind.waitingForChat => 'Aspetta',
  PresenceKind.needsYou => switch (p.questions) {
    <= 0 => 'Serve te',
    1 => 'Serve te · 1 domanda',
    final n => 'Serve te · $n domande',
  },
  PresenceKind.failed => 'Fermo',
  PresenceKind.unreadable => 'Non si legge',
  PresenceKind.free => 'Pronto',
  PresenceKind.done ||
  PresenceKind.orphan => presenceWords(AgentPresence(p.kind)),
};

/// How soon [p] wants the person: lower comes first in the strip «Ufficio».
/// Serve te, Fermo, Al lavoro, Aspetta, In coda (by place in line), a file
/// that is gone or does not read, Finito, Pronto. An agent with a task
/// waiting for you ([AgentPresence.alsoNeedsYou]) counts as «Serve te».
int officeUrgency(AgentPresence p) => p.alsoNeedsYou > 0
    ? 0
    : switch (p.kind) {
        PresenceKind.needsYou => 0,
        PresenceKind.failed => 1000,
        PresenceKind.working => 2000,
        PresenceKind.waitingForChat => 3000,
        PresenceKind.queued => 4000 + (p.queuePosition ?? 999).clamp(0, 999),
        PresenceKind.orphan || PresenceKind.unreadable => 5000,
        PresenceKind.done => 6000,
        PresenceKind.free => 7000,
      };

/// Dalla riga dell'autopilota («⏸ Mi fermo. … Mi serve: …») tiene la
/// richiesta; una riga senza «Mi serve:» resta intera, senza il «⏸» della
/// chat in testa (quella di una domanda, «⏸ Mi fermo a chiederti: …»):
/// accanto al glifo Lucide della mano sarebbe un'emoji, e Orca la leggeva
/// per nome («pause button»).
String _need(String line) {
  final at = line.indexOf('Mi serve:');
  if (at >= 0) return line.substring(at);
  return line.replaceFirst(_pauseMark, '');
}

/// Il segno con cui la chat apre ogni fermata, col selettore d'emoji se
/// c'è, e gli spazi dopo.
final _pauseMark = RegExp('^\u23F8\uFE0F?\\s*');

enum OfficeTaskStatus { queued, running, needsInput, done, failed, cancelled }

/// Un compito della coda come lo vede l'ufficio: l'adattatore della coda
/// lo costruisce da `BackgroundTask`, così questo file non dipende dalla
/// coda.
class OfficeTask {
  final String id;

  /// L'agente a cui è affidato; null per un compito qualunque (o una
  /// squadra, i cui agenti stanno in [subtasks]).
  final AgentRef? agent;
  final String? projectPath;
  final OfficeTaskStatus status;

  /// Il compito attivo aspetta che la chat lasci la GPU.
  final bool waitingForChat;
  final int stepCount;
  final String? autopilotLine;
  final String? askText;
  final String? error;

  /// Quante domande dell'agente aspettano la persona (O2); 0 senza.
  final int questions;

  /// Le sottoattività di una squadra: `agentId` come nei registri
  /// (`project:<id>`, `project`), `status` il nome di `TeamSubtaskStatus`.
  final List<({String agentId, String status})> subtasks;

  const OfficeTask({
    required this.id,
    this.agent,
    this.projectPath,
    required this.status,
    this.waitingForChat = false,
    this.stepCount = 0,
    this.autopilotLine,
    this.askText,
    this.error,
    this.subtasks = const [],
    this.questions = 0,
  });
}

/// Lo stato di ogni agente che ha qualcosa da dire, dai compiti [tasks]
/// (nell'ordine della coda, il più vecchio prima), dal compito attivo
/// [activeId] e dalla fase del modello [phase]. Un agente che non compare
/// è libero.
///
/// Al massimo una presenza è [PresenceKind.working]: solo il compito
/// [activeId] lavora, e dentro una squadra solo la prima sottoattività in
/// corso. Se un agente ha più compiti vince il più vivo: al lavoro, serve
/// te, aspetta la chat, in coda (il primo della fila), poi l'esito più
/// recente.
///
/// «Serve te» non sparisce mai: i compiti fermi a chiedere di un agente (il
/// suo, o una squadra ferma in cui una sua sottoattività era in corso) che
/// non sono lo stato mostrato si contano in [AgentPresence.alsoNeedsYou].
Map<AgentRef, AgentPresence> derivePresence({
  required List<OfficeTask> tasks,
  String? activeId,
  String? phase,
}) {
  final best = <AgentRef, AgentPresence>{};
  // Per agente, i compiti che aspettano la persona, il più vecchio prima.
  final asking = <AgentRef, List<String>>{};

  void offer(AgentRef? ref, AgentPresence p) {
    if (ref == null) return;
    final old = best[ref];
    if (old == null || _wins(p, old)) best[ref] = p;
  }

  var position = 0;
  for (final task in tasks) {
    final path = task.projectPath;
    final subs = [
      for (final s in task.subtasks)
        (
          ref: path == null
              ? null
              : AgentRef.fromRecordId(s.agentId, projectPath: path),
          status: s.status,
        ),
    ];
    final id = task.id;

    // Gli esiti che una sottoattività conclusa lascia, in ogni caso.
    void subOutcomes() {
      for (final s in subs) {
        switch (s.status) {
          case 'done':
            offer(s.ref, AgentPresence(PresenceKind.done, taskId: id));
          case 'failed' || 'stopped':
            offer(s.ref, AgentPresence(PresenceKind.failed, taskId: id));
        }
      }
    }

    switch (task.status) {
      case OfficeTaskStatus.queued:
        position++;
        offer(
          task.agent,
          AgentPresence(
            PresenceKind.queued,
            queuePosition: position,
            taskId: id,
          ),
        );
      case OfficeTaskStatus.running:
        subOutcomes();
        final waiting = AgentPresence(PresenceKind.queued, taskId: id);
        if (id != activeId) {
          offer(task.agent, waiting);
          for (final s in subs) {
            if (s.status == 'pending' || s.status == 'running') {
              offer(s.ref, waiting);
            }
          }
          break;
        }
        final runningAt = subs.indexWhere(
          (s) => s.status == 'running' && s.ref != null,
        );
        final runner = runningAt < 0 ? task.agent : subs[runningAt].ref;
        offer(
          runner,
          task.waitingForChat
              ? AgentPresence(PresenceKind.waitingForChat, taskId: id)
              : AgentPresence(
                  PresenceKind.working,
                  step: task.stepCount,
                  phase: phase,
                  line: task.autopilotLine,
                  taskId: id,
                ),
        );
        for (var i = 0; i < subs.length; i++) {
          final s = subs[i];
          if (i == runningAt) continue;
          if (s.status == 'pending' || s.status == 'running') {
            offer(s.ref, waiting);
          }
        }
      case OfficeTaskStatus.needsInput:
        subOutcomes();
        final need = AgentPresence(
          PresenceKind.needsYou,
          line: task.askText,
          taskId: id,
          questions: task.questions,
        );
        void ask(AgentRef? ref) {
          if (ref == null) return;
          offer(ref, need);
          final ids = asking.putIfAbsent(ref, () => []);
          if (!ids.contains(id)) ids.add(id);
        }

        ask(task.agent);
        for (final s in subs) {
          if (s.status == 'running') ask(s.ref);
        }
      case OfficeTaskStatus.done:
        subOutcomes();
        offer(task.agent, AgentPresence(PresenceKind.done, taskId: id));
      case OfficeTaskStatus.failed:
        subOutcomes();
        final failed = AgentPresence(
          PresenceKind.failed,
          line: task.error,
          taskId: id,
        );
        offer(task.agent, failed);
        for (final s in subs) {
          if (s.status == 'running') offer(s.ref, failed);
        }
      case OfficeTaskStatus.cancelled:
        break;
    }
  }
  for (final MapEntry(key: ref, value: ids) in asking.entries) {
    final p = best[ref]!;
    final others = [
      for (final id in ids)
        if (id != p.taskId) id,
    ];
    if (others.isNotEmpty) {
      best[ref] = p._waiting(others.length, others.first);
    }
  }
  return Map.unmodifiable(best);
}

/// Quanto è vivo uno stato: più basso, più vince.
int _rank(PresenceKind k) => switch (k) {
  PresenceKind.working => 0,
  PresenceKind.needsYou => 1,
  PresenceKind.waitingForChat => 2,
  PresenceKind.queued => 3,
  _ => 4,
};

/// [p], arrivato dopo, prende il posto di [old]?
bool _wins(AgentPresence p, AgentPresence old) {
  final a = _rank(p.kind), b = _rank(old.kind);
  if (a != b) return a < b;
  if (p.kind == PresenceKind.queued) {
    final pp = p.queuePosition, op = old.queuePosition;
    if (pp == null) return false;
    return op == null || pp < op;
  }
  // Fra due esiti vale il più recente; fra due stati vivi il primo.
  return a == 4;
}
