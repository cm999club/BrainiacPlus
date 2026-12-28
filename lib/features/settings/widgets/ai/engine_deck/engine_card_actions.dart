import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/providers/ai_settings_providers.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/services/ollama_service.dart';
import '../../../../../core/services/ollama_service_control.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../models/extended_settings.dart';
import '../../../providers/ds4_providers.dart';
import '../../../providers/engine_checks_provider.dart';
import '../../../providers/engine_controller.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/local_server_providers.dart';
import '../../../providers/ollama_service_providers.dart';
import '../../../screens/pages/engine_log_page.dart';
import '../../../services/endpoint_validator.dart';
import '../../../services/model_catalog.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import '../engine_confirm.dart';
import '../engine_lifecycle_actions.dart';
import '../model_params/model_params_text.dart' show engineShortName;

/// The actions of the engine looked at, and what they said (spec
/// 2026-11-21-engine-deck, §2.1.4-5 and §5):
///
/// - «Usa questo motore», on an engine not in use: it makes it the engine
///   in use and starts nothing (the card says at once if it is off, and
///   offers Avvia); with work running it asks first;
/// - Avvia, Ferma and Riavvia through the engine controller
///   ([EngineLifecycleActions]), or why there are none;
/// - «Log», for an engine with a log here, with DS4's error count;
/// - «Prova la connessione», with a result per engine ([engineChecksProvider]).
///
/// Under them the controller's last outcome, the check's result and, for
/// the engine in use while it is down, where the next message goes.
///
/// Keys: `engine.use`, `engine.log`, `engine.log.badge`, `engine.check`,
/// `engine.check.result` and `engine.note`.
class EngineCardActions extends ConsumerWidget {
  const EngineCardActions({
    super.key,
    required this.engine,
    this.customAddress,
    this.offerUse = true,
    this.service = true,
  });

  final LocalAiBackend engine;

  /// False where a tap on a model already uses its engine (Ollama's list):
  /// a second «Usa» beside it would ask which of the two counts.
  final bool offerUse;

  /// False off Linux, where the app starts no engine: the card above says
  /// how each is installed and opened.
  final bool service;

