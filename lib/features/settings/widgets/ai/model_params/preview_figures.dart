/// What «Anteprima della richiesta» says (spec 2026-10-20-model-params,
/// «Anteprima della richiesta», D8): the exact body a call would send to one
/// engine, and the two lists that make «vedere con cosa gira» honest — what
/// was set and does not leave, what leaves and has no effect.
///
/// Pure Dart: the body is `mapRequestForEngine`'s, the one the transport
/// builds each attempt from, so the preview cannot say something the wire
/// does not. Nothing here asks a server, nothing touches the GPU.
library;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:convert';

import '../../../../../core/model_params/backend_caps.dart' show Dialect;
import '../../../../../core/model_params/model_params.dart';
import '../../../../../core/model_params/request_mapper.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/services/ollama_service.dart';
import 'model_params_text.dart';

/// The preview of one call on one engine.
class RequestPreviewData {
  const RequestPreviewData({
    required this.json,
    required this.notSent,
    required this.noEffect,
    required this.appSide,
    required this.maxTokensNote,
  });

  /// The body as indented JSON, in the order the transport builds it, with
  /// the messages and the tools folded to one line each.
  final String json;

  /// «Non inviato»: set by the user and left out, one line each — the key and
  /// why: «top_k — Ollama «/v1» non lo riceve…».
  final List<String> notSent;

  /// «Senza effetto»: sent, and the engine overrides it — «Temperatura 0,7 —
  /// Mentre ragiona DS4 usa sempre temperatura 1,0…».
  final List<String> noEffect;

  /// What the app itself does for the call, which no key says: the time limit
  /// timer, the guard against a text that repeats, the reserve cap on Ollama.
  final List<String> appSide;

  /// Said under the body when there is no `max_tokens` in it, so the absence
  /// is read as a choice and not as a mistake. Null when there is one.
  final String? maxTokensNote;
}

/// Builds the preview of [params] for [engine]: the body of a streamed request
/// to [model] — what chat and agent send — with `messages` folded to `["…"]`
/// and, when [toolCount] says the call offers tools, `tools` folded to
/// `["… N strumenti"]` with `tool_choice: auto`.
///
/// A [model] not chosen yet is three dots. «Personalizzato» speaks the dialect
/// [ModelParams.customDialect] says, as on the wire.
RequestPreviewData buildRequestPreview({
  required ModelParams params,
  required LocalAiBackend engine,
  required String model,
  int? toolCount,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  final mapped = mapRequestForEngine(params, engine, streaming: true);
  final body = <String, Object?>{
    'model': model.trim().isEmpty ? '…' : model.trim(),
    'messages': const ['…'],
    'stream': true,
    'stream_options': const {'include_usage': true},
    if (toolCount != null) ...{
      'tools': ['… ${t.mpToolCount(toolCount)}'],
      'tool_choice': 'auto',
    },
    ...mapped.body,
  };

  return RequestPreviewData(
    json: const JsonEncoder.withIndent('  ').convert(body),
    notSent: [
      for (final n in mapped.dropped)
        '${n.keys.isEmpty ? n.label : n.keys.join(', ')} — ${n.note}',
    ],
    noEffect: [
      for (final n in mapped.inert)
        '${n.label}${_valueOf(mapped, n)} — ${n.note}',
    ],
    appSide: _appSide(params, mapped, t),
    maxTokensNote: mapped.body.containsKey('max_tokens')
        ? null
        : _noMaxTokens(mapped.dialect, t),
  );
}

/// « 0,7»: the value the request carries for [note]'s key, so the list says
/// what is being overridden. Empty when it carries none.
String _valueOf(MappedRequest mapped, ParamNote note) {
  if (note.keys.isEmpty) return '';
  final value = mapped.body[note.keys.first];
  if (value == null) return '';
  return ' ${value is num ? formatDecimal(value) : value}';
}

List<String> _appSide(
  ModelParams params,
  MappedRequest mapped,
  AppLocalizations t,
) {
  final limit = mapped.appTimeLimit;
  final timer = limit == null
      ? t.mpTimeNone
      : t.mpTimeApp(
          formatLimit(limit),
          mapped.body.containsKey('t_max_predict_ms') ? t.mpTimeServerToo : '',
        );
  return [
    timer,
    params.stopOnRepetition ? t.mpStopRepeatYes : t.mpStopRepeatNo,
    ?_backstop(params, mapped, t),
  ];
}

/// An Ollama reply with nothing else to stop it is cut at the context of its
/// model (`OllamaService.backstopFor`): its context slides, so a reply longer
/// than it is a loop by definition.
String? _backstop(
  ModelParams params,
  MappedRequest mapped,
  AppLocalizations t,
) {
  if (mapped.dialect != Dialect.ollama) return null;
  if (params.maxTokens != null || params.timeLimit != null) return null;
  final known = params.backstopTokens;
  final tokens = known ?? OllamaService.ollamaBackstopTokens;
  return known == null
      ? t.mpBackstopMachine(formatTokens(tokens))
      : t.mpBackstopModel(formatTokens(tokens));
}

String _noMaxTokens(Dialect dialect, AppLocalizations t) =>
    dialect == Dialect.ollama ? t.mpNoMaxTokensOllama : t.mpNoMaxTokensServer;
