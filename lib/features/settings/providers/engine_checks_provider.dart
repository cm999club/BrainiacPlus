import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/ai_settings_providers.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/ollama_service.dart';
import '../models/extended_settings.dart';

/// How «Prova la connessione» went for one engine: still under way
/// ([busy]), what it says ([result]), and whether that is a failure.
class EngineCheck {
  const EngineCheck({this.busy = false, this.result, this.failed = false});

  final bool busy;
  final String? result;
  final bool failed;
}

/// What «Prova la connessione» asks for [engine]: its address and the model
/// its next request names. DS4 the model picked in its menu, Qwen its
/// alias, Ollama the one chosen for it, Personalizzato its own at the
/// address being typed ([typedAddress]; the saved one without it).
({String url, String? model}) engineCheckTarget(
  ExtendedAppSettings s,
  LocalAiBackend engine, {
  String? typedAddress,
}) => switch (engine) {
  LocalAiBackend.ds4 => (url: LocalAiPresets.ds4BaseUrl, model: s.ds4ModelId),
  LocalAiBackend.llamacpp => (
    url: LocalAiPresets.llamacppBaseUrl,
    model: LocalAiPresets.llamacppModel,
  ),
  LocalAiBackend.ollama => (
    url: LocalAiPresets.ollamaBaseUrl,
    model: s.ollamaModelName,
  ),
  LocalAiBackend.custom => (
    url: typedAddress ?? s.ollamaEndpoint ?? '',
    model: s.customModelName,
  ),
};

/// «Prova la connessione», one result per engine: the deck can look at
/// another engine while a check runs, and each card says its own.
///
/// A check reaches the server first, because that gives the precise error
/// when nothing is there; then it asks one real token, because «the port
/// answers» is not «it answers»: on 2026-09-16 ds4 served /v1/models while
/// every generation died out of memory, and the app said all was well.
///
/// A check runs up to two minutes (the first token loads the weights): one
/// whose engine was forgotten meanwhile ([forget]: what it tested changed)
/// keeps its answer to itself, and one that outlives the page (autoDispose)
/// writes nowhere.
class EngineChecks extends StateNotifier<Map<LocalAiBackend, EngineCheck>> {
  EngineChecks(this._serviceFor, {AppLocalizations Function()? l10n})
    : _l10n = l10n,
      super(const {});

  final OllamaService Function(String baseUrl) _serviceFor;
  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;

  /// Which run of each engine counts: a newer run or [forget] retires it.
  final _runs = <LocalAiBackend, int>{};

  Future<void> run(
    LocalAiBackend engine, {
    required String url,
    String? model,
  }) async {
    final run = (_runs[engine] ?? 0) + 1;
    // Read once, before any wait: the page may close meanwhile.
    final t = _t;
    _runs[engine] = run;

    void show(String text, {bool failed = false, bool busy = false}) {
      if (!mounted || _runs[engine] != run) return;
      state = {
        ...state,
        engine: EngineCheck(busy: busy, result: text, failed: failed),
      };
    }

    final endpoint = url.trim();
    if (endpoint.isEmpty) {
      show(t.chkNeedAddress, failed: true);
      return;
    }
    show(t.chkReaching(endpoint), busy: true);
    try {
      final service = _serviceFor(endpoint);
      final reachable = await service.isAvailable();
      if (!reachable) {
        show(t.chkUnreachable(endpoint), failed: true);
        return;
      }
      show(t.chkAskingToken, busy: true);
      final asked = model?.trim() ?? '';
      final probe = await service.probeGeneration(
        modelOverride: asked.isEmpty ? null : asked,
      );
      show(probe.message, failed: !probe.ok);
    } catch (e) {
      show(t.chkFailed('$e'), failed: true);
    }
  }

  /// [engine]'s result no longer holds: what it tested changed. A check
  /// still running for it keeps its answer to itself.
  void forget(LocalAiBackend engine) {
    _runs[engine] = (_runs[engine] ?? 0) + 1;
    if (!mounted || !state.containsKey(engine)) return;
    state = {...state}..remove(engine);
  }
}

/// The checks of the Motore page: gone with it.
final engineChecksProvider =
    StateNotifierProvider.autoDispose<
      EngineChecks,
      Map<LocalAiBackend, EngineCheck>
    >(
      (ref) => EngineChecks(
        ref.watch(ollamaServiceFactoryProvider),
        l10n: () => ref.read(appL10nProvider),
      ),
    );
