/// What each engine does with each parameter: one row per field, one cell
/// per dialect (spec 2026-10-20-model-params, «La tabella delle
/// capacità»).
///
/// This is the single table both the screen and the wire read. The dots
/// next to a field (Q · O · D · P), the note under it, the «Non inviato» and
/// «Senza effetto» lists of the preview and the body a request actually
/// carries all come from these rows, so they cannot disagree. A new engine
/// field is a row; a new engine is a dialect and a cell in every row.
///
/// Facts come from `2026-10-20-model-params-backends.md`: llama.cpp b11081
/// (commit `161755f29`), Ollama 0.40.3 on its OpenAI route `/v1`, the DS4
/// binary of 13 July (commit `03967ef`) and a strict OpenAI server.
library;

import 'dart:math' as math;

import '../services/cloud/cloud_provider.dart' show kCloudMaxOutputTokens;
import '../services/local_ai_presets.dart';
import 'model_params.dart';
import 'model_profile.dart';

/// What a server speaks: the engine itself, except for «Personalizzato»,
/// which follows [CustomDialect] (D13).
enum Dialect {
  /// llama.cpp `llama-server` b11081 (Qwen): the column Q.
  llamacpp,

  /// Ollama 0.40.3 on `/v1`: the column O.
  ollama,

  /// The DS4 binary of 13 July: the column D.
  ds4,

  /// A strict OpenAI server: the column P. Takes the standard core only.
  openai,

  /// Anthropic's Messages API, behind the cloud bridge: the column A. The
  /// cells write native Messages keys, which the bridge lets pass; the
  /// sampling parameters are a 400 on the Claude 5.5 models.
  anthropic,
}

/// The dialect a request to [engine] speaks. «Personalizzato» follows what
/// its user said it speaks; the three presets speak their own.
Dialect dialectFor(LocalAiBackend engine, CustomDialect custom) =>
    switch (engine) {
      LocalAiBackend.llamacpp => Dialect.llamacpp,
      LocalAiBackend.ollama => Dialect.ollama,
      LocalAiBackend.ds4 => Dialect.ds4,
      LocalAiBackend.custom => switch (custom) {
        CustomDialect.openai => Dialect.openai,
        CustomDialect.llamacpp => Dialect.llamacpp,
        CustomDialect.ollama => Dialect.ollama,
      },
    };

/// The engine whose tuning a [dialect] reads when nobody says otherwise:
/// its own, and «Personalizzato» for the strict OpenAI one.
LocalAiBackend engineOfDialect(Dialect dialect) => switch (dialect) {
  Dialect.llamacpp => LocalAiBackend.llamacpp,
  Dialect.ollama => LocalAiBackend.ollama,
  Dialect.ds4 => LocalAiBackend.ds4,
  Dialect.openai => LocalAiBackend.custom,
  // Only because the mapper wants an engine: every row tuned per engine is
  // a Drop in the Anthropic column, so no local tuning reaches the cloud.
  Dialect.anthropic => LocalAiBackend.custom,
};

/// Where a row's keys sit in a request: the core is never given up; the
/// others are the groups a refusal can name (`ParamGroup`). The order is the
/// order keys leave in (I9).
enum RowGroup {
  /// `max_tokens`, the sampling the OpenAI schema has, `stop`.
  core,

  /// The thinking switches and the reasoning budget.
  thinking,

  /// Everything an engine added to the OpenAI schema.
  extensions,

  /// «JSON extra».
  extra,
}

/// The keys «JSON extra» can not set: the app decides them.
const Set<String> kReservedExtraKeys = {
  'model',
  'messages',
  'stream',
  'stream_options',
  'tools',
  'tool_choice',
  'max_tokens',
};

/// The wire entries a value becomes. A null entry is not sent (I1).
typedef Entries = Map<String, Object?>;

/// Turns the row's value (never null) into wire entries, clamped to the
/// interval the engine takes (I7).
typedef EntryBuilder = Entries Function(Object value);

/// What one dialect does with one field.
sealed class Cell {
  const Cell();
}

