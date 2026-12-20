/// «Prova sul motore» (spec 2026-10-20-model-params, D9): one real call that
/// reads back what the engine did with the parameters, so «accettato» is not
/// the last word — a 200 does not say whether a value had any effect.
///
/// The request is the call's own body as the table maps it for the engine of
/// the card, with two changes that make the reading possible: `max_tokens`
/// is 16 on a prompt that needs more («Conta da 1 a 40…»), so an honoured cap
/// has to end with `length`; and on Qwen, with the reasoning not off, the
/// reasoning budget is 8 tokens, so a budget that works shows. No tool is
/// offered, nothing is streamed.
///
/// What it reads is only what can be observed: the status and the time, the
/// token count and the reason it stopped, whether reasoning arrived, and the
/// body of an error. On llama-server also `GET /slots`, compared field by
/// field with what was sent — rows that were hidden until the shape of
/// `/slots` had been recorded from a real reply on a free GPU, which the live
/// check did on 2026-10-22 ([kSlotsReadBackVerified]); on Ollama the context it
/// runs with and whether the model can think. DS4 and a strict OpenAI server
/// report nothing else, and the probe says «non verificabile» instead of
/// guessing.
///
/// Pure Dart, like the rest of this directory: the HTTP, the GPU's queue and
/// the cancel are seams ([ProbeHttp], [ProbeGate], [ProbeCancel]) that the app
/// connects to Dio, to `InferenceGate` and to the stop button. Nothing here
/// opens a socket.
library;

import 'dart:convert';

import '../services/local_ai_presets.dart';
import 'backend_caps.dart';
import 'model_params.dart';
import 'model_profile.dart';
import 'rejection.dart';
import 'request_mapper.dart';

/// Whether the shape of llama-server's `/slots` (b11081) has been recorded
/// from a real reply: which slot is the one that just answered, and where the
/// parameters sit in it. True since the live check of 2026-10-22, which sent
/// every sampler off its default and found each one back in the slot with the
/// highest `id_task` (`test/fixtures/llamacpp_slots_b11081.json`): `/slots` is
/// a list with one entry per slot, each with its `params` under the names of
/// the request, `max_tokens` as `n_predict`, floats as float32.
///
/// A comparison against a shape that was only inferred from the source would
/// be a guess that looks like a measurement (R19); this one was read. A
/// llama-server newer than b11081 may change it, and then the rows go back
/// to «non verificabile» by this flag and a new fixture.
const bool kSlotsReadBackVerified = true;

/// The one message of the probe: it needs far more than 16 tokens, so a cap
/// that is honoured must end the reply with `length`.
const String kProbePrompt =
    'Conta da 1 a 40, separando i numeri con una virgola.';

/// The cap the probe asks for in place of the call's own length.
const int kProbeMaxTokens = 16;

/// Qwen's reasoning budget for the probe, when the reasoning is not off: it
/// closes after this many tokens if the budget works.
const int kProbeReasoningBudget = 8;

/// How long the probe waits for the engine: a cold llama-server reads its
/// weights from disk first.
const Duration kProbeTimeout = Duration(minutes: 2);

/// DS4 reads its experts from the SSD at a cold cache.
const Duration kProbeTimeoutDs4 = Duration(minutes: 5);

/// A rough count of characters to a token, to say the agent's input budget in
/// tokens.
const int _charsPerToken = 4;

// ---------------------------------------------------------------------------
// The seams.
// ---------------------------------------------------------------------------

/// The flag «Annulla» flips. The probe hands it to the queue and to the HTTP
/// call, which stop at their next checkpoint.
class ProbeCancel {
  bool _cancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final l in List.of(_listeners)) {
      l();
    }
    _listeners.clear();
  }

  /// Calls [listener] when cancelled — at once if it already is.
  void onCancel(void Function() listener) {
    if (_cancelled) {
      listener();
    } else {
      _listeners.add(listener);
    }
  }
}

/// What a seam throws when the person cancelled; never a failure of the
/// engine.
class ProbeCancelled implements Exception {
  const ProbeCancelled();

  @override
  String toString() => 'ProbeCancelled';
}

/// The queue of the GPU, as the probe needs it: one inference at a time, so
/// the probe waits its turn, holds it while it asks, and puts it back.
/// `InferenceGate` is what the app connects here.
abstract interface class ProbeGate {
  /// Somebody in the foreground is using the model.
  bool get busy;

