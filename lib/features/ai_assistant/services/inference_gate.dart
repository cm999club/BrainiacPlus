import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agentic_runner.dart';

/// Chi sta usando il modello adesso, dal lato di chi guarda: la chat o un
/// compito agente in primo piano. Gli agenti in background aspettano che
/// sia libero prima di ogni chiamata.
///
/// La GPU regge un'inferenza per volta. Prima un agente in background
/// rallentava la chat che stavi seguendo, e i due si rubavano la cache del
/// prompt: la chat ripagava l'intero prefill a ogni chiamata. La chat non
/// aspetta mai: al più finisce la chiamata in background già in corso,
/// com'era già prima.
class InferenceGate {
  int _holders = 0;
  final List<Completer<void>> _waiters = [];
  int _waiting = 0;

  /// Qualcuno in primo piano sta usando il modello.
  bool get busy => _holders > 0;

  /// Quanti sono in primo piano adesso. Chi è dentro lui stesso (la prova
  /// di ComfyUI) sa così se qualcun altro c'è con lui: per [busy] conta
  /// anche lui.
  int get holders => _holders;

  /// Quante chiamate in background stanno aspettando.
  int get waiting => _waiting;

  void enter() => _holders++;

  /// Un `leave` di troppo non va mai sotto zero: un compito che esce due
  /// volte non deve far partire il background mentre un altro lavora.
  void leave() {
    if (_holders > 0) _holders--;
    if (_holders > 0) return;
    for (final w in List.of(_waiters)) {
      if (!w.isCompleted) w.complete();
    }
    _waiters.clear();
  }

  /// Si completa quando nessuno è in primo piano; lancia
  /// [AgentRunCancelled] se [signal] viene fermato prima.
  Future<void> whenIdle({CancellationSignal? signal}) async {
    while (busy) {
      if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
      final idle = Completer<void>();
      _waiters.add(idle);
      signal?.onCancel(() {
        if (!idle.isCompleted) idle.completeError(const AgentRunCancelled());
      });
      _waiting++;
      try {
        await idle.future;
      } finally {
        _waiting--;
      }
    }
  }
}

/// Una per l'app: la chat entra ed esce, il background la guarda.
final inferenceGateProvider = Provider<InferenceGate>((ref) => InferenceGate());

/// [chat] che, prima di ogni chiamata, aspetta che la chat in primo piano
/// lasci il modello. [onWaiting] dice quando comincia e finisce un'attesa
/// (con [ChatWaitMeter] il tetto di un compito non la conta, nemmeno a
/// metà); [onWaited] quanto è durata, a cose fatte.
AgentChat gateChat(
  AgentChat chat,
  InferenceGate gate, {
  void Function(bool waiting)? onWaiting,
  void Function(Duration waited)? onWaited,
}) => (turns, {signal}) async {
  if (gate.busy) {
    final watch = Stopwatch()..start();
    onWaiting?.call(true);
    try {
      await gate.whenIdle(signal: signal);
    } finally {
      onWaiting?.call(false);
      onWaited?.call(watch.elapsed);
    }
  }
  return chat(turns, signal: signal);
};

/// Quanto una run in background ha aspettato che la chat lasciasse il
/// modello, compresa l'attesa ancora in corso: è il tempo che il tetto
/// dell'autopilota non conta.
///
/// Prima si sommava un'attesa solo quando finiva. Il tetto di tempo scatta
/// con un timer: se scattava mentre la run aspettava ancora, quell'attesa
/// contava come lavoro, e una run in coda dietro un compito lungo della
/// chat si fermava con «Ho raggiunto il tetto (90 min)» senza aver usato
/// la GPU per tutto quel tempo.
class ChatWaitMeter {
  final DateTime Function() _clock;
  Duration _waited = Duration.zero;
  DateTime? _since;

  ChatWaitMeter({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// Da capo, per una run nuova.
  void reset() {
    _waited = Duration.zero;
    _since = null;
  }

  /// Comincia (vero) o finisce (falso) un'attesa: la firma di
  /// `gateChat(onWaiting:)`.
  void waiting(bool now) {
    if (now) {
      _since ??= _clock();
      return;
    }
    final since = _since;
    if (since == null) return;
    _waited += _clock().difference(since);
    _since = null;
  }

  /// Le attese finite più quella in corso.
  Duration get waited {
    final since = _since;
    return since == null ? _waited : _waited + _clock().difference(since);
  }
}