/// Sent, and respected. The dot is full. A [note] says what the engine does
/// with it that the user should know («Predefinito qui vuol dire 1,0»).
final class Send extends Cell {
  const Send(this.build, {this.note});

  final EntryBuilder build;
  final String? note;
}

/// Sent, but the engine overrides it while it reasons: respected only with
/// thinking off. The dot is half; with thinking on the field appears under
/// «Senza effetto».
final class WhenThinkingOff extends Cell {
  const WhenThinkingOff(this.build, this.note);

  final EntryBuilder build;
  final String note;
}

/// Not sent: the engine does not take it. The dot is a ring; the field
/// appears under «Non inviato» when it has a value.
final class Drop extends Cell {
  const Drop(this.note);

  final String note;
}

/// Not a key at all: the app does it (a timer, a guard, a budget on its own
/// input). The dot is full.
final class AppSide extends Cell {
  const AppSide(this.note);

  final String note;
}

/// A field of the screen and what each dialect does with it.
class CapRow {
  const CapRow({
    required this.field,
    required this.label,
    required this.keys,
    required this.value,
    required this.cells,
    this.group = RowGroup.core,
    this.streamOnly = false,
    this.internal = false,
    this.dialectKeys = const {},
  });

  /// The id the screen asks for: the Dart name of the field.
  final String field;

  /// The label the screen and the lists show.
  final String label;

  /// The keys of the request this field is, for the lists («top_k»). Empty
  /// where the app does it, or where the keys are the user's own.
  final List<String> keys;

  /// A dialect that writes other keys for the same field: Anthropic's
  /// reasoning is `output_config`, not `reasoning_effort`.
  final Map<Dialect, List<String>> dialectKeys;

  /// The keys of this field in a request to [dialect].
  List<String> keysFor(Dialect dialect) => dialectKeys[dialect] ?? keys;

  final RowGroup group;

  /// What the user set for this field, or null when it is left to the
  /// server: a null sends nothing and lists nothing.
  final Object? Function(ModelParams p, EngineTuning t) value;

  /// One cell per dialect (an [internal] row names only the dialects that
  /// have it).
  final Map<Dialect, Cell> cells;

  /// Added to a streamed request only.
  final bool streamOnly;

  /// Not a field of the screen: the app's own key, never listed.
  final bool internal;
}

/// The row of [field], or null.
CapRow? capRowFor(String field) => _byField[field];

final Map<String, CapRow> _byField = {for (final r in kCapRows) r.field: r};

// ---------------------------------------------------------------------------
// Entry builders: the clamp of I7 lives here, once.
// ---------------------------------------------------------------------------

EntryBuilder _dbl(String key, NumRange range) => (v) {
  final n = v as num;
  return n.isFinite ? {key: range.clampDouble(n)} : const {};
};

EntryBuilder _int(String key, NumRange range) => (v) {
  final n = v as num;
  return n.isFinite ? {key: range.clampInt(n)} : const {};
};

EntryBuilder _string(String key) =>
    (v) => {key: v as String};

/// Never zero nor negative (I2): «no limit» is the key left out, not a number.
Entries _maxTokens(Object v) => {
  'max_tokens': math.min(math.max(v as int, 1), 2147483647),
};

Entries _stop(Object v) {
  final words = [
    for (final w in v as List<String>)
      if (w.isNotEmpty)
        w.length > ParamLimits.stopMaxChars
            ? w.substring(0, ParamLimits.stopMaxChars)
            : w,
  ].take(ParamLimits.stopMaxCount).toList();
  return words.isEmpty ? const {} : {'stop': words};
}

/// An array of names: llama-server reads a single string as sampler
/// letters, one by one, so `top_k;top_p` would become a garbage chain.
Entries _samplers(Object v) {
  final entries = [
    for (final s in (v as String).split(';'))
      if (s.trim().isNotEmpty) s.trim(),
  ].take(ParamLimits.samplersMaxEntries).toList();
  return entries.isEmpty ? const {} : {'samplers': entries};
}