  /// Completes when nobody is; throws [ProbeCancelled] if [cancel] fires
  /// first.
  Future<void> whenIdle({ProbeCancel? cancel});

  void enter();
  void leave();
}

/// An HTTP answer: the status and the body, JSON when the server said JSON.
class ProbeHttpResponse {
  const ProbeHttpResponse(this.status, this.data);

  final int status;
  final Object? data;
}

/// The engine did not answer: it was not reachable, or too slow.
class ProbeHttpException implements Exception {
  const ProbeHttpException(this.message, {this.timedOut = false});

  /// In Italian, shown as it is.
  final String message;
  final bool timedOut;

  @override
  String toString() => message;
}

/// The two HTTP calls the probe makes, with the timeout it wants.
abstract interface class ProbeHttp {
  /// Posts [body] as JSON. A 4xx or 5xx is a response to read, not an
  /// exception; a server that does not answer is a [ProbeHttpException], a
  /// cancel a [ProbeCancelled].
  Future<ProbeHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    required Duration timeout,
    ProbeCancel? cancel,
  });

  /// Reads a JSON document; null for any failure or non-200.
  Future<Object?> getJson(
    String url, {
    Duration timeout = const Duration(seconds: 5),
  });
}

// ---------------------------------------------------------------------------
// What the probe says.
// ---------------------------------------------------------------------------

/// Where the probe is: still waiting for the GPU, or asking the engine.
enum ProbePhase { waiting, running }

/// ✓, ✗, or «non verificabile».
enum VerdictKind { ok, mismatch, unknown }

/// One line of the result: what was found and in which words.
class Verdict {
  const Verdict(this.kind, this.text);

  final VerdictKind kind;

  /// In Italian, for the screen.
  final String text;

  @override
  String toString() => '${kind.name}: $text';
}

/// One parameter, sent and read back from llama-server's `/slots`.
class FieldVerdict {
  const FieldVerdict({
    required this.key,
    required this.sent,
    required this.server,
    required this.kind,
  });

  /// The key on the wire (`top_k`); for the length, `n_predict`, the server's
  /// name for `max_tokens`.
  final String key;

  /// What the request carried.
  final num sent;

  /// What the server holds, or null when it does not report this field.
  final num? server;

  final VerdictKind kind;

  /// «top_k 20 ✓» · «top_k: inviato 20, il server usa 40 ✗» · «top_k: inviato
  /// 20, il server non lo riporta».
  String get text => switch (kind) {
    VerdictKind.ok => '$key ${_fmt(sent)} ✓',
    VerdictKind.mismatch =>
      '$key: inviato ${_fmt(sent)}, il server usa ${_fmt(server!)} ✗',
    VerdictKind.unknown =>
      '$key: inviato ${_fmt(sent)}, il server non lo riporta',
  };

  @override
  String toString() => text;
}

/// What a probe came to.
class ProbeReport {
  const ProbeReport({
    required this.sent,
    required this.length,
    required this.reasoning,
    required this.paramsVerdict,
    this.params,
    this.context,
    this.refusals = const [],
    this.status,
    this.elapsed = Duration.zero,
    this.waited = Duration.zero,
    this.completionTokens,
    this.finishReason,
    this.reasoned = false,
    this.answered = false,
    this.error,
    this.cancelled = false,
    this.timedOut = false,
    this.slotsRaw,
  });

  /// The whole request, as it left.
  final Map<String, Object> sent;

  /// «Lunghezza»: was the cap honoured.
  final Verdict length;

  /// «Ragionamento»: did the switch do what it said.
  final Verdict reasoning;

  /// Qwen's rows, one per parameter sent, when `/slots` can be read and its
  /// shape is verified; null otherwise (and [paramsVerdict] says why).
  final List<FieldVerdict>? params;

  /// The line for the parameters: the result of the rows, or why there are
  /// none — always said, never silent.
  final Verdict paramsVerdict;

  /// Ollama: the context it runs the model with, against the agent's input
  /// budget. Null on every other engine.
  final String? context;

  /// What the engine refused in this request, as a probe sees it. The probe
  /// gives up nothing and remembers nothing: these only say what the transport
  /// would do with the same answer.
  final List<ParamRejection> refusals;