  /// Personalizzato's address being typed: the one «Prova la connessione»
  /// tests, and whose «Salva» takes the primary weight.
  final TextEditingController? customAddress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(extendedSettingsProvider);
    final inUse = LocalAiPresets.parse(settings.aiBackendPreset) == engine;
    final checks = ref.read(engineChecksProvider.notifier);
    // A result holds for what it tested: another model, another saved
    // address, and it is gone (also one still running).
    ref.listen(
      extendedSettingsProvider.select((s) => engineCheckTarget(s, engine)),
      (previous, next) {
        if (previous != next) checks.forget(engine);
      },
    );
    final check = ref.watch(engineChecksProvider.select((m) => m[engine]));
    final cannot = service ? _whyNoButtons(context, ref) : null;
    final lifecycle = service && cannot == null && _controllable(ref);
    final log = service && engineHasLog(ref, engine);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (cannot != null) ...[
          Text(cannot, style: SettingsText.helper),
          const SizedBox(height: 10),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            // The action of the card, on its own: not one of a group.
            if (!inUse && offerUse) _useButton(context, ref, settings),
            if (lifecycle)
              ActionGroup(
                key: const ValueKey('engine.group.server'),
                label: context.l10n.abServer,
                children: [
                  EngineLifecycleActions(engine: engine, inUse: inUse),
                ],
              ),
            ActionGroup(
              key: const ValueKey('engine.group.tools'),
              label: context.l10n.abTools,
              children: [
                if (log) _logButton(context, ref),
                SettingsAction(
                  key: const ValueKey('engine.check'),
                  label: check?.busy ?? false
                      ? context.l10n.ecaTrying
                      : context.l10n.ecaTryConn,
                  icon: AppIcons.network,
                  iconColor: HudTheme.ok,
                  busy: check?.busy ?? false,
                  onPressed: () {
                    final target = engineCheckTarget(
                      ref.read(extendedSettingsProvider),
                      engine,
                      typedAddress: customAddress?.text,
                    );
                    checks.run(engine, url: target.url, model: target.model);
                  },
                ),
              ],
            ),
          ],
        ),
        _Under(engine: engine),
        if (check?.result case final result?) ...[
          const SizedBox(height: 10),
          Text(
            result,
            key: const ValueKey('engine.check.result'),
            style: TextStyle(
              color: check!.failed ? SettingsText.errorColor : Colors.white70,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
        if (inUse) _DownNote(engine: engine),
      ],
    );
  }

  /// Whether the controller starts and stops [engine] here: DS4 and Qwen
  /// with their script, Ollama with its service, never Personalizzato.
  bool _controllable(WidgetRef ref) {
    if (engine == LocalAiBackend.ollama) {
      return ref.watch(ollamaUnitProvider).valueOrNull == OllamaUnit.present;
    }
    return ref.watch(engineControllerProvider.notifier).canControl(engine);
  }

  /// Why [engine] has no Avvia, Ferma and Riavvia here, in place of them;
  /// null when it has them, or when there is nothing to say (Personalizzato,
  /// Ollama's unit not read yet).
  String? _whyNoButtons(BuildContext context, WidgetRef ref) {
    switch (engine) {
      case LocalAiBackend.ds4:
        if (ref.watch(ds4ControlAvailableProvider)) return null;
        return ref.watch(ds4ControlServiceProvider).unavailableReason ??
            context.l10n.ecaDs4NoControl;
      case LocalAiBackend.llamacpp:
        if (_controllable(ref)) return null;
        return context.l10n.ecaNoQwenctl;
      case LocalAiBackend.ollama:
        return switch (ref.watch(ollamaUnitProvider).valueOrNull) {
          OllamaUnit.missing => context.l10n.ecaStartAsInstalled(
            OllamaServiceControl.missingNote,
          ),
          OllamaUnit.masked => OllamaServiceControl.maskedNote,
          OllamaUnit.present =>
            _anotherOllama(ref) ? OllamaServiceControl.notTheServiceNote : null,
          null => null,
        };
      case LocalAiBackend.custom:
        return null;
    }
  }

  /// Ollama answers while its system service is stopped: the Ollama on the
  /// port is another one, which the app neither stops nor restarts. Asked
  /// only while Ollama answers.
  bool _anotherOllama(WidgetRef ref) {
    final up = ref.watch(
      enginesLiveProvider.select(
        (l) => l.valueOrNull?.isUp(LocalAiBackend.ollama) ?? false,
      ),
    );
    if (!up) return false;
    final state = ref.watch(ollamaServiceStateProvider).valueOrNull;
    return state != null && OllamaServiceControl.isDown(state.active);
  }

  /// «Usa questo motore»: the action of the card, unless Personalizzato's
  /// «Salva» is there (a new address, lost without it). Personalizzato
  /// waits for a saved address.
  Widget _useButton(
    BuildContext context,
    WidgetRef ref,
    ExtendedAppSettings settings,
  ) {
    final saved = settings.ollamaEndpoint?.trim() ?? '';
    // Personalizzato waits for a saved address: there is no server to use.
    final waits = engine == LocalAiBackend.custom && saved.isEmpty;
    Widget button(ActionWeight weight) {
      final action = SettingsAction(
        key: const ValueKey('engine.use'),
        label: context.l10n.ecaUseThis,
        icon: AppIcons.radioOn,
        weight: weight,
        onPressed: waits ? null : () => _use(context, ref),
      );
      if (!waits) return action;
      return Tooltip(message: context.l10n.ecaSaveFirst, child: action);
    }

    final typed = customAddress;
    if (engine != LocalAiBackend.custom || typed == null) {
      return button(ActionWeight.primary);
    }
    // A new address typed: its «Salva» is the action of the card.
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: typed,
      builder: (context, value, _) {
        final text = value.text.trim();
        final normalized =
            EndpointValidator().validate(text).normalized ?? text;
        return button(
          normalized == saved ? ActionWeight.primary : ActionWeight.secondary,
        );
      },
    );
  }

  /// Makes [engine] the engine in use, asking first while work runs: from
  /// the next request it goes to [engine]. Nothing starts, and no model
  /// moves.
  Future<void> _use(BuildContext context, WidgetRef ref) async {
    // The container, not the ref: the page may close while the dialog is
    // open, and the choice confirmed still counts.
    final container = ProviderScope.containerOf(context, listen: false);
    final work = container.read(allRunningWorkProvider)();
    if (work.isNotEmpty) {
      final label = LocalAiPresets.label(engine);
      final go = await confirmEngineAction(
        context,
        title: context.l10n.ecaUseQ(label),
        lead: context.l10n.ecaUseLead(label),
        work: work,
        confirmLabel: context.l10n.ecaUse,
      );
      if (!go) return;
    }
    await container
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          container
              .read(extendedSettingsProvider)
              .copyWith(aiBackendPreset: engine.name),
        );
  }

  /// «Log», with DS4's errors on it: their count on a badge, and said to
  /// Orca with the button.
  Widget _logButton(BuildContext context, WidgetRef ref) {
    final button = SettingsAction(
      key: const ValueKey('engine.log'),
      label: 'Log',
      icon: AppIcons.terminal,
      weight: ActionWeight.quiet,
      onPressed: () => EngineLogPage.open(context, engine),
    );
    final errors = engine == LocalAiBackend.ds4
        ? ref.watch(ds4RecentErrorsProvider).valueOrNull?.length ?? 0
        : 0;
    if (errors == 0) return button;
    return MergeSemantics(
      child: Semantics(
        value: context.l10n.ecaLogErrors(errors),
        child: Badge(
          key: const ValueKey('engine.log.badge'),
          label: ExcludeSemantics(child: Text('$errors')),
          backgroundColor: HudTheme.danger,
          child: button,
        ),
      ),
    );
  }
}

