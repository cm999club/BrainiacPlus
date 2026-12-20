/// The local model in the project history (spec 2026-11-10 §2.7, §6.4):
/// it reads and explains, never changes anything. Every call enters the
/// [InferenceGate] like the chat — the person asked and is watching.
library;

import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/git_history/ai_context.dart';
import '../../../core/model_params/model_params.dart';
import '../../../core/services/inference_scope.dart';
import '../../../core/services/ollama_service.dart';
import '../../ai_assistant/services/inference_gate.dart';

const String _role =
    'Sei l\'assistente che spiega le modifiche di un progetto a chi lo '
    'possiede. Rispondi in italiano semplice, senza gergo inutile. Leggi '
    'solo quello che ti viene dato: se qualcosa è stato tagliato, dillo.';

const String _summaryRule =
    '$_role\nScrivi al massimo due righe su cosa cambia questo commit e '
    'perché conta. Poi una riga sola, esattamente nella forma '
    '«Rischio: basso|medio|alto», scegliendo una delle tre parole.';

/// The four questions offered under a diff.
const List<String> kAskChips = [
  'Spiegami questa modifica',
  'Può rompere qualcosa?',
  'Cosa perdo se torno indietro?',
  'Scrivi un test per questo',
];

/// «In breve» starts by itself only when nothing else is using the model.
bool canAutoSummarize(InferenceGate gate) => !gate.busy;

class HistoryExplainer {
  const HistoryExplainer({
    required this.llm,
    required this.params,
    required this.gate,
  });

  final OllamaService llm;
  final ModelParams Function() params;
  final InferenceGate gate;

  Stream<String> _ask(
    String system,
    String user, {
    CancelToken? cancelToken,
  }) async* {
    gate.enter();
    try {
      yield* InferenceScope(ScopeKind.task, owner: this).bind(
        llm.chatStream(
          [ChatMessage.system(system), ChatMessage.user(user)],
          params: params(),
          cancelToken: cancelToken,
        ),
      );
    } finally {
      gate.leave();
    }
  }

  Stream<String> summarize(String context, {CancelToken? cancelToken}) =>
      _ask(_summaryRule, context, cancelToken: cancelToken);

  Stream<String> explainBlock(
    String context,
    String block, {
    CancelToken? cancelToken,
  }) => _ask(
    '$_role\nSpiega il blocco indicato: cosa faceva prima, cosa fa ora, '
    'perché probabilmente è stato cambiato. Poche righe.',
    withAsk(context, 'Blocco da spiegare:\n', block),
    cancelToken: cancelToken,
  );

  Stream<String> answer(
    String context,
    String question, {
    CancelToken? cancelToken,
  }) => _ask(
    '$_role\nRispondi alla domanda su queste modifiche. Se per rispondere '
    'servirebbe agire sul progetto, dillo: da qui si legge soltanto.',
    withAsk(context, 'Domanda: ', question),
    cancelToken: cancelToken,
  );

  Stream<String> commitMessage(
    String context, {
    required String style,
    bool shorter = false,
    bool italian = false,
    CancelToken? cancelToken,
  }) => _ask(
    'You write commit messages for the changes you are given. $style'
    '${shorter ? '\nFallo più breve: solo l\'oggetto, una riga.' : ''}'
    '${italian ? '\nScrivilo in italiano.' : ''}'
    '\nAnswer with the message only: no quotes, no explanation.',
    context,
    cancelToken: cancelToken,
  );
}

enum ExplainStatus { idle, thinking, done, stopped, failed }

class ExplainState {
  const ExplainState({
    this.status = ExplainStatus.idle,
    this.text = '',
    this.error,
  });
  final ExplainStatus status;
  final String text;
  final String? error;

  bool get busy => status == ExplainStatus.thinking;
  Risk get risk => parseRisk(text);

  ExplainState copyWith({ExplainStatus? status, String? text, String? error}) =>
      ExplainState(
        status: status ?? this.status,
        text: text ?? this.text,
        error: error,
      );
}

/// One streamed answer on screen, with «Ferma»: what arrived stays.
class ExplainNotifier extends StateNotifier<ExplainState> {
  ExplainNotifier() : super(const ExplainState());

  StreamSubscription<String>? _sub;
  CancelToken? _cancel;

  /// [state] for widgets that hold the notifier themselves.
  ExplainState get current => state;

  /// Starts [start] and completes when it ends, fails or is stopped.
  Future<void> run(Stream<String> Function(CancelToken cancel) start) {
    _cancel?.cancel();
    _sub?.cancel();
    final done = Completer<void>();
    final cancel = CancelToken();
    _cancel = cancel;
    state = const ExplainState(status: ExplainStatus.thinking);
    _sub = start(cancel).listen(
      (chunk) {
        if (mounted && state.busy) {
          state = state.copyWith(text: state.text + chunk);
        }
      },
      onError: (Object e) {
        if (mounted && state.busy) {
          state = state.copyWith(
            status: ExplainStatus.failed,
            error: 'Il modello non ha risposto: $e',
          );
        }
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (mounted && state.busy) {
          state = state.copyWith(status: ExplainStatus.done);
        }
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    _done = done;
    return done.future;
  }

  Completer<void>? _done;

  Future<void> stop() async {
    if (!state.busy) return;
    _cancel?.cancel();
    final sub = _sub;
    _sub = null;
    state = state.copyWith(status: ExplainStatus.stopped);
    await sub?.cancel();
    final d = _done;
    if (d != null && !d.isCompleted) d.complete();
  }

  /// Shows a summary read from the notes, as if it had just arrived.
  void show(String text) =>
      state = ExplainState(status: ExplainStatus.done, text: text);

  @override
  void dispose() {
    _cancel?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}