/// Ollama reads a string `keep_alive` as a Go duration, which needs a unit:
/// a bare `"-1"` is a 400. «Sempre» goes as the number -1 (any negative
/// number keeps the model loaded); the others decode as they are. Besides
/// the screen's choices, only a reader turn's [ParamLimits.readerKeepAlive].
Entries _keepAlive(Object v) {
  if (!ParamLimits.keepAliveChoices.contains(v) &&
      v != ParamLimits.readerKeepAlive) {
    return const {};
  }
  return {'keep_alive': v == '-1' ? -1 : v};
}

/// llama-server reads 0 as «off»: at least one millisecond.
Entries _maxPredictMs(Object v) => {
  't_max_predict_ms': math.max(1, (v as Duration).inMilliseconds),
};

Entries _extra(Object v) => {
  for (final e in (v as Map<String, Object?>).entries)
    if (!kReservedExtraKeys.contains(e.key) && e.value != null) e.key: e.value,
};

/// Within what one Claude answer can be: 1..128 000.
Entries _maxTokensCloud(Object v) => {
  'max_tokens': math.min(math.max(v as int, 1), kCloudMaxOutputTokens),
};

/// Claude 5.5: thinking is adaptive and always on (Opus 5.5 and Fable reject
/// «disabled»), so «Spento» is the lowest effort and wins over the effort
/// row (which says nothing when the thinking is off). «Acceso» and
/// «Predefinito» send nothing: the bridge always asks for the summary of the
/// reasoning, which the chat shows as the local models'.
Entries _thinkingAnthropic(Object v) => switch (v as ThinkingMode) {
  ThinkingMode.off => const {
    'output_config': {'effort': 'low'},
  },
  _ => const {},
};

Entries _effortAnthropic(Object v) => {
  'output_config': {'effort': (v as ReasoningEffort).name},
};

Entries _reasoningEffort(Object v) => {
  'reasoning_effort': (v as ReasoningEffort).name,
};

Entries _liveTrue(String key) => {key: true};

// ---------------------------------------------------------------------------
// The thinking switch, per dialect (D2, «Cosa vuol dire ragionamento»).
// ---------------------------------------------------------------------------

/// llama.cpp: `enable_thinking` must be a JSON boolean (the string `"false"`
/// is a 400); off also says `reasoning_effort: none` (measured 2026-10-20).
Entries _thinkingQwen(Object v) => switch (v as ThinkingMode) {
  ThinkingMode.on => const {
    'chat_template_kwargs': {'enable_thinking': true},
  },
  ThinkingMode.off => const {
    'chat_template_kwargs': {'enable_thinking': false},
    'reasoning_effort': 'none',
  },
  ThinkingMode.engineDefault => const {},
};

/// Ollama `/v1` reads `reasoning_effort: none` and ignores the rest (its
/// native `think` is ignored there). On, it reasons by itself when the
/// model can.
Entries _thinkingOllama(Object v) => switch (v as ThinkingMode) {
  ThinkingMode.off => const {'reasoning_effort': 'none'},
  _ => const {},
};

/// DS4, binary 03967ef (13 July): off is `reasoning_effort: none` plus
/// `think: false`; `chat_template_kwargs` is skipped by the parser. On, it
/// reasons anyway.
Entries _thinkingDs4(Object v) => switch (v as ThinkingMode) {
  ThinkingMode.off => const {'reasoning_effort': 'none', 'think': false},
  _ => const {},
};

/// A strict OpenAI server: only `reasoning_effort: none` to turn it off.
/// «Acceso» sends nothing — a strict server would refuse
/// `chat_template_kwargs`.
Entries _thinkingStrict(Object v) => switch (v as ThinkingMode) {
  ThinkingMode.off => const {'reasoning_effort': 'none'},
  _ => const {},
};

// ---------------------------------------------------------------------------
// Notes: Italian, shown as they are.
// ---------------------------------------------------------------------------

const _ollamaModelfile =
    'Ollama «/v1» non lo riceve: si imposta nel Modelfile.';
const _ollamaUnknown = 'Ollama «/v1» non lo conosce.';
const _ds4Unknown = 'DS4 non lo conosce.';
const _strictRefuses =
    'Non inviato: un server OpenAI rigido risponde 400. Mettilo nel JSON '
    'extra se il tuo server lo regge.';
