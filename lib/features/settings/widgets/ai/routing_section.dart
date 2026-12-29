import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/ai_settings_providers.dart';
import '../../../../core/services/engine_live.dart';
import '../../../../core/services/engine_profiles.dart';
import '../../../../core/services/engine_family.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/ollama_service.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../ai_assistant/services/agent_labels_it.dart';
import '../../../ai_assistant/services/agent_registry.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/extended_settings.dart';
import '../../providers/engine_controller.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/last_failover_provider.dart';
import '../../providers/local_server_providers.dart';
import '../../providers/reading_status_provider.dart';
import '../../services/model_catalog.dart';
import '../../settings_paths.dart';
import '../settings_action.dart';
import '../settings_focus.dart';
import '../settings_input.dart';
import '../settings_text.dart';
import '../settings_warning.dart';
import '../status_pill.dart';
import 'engine_confirm.dart';
import 'engine_deck/engine_state.dart';
import 'engine_mark.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Instradamento»: where a request goes, and where it falls back.
///
/// The reserve was a switch under the engine selector, its model the one
/// chosen under Ollama, and nothing showed the route. On 2026-10-11 Qwen
/// stopped, the reserve asked Ollama for a GGUF name Ollama never had, and
/// an agent task died; the only warning lived in a note shown with the
/// primary already off. Here the route is drawn as two hops, each with its
/// health and a «Prova» that asks for a real token; the reserve and its
/// model are chosen here, the model only among what Ollama lists; the last
/// hand-over is shown with its cause; and who answers chat, agents,
/// background tasks and images is listed.
class RoutingSection extends ConsumerStatefulWidget {
  const RoutingSection({super.key, this.registry});

  /// Injectable for tests; production uses the shared persona catalog.
  final AgentRegistry? registry;

  @override
  ConsumerState<RoutingSection> createState() => _RoutingSectionState();
}

enum _Hop { primary, reserve }

class _RoutingSectionState extends ConsumerState<RoutingSection> {
  final _probing = <_Hop>{};
  final _probes = <_Hop, GenerationProbe>{};

  /// Which (url, model) each probe result was for: a result for another
  /// engine or model is not shown.
  final _probedFor = <_Hop, String>{};

  /// What the reserve's Avvia / Ferma, pressed here, said: the message
  /// under the button. Whether it is busy is the engine controller's.
  String? _serverMessage;
  bool _serverOk = true;

  static const _none = 'none';

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(extendedSettingsProvider);
    final target = settings.aiTarget;
    final primary = LocalAiPresets.parse(settings.aiBackendPreset);
    final live = ref.watch(enginesLiveProvider).valueOrNull;
    final installedAsync = ref.watch(
      ollamaAvailableModelsProvider(LocalAiPresets.ollamaBaseUrl),
    );
    final installed = installedAsync.valueOrNull ?? const <OllamaModel>[];
    final reserve = LocalAiPresets.fallbackFor(
      primary,
      settings.aiFallbackBackend,
    );

    final first = _primaryHop(primary, target, live);
    final second = reserve == null
        ? _note(context.l10n.rtCustomNoReserve)
        : _reserveHop(settings, primary, reserve, target, live, installed);
    final last = _lastFailover();
    final who = _whoAnswers(settings, target, primary);

