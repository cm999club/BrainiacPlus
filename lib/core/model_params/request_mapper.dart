/// From [ModelParams] to the body one engine gets (spec
/// 2026-10-20-model-params, «Mappatura per backend»).
///
/// Pure Dart, and the boundary between what the user chose and what reaches
/// a server: the transport builds the body of each attempt here, with the
/// engine and dialect of THAT attempt (I8) — a failover turns a Qwen call
/// into an Ollama one, and the chat with an image always goes to Ollama.
/// Everything is read from the capability table (`backend_caps.dart`), so
/// what the screen says and what the wire carries cannot disagree.
///
/// Invariants, each a test:
///
/// - **I1** no JSON `null` leaves: a null is a key left out;
/// - **I2** `max_tokens` is never `<= 0`; «Nessun limite» is the key absent;
/// - **I3** `reasoning_effort` is `none`, `low`, `medium` or `high`, and DS4
///   only ever gets `none`;
/// - **I4** a strict OpenAI server gets the core, the thinking switch the
///   user asked for, and «JSON extra»;
/// - **I5** «JSON extra» can not set the keys the app decides;
/// - **I6** off says `reasoning_effort: none` on every OpenAI dialect, plus
///   the engine's own switch; Anthropic, whose reasoning cannot be switched
///   off, gets `output_config.effort: low`;
/// - **I7** every value is inside its interval before it leaves;
/// - **I8** the mapping is per attempt, with the engine of that attempt;
/// - **I9** keys leave in a fixed order: core, sampling, thinking,
///   extensions, extra.
library;

import 'backend_caps.dart';
import 'model_params.dart';
import 'model_profile.dart';
import '../services/local_ai_presets.dart';

/// The groups of request parameters a backend can refuse, in the order a
/// mute 400 makes the transport give them up: what weighs least first,
/// because blaming `tools` turns native tool calling off.
enum ParamGroup {
  /// Free-form JSON the user added to the request.
  extra,

  /// The thinking switches (`chat_template_kwargs`, `reasoning_effort`,
  /// `think`, the reasoning budget).
  thinking,

  /// Backend extensions outside the OpenAI schema.
  extensions,

  /// Native tool calling (`tools`, `tool_choice`). Added by the transport,
  /// never by the mapper.
  tools,
}

/// A field of the screen, said in a list of the preview: «top_k — Ollama
/// `/v1` lo ignora».
class ParamNote {
  const ParamNote({
    required this.field,
    required this.label,
    required this.keys,
    required this.note,
  });

  /// The row's id (`topK`).
  final String field;

  /// The label (`Top-k`).
  final String label;

  /// The keys it would be on the wire (`top_k`).
  final List<String> keys;

  /// Why: the table's Italian note for this dialect.
  final String note;

  @override
  String toString() => '$label — $note';
}

/// The body of one attempt, and what the user asked that it does not carry.
class MappedRequest {
  MappedRequest._(
    this._params,
    this.dialect,
    this._engine,
    this._streaming,
    this._refused,
    Map<String, Object> body,
    Map<ParamGroup, Set<String>> groups,
    List<ParamNote> dropped,
    List<ParamNote> inert,
  ) : body = Map.unmodifiable(body),
      groups = Map.unmodifiable({
        for (final e in groups.entries)
          e.key: Set<String>.unmodifiable(e.value),
      }),
      dropped = List.unmodifiable(dropped),
      inert = List.unmodifiable(inert);

  final ModelParams _params;
  final LocalAiBackend _engine;
  final bool _streaming;
  final Set<ParamGroup> _refused;

  /// The dialect this body is for.
  final Dialect dialect;

  /// Merged into the chat-completions body (`model`, `messages`, `stream`,
  /// `stream_options`, `tools`, `tool_choice` are the transport's). Keys in
  /// the order of I9.
  final Map<String, Object> body;

  /// Which keys belong to which group, for a 400 that names one. Only the
  /// groups that have keys; the core belongs to none, and `tools` is added
  /// by the transport.
  final Map<ParamGroup, Set<String>> groups;