const _onlyLlamacpp = 'Solo llama.cpp lo capisce.';
const _cloudSampling = 'Claude 5.5 rifiuta i parametri di campionamento (400).';
const _cloudBudget =
    'budget_tokens è rifiutato dai Claude 5: usa l\'intensità.';
const _cloudLocalOnly = 'Solo per i motori locali.';
const _cloudNoExtra = 'Non disponibile sui motori cloud.';

/// The one row shape most llama.cpp-only samplers share.
CapRow _qwenSampler(
  String field,
  String label,
  String key,
  NumRange range,
  Object? Function(EngineTuning t) get, {
  bool integer = false,
  String ollama = _ollamaUnknown,
}) => CapRow(
  field: field,
  label: label,
  keys: [key],
  group: RowGroup.extensions,
  value: (p, t) => get(t),
  cells: {
    Dialect.llamacpp: Send(integer ? _int(key, range) : _dbl(key, range)),
    Dialect.ollama: Drop(ollama),
    Dialect.ds4: const Drop(_ds4Unknown),
    Dialect.openai: const Drop(_strictRefuses),
    Dialect.anthropic: const Drop(_cloudSampling),
  },
);

// ---------------------------------------------------------------------------
// The table. Row order is the order keys leave in (I9).
// ---------------------------------------------------------------------------

