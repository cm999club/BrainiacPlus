import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart'
    show
        Column,
        CrossAxisAlignment,
        MainAxisSize,
        Padding,
        EdgeInsets,
        SnackBar,
        Text,
        TextStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/model_params/model_params.dart';
import '../../../core/model_params/model_profile.dart' show ModelProfileId;
import '../../../core/services/inference_activity.dart'
    show InferenceScope, ScopeKind;
import '../../../core/services/notification_service.dart'
    show scaffoldMessengerKey;
import '../../../core/services/ollama_service.dart';
import '../../settings/providers/project_llm_client_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/model_params_provider.dart';
import '../models/ai_message.dart' show splitReasoning;
import '../services/agentic_runner.dart';
import '../services/inference_gate.dart';
import '../services/project_skills_service.dart';
import '../services/web_search_service.dart';
import 'context_field.dart';
import 'notebooklm_research.dart';
import 'research_pipeline.dart';
import 'research_providers.dart';
import 'web_fetch.dart';

/// How long the local model may stay silent in the middle of a research call:
/// 120 s with no chunk at all, counted from the last one (or from the request,
/// for the first). It is a limit on silence, not on the whole call: a slow
/// model that keeps writing (ds4 at a few tokens a second takes minutes for a
/// note) is fine, one that has stopped is a timeout, which the pipeline tells
/// from a cancel.
const researchCallIdleTimeout = Duration(seconds: 120);

/// Where the one research of the app is: [request] is the running one, or the
/// last one while its [outcome] waits to be dismissed.
class ResearchState {
  final ResearchRequest? request;

  /// Non-null while the research runs.
  final ResearchProgress? progress;

  /// Non-null once it finished, until it is dismissed or another one starts.
  final ResearchOutcome? outcome;

  /// Bumps on every finish; whoever shows proposals reads them again when it
  /// changes.
  final int generation;

  const ResearchState({
    this.request,
    this.progress,
    this.outcome,
    this.generation = 0,
  });

  bool get running => progress != null;

  /// Whether [request] is about this field of this project (a skill is told
  /// by its slug, so «Deploy Fly» and `deploy-fly` are the same one).
  bool isFor(String projectPath, ContextField field, {String? skill}) {
    final r = request;
    if (r == null || r.projectPath != projectPath || r.field != field) {
      return false;
    }
    return field != ContextField.skill ||
        ProjectSkillsService.slugify(r.skill ?? '') ==
            ProjectSkillsService.slugify(skill ?? '');
  }
}

/// The model as the pipeline wants it. The GPU runs one inference at a time:
/// a call first lets a chat or foreground agent call that is running finish
/// ([InferenceGate.whenIdle], ended by a Stop), then holds the [gate] for its
/// own duration, so background agents wait for it as they do for the chat. It
/// is read as a stream so that the clock is the silence between chunks
/// ([idleTimeout], which starts with the request, not with the wait for the
/// gate) and not the length of the call, aborted when the research is
/// cancelled. The timer cancels the request, not the research's signal, which
/// is how the pipeline tells a stalled model from a stop.
///
/// What the parsers get is the answer alone: a thinking model's `<think>`
/// block (its own JSON-looking drafts included) is cut out first. What the
/// call asks of the model is the [ModelParams] it is given, the research
/// profile's for that call: whether the model reasons (off by default, since
/// on Qwen3.8-27B the reasoning ate the whole budget of the questions and of
/// every note, leaving the answer empty), how long the reply may be, the
/// temperature, the time limit and the repetition guard of the transport.
ResearchLlm gatedResearchLlm(
  InferenceGate gate,
  OllamaService ollama, {
  Duration idleTimeout = researchCallIdleTimeout,
}) => (prompt, {required params, signal}) async {
  // Another call may take the gate between the wake-up and this line.
  while (gate.busy) {
    await gate.whenIdle(signal: signal);
  }
  final token = CancelToken();
  void abort(String reason) {
    if (!token.isCancelled) token.cancel(reason);
  }

  signal?.onCancel(() => abort('cancelled'));
  Timer? idle;
  void listen() {
    idle?.cancel();
    idle = Timer(idleTimeout, () => abort('timeout'));
  }

  gate.enter();
  try {
    listen();
    final raw = StringBuffer();
    await for (final piece in ollama.chatStream(
      [ChatMessage.user(prompt)],
      params: params,
      cancelToken: token,
    )) {
      raw.write(piece);
      listen();
    }
    if (raw.isEmpty) {
      throw OllamaEmptyReplyException(
        'Invalid response format from chat completions API',
      );
    }
    final answer = splitReasoning(raw.toString()).answer;
    // Reasoning and no answer, stopped by the length: the budget went on the
    // reasoning (a backend that ignores the thinking switches, or a profile
    // that lets the model reason). A stop of the app's own — the time limit,
    // a loop — is no budget to raise: that answer is just empty.
    if (answer.trim().isEmpty && ollama.lastFinishReason == 'length') {
      throw const ResearchOutOfTokens();
    }
    return answer;
  } finally {
    gate.leave();
    idle?.cancel();
  }
};