    return LayoutBuilder(
      builder: (context, c) {
        // Across the page, the way a request goes: the engine in use on the
        // left, the arrow, the reserve on the right. In a column, one under the other.
        if (c.maxWidth >= MediaQuery.textScalerOf(context).scale(_sideBySide)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.l10n.rtIntro, style: SettingsText.helper),
              const SizedBox(height: 12),
              // Who answers under the engine in use, the last hand-over
              // under the reserve: the reserve, with its menus, is the
              // taller. A traversal group per column: by the reading order
              // Tab would jump between the two at every line they share.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    key: const ValueKey('route.column.first'),
                    flex: 10,
                    child: SettingsTraversalGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [first, const SizedBox(height: 18), who],
                      ),
                    ),
                  ),
                  SizedBox(width: 108, child: _handOverArrow()),
                  Expanded(
                    key: const ValueKey('route.column.second'),
                    flex: 12,
                    child: SettingsTraversalGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [second, const SizedBox(height: 14), last],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.l10n.rtIntro, style: SettingsText.helper),
            const SizedBox(height: 12),
            first,
            _handOverLine(),
            second,
            const SizedBox(height: 14),
            last,
            const SizedBox(height: 16),
            who,
          ],
        );
      },
    );
  }

  /// From this width, larger with larger text, the two stops stand side by side.
  static const double _sideBySide = 960;

  // ── hops ────────────────────────────────────────────────────────────

  Widget _primaryHop(
    LocalAiBackend primary,
    LocalAiTarget target,
    EngineLive? live,
  ) {
    final model = target.model?.trim() ?? '';
    return _HopBox(
      key: const ValueKey('route-hop-primary'),
      number: 1,
      eyebrow: context.l10n.rtMainEyebrow,
      mark: EngineMark(engine: primary, size: 24, gap: 10),
      title: EngineFamily.placeOf(primary),
      pill: _enginePill(primary, live),
      children: [
        _modelLine(model.isEmpty ? context.l10n.rtNoModelChosen : model, model),
        if (primary == LocalAiBackend.custom) _mono(target.baseUrl),
        const SizedBox(height: 10),
        _probeRow(_Hop.primary, target.baseUrl, model.isEmpty ? null : model),
      ],
    );
  }

  Widget _reserveHop(
    ExtendedAppSettings settings,
    LocalAiBackend primary,
    LocalAiBackend reserve,
    LocalAiTarget target,
    EngineLive? live,
    List<OllamaModel> installed,
  ) {
    final on = settings.aiFailoverEnabled;
    final primaryLabel = LocalAiPresets.label(primary);
    final engineChoice = _engineDropdown(primary, reserve, on);
    if (!on) {
      return _HopBox(
        key: const ValueKey('route-hop-reserve'),
        number: 2,
        eyebrow: context.l10n.rtReserveEyebrow,
        title: context.l10n.rtNone,
        pill: StatusPill(label: context.l10n.rtOffFem, tone: StatusTone.idle),
        children: [
          Text(
            context.l10n.rtNoReserve(primaryLabel),
            style: SettingsText.helper,
          ),
          const SizedBox(height: 10),
          engineChoice,
        ],
      );
    }

    final model = target.fallbackModel?.trim() ?? '';
    final up = live?.up[reserve];
    final isOllama = reserve == LocalAiBackend.ollama;
    final missing = isOllama && ModelCatalog.fallbackMissing(target, installed);
    final block = live == null
        ? null
        : gpuBlockFor(
            reserve,
            live,
            qwenModel: ref.watch(qwenSpecsModelProvider),
          );
    final startable =
        EngineProfile.of(reserve).startable &&
        ref.watch(engineControllerProvider.notifier).canControl(reserve);
    // Busy while the engine controller acts on the reserve, from wherever:
    // this button, the engine card, a GPU note, the GPU page.
    final activity = ref.watch(
      engineControllerProvider.select((s) => s.activityOf(reserve)),
    );

    return _HopBox(
      key: const ValueKey('route-hop-reserve'),
      number: 2,
      eyebrow: context.l10n.rtReserveEyebrow,
      mark: EngineMark(engine: reserve, size: 24, gap: 10),
      title: EngineFamily.placeOf(reserve),
      pill: _enginePill(reserve, live),
      children: [
        if (!isOllama) _modelLine(model, model),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, c) {
            final pickers = [
              engineChoice,
              if (isOllama) _modelDropdown(target, installed, live),
            ];
            if (c.maxWidth < 480 || pickers.length == 1) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, p) in pickers.indexed) ...[
                    if (i > 0) const SizedBox(height: 10),
                    p,
                  ],
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 2, child: pickers[0]),
                const SizedBox(width: 12),
                Expanded(flex: 3, child: pickers[1]),
              ],
            );
          },
        ),
        if (missing) ..._missingModel(model, primaryLabel, installed),
        if (!isOllama && up == false) ...[
          const SizedBox(height: 8),
          _note(context.l10n.rtReserveOff(LocalAiPresets.label(reserve))),
          if (block != null) ...[
            const SizedBox(height: 6),
            _note(block.message),
          ],
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _probeButton(
              _Hop.reserve,
              target.fallbackBaseUrl!,
              model.isEmpty ? null : model,
            ),
            if (startable && up != null && (up || block == null))
              SettingsAction(
                label:
                    activity?.labelIn(context.l10n) ??
                    '${up ? 'Ferma' : context.l10n.rtStart} ${_short(reserve)}',
                icon: up ? AppIcons.stop : AppIcons.play,
                weight: ActionWeight.quiet,
                busy: activity != null,
                onPressed: () => _startStop(settings, reserve, start: !up),
              ),
          ],
        ),
        ..._probeResult(
          _Hop.reserve,
          target.fallbackBaseUrl!,
          model.isEmpty ? null : model,
        ),
        if (_serverMessage != null) ...[
          const SizedBox(height: 6),
          Text(
            _serverMessage!,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: _serverOk
                  ? Colors.white.withValues(alpha: 0.6)
                  : SettingsText.errorColor,
            ),
          ),
        ],
      ],
    );
  }

  static String _short(LocalAiBackend b) => switch (b) {
    LocalAiBackend.ds4 => 'DS4',
    LocalAiBackend.llamacpp => 'Qwen',
    _ => LocalAiPresets.label(b),
  };

  Widget _engineDropdown(
    LocalAiBackend primary,
    LocalAiBackend reserve,
    bool on,
  ) {
    final options = [
      for (final b in LocalAiBackend.values)
        if (b != primary && b != LocalAiBackend.custom) b,
    ];
    return _labelled(
      context.l10n.rtReserveEngine,
      DropdownButtonFormField<String>(
        key: const ValueKey('route-reserve-engine'),
        initialValue: on ? reserve.name : _none,
        isExpanded: true,
        style: settingsInputText,
        dropdownColor: HudTheme.panel,
        // Il bianco al 70% che il tema scuro già dava: nel chiaro era il
        // grigio 700, 1,0:1 sul campo.
        iconEnabledColor: Colors.white70,
        decoration: settingsInputDecoration(),
        items: [
          DropdownMenuItem(value: _none, child: Text(context.l10n.rtNone)),
          for (final b in options)
            DropdownMenuItem(
              value: b.name,
              child: Row(
                children: [
                  EngineMark(engine: b, gap: 8),
                  Flexible(
                    child: Text(
                      EngineFamily.placeOf(b),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
        ],
        onChanged: (v) {
          if (v == null) return;
          final s = ref.read(extendedSettingsProvider);
          ref
              .read(extendedSettingsProvider.notifier)
              .setSettings(
                v == _none
                    ? s.copyWith(aiFailoverEnabled: false)
                    : s.copyWith(aiFailoverEnabled: true, aiFallbackBackend: v),
              );
        },
      ),
    );
  }

  /// Only what Ollama lists: a name typed or kept from another engine is
  /// never offered, so it can never be saved from here.
  Widget _modelDropdown(
    LocalAiTarget target,
    List<OllamaModel> installed,
    EngineLive? live,
  ) {
    final names = [for (final m in installed) m.name];
    final current = target.fallbackModel?.trim() ?? '';
    final listed = ModelCatalog.isInstalled(current, names.toSet())
        ? names.firstWhere(
            (n) =>
                n == current ||
                n == '$current:latest' ||
                '$n:latest' == current,
            orElse: () => current,
          )
        : null;
    final ollamaDown = live?.up[LocalAiBackend.ollama] == false;
    final String? why = names.isNotEmpty
        ? null
        : ollamaDown
        ? context.l10n.rtOllamaDown
        : live == null
        ? null
        : context.l10n.rtOllamaEmpty;
    return _labelled(
      context.l10n.rtOllamaModel,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: const ValueKey('route-reserve-model'),
            initialValue: listed,
            isExpanded: true,
            style: settingsInputText,
            dropdownColor: HudTheme.panel,
            iconEnabledColor: Colors.white70,
            decoration: settingsInputDecoration(),
            hint: Text(
              context.l10n.rtPickInstalled,
              style: TextStyle(color: Colors.white60, fontSize: 13),
            ),
            items: [
              for (final n in names)
                DropdownMenuItem(
                  value: n,
                  child: Row(
                    children: [
                      ModelMark(model: n, gap: 8),
                      Flexible(child: Text(n, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                ),
            ],
            onChanged: names.isEmpty
                ? null
                : (v) {
                    if (v == null) return;
                    _setReserveModel(v);
                  },
          ),
          if (why != null) ...[
            const SizedBox(height: 6),
            Text(why, style: SettingsText.detail),
          ],
        ],
      ),
    );
  }

  /// The reserve asks Ollama for a model it does not list: said here, with
  /// the first installed model one tap away. The choice is not made for
  /// the user — a model silently swapped is a model nobody chose.
  List<Widget> _missingModel(
    String model,
    String primaryLabel,
    List<OllamaModel> installed,
  ) {
    final what = model.isEmpty
        ? context.l10n.rtNoReserveModel(primaryLabel)
        : context.l10n.rtOllamaLacks(model);
    return [
      const SizedBox(height: 10),
      SettingsWarning(
        context.l10n.rtMissingWarn(what, primaryLabel),
        boxed: true,
      ),
      if (installed.isNotEmpty) ...[
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: SettingsAction(
            label: context.l10n.rtUseModel(installed.first.name),
            icon: AppIcons.check,
            weight: ActionWeight.primary,
            onPressed: () => _setReserveModel(installed.first.name),
          ),
        ),
      ],
    ];
  }

  void _setReserveModel(String name) {
    final s = ref.read(extendedSettingsProvider);
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(s.copyWith(aiFallbackModel: name));
  }

  // ── «Prova» ─────────────────────────────────────────────────────────

  Widget _probeRow(_Hop hop, String url, String? model) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [_probeButton(hop, url, model), ..._probeResult(hop, url, model)],
  );

  Widget _probeButton(_Hop hop, String url, String? model) {
    final busy = _probing.contains(hop);
    return SettingsAction(
      label: busy ? context.l10n.rtTrying : context.l10n.rtTry,
      icon: AppIcons.network,
      busy: busy,
      onPressed: () => _probe(hop, url, model),
    );
  }

  List<Widget> _probeResult(_Hop hop, String url, String? model) {
    final result = _probes[hop];
    if (result == null || _probedFor[hop] != '$url|$model') return const [];
    return [
      const SizedBox(height: 6),
      Text(
        result.message,
        style: TextStyle(
          fontSize: 12,
          height: 1.35,
          color: result.ok ? Colors.white70 : SettingsText.errorColor,
        ),
      ),
    ];
  }

  /// A real token, not just the port: a server can list its models and
  /// fail every generation (ds4, 2026-09-16).
  Future<void> _probe(_Hop hop, String url, String? model) async {
    setState(() {
      _probing.add(hop);
      _probes.remove(hop);
    });
    final result = await ref
        .read(ollamaServiceFactoryProvider)(url)
        .probeGeneration(modelOverride: model);
    if (!mounted) return;
    setState(() {
      _probing.remove(hop);
      _probes[hop] = result;
      _probedFor[hop] = '$url|$model';
    });
  }

  /// Starts or stops the reserve through the engine controller, which
  /// keeps one action at a time per engine and reads the engines again
  /// once it is done. «Ferma» asks first where §5.2 says so (when the
  /// reserve has work), like every other stop of an engine; «Avvia» never
  /// asks. The outcome lands under the button, red when it failed.
  Future<void> _startStop(
    ExtendedAppSettings settings,
    LocalAiBackend engine, {
    required bool start,
  }) async {
    final controller = ref.read(engineControllerProvider.notifier);
    if (!start) {
      final go = await confirmEngineStop(
        context,
        engine: engine,
        work: ref.read(engineRunningWorkProvider)(engine),
        settings: settings,
      );
      if (!go || !mounted) return;
    }
    setState(() {
      _serverMessage = start
          ? context.l10n.rtStarting(LocalAiPresets.label(engine))
          : null;
      _serverOk = true;
    });
    final r = start
        ? await controller.start(engine)
        : await controller.stop(engine);
    if (!mounted) return;
    setState(() {
      _serverMessage = r.message;
      _serverOk = r.ok || r.cancelled;
    });
  }

  // ── last hand-over ──────────────────────────────────────────────────

  Widget _lastFailover() {
    final e = ref.watch(lastFailoverProvider);
    if (e == null) {
      return _note(context.l10n.rtNoFailover);
    }
    String two(int n) => n.toString().padLeft(2, '0');
    final when =
        '${two(e.at.day)}/${two(e.at.month)} ${two(e.at.hour)}:${two(e.at.minute)}';
    final from = LocalAiPresets.labelForUrl(e.fromUrl);
    final to = LocalAiPresets.labelForUrl(e.toUrl);
    final outcome = e.outcome == FailoverOutcome.served
        ? context.l10n.rtServed(to, e.toModel)
        : context.l10n.rtFailed(to, e.failure ?? context.l10n.rtDidNotAnswer);
    final failed = e.outcome == FailoverOutcome.failed;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: (failed ? HudTheme.danger : Colors.white).withValues(
          alpha: failed ? 0.08 : 0.04,
        ),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.rtLastFailover(when),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.rtFromDown(from, e.cause, outcome),
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: failed
                  ? SettingsText.errorColor
                  : Colors.white.withValues(alpha: 0.75),
            ),
          ),
        ],
      ),
    );
  }

  // ── who answers ─────────────────────────────────────────────────────

  Widget _whoAnswers(
    ExtendedAppSettings settings,
    LocalAiTarget target,
    LocalAiBackend primary,
  ) {
    String describe(LocalAiTarget t) {
      final model = t.model?.trim() ?? '';
      return '${EngineFamily.labelForUrl(t.baseUrl)} · '
          '${model.isEmpty ? 'nessun modello scelto' : model}';
    }

    // labelForUrl returns the URL for a custom address: the preset name
    // reads better there.
    final global = primary == LocalAiBackend.custom
        ? '${LocalAiPresets.label(primary)} · ${target.model ?? 'nessun modello scelto'}'
        : describe(target);
    final agents = {
      for (final a in (widget.registry ?? AgentRegistry()).agents) a.id: a,
    };
    final overrides = [
      for (final e in settings.agentModelOverrides.entries)
        if (agents[e.key] != null)
          (
            agentLabelIt(agents[e.key]!).$1,
            LocalAiPresets.resolveForAgent(
              ds4ModelId: settings.ds4ModelId,
              agentId: e.key,
              overrides: settings.agentModelOverrides,
              presetId: settings.aiBackendPreset,
              customEndpoint: settings.ollamaEndpoint,
              ollamaModel: settings.ollamaModelName,
              customModelName: settings.customModelName,
              fallbackBackendId: settings.aiFallbackBackend,
              fallbackModel: settings.aiFallbackModel,
            ),
          ),
    ];
    // Who reads attached images: the reader card's own rule, in its words.
    final reading = ref.watch(readingStatusProvider);

    return Column(
      key: const ValueKey('route-who-answers'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.l10n.rtWhoAnswers, style: SettingsText.cardTitle),
        const SizedBox(height: 8),
        _answerRow(
          AppIcons.send,
          context.l10n.rtChatAgent,
          global,
          model: target.model,
        ),
        _answerRow(
          AppIcons.agents,
          context.l10n.rtBackground,
          global,
          model: target.model,
          // «Modelli per agente» sta nella scheda Agente: col solo nome della
          // sezione lo si cercava qui, nella scheda del motore.
          note: overrides.isEmpty
              ? context.l10n.rtPlannerNone(kSettingsAgentModels)
              : context.l10n.rtPlannerSome,
        ),
        for (final (name, t) in overrides)
          _answerRow(null, name, describe(t), model: t.model, indent: true),
        _answerRow(
          AppIcons.fileImage,
          context.l10n.rtImages,
          reading.routeValue,
          model: reading.routeModel,
          warning: reading.routeWarning,
        ),
      ],
    );
  }

  Widget _answerRow(
    IconData? icon,
    String label,
    String value, {
    String? model,
    String? note,
    String? warning,
    bool indent = false,
  }) {
    return Padding(
      padding: EdgeInsets.only(top: 6, left: indent ? 22 : 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 18,
            child: icon == null
                ? Icon(
                    AppIcons.handOver,
                    size: 13,
                    color: Colors.white.withValues(alpha: 0.6),
                  )
                : Icon(
                    icon,
                    size: 14,
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
          ),
          const SizedBox(width: 6),
          // La colonna delle etichette cresce col testo, e uno stacco la
          // separa dal valore: a 1,3 «Compiti in background» riempiva i suoi
          // 170 px e toccava «DwarfStar (DS4) · …» accanto.
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(indent ? 148 : 170),
            child: Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The logo of the model that answers, on the first line.
                    Padding(
                      padding: const EdgeInsets.only(top: 1.5),
                      child: ModelMark(model: model, size: 14, gap: 6),
                    ),
                    Flexible(
                      child: Text(
                        value,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
                if (note != null)
                  Text(note, style: SettingsText.detail.copyWith(height: 1.35)),
                if (warning != null) ...[
                  const SizedBox(height: 2),
                  SettingsWarning(warning),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── bits ────────────────────────────────────────────────────────────

  /// Between the two stops side by side: the arrow, and when it is taken.
  Widget _handOverArrow() => Padding(
    padding: const EdgeInsets.fromLTRB(8, 20, 8, 0),
    child: Column(
      children: [
        Icon(
          AppIcons.arrowRight,
          size: 20,
          color: Colors.white.withValues(alpha: 0.75),
        ),
        const SizedBox(height: 6),
        Text(
          context.l10n.rtIfNoAnswer,
          textAlign: TextAlign.center,
          style: SettingsText.detail,
        ),
      ],
    ),
  );

  Widget _handOverLine() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 6, 0, 6),
    child: Row(
      children: [
        Icon(
          AppIcons.handOver,
          size: 15,
          color: Colors.white.withValues(alpha: 0.6),
        ),
        const SizedBox(width: 8),
        Text(context.l10n.rtIfNoAnswer, style: SettingsText.detail),
      ],
    ),
  );

  /// [engine]'s pill, in the words of its engine card: what the engine
  /// controller is doing to it first («Riavvio…» while DS4 still answers,
  /// then while its port is closed), then the probe.
  Widget _enginePill(LocalAiBackend engine, EngineLive? live) {
    final activity = ref.watch(
      engineControllerProvider.select((s) => s.activityOf(engine)),
    );
    final up = live?.up[engine];
    if (activity != null) {
      return engineStatePill(
        engineStateOf(engine, up: up, activity: activity),
        context.l10n,
      );
    }
    return _upPill(up, probed: live != null);
  }

  Widget _upPill(bool? up, {required bool probed}) {
    if (!probed) {
      return StatusPill(label: context.l10n.rtChecking, tone: StatusTone.busy);
    }
    return switch (up) {
      true => StatusPill(label: context.l10n.mpOn, tone: StatusTone.ok),
      false => StatusPill(label: context.l10n.mpOff, tone: StatusTone.idle),
      null => const StatusPill(label: '—', tone: StatusTone.idle),
    };
  }

  static const _monoStyle = TextStyle(
    color: Colors.white70,
    fontSize: 12,
    fontFamily: 'monospace',
  );

  Widget _mono(String text) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _monoStyle,
    ),
  );

  /// A hop's model, [text], with the logo of [model]'s maker before it: the
  /// brain for a blank name or one with no known maker, as the tiles'
  /// «Modello» row, so the name starts in one place for every model.
  Widget _modelLine(String text, String? model) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Row(
      children: [
        ModelMark(
          model: model,
          size: 14,
          gap: 6,
          fallback: Icon(
            AppIcons.brain,
            size: 14,
            color: Colors.white.withValues(alpha: 0.6),
          ),
        ),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _monoStyle,
          ),
        ),
      ],
    ),
  );

  Widget _note(String text) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(AppIcons.info, size: 14, color: Colors.white.withValues(alpha: 0.6)),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: SettingsText.helper)),
    ],
  );

  Widget _labelled(String label, Widget field) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: SettingsText.fieldLabel),
        const SizedBox(height: 6),
        field,
      ],
    ),
  );
}

/// One hop of the route: its number, role, engine and health.
class _HopBox extends StatelessWidget {
  const _HopBox({
    super.key,
    required this.number,
    required this.eyebrow,
    this.mark,
    required this.title,
    required this.pill,
    required this.children,
  });

  final int number;
  final String eyebrow;

  /// The official logo of the hop's engine ([EngineMark]), before its name.
  /// A reserve is never Personalizzato, so its three logos appear only on
  /// the primary hop.
  final Widget? mark;
  final String title;
  final Widget pill;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.09),
            Colors.white.withValues(alpha: 0.03),
          ],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: HudTheme.accent.withValues(alpha: 0.18),
                ),
                child: Text(
                  '$number',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                eyebrow,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 10.5,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 10),
              ?mark,
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              pill,
            ],
          ),
          ...children,
        ],
      ),
    );
  }
}