final List<CapRow> kCapRows = List.unmodifiable([
  // ----- core ---------------------------------------------------------------
  CapRow(
    field: 'answerTokens',
    label: 'Risposta',
    keys: const ['max_tokens'],
    value: (p, t) => p.maxTokens,
    cells: {
      Dialect.llamacpp: const Send(
        _maxTokens,
        note:
            'Senza limite la chiave non parte e il server si ferma al '
            'contesto dello slot.',
      ),
      Dialect.ollama: const Send(
        _maxTokens,
        note:
            'Senza limite la chiave non parte e Ollama non si ferma da '
            'solo: restano il tempo massimo, «Fermati se si ripete» e il '
            'tetto di riserva al contesto del modello.',
      ),
      // binario 03967ef (13 lug)
      Dialect.ds4: const Send(
        _maxTokens,
        note:
            'Senza limite la chiave non parte e DS4 si ferma al contesto. '
            'Mai -1 né 0: DS4 li legge come zero token.',
      ),
      Dialect.openai: const Send(
        _maxTokens,
        note:
            'Senza limite la chiave non parte. Alcuni server, se manca, si '
            'fermano a 16 o 256 token: se le risposte arrivano troncate, '
            'togli «Nessun limite».',
      ),
      Dialect.anthropic: const Send(
        _maxTokensCloud,
        note:
            'Claude ne vuole sempre uno: senza limite partono 64 000 token, '
            'e mai più di 128 000.',
      ),
    },
  ),
  CapRow(
    field: 'temperature',
    label: 'Temperatura',
    keys: const ['temperature'],
    value: (p, t) => p.temperature,
    cells: {
      Dialect.llamacpp: Send(_dbl('temperature', ParamLimits.temperature)),
      Dialect.ollama: Send(
        _dbl('temperature', ParamLimits.temperature),
        note:
            'Predefinito del server qui vuol dire 1,0: Ollama lo forza '
            'quando manca, e il Modelfile non conta.',
      ),
      // binario 03967ef (13 lug)
      Dialect.ds4: WhenThinkingOff(
        _dbl('temperature', ParamLimits.temperature),
        'Mentre ragiona DS4 usa sempre temperatura 1,0: la tua vale solo a '
        'ragionamento spento.',
      ),
      Dialect.openai: Send(_dbl('temperature', ParamLimits.temperature)),
      Dialect.anthropic: const Drop(_cloudSampling),
    },
  ),
  CapRow(
    field: 'topP',
    label: 'Top-p',
    keys: const ['top_p'],
    value: (p, t) => p.topP,
    cells: {
      Dialect.llamacpp: Send(_dbl('top_p', ParamLimits.topP)),
      Dialect.ollama: Send(
        _dbl('top_p', ParamLimits.topP),
        note:
            'Predefinito del server qui vuol dire 1,0: Ollama lo forza '
            'quando manca, e il Modelfile non conta.',
      ),
      // binario 03967ef (13 lug)
      Dialect.ds4: WhenThinkingOff(
        _dbl('top_p', ParamLimits.topP),
        'Mentre ragiona DS4 usa sempre top-p 1,0: il tuo vale solo a '
        'ragionamento spento.',
      ),
      Dialect.openai: Send(_dbl('top_p', ParamLimits.topP)),
      Dialect.anthropic: const Drop(_cloudSampling),
    },
  ),
  CapRow(
    field: 'presencePenalty',
    label: 'Penalità di presenza',
    keys: const ['presence_penalty'],
    value: (p, t) => p.presencePenalty,
    cells: {
      Dialect.llamacpp: Send(_dbl('presence_penalty', ParamLimits.penalty)),
      Dialect.ollama: Send(_dbl('presence_penalty', ParamLimits.penalty)),
      // binario 03967ef (13 lug)
      Dialect.ds4: const Drop(
        'DS4 non conosce le penalità: la chiave verrebbe ignorata.',
      ),
      Dialect.openai: Send(_dbl('presence_penalty', ParamLimits.penalty)),
      Dialect.anthropic: const Drop(_cloudSampling),
    },
  ),
  CapRow(
    field: 'frequencyPenalty',
    label: 'Penalità di frequenza',
    keys: const ['frequency_penalty'],
    value: (p, t) => p.frequencyPenalty,
    cells: {
      Dialect.llamacpp: Send(_dbl('frequency_penalty', ParamLimits.penalty)),
      Dialect.ollama: Send(_dbl('frequency_penalty', ParamLimits.penalty)),
      // binario 03967ef (13 lug)
      Dialect.ds4: const Drop(
        'DS4 non conosce le penalità: la chiave verrebbe ignorata.',
      ),
      Dialect.openai: Send(_dbl('frequency_penalty', ParamLimits.penalty)),
      Dialect.anthropic: const Drop(_cloudSampling),
    },
  ),
  CapRow(
    field: 'seed',
    label: 'Seme',
    keys: const ['seed'],
    value: (p, t) => p.seed,
    cells: {
      for (final d in Dialect.values)
        d: d == Dialect.anthropic
            ? const Drop(_cloudSampling)
            : Send(_int('seed', ParamLimits.seed)),
    },
  ),
  CapRow(
    field: 'stop',
    label: 'Parole di stop',
    keys: const ['stop'],
    value: (p, t) => p.stop.isEmpty ? null : p.stop,
    cells: {for (final d in Dialect.values) d: const Send(_stop)},
  ),

  // The app's own part of the core: no key on the wire, so where they sit
  // changes nothing in the body; they come with the core to keep the groups
  // in order.
  CapRow(
    field: 'stopOnRepetition',
    label: 'Fermati se si ripete',
    keys: const [],
    value: (p, t) => p.stopOnRepetition ? true : null,
    cells: {for (final d in Dialect.values) d: const AppSide(_appGuard)},
  ),
  CapRow(
    field: 'contextChars',
    label: 'Contesto per chiamata',
    keys: const [],
    value: (p, t) => t.contextChars,
    cells: {for (final d in Dialect.values) d: const AppSide(_appContext)},
  ),

  // ----- thinking -----------------------------------------------------------
  CapRow(
    field: 'thinking',
    label: 'Ragionamento',
    keys: const ['chat_template_kwargs', 'reasoning_effort', 'think'],
    dialectKeys: const {
      Dialect.anthropic: ['output_config'],
    },
    group: RowGroup.thinking,
    value: (p, t) => p.thinking,
    cells: {
      Dialect.llamacpp: const Send(_thinkingQwen),
      Dialect.ollama: const Send(
        _thinkingOllama,
        note: 'Ollama ragiona da solo se il modello lo sa fare.',
      ),
      // binario 03967ef (13 lug)
      Dialect.ds4: const Send(
        _thinkingDs4,
        note:
            'DS4 ragiona sempre. Per spegnerlo il binario del 13 luglio '
            'legge reasoning_effort e think, non chat_template_kwargs.',
      ),
      Dialect.openai: const Send(
        _thinkingStrict,
        note:
            'Un server OpenAI rigido rifiuterebbe «chat_template_kwargs»: '
            '«Acceso» non manda niente.',
      ),
      Dialect.anthropic: const Send(
        _thinkingAnthropic,
        note:
            'Su Claude il ragionamento resta acceso: «Spento» vuol dire '
            'intensità bassa. Il suo riassunto si vede in chat.',
      ),
    },
  ),
  CapRow(
    field: 'effort',
    label: 'Intensità del ragionamento',
    keys: const ['reasoning_effort'],
    dialectKeys: const {
      Dialect.anthropic: ['output_config'],
    },
    group: RowGroup.thinking,
    // Off says «none» and nothing else (I6).
    value: (p, t) => p.thinking == ThinkingMode.off ? null : p.effort,
    cells: {
      Dialect.llamacpp: const Send(
        _reasoningEffort,
        note:
            'Alta vale «xhigh» nel template di Qwen. «Minimal» e «max» non '
            'si offrono: lì il template va in errore.',
      ),
      Dialect.ollama: const Send(
        _reasoningEffort,
        note:
            'Un modello senza pensiero risponde 400: l\'app toglie '
            'l\'intensità e se lo ricorda.',
      ),
      // binario 03967ef (13 lug)
      Dialect.ds4: const Drop(
        'DS4 ragiona sempre ad alta intensità: l\'intensità non viene '
        'inviata.',
      ),
      Dialect.openai: const Send(
        _reasoningEffort,
        note:
            'È il campo standard di OpenAI; un server che non lo conosce '
            'risponde 400.',
      ),
      Dialect.anthropic: const Send(
        _effortAnthropic,
        note:
            'Predefinita vuol dire quella di Claude: media su Opus 5.5, alta '
            'su Sonnet 5.5.',
      ),
    },
  ),
  CapRow(
    field: 'thinkingTokens',
    label: 'Spazio per ragionare',
    keys: const ['reasoning_budget_tokens'],
    group: RowGroup.thinking,
    value: (p, t) => p.reasoningBudget,
    cells: {
      Dialect.llamacpp: Send(
        (v) => {'reasoning_budget_tokens': math.max(1, v as int)},
        note: 'Qwen chiude il ragionamento a questo punto e risponde.',
      ),
      Dialect.ollama: const Drop(
        'Ollama non ha un tetto per il ragionamento: lo spazio conta nel '
        'totale.',
      ),
      // binario 03967ef (13 lug)
      Dialect.ds4: const Drop(
        'DS4 non ha un tetto per il ragionamento: lo spazio conta nel '
        'totale.',
      ),
      Dialect.openai: const Drop(
        'Un server OpenAI rigido non ha un tetto per il ragionamento: lo '
        'spazio conta nel totale.',
      ),
      Dialect.anthropic: const Drop(_cloudBudget),
    },
  ),
  CapRow(
    field: 'reasoningBudgetMessage',
    label: 'Frase alla chiusura del ragionamento',
    keys: const ['reasoning_budget_message'],
    group: RowGroup.thinking,
    // Only meaningful with a budget to close at.
    value: (p, t) =>
        p.reasoningBudget == null ? null : t.reasoningBudgetMessage,
    cells: {
      Dialect.llamacpp: Send(_string('reasoning_budget_message')),
      Dialect.ollama: const Drop(_onlyLlamacpp),
      Dialect.ds4: const Drop(_onlyLlamacpp),
      Dialect.openai: const Drop(_onlyLlamacpp),
      Dialect.anthropic: const Drop(_cloudBudget),
    },
  ),

  // ----- extensions ---------------------------------------------------------
  CapRow(
    field: 'topK',
    label: 'Top-k',
    keys: const ['top_k'],
    group: RowGroup.extensions,
    value: (p, t) => t.topK,
    cells: {
      Dialect.llamacpp: Send(_int('top_k', ParamLimits.topK)),
      Dialect.ollama: const Drop(_ollamaModelfile),
      // binario 03967ef (13 lug)
      Dialect.ds4: WhenThinkingOff(
        _int('top_k', ParamLimits.topK),
        'Mentre ragiona DS4 usa top-k 0 (spento): il tuo vale solo a '
        'ragionamento spento.',
      ),
      Dialect.openai: const Drop(_strictRefuses),
      Dialect.anthropic: const Drop(_cloudSampling),
    },
  ),
  CapRow(
    field: 'minP',
    label: 'Min-p',
    keys: const ['min_p'],
    group: RowGroup.extensions,
    value: (p, t) => t.minP,
    cells: {
      Dialect.llamacpp: Send(_dbl('min_p', ParamLimits.minP)),
      Dialect.ollama: const Drop(_ollamaModelfile),
      // binario 03967ef (13 lug)
      Dialect.ds4: WhenThinkingOff(
        _dbl('min_p', ParamLimits.minP),
        'Mentre ragiona DS4 usa min-p 0,05: il tuo vale solo a '
        'ragionamento spento.',
      ),
      Dialect.openai: const Drop(_strictRefuses),
      Dialect.anthropic: const Drop(_cloudSampling),
    },
  ),
  _qwenSampler(
    'typicalP',
    'Typical-p',
    'typical_p',
    ParamLimits.typicalP,
    (t) => t.typicalP,
    ollama: _ollamaModelfile,
  ),
  _qwenSampler(
    'repeatPenalty',
    'Penalità di ripetizione',
    'repeat_penalty',
    ParamLimits.repeatPenalty,
    (t) => t.repeatPenalty,
    ollama: _ollamaModelfile,
  ),
  _qwenSampler(
    'repeatLastN',
    'Finestra della penalità',
    'repeat_last_n',
    ParamLimits.repeatLastN,
    (t) => t.repeatLastN,
    integer: true,
    ollama: _ollamaModelfile,
  ),
  _qwenSampler(
    'dryMultiplier',
    'DRY moltiplicatore',
    'dry_multiplier',
    ParamLimits.dryMultiplier,
    (t) => t.dryMultiplier,
  ),
  _qwenSampler(
    'dryBase',
    'DRY base',
    'dry_base',
    ParamLimits.dryBase,
    (t) => t.dryBase,
  ),
  _qwenSampler(
    'dryAllowedLength',
    'DRY lunghezza',
    'dry_allowed_length',
    ParamLimits.dryAllowedLength,
    (t) => t.dryAllowedLength,
    integer: true,
  ),
  _qwenSampler(
    'dryPenaltyLastN',
    'DRY finestra',
    'dry_penalty_last_n',
    ParamLimits.dryPenaltyLastN,
    (t) => t.dryPenaltyLastN,
    integer: true,
  ),
  _qwenSampler(
    'xtcProbability',
    'XTC probabilità',
    'xtc_probability',
    ParamLimits.xtcProbability,
    (t) => t.xtcProbability,
  ),
  _qwenSampler(
    'xtcThreshold',
    'XTC soglia',
    'xtc_threshold',
    ParamLimits.xtcThreshold,
    (t) => t.xtcThreshold,
  ),
  _qwenSampler(
    'topNSigma',
    'Top-n σ',
    'top_n_sigma',
    ParamLimits.topNSigma,
    (t) => t.topNSigma,
  ),
  _qwenSampler(
    'dynatempRange',
    'Dynatemp intervallo',
    'dynatemp_range',
    ParamLimits.dynatempRange,
    (t) => t.dynatempRange,
  ),
  _qwenSampler(
    'dynatempExponent',
    'Dynatemp esponente',
    'dynatemp_exponent',
    ParamLimits.dynatempExponent,
    (t) => t.dynatempExponent,
  ),
  _qwenSampler(
    'mirostat',
    'Mirostat',
    'mirostat',
    ParamLimits.mirostat,
    (t) => t.mirostat,
    integer: true,
  ),
  _qwenSampler(
    'mirostatTau',
    'Mirostat tau',
    'mirostat_tau',
    ParamLimits.mirostatTau,
    (t) => t.mirostatTau,
  ),
  _qwenSampler(
    'mirostatEta',
    'Mirostat eta',
    'mirostat_eta',
    ParamLimits.mirostatEta,
    (t) => t.mirostatEta,
  ),
  CapRow(
    field: 'samplers',
    label: 'Ordine dei campionatori',
    keys: const ['samplers'],
    group: RowGroup.extensions,
    value: (p, t) => t.samplers,
    cells: {
      Dialect.llamacpp: const Send(_samplers),
      Dialect.ollama: const Drop(_ollamaUnknown),
      Dialect.ds4: const Drop(_ds4Unknown),
      Dialect.openai: const Drop(_strictRefuses),
      Dialect.anthropic: const Drop(_cloudSampling),
    },
  ),
  CapRow(
    field: 'timeLimit',
    label: 'Tempo massimo per risposta',
    keys: const ['t_max_predict_ms'],
    group: RowGroup.extensions,
    value: (p, t) => p.timeLimit,
    cells: {
      Dialect.llamacpp: const Send(
        _maxPredictMs,
        note:
            'Il server lo applica solo dopo un a-capo (misurato il 22/10: una '
            'risposta su una sola riga lo supera); il timer dell\'app conta '
            'dall\'invio, chiude la connessione e Qwen libera lo slot in meno '
            'di un secondo.',
      ),
      Dialect.ollama: const AppSide(_appTimer),
      Dialect.ds4: const AppSide(_appTimer),
      Dialect.openai: const AppSide(_appTimer),
      Dialect.anthropic: const AppSide(_appTimer),
    },
  ),
  CapRow(
    field: 'keepAlive',
    label: 'Tieni in memoria',
    keys: const ['keep_alive'],
    group: RowGroup.extensions,
    value: (p, t) => t.keepAlive,
    cells: {
      Dialect.llamacpp: const Drop(_onlyOllama),
      Dialect.ollama: const Send(_keepAlive),
      Dialect.ds4: const Drop(_onlyOllama),
      Dialect.openai: const Drop(_onlyOllama),
      Dialect.anthropic: const Drop(_cloudLocalOnly),
    },
  ),

  // The app's own, never a field of the screen: llama-server counts the
  // tokens live (`timings` on every chunk, `prompt_progress` while it reads
  // the prompt) only when asked, and only a streamed request has chunks.
  CapRow(
    field: 'timingsPerToken',
    label: 'Contatore dal vivo',
    keys: const ['timings_per_token'],
    group: RowGroup.extensions,
    streamOnly: true,
    internal: true,
    value: (p, t) => true,
    cells: {Dialect.llamacpp: Send((_) => _liveTrue('timings_per_token'))},
  ),
  CapRow(
    field: 'returnProgress',
    label: 'Avanzamento della lettura',
    keys: const ['return_progress'],
    group: RowGroup.extensions,
    streamOnly: true,
    internal: true,
    value: (p, t) => true,
    cells: {Dialect.llamacpp: Send((_) => _liveTrue('return_progress'))},
  ),

  // ----- extra: always last -------------------------------------------------
  CapRow(
    field: 'extraJson',
    label: 'JSON extra',
    keys: const [],
    group: RowGroup.extra,
    value: (p, t) => t.extraJson.isEmpty ? null : t.extraJson,
    cells: {
      for (final d in Dialect.values)
        d: d == Dialect.anthropic
            ? const Drop(_cloudNoExtra)
            : const Send(
                _extra,
                note:
                    'Unito alla richiesta per ultimo; le chiavi che decide '
                    'l\'app («model», «messages», «max_tokens»…) vengono '
                    'ignorate.',
              ),
    },
  ),
]);

const _appTimer =
    'Lo applica solo l\'app: la risposta si ferma allo scadere e tieni '
    'quello che è arrivato.';
const _onlyOllama = 'Solo Ollama sa quanto tenere il modello in memoria.';
const _appGuard =
    'Lo fa l\'app: se il testo si ripete identico la risposta si ferma. '
    'Nessuna chiave nella richiesta.';
const _appContext =
    'È il budget d\'ingresso dell\'agente per chiamata: non parte nella '
    'richiesta.';