/// The controller's last start, stop or restart of the engine, under the
/// buttons.
class _Under extends ConsumerWidget {
  const _Under({required this.engine});

  final LocalAiBackend engine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final has = ref.watch(
      engineControllerProvider.select((s) => s.lastOf(engine) != null),
    );
    if (!has) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: EngineOutcomeLine(engine: engine),
    );
  }
}

/// For the engine in use while it is down: where the next message goes.
/// Red when the chat does not answer at all, grey when the reserve takes
/// it.
class _DownNote extends ConsumerWidget {
  const _DownNote({required this.engine});

  final LocalAiBackend engine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(enginesLiveProvider).valueOrNull;
    final bool? up = engine == LocalAiBackend.custom
        ? ref.watch(customEngineLiveProvider).valueOrNull
        : live?.isUp(engine);
    if (up != false || live == null) return const SizedBox.shrink();
    final settings = ref.watch(extendedSettingsProvider);
    final note = _text(context, ref, settings, live.isUp);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        note.text,
        key: const ValueKey('engine.note'),
        style: TextStyle(
          color: note.red
              ? SettingsText.errorColor
              : Colors.white.withValues(alpha: 0.6),
          fontSize: 12,
          height: 1.4,
        ),
      ),
    );
  }

  /// Where the next message goes, from the real reserve
  /// (`settings.aiTarget`): red only when the chat does not answer at all —
  /// the passage to the reserve turned off, or the reserve down too — grey
  /// when the reserve takes it, naming it. Ollama has one as well, DS4 by
  /// default.
  ({String text, bool red}) _text(
    BuildContext context,
    WidgetRef ref,
    ExtendedAppSettings settings,
    bool Function(LocalAiBackend) isUp,
  ) {
    if (engine == LocalAiBackend.custom) {
      return (text: context.l10n.ecaNoAnswer, red: true);
    }
    final t = context.l10n;
    final name = engineShortName(engine, t);
    final ollama = engine == LocalAiBackend.ollama;
    // Ollama's service stopped is «fermo», and starts from its card; with
    // no service, all that is known is that it does not answer.
    final service =
        ollama &&
        ref.watch(ollamaUnitProvider).valueOrNull == OllamaUnit.present;
    final down = !ollama
        ? t.ecaIsOff(name)
        : service
        ? t.ecaOllamaStopped
        : t.ecaOllamaDown;
    final start = service ? t.ecaWithStart : '';
    final target = settings.aiTarget;
    final reserveUrl = target.fallbackBaseUrl;
    if (reserveUrl == null) {
      return (text: t.ecaNoReserve(down, start), red: true);
    }
    final reserve = LocalAiPresets.backendForUrl(reserveUrl);
    final other = engineShortName(reserve, t);
    if (!settings.aiFailoverEnabled) {
      return (text: t.ecaFailoverOff(down, other, start), red: true);
    }
    if (!isUp(reserve)) {
      return (
        text: ollama && !service
            ? t.ecaBothDownNeither(down, other)
            : t.ecaBothDown(down, other),
        red: true,
      );
    }
    // Only an Ollama reserve can lack its model (fallbackMissing).
    final installed =
        ref
            .watch(ollamaAvailableModelsProvider(LocalAiPresets.ollamaBaseUrl))
            .valueOrNull ??
        const <OllamaModel>[];
    if (ModelCatalog.fallbackMissing(target, installed)) {
      final model = target.fallbackModel?.trim() ?? '';
      return (
        text: model.isEmpty
            ? t.ecaNoReserveModel(down, other)
            : t.ecaReserveModelMissing(down, other, model),
        red: true,
      );
    }
    if (engine != LocalAiBackend.llamacpp) {
      return (text: t.ecaMovesTo(down, other, start), red: false);
    }
    final qwenctl = ref
        .watch(engineControllerProvider.notifier)
        .canControl(LocalAiBackend.llamacpp);
    return (
      text:
          '${t.ecaQwenOff(other)}'
          '${qwenctl ? t.ecaOneBigModel : ''}',
      red: false,
    );
  }
}