  /// The HTTP status of the chat completion; null when the engine did not
  /// answer at all.
  final int? status;

  /// How long the request took, without the wait for the GPU.
  final Duration elapsed;

  /// How long it waited for its turn.
  final Duration waited;

  /// `usage.completion_tokens`, when the server said.
  final int? completionTokens;

  /// `finish_reason`, when the server said.
  final String? finishReason;

  /// Reasoning text arrived (`reasoning_content`, `reasoning` or a `<think>`
  /// block).
  final bool reasoned;

  /// Answer text arrived.
  final bool answered;

  /// The body of an error answer, shortened, or why the engine did not answer.
  final String? error;

  /// The person pressed «Annulla».
  final bool cancelled;

  /// The engine did not answer in time.
  final bool timedOut;

  /// The `/slots` reply as it came. Qwen only. The comparison reads the shape
  /// recorded on 2026-10-22; this is kept to record the fixture again (the live
  /// check writes it) if a llama-server newer than b11081 changes that shape.
  final Object? slotsRaw;
}

// ---------------------------------------------------------------------------
// The probe.
// ---------------------------------------------------------------------------

/// Runs the probe. Built with the [ProbeHttp] it asks through; [slotsVerified]
/// says whether the ✓/✗ rows of `/slots` may be shown. It defaults to
/// [kSlotsReadBackVerified], true since 2026-10-22 when the shape was recorded
/// from a real reply, and the app leaves it so; a test passes false to cover
/// the branch where the rows stay hidden («non verificabile»).
class ParamProbe {
  ParamProbe({
    required ProbeHttp http,
    bool slotsVerified = kSlotsReadBackVerified,
    DateTime Function()? now,
  }) : _http = http,
       _slotsVerified = slotsVerified,
       _now = now ?? DateTime.now;

  final ProbeHttp _http;
  final bool _slotsVerified;
  final DateTime Function() _now;

  /// Asks the engine at [url] for [model] with the parameters [p] mapped for
  /// [d], taking the GPU through [gate] for the duration. [engine] picks the
  /// tuning to read (default: the engine of the dialect; a «Personalizzato»
  /// server passes `custom`). [onPhase] hears when the wait starts and when
  /// the request does.
  Future<ProbeReport> run(
    ModelParams p,
    Dialect d, {
    required String url,
    required String model,
    required ProbeGate gate,
    ProbeCancel? signal,
    LocalAiBackend? engine,
    void Function(ProbePhase phase)? onPhase,
  }) async {
    final base = probeBaseUrl(url);
    final tuned = engine ?? engineOfDialect(d);
    final mapped = mapRequest(p, d, engine: tuned);
    final sent = _bodyFor(p, d, mapped, model);
    final clock = Stopwatch()..start();

    // The GPU: wait for the turn the queue gives, then hold it.
    if (gate.busy) onPhase?.call(ProbePhase.waiting);
    try {
      await gate.whenIdle(cancel: signal);
    } on ProbeCancelled {
      return _stopped(sent, waited: clock.elapsed);
    }
    if (signal?.isCancelled ?? false) {
      return _stopped(sent, waited: clock.elapsed);
    }
    final waited = clock.elapsed;
    gate.enter();
    try {
      onPhase?.call(ProbePhase.running);
      return await _ask(
        p,
        d,
        tuned,
        mapped,
        sent,
        base: base,
        model: model,
        signal: signal,
        waited: waited,
      );
    } finally {
      gate.leave();
    }
  }

  /// The call's own body for this engine, with the probe's two changes.
  static Map<String, Object> _bodyFor(
    ModelParams p,
    Dialect d,
    MappedRequest mapped,
    String model,
  ) {
    final body = <String, Object>{
      'model': model,
      'messages': [
        {'role': 'user', 'content': kProbePrompt},
      ],
      'stream': false,
      ...mapped.body,
    };
    // A cap the engine can honour, whatever the call's own length is (I2:
    // never absent here, never zero).
    body['max_tokens'] = kProbeMaxTokens;
    // llama.cpp closes the reasoning at its own budget: a small one shows
    // whether it works within the 16 tokens.
    if (d == Dialect.llamacpp && p.thinking != ThinkingMode.off) {
      body['reasoning_budget_tokens'] = kProbeReasoningBudget;
    }
    return body;
  }