/// The pipeline wired to the app: the local model through the GPU gate, the
/// user's SearXNG (then the keyless providers) and plain HTTP page reads.
ResearchPipeline defaultPipeline(Ref ref, ResearchRequest r) {
  final gate = ref.read(inferenceGateProvider);
  // The project's client: its cloud engine when it has one (spec
  // 2026-11-20-cloud-engine-keys, §6.5).
  final ollama = ref.read(
    projectLlmClientProvider(ProjectClientKey(projectPath: r.projectPath)),
  );
  final endpoint = ref.read(extendedSettingsProvider).researchSearxngEndpoint;
  // The parameters of each call are read from the container when the call is
  // made (a slider never rebuilds anything, R8); the ceiling of the whole
  // research, when it starts.
  final source = ref.read(modelParamsSourceProvider);
  return ResearchPipeline(
    llm: gatedResearchLlm(gate, ollama),
    paramsFor: source.call,
    ceiling: source.profiles
        .profileFor(ModelProfileId.research)
        .researchCeiling,
    search: (q) => WebSearchService(searxngEndpoint: endpoint).search(q),
    fetch: (url) => fetchReadable(url),
    notebook: r.useNotebook
        ? NotebookLmResearch(
            client: ref.read(notebookLmClientProvider),
            sharedNotebookIds: ref
                .read(extendedSettingsProvider)
                .researchSharedNotebooks,
          )
        : null,
  );
}

typedef PipelineFactory = ResearchPipeline Function(Ref ref, ResearchRequest r);

/// Test seam: the pipeline a research runs on.
final researchPipelineFactoryProvider = Provider<PipelineFactory>(
  (ref) => defaultPipeline,
);

final researchControllerProvider =
    StateNotifierProvider<ResearchController, ResearchState>(
      (ref) => ResearchController(ref),
    );

/// «Approfondisci», one research at a time for the whole app: the GPU runs
/// one inference at a time, and a second research would only queue behind
/// the first on the gate. The user may close the panel that started it; the
/// research goes on, and a snackbar tells how it ended.
class ResearchController extends StateNotifier<ResearchState> {
  final Ref _ref;
  CancellationSignal? _signal;

  ResearchController(this._ref) : super(const ResearchState());

  /// Null when the research started; otherwise the reason it did not.
  String? start(ResearchRequest r) {
    final running = state.request;
    if (state.running && running != null) {
      return "C'è già una ricerca in corso su ${p.basename(running.projectPath)}";
    }
    final ResearchPipeline pipeline;
    try {
      pipeline = _ref.read(researchPipelineFactoryProvider)(_ref, r);
    } catch (e) {
      return 'Non riesco ad avviare la ricerca: $e';
    }
    final signal = CancellationSignal();
    _signal = signal;
    state = ResearchState(
      request: r,
      progress: const ResearchProgress(
        stage: ResearchStage.questions,
        message: 'Domande',
      ),
      generation: state.generation,
    );
    unawaited(_run(pipeline, r, signal));
    return null;
  }

  Future<void> _run(
    ResearchPipeline pipeline,
    ResearchRequest r,
    CancellationSignal signal,
  ) async {
    ResearchOutcome outcome;
    try {
      // L'ambito del misuratore (D3): ogni chiamata al modello della
      // ricerca è sua, e il chip della chat la dice «· ricerca».
      outcome = await InferenceScope(ScopeKind.research).run(
        () => pipeline.run(
          r,
          signal: signal,
          onProgress: (progress) {
            if (mounted && identical(_signal, signal)) {
              state = ResearchState(
                request: r,
                progress: progress,
                generation: state.generation,
              );
            }
          },
        ),
      );
    } catch (e) {
      // The pipeline never throws; a bug in it must still end the research.
      outcome = ResearchOutcome(
        kind: ResearchOutcomeKind.failed,
        message: 'Ricerca non riuscita: $e',
      );
    }
    if (!mounted) return;
    _signal = null;
    state = ResearchState(
      request: r,
      outcome: outcome,
      generation: state.generation + 1,
    );
    if (outcome.kind != ResearchOutcomeKind.cancelled) {
      // The warnings ride along: «nothing found» without the why was the
      // whole problem when the model reasoned its budget away.
      scaffoldMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Approfondisci ${r.field.label}: ${outcome.message}'),
              for (final w in outcome.warnings)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(w, style: const TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ),
      );
    }
  }

  /// Stops the research that is running; it ends as «cancelled».
  void cancel() => _signal?.cancel();

  /// Clears a finished outcome. A research that is running is left alone.
  void dismiss() {
    if (state.running) return;
    state = ResearchState(generation: state.generation);
  }

  @override
  void dispose() {
    _signal?.cancel();
    super.dispose();
  }
}