  /// «Non inviato»: set by the user and left out, with the table's reason.
  final List<ParamNote> dropped;

  /// «Senza effetto»: sent, but the engine overrides it (DS4 and the
  /// sampling while it reasons).
  final List<ParamNote> inert;

  /// The app's own timer: counts from the moment the request leaves.
  Duration? get appTimeLimit {
    final limit = _params.timeLimit;
    return limit == null
        ? null
        : Duration(
            milliseconds: limit.inMilliseconds < 1 ? 1 : limit.inMilliseconds,
          );
  }

  /// The same request without the keys of [refused] groups, as if the user
  /// had not set them: an overridden key comes back with the value it would
  /// have had. The core is never given up.
  MappedRequest without(Set<ParamGroup> refused) {
    if (refused.isEmpty) return this;
    return _build(_params, dialect, _engine, _streaming, {
      ..._refused,
      ...refused,
    });
  }

  static MappedRequest _build(
    ModelParams p,
    Dialect dialect,
    LocalAiBackend engine,
    bool streaming,
    Set<ParamGroup> refused,
  ) {
    final tuning = p.tuningFor(engine);
    final body = <String, Object>{};
    // The group each key was last written by: JSON extra wins over a key
    // another row wrote, and the key then belongs to extra.
    final groupOf = <String, ParamGroup?>{};
    final dropped = <ParamNote>[];
    final inert = <ParamNote>[];

    void put(Entries entries, ParamGroup? group) {
      for (final e in entries.entries) {
        final v = e.value;
        if (v == null) continue; // I1
        body[e.key] = v;
        groupOf[e.key] = group;
      }
    }

    for (final row in kCapRows) {
      if (row.streamOnly && !streaming) continue;
      final cell = row.cells[dialect];
      if (cell == null) continue;
      final group = _groupOf(row.group);
      if (group != null && refused.contains(group)) continue;
      final value = row.value(p, tuning);
      if (value == null) continue;
      ParamNote note(String why) => ParamNote(
        field: row.field,
        label: row.label,
        keys: row.keysFor(dialect),
        note: why,
      );
      switch (cell) {
        case Send():
          put(cell.build(value), group);
        case WhenThinkingOff():
          final entries = cell.build(value);
          put(entries, group);
          if (entries.isNotEmpty && p.thinking != ThinkingMode.off) {
            inert.add(note(cell.note));
          }
        case Drop():
          dropped.add(note(cell.note));
        case AppSide():
          break;
      }
    }

    final groups = <ParamGroup, Set<String>>{};
    for (final e in groupOf.entries) {
      final g = e.value;
      if (g != null) (groups[g] ??= <String>{}).add(e.key);
    }
    return MappedRequest._(
      p,
      dialect,
      engine,
      streaming,
      refused,
      body,
      groups,
      dropped,
      inert,
    );
  }

  static ParamGroup? _groupOf(RowGroup g) => switch (g) {
    RowGroup.core => null,
    RowGroup.thinking => ParamGroup.thinking,
    RowGroup.extensions => ParamGroup.extensions,
    RowGroup.extra => ParamGroup.extra,
  };
}

/// Maps [p] for a server that speaks [dialect], with the tuning of
/// [engine] (default: the engine of the dialect). [streaming] adds what only
/// a streamed request carries (llama-server's live counters).
MappedRequest mapRequest(
  ModelParams p,
  Dialect dialect, {
  LocalAiBackend? engine,
  bool streaming = false,
}) => MappedRequest._build(
  p,
  dialect,
  engine ?? engineOfDialect(dialect),
  streaming,
  const {},
);

/// Maps [p] for a request to [engine]: its dialect (a «Personalizzato»
/// server speaks what `p.customDialect` says) and its tuning. What the
/// transport calls, once per attempt.
MappedRequest mapRequestForEngine(
  ModelParams p,
  LocalAiBackend engine, {
  bool streaming = false,
}) => mapRequest(
  p,
  dialectFor(engine, p.customDialect),
  engine: engine,
  streaming: streaming,
);