  ProbeReport _stopped(Map<String, Object> sent, {required Duration waited}) =>
      ProbeReport(
        sent: sent,
        waited: waited,
        cancelled: true,
        length: const Verdict(VerdictKind.unknown, 'annullata'),
        reasoning: const Verdict(VerdictKind.unknown, 'annullata'),
        paramsVerdict: const Verdict(VerdictKind.unknown, 'annullata'),
      );

  Future<ProbeReport> _ask(
    ModelParams p,
    Dialect d,
    LocalAiBackend tuned,
    MappedRequest mapped,
    Map<String, Object> sent, {
    required String base,
    required String model,
    required ProbeCancel? signal,
    required Duration waited,
  }) async {
    final asked = Stopwatch()..start();
    final ProbeHttpResponse response;
    try {
      response = await _http.postJson(
        '$base/v1/chat/completions',
        sent,
        timeout: d == Dialect.ds4 ? kProbeTimeoutDs4 : kProbeTimeout,
        cancel: signal,
      );
    } on ProbeCancelled {
      return _stopped(sent, waited: waited);
    } on ProbeHttpException catch (e) {
      return _unanswered(
        sent,
        error: e.message,
        timedOut: e.timedOut,
        waited: waited,
        elapsed: asked.elapsed,
      );
    }
    final elapsed = asked.elapsed;

    if (response.status != 200) {
      return _refused(
        p,
        mapped,
        sent,
        response,
        base: base,
        model: model,
        waited: waited,
        elapsed: elapsed,
      );
    }

    final reading = _Reading.of(response.data);
    final canThink = d == Dialect.ollama
        ? await _ollamaCanThink(base, model)
        : null;

    final reasoning = _reasoningVerdict(
      p: p,
      d: d,
      reading: reading,
      budgetAsked: sent.containsKey('reasoning_budget_tokens'),
      canThink: canThink,
    );

    List<FieldVerdict>? rows;
    Verdict paramsVerdict;
    Object? slotsRaw;
    switch (d) {
      case Dialect.llamacpp:
        slotsRaw = await _http.getJson('$base/slots');
        if (!_slotsVerified) {
          paramsVerdict = const Verdict(
            VerdictKind.unknown,
            'non verificabile (lettura di /slots non ancora provata)',
          );
        } else {
          rows = _compareSlots(slotsRaw, sent);
          paramsVerdict = rows == null
              ? const Verdict(
                  VerdictKind.unknown,
                  'non verificabile: /slots non ha risposto come previsto',
                )
              : _summary(rows);
        }
      case Dialect.ds4:
        paramsVerdict = Verdict(
          VerdictKind.unknown,
          'non verificabile — DS4 non riporta i parametri: vale la tabella.'
          '${p.thinking == ThinkingMode.off ? '' : ' Col ragionamento acceso temperatura e top-p sono senza effetto.'}',
        );
      case Dialect.ollama:
        paramsVerdict = const Verdict(
          VerdictKind.unknown,
          'non verificabile: Ollama non riporta i parametri della richiesta',
        );
      case Dialect.openai:
        paramsVerdict = const Verdict(
          VerdictKind.unknown,
          'non verificabile: il server non riporta i parametri',
        );
      case Dialect.anthropic:
        paramsVerdict = const Verdict(
          VerdictKind.unknown,
          'non verificabile: un motore cloud non riporta i parametri',
        );
    }

    return ProbeReport(
      sent: sent,
      status: response.status,
      elapsed: elapsed,
      waited: waited,
      completionTokens: reading.tokens,
      finishReason: reading.finish,
      reasoned: reading.reasoned,
      answered: reading.answered,
      length: _lengthVerdict(reading),
      reasoning: reasoning,
      params: rows,
      paramsVerdict: paramsVerdict,
      context: d == Dialect.ollama
          ? await _ollamaContext(base, model, p.tuningFor(tuned).contextChars)
          : null,
      slotsRaw: slotsRaw,
    );
  }

  ProbeReport _unanswered(
    Map<String, Object> sent, {
    required String error,
    required bool timedOut,
    required Duration waited,
    required Duration elapsed,
  }) => ProbeReport(
    sent: sent,
    error: error,
    timedOut: timedOut,
    waited: waited,
    elapsed: elapsed,
    length: const Verdict(
      VerdictKind.unknown,
      'non verificabile: il motore non ha risposto',
    ),
    reasoning: const Verdict(
      VerdictKind.unknown,
      'non verificabile: il motore non ha risposto',
    ),
    paramsVerdict: const Verdict(
      VerdictKind.unknown,
      'non verificabile: il motore non ha risposto',
    ),
  );

  /// A 4xx or 5xx: the body is what the screen shows, and a 400 is read the
  /// way the transport reads it, to say which group it would blame.
  ProbeReport _refused(
    ModelParams p,
    MappedRequest mapped,
    Map<String, Object> sent,
    ProbeHttpResponse response, {
    required String base,
    required String model,
    required Duration waited,
    required Duration elapsed,
  }) {
    final text = _bodyText(response.data);
    final verdict = Verdict(
      VerdictKind.unknown,
      'non verificabile: il motore ha risposto HTTP ${response.status}',
    );
    final rejection = classifyRejection(
      status: response.status,
      body: text.length > kRejectionBodyChars
          ? text.substring(0, kRejectionBodyChars)
          : text,
      sent: mapped.groups,
    );
    final refusal = switch (rejection) {
      NamedParams(:final groups, :final keys) => ParamRejection(
        at: _now(),
        url: base,
        model: model,
        groups: groups,
        keys: keys,
        remembered: true,
      ),
      Anonymous() when mapped.groups.isNotEmpty => ParamRejection(
        at: _now(),
        url: base,
        model: model,
        groups: mapped.groups.keys.toSet(),
        keys: {for (final k in mapped.groups.values) ...k},
        remembered: false,
      ),
      _ => null,
    };
    return ProbeReport(
      sent: sent,
      status: response.status,
      error: _short(text),
      waited: waited,
      elapsed: elapsed,
      length: verdict,
      reasoning: verdict,
      paramsVerdict: verdict,
      refusals: [?refusal],
    );
  }

  // ── what Ollama says ────────────────────────────────────────────────────

  /// The line about the context: in use, against what the agent sends.
  Future<String> _ollamaContext(String base, String model, int chars) async {
    final ps = await _http.getJson('$base/api/ps');
    final models = ps is Map ? ps['models'] : null;
    if (models is! List) {
      return 'Non riesco a leggere /api/ps: il contesto in uso non si conosce.';
    }
    // Ollama lists the tagged name: «qwen3» is the entry «qwen3:latest».
    bool isModel(Object? name) =>
        name is String && LocalAiPresets.sameOllamaModel(name, model);
    Map<Object?, Object?>? entry;
    for (final m in models) {
      if (m is Map && (isModel(m['name']) || isModel(m['model']))) entry = m;
    }
    if (entry == null) {
      return 'Il modello non risulta caricato in Ollama: il contesto in uso si '
          'legge quando risponde.';
    }
    final raw = entry['context_length'];
    final tokens = raw is num && raw.isFinite && raw > 0 ? raw.toInt() : null;
    if (tokens == null) {
      return 'Ollama non riporta il contesto in uso (/api/ps non lo dice).';
    }
    final budget = chars ~/ _charsPerToken;
    final head = 'Contesto in uso: ${_int(tokens)} token.';
    return budget > tokens
        ? '$head Il budget di input dell\'agente è ${_int(chars)} caratteri '
              '(≈ ${_int(budget)} token): oltre il contesto Ollama scorre e '
              'perde l\'inizio.'
        : '$head Il budget di input dell\'agente (${_int(chars)} caratteri, '
              '≈ ${_int(budget)} token) ci sta.';
  }

  /// Whether the model has the «thinking» capability (`/api/show`); null when
  /// Ollama does not say.
  Future<bool?> _ollamaCanThink(String base, String model) async {
    try {
      final r = await _http.postJson('$base/api/show', {
        'model': model,
      }, timeout: const Duration(seconds: 10));
      final data = r.data;
      if (r.status != 200 || data is! Map) return null;
      final caps = data['capabilities'];
      return caps is List ? caps.contains('thinking') : null;
    } on ProbeHttpException {
      return null;
    } on ProbeCancelled {
      return null;
    }
  }
}

// ---------------------------------------------------------------------------
// Reading an answer.
// ---------------------------------------------------------------------------

/// What a chat completion carried that the probe cares about.
class _Reading {
  const _Reading({
    required this.tokens,
    required this.finish,
    required this.reasoned,
    required this.answered,
  });

  final int? tokens;
  final String? finish;
  final bool reasoned;
  final bool answered;

  static _Reading of(Object? data) {
    final map = data is Map ? data : const {};
    final choices = map['choices'];
    final choice = choices is List && choices.isNotEmpty && choices.first is Map
        ? choices.first as Map
        : const {};
    final message = choice['message'] is Map
        ? choice['message'] as Map
        : const {};
    var content = message['content'] is String
        ? message['content'] as String
        : '';
    var thought = [
      message['reasoning_content'],
      message['reasoning'],
    ].whereType<String>().join();
    // A model that writes its thought inline.
    final think = RegExp(
      r'<think>(.*?)(?:</think>|$)',
      dotAll: true,
    ).firstMatch(content);
    if (think != null) {
      thought += think.group(1) ?? '';
      content = content.replaceRange(think.start, think.end, '');
    }
    final usage = map['usage'];
    final raw = usage is Map ? usage['completion_tokens'] : null;
    final finish = choice['finish_reason'];
    return _Reading(
      tokens: raw is num && raw.isFinite ? raw.toInt() : null,
      finish: finish is String ? finish : null,
      reasoned: thought.trim().isNotEmpty,
      answered: content.trim().isNotEmpty,
    );
  }
}

/// «Lunghezza»: 16 on a prompt that needs more, so an honoured cap ends with
/// `length`.
Verdict _lengthVerdict(_Reading r) {
  final tokens = r.tokens;
  if (tokens != null && tokens > kProbeMaxTokens) {
    return Verdict(VerdictKind.mismatch, 'ignorata — $tokens token');
  }
  if (r.finish == 'length') {
    return Verdict(
      VerdictKind.ok,
      tokens == null
          ? 'rispettata — fermata per limite (il server non dice quanti token)'
          : 'rispettata — $tokens token, fermata per limite',
    );
  }
  if (tokens == null) {
    return const Verdict(VerdictKind.unknown, 'non riportata dal server');
  }
  return Verdict(
    VerdictKind.unknown,
    'non verificabile: la risposta è finita da sé con $tokens token, prima del '
    'limite',
  );
}

/// «Ragionamento»: whether the switch did what it said.
Verdict _reasoningVerdict({
  required ModelParams p,
  required Dialect d,
  required _Reading reading,
  required bool budgetAsked,
  required bool? canThink,
}) {
  if (p.thinking == ThinkingMode.off) {
    return reading.reasoned
        ? const Verdict(
            VerdictKind.mismatch,
            'chiesto spento, ma ha ragionato: questo motore ignora '
            'l\'interruttore',
          )
        : const Verdict(VerdictKind.ok, 'spento come chiesto');
  }
  if (canThink == false) {
    return const Verdict(
      VerdictKind.unknown,
      'questo modello non ha la capacità «thinking»: il ragionamento non '
      'dipende dall\'interruttore',
    );
  }
  if (budgetAsked) {
    if (reading.reasoned && reading.answered) {
      return const Verdict(
        VerdictKind.ok,
        'chiuso dopo $kProbeReasoningBudget token, come chiesto',
      );
    }
    if (reading.reasoned) {
      return const Verdict(
        VerdictKind.mismatch,
        'il ragionamento non si è chiuso a $kProbeReasoningBudget token: '
        'nessuna risposta in $kProbeMaxTokens',
      );
    }
    return const Verdict(
      VerdictKind.unknown,
      'ha risposto senza ragionare: il tetto di $kProbeReasoningBudget token '
      'non si è visto',
    );
  }
  if (reading.reasoned && reading.answered) {
    return const Verdict(VerdictKind.ok, 'acceso: ha ragionato e poi risposto');
  }
  if (reading.reasoned) {
    return const Verdict(
      VerdictKind.unknown,
      'acceso: $kProbeMaxTokens token di pensiero e nessuna risposta, normale '
      'con $kProbeMaxTokens token',
    );
  }
  return Verdict(
    VerdictKind.unknown,
    p.thinking == ThinkingMode.on
        ? 'acceso, ma non ha ragionato: il motore o il modello non lo fa da sé'
        : 'predefinito del motore: non ha ragionato',
  );
}

// ---------------------------------------------------------------------------
// The slots.
// ---------------------------------------------------------------------------

/// The keys of the request that llama-server holds, under the same name, in
/// the parameters of a slot; `max_tokens` is its `n_predict`.
const List<String> _slotKeys = [
  'temperature',
  'top_k',
  'top_p',
  'min_p',
  'typical_p',
  'repeat_penalty',
  'repeat_last_n',
  'presence_penalty',
  'frequency_penalty',
  'dry_multiplier',
  'dry_base',
  'dry_allowed_length',
  'dry_penalty_last_n',
  'xtc_probability',
  'xtc_threshold',
  'top_n_sigma',
  'dynatemp_range',
  'dynatemp_exponent',
  'mirostat',
  'mirostat_tau',
  'mirostat_eta',
  'seed',
];

/// Compares what was sent with the parameters of the slot that answered — the
/// one with the highest `id_task` — field by field. Null when the shape is
/// not one that can be read: not a list of slots, or none with `params`.
List<FieldVerdict>? _compareSlots(Object? raw, Map<String, Object> sent) {
  if (raw is! List) return null;
  Map<Object?, Object?>? latest;
  var latestTask = -2;
  for (final slot in raw) {
    if (slot is! Map || slot['params'] is! Map) continue;
    final task = slot['id_task'];
    final id = task is num ? task.toInt() : -1;
    if (latest == null || id > latestTask) {
      latest = slot;
      latestTask = id;
    }
  }
  if (latest == null) return null;
  final held = latest['params'] as Map;

  FieldVerdict? row(String key, String slotKey) {
    final value = sent[key];
    if (value is! num) return null;
    final server = held[slotKey];
    final num? seen = server is num ? server : null;
    return FieldVerdict(
      key: slotKey == key ? key : slotKey,
      sent: value,
      server: seen,
      kind: seen == null
          ? VerdictKind.unknown
          : _same(value, seen)
          ? VerdictKind.ok
          : VerdictKind.mismatch,
    );
  }

  return [
    for (final key in _slotKeys) ?row(key, key),
    ?row('max_tokens', 'n_predict'),
  ];
}

/// The same number once it has been through a float32 on the server.
bool _same(num a, num b) => (a - b).abs() <= 1e-5 * (a.abs() > 1 ? a.abs() : 1);

Verdict _summary(List<FieldVerdict> rows) {
  final wrong = rows.where((r) => r.kind == VerdictKind.mismatch).length;
  if (wrong > 0) {
    return Verdict(
      VerdictKind.mismatch,
      wrong == 1
          ? '1 parametro diverso da quello inviato'
          : '$wrong parametri diversi da quelli inviati',
    );
  }
  if (rows.any((r) => r.kind == VerdictKind.ok)) {
    return const Verdict(
      VerdictKind.ok,
      'i parametri letti da /slots sono quelli inviati',
    );
  }
  return const Verdict(
    VerdictKind.unknown,
    'non verificabile: il server non riporta i parametri inviati',
  );
}

// ---------------------------------------------------------------------------
// Small words and numbers.
// ---------------------------------------------------------------------------

/// The address the transport would use: with a scheme, without a trailing
/// slash, without a `/v1` or `/api` the person may have typed after it.
String probeBaseUrl(String value) {
  var url = value.trim();
  if (url.isEmpty) return url;
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = 'http://$url';
  }
  url = url.replaceAll(RegExp(r'/+$'), '');
  url = url.replaceAll(RegExp(r'/v1$'), '');
  return url.replaceAll(RegExp(r'/api/?$'), '');
}

String _bodyText(Object? data) => data is String ? data : jsonEncode(data);

/// The body of an error, on one line and at most 200 characters.
String _short(String text) {
  final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return clean.length <= 200 ? clean : '${clean.substring(0, 200)}…';
}

/// A whole number with a no-break space between thousands.
String _int(int n) {
  final digits = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(' ');
    out.write(digits[i]);
  }
  return out.toString();
}

/// «0,7», «20»: the comma, and no useless zero.
String _fmt(num v) {
  if (v is int || v == v.truncateToDouble()) return v.toInt().toString();
  var s = v.toStringAsFixed(4);
  s = s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  return s.replaceAll('.', ',');
}
