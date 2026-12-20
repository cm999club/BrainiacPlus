import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/image_engine/comfy_graphs.dart' show kTrialPrompt;
import '../../../../../core/image_engine/comfy_state.dart';
import '../../../../../core/image_engine/io/comfy_container.dart';
import '../../../../../core/model_catalog/fit.dart';
import '../../../../../core/model_catalog/machine_profile.dart'
    show SoftwareFacts;
import '../../../../../core/model_catalog/model_catalog_entry.dart';
import '../../../../../core/model_catalog/recipe_state.dart';
import '../../../../../core/services/comfyui_client.dart';
import '../../../../../core/services/engine_live.dart' show GpuFreeAction;
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../models/extended_settings.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/image_engine_controller.dart';
import '../../../providers/image_engine_providers.dart';
import '../../../providers/image_models_providers.dart';
import '../../../providers/image_trial_controller.dart';
import '../../../providers/machine_providers.dart';
import '../../../screens/pages/comfy_log_page.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import '../engine_confirm.dart';
import '../gpu_block_note.dart';
import 'comfy_info.dart';
import 'trial_panel.dart';

/// Il comando che avvia ComfyUI, come testo semplice da copiare.
const comfyUiStartCommand = 'docker compose -f ~/ai/compose/comfy.yml up -d';

/// La riga prima del comando.
const comfyStartCommandLead = 'Per avviarlo, nel terminale:';

/// What Ferma and Riavvia say of ComfyUI's work before they act (spec §8.3,
/// ruling R63), the one rule of both; [verb] is «fermarlo» or
/// «riavviarlo»:
///
/// - jobs in its [queue] (a browser's too): «ComfyUI sta lavorando (1 in
///   corso, 2 in attesa): fermarlo li interrompe.»;
/// - a queue the app could not read (null): its `/queue` over the cap or
///   too slow, or the port silent while the container runs («Si avvia»),
///   so ComfyUI may be at work all the same: «La app non vede cosa sta
///   facendo ComfyUI: fermarlo può interrompere un lavoro in corso.»;
/// - null only for a queue read, and empty: nothing to say.
String? comfyWorkNote(
  ({int running, int pending})? queue, {
  required bool restart,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (queue == null) return restart ? t.ccUnseenRestart : t.ccUnseenStop;
  final jobs = queue.running + queue.pending;
  if (jobs == 0) return null;
  final words = comfyQueueWords(queue, t);
  return restart
      ? t.ccWorkingRestart(words, jobs)
      : t.ccWorkingStop(words, jobs);
}

/// Riavvia, the one routine of the card and of the GGUF note: always asks,
/// and always says it updates ComfyUI from the Internet and takes minutes
/// (spec §8.3, ruling R38); jobs in ComfyUI's queue are named, and a queue
/// the app cannot read is said ([comfyWorkNote]). Then the controller
/// restarts it and what the card says is read again. [onConfirmed] runs
/// when the person said yes, before the restart. False when they did not.
Future<bool> comfyRestartAsking(
  BuildContext context,
  ProviderContainer container, {
  VoidCallback? onConfirmed,
}) async {
  final queue = container.read(comfyLiveProvider).valueOrNull?.queue;
  final go = await confirmEngineAction(
    context,
    title: context.l10n.ccRestartQ,
    lead: context.l10n.ccRestartLead,
    note: comfyWorkNote(queue, restart: true, l10n: context.l10n),
    confirmLabel: context.l10n.ccRestart,
  );
  if (!go) return false;
  onConfirmed?.call();
  await container.read(imageEngineControllerProvider.notifier).restart();
  comfyReadAgainAfterAction(container);
  return true;
}

/// What every action of the card reads again, besides what the controller
/// reads again itself (ComfyUI, its loaders, the GPU): its templates and its
/// nodes, which do not read themselves again after ComfyUI restarts, and
/// what Docker says of the container and of its log. Through the container:
/// the card may be gone when the action ends.
void comfyReadAgainAfterAction(ProviderContainer container) {
  for (final read in <ProviderOrFamily>[
    comfyTemplatesProvider,
    comfyNodeFactsProvider,
    comfyContainerLookupProvider,
    comfyLogErrorsProvider,
  ]) {
    container.invalidate(read);
  }
}

/// «Controlla di nuovo»: all that the card says of ComfyUI, read again —
/// ComfyUI and its port, its templates and nodes, its loaders and the
/// models folder, Docker and the log, ~/ai and whether comfy.yml is there.
void comfyReadAllAgain(ProviderContainer container) {
  comfyReadAgainAfterAction(container);
  for (final read in <ProviderOrFamily>[
    comfyLiveProvider,
    comfySetupProvider,
    comfyStatsProvider,
    comfyLoadersProvider,
    comfyExposedProvider,
    comfyComposePublishesProvider,
    comfyComposeExistsProvider,
    modelFolderIndexProvider,
  ]) {
    container.invalidate(read);
  }
}

/// The actions of the big card of ComfyUI, and what they said (spec
/// 2026-11-23-image-engine-deck, §7.4-5, §8.2-3):
///
/// - Avvia, or Ferma and Riavvia, through the one image engine controller,
///   only for our container at the address's port ([comfyControl]); in
///   their place why not, and, while ComfyUI is silent without a container
///   or with Docker not answering, the command to copy;
/// - «Libera la VRAM» while ComfyUI answers; «Log» where there is one to
///   read (the container the card drives, or ComfyUI answering), with the
///   errors of the container's log since its last start on a badge; «Apri
///   ComfyUI» while it answers; «Controlla di nuovo»; «Non usare», back to
///   «Nessuno».
/// - Ferma asks first when ComfyUI's queue holds jobs (a browser's too), or
///   when the app cannot read it (ruling R63); Riavvia always asks, and
///   says it updates ComfyUI from the Internet (spec §8.3, ruling R38).
/// - «Prova», the recipe for the app through the one trial controller
///   (spec §14), with the fixed prompt under it and, while it waits, why
///   ([_TrialAction]).
///
/// While the controller acts, one busy button with its activity, whatever
/// the probe says; during a start or a restart, the minutes it has taken
/// and why it is long.
/// Under them, the controller's last outcome, then the last trial
/// ([TrialPanel]), whichever «Prova» started it. Every action reads the
/// templates and the nodes again ([comfyReadAgainAfterAction]).
///
/// Pressed from the keyboard, a button that gives way to the busy one
/// leaves the focus on the actions, and the focus comes back to the first
/// button when the controller is done. Orca hears the start of an action
/// and how it ended, announced: on Linux it hears nothing else.
///
/// Keys: `image.engine.start`, `.stop`, `.restart`, `.busy`, `.free`,
/// `.log`, `.log.badge`, `.open`, `.recheck`, `.unuse`, `.why`,
/// `.commands`, `.elapsed`, `.outcome`, `.trial`, `.trial.prompt`,
/// `.trial.why` and `.trial.block`.
class ComfyCardActions extends ConsumerStatefulWidget {
  const ComfyCardActions({super.key});

  @override
  ConsumerState<ComfyCardActions> createState() => _ComfyCardActionsState();
}

class _ComfyCardActionsState extends ConsumerState<ComfyCardActions> {
  /// Around the buttons: holds the focus while the one pressed gives way.
  /// Never a Tab stop of its own.
  final _area = FocusNode(
    debugLabel: 'image-engine.actions',
    skipTraversal: true,
  );

  /// The first button of the row («Avvia», «Ferma» or «Libera la VRAM»):
  /// where the focus goes back.
  final _lead = FocusNode(debugLabel: 'image-engine.lead');

  @override
  void initState() {
    super.initState();
    _area.addListener(_backToTheButtons);
  }

  @override
  void dispose() {
    _area
      ..removeListener(_backToTheButtons)
      ..dispose();
    _lead.dispose();
    super.dispose();
  }

  /// The focus is on the actions, not on a button: once the controller is
  /// done, on to the row's first button.
  void _backToTheButtons() {
    if (!_area.hasPrimaryFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_area.hasPrimaryFocus) return;
      final acting = ref.read(imageEngineControllerProvider).activity != null;
      if (!acting && _lead.context != null) _lead.requestFocus();
    });
  }

  /// A button about to give way: the focus, when one of them had it, waits
  /// on the actions.
  void _hold() {
    if (_area.hasFocus) _area.requestFocus();
  }

  void _say(String text) {
    final view = View.maybeOf(context);
    if (view == null) return;
    unawaited(SemanticsService.sendAnnouncement(view, text, TextDirection.ltr));
  }

  /// What Orca hears when an action starts.
  static String _starting(ComfyActivity a, AppLocalizations t) => switch (a) {
    ComfyActivity.starting => t.ccSayStarting,
    ComfyActivity.stopping => t.ccSayStopping,
    ComfyActivity.restarting => t.ccSayRestarting,
    ComfyActivity.freeing => t.ccSayFreeing,
    ComfyActivity.repairing => t.ccSayRepairing,
  };

  @override
  Widget build(BuildContext context) {
    // From wherever an action starts (this card, a GPU note): Orca hears
    // what ComfyUI is doing, and how it ended.
    ref.listen(imageEngineControllerProvider.select((s) => s.activity), (
      before,
      now,
    ) {
      if (now != null && before == null) {
        _say(_starting(now, context.l10n));
      } else if (now == null && _area.hasPrimaryFocus) {
        _backToTheButtons();
      }
    });
    ref.listen(imageEngineControllerProvider.select((s) => s.last), (
      before,
      now,
    ) {
      if (now != null && !identical(before, now)) _say(now.message);
    });
    final endpoint = ref.watch(
      extendedSettingsProvider.select((s) => s.imageEndpoint),
    );
    final live = ref.watch(comfyLiveProvider).valueOrNull;
    final engine = ref.watch(imageEngineControllerProvider);
    final lookup = ref.watch(comfyContainerLookupProvider).valueOrNull;
    final answers = live?.answers;
    // What Docker said last: the probe's look while the port is silent,
    // else the card's own.
    final seen = live?.container ?? lookup;
    final state = comfyStateOf(
      answers: answers,
      container: live?.container,
      activity: engine.activity,
    );
    final refused = ComfyUiClient.refusalFor(endpoint) != null;
    final control = comfyControl(
      seen,
      endpoint: endpoint,
      answers: answers,
      l10n: ref.watch(appL10nProvider),
    );
    final commands =
        !refused &&
        answers == false &&
        (seen?.verdict == ContainerVerdict.missing ||
            seen?.verdict == ContainerVerdict.dockerUnavailable ||
            seen?.verdict == ContainerVerdict.noDocker);
    final restarts = state == ComfyState.dockerRestarts
        ? live?.container?.info
        : null;
    final activity = engine.activity;
    final since = engine.since;
    final last = engine.last;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (control.why case final why?) ...[
          Text(
            why,
            key: const ValueKey('image.engine.why'),
            style: SettingsText.helper,
          ),
          const SizedBox(height: 10),
        ],
        if (restarts != null) ...[
          Text(
            comfyRestartsLine(
              restarts,
              // Only where «Log» is offered (see the button below).
              pointsToLog: control.drives || answers == true,
            ),
            key: const ValueKey('image.engine.restarts'),
            style: SettingsText.helper,
          ),
          const SizedBox(height: 10),
        ],
        if (commands) ...[
          _Commands(
            endpoint: endpoint,
            docker: seen?.verdict != ContainerVerdict.noDocker,
          ),
          const SizedBox(height: 10),
        ],
        Focus(
          focusNode: _area,
          includeSemantics: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.end,
                children: [
                  if (_acting(activity, state, drives: control.drives)
                      case final acting when acting.isNotEmpty)
                    ActionGroup(
                      key: const ValueKey('image.engine.group.server'),
                      label: context.l10n.abServer,
                      children: acting,
                    ),
                  ActionGroup(
                    key: const ValueKey('image.engine.group.tools'),
                    label: context.l10n.abTools,
                    children: [
                      // A log to read: our container's, where the card
                      // drives it, or the server's own while ComfyUI
                      // answers.
                      if (control.drives || answers == true) _logButton(),
                      if (!refused && answers == true)
                        SettingsAction(
                          key: const ValueKey('image.engine.open'),
                          label: context.l10n.ccOpen,
                          icon: AppIcons.externalLink,
                          iconColor: HudTheme.violetSoft,
                          onPressed: () => ref.read(comfyPageOpenerProvider)(
                            comfyHomeUrl(endpoint),
                          ),
                        ),
                      SettingsAction(
                        key: const ValueKey('image.engine.recheck'),
                        label: context.l10n.ccCheckAgain,
                        icon: AppIcons.refresh,
                        weight: ActionWeight.quiet,
                        onPressed: () => comfyReadAllAgain(
                          ProviderScope.containerOf(context, listen: false),
                        ),
                      ),
                    ],
                  ),
                  // Apart, and quiet: it takes ComfyUI out of the app.
                  SettingsAction(
                    key: const ValueKey('image.engine.unuse'),
                    label: context.l10n.ccDontUse,
                    icon: AppIcons.radioOff,
                    weight: ActionWeight.quiet,
                    onPressed: _unuse,
                  ),
                ],
              ),
              // An address the loopback rule refuses asks ComfyUI nothing:
              // nothing to try either.
              if (!refused) ...[
                const SizedBox(height: 12),
                _TrialAction(
                  state: state,
                  acting: activity != null,
                  onTry: _try,
                ),
              ],
            ],
          ),
        ),
        if (since != null &&
            (activity == ComfyActivity.starting ||
                activity == ComfyActivity.restarting)) ...[
          const SizedBox(height: 10),
          _Elapsed(activity: activity!, since: since),
        ],
        if (last != null) ...[
          const SizedBox(height: 10),
          SelectableText(
            last.message,
            key: const ValueKey('image.engine.outcome'),
            style: TextStyle(
              color: last.ok
                  ? Colors.white.withValues(alpha: 0.6)
                  : SettingsText.errorColor,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
        const TrialPanel(),
      ],
    );
  }

  /// While the controller acts, its one busy button. Otherwise Avvia when
  /// ComfyUI is off, Ferma and Riavvia while it answers, starts by itself
  /// or Docker restarts it — only when the card drives the container — and
  /// «Libera la VRAM» while it answers.
  List<Widget> _acting(
    ComfyActivity? activity,
    ComfyState state, {
    required bool drives,
  }) {
    if (activity != null) {
      return [
        SettingsAction(
          key: const ValueKey('image.engine.busy'),
          label: activity.label,
          busy: true,
          onPressed: null,
        ),
      ];
    }
    final up = state == ComfyState.on;
    final stoppable =
        up ||
        state == ComfyState.launching ||
        state == ComfyState.dockerRestarts;
    return [
      if (drives && state == ComfyState.off)
        SettingsAction(
          key: const ValueKey('image.engine.start'),
          label: context.l10n.rtStart,
          icon: AppIcons.play,
          // ComfyUI is the image engine in use: off, starting it is the
          // action of the card.
          weight: ActionWeight.primary,
          focusNode: _lead,
          onPressed: _start,
        ),
      if (drives && stoppable) ...[
        SettingsAction(
          key: const ValueKey('image.engine.stop'),
          label: context.l10n.ccStop,
          icon: AppIcons.stop,
          iconColor: Color.lerp(HudTheme.danger, Colors.white, 0.35),
          focusNode: _lead,
          onPressed: _stop,
        ),
        SettingsAction(
          key: const ValueKey('image.engine.restart'),
          label: context.l10n.ccRestart,
          icon: AppIcons.refresh,
          iconColor: Color.lerp(HudTheme.amber, Colors.white, 0.2),
          onPressed: _restart,
        ),
      ],
      if (up)
        SettingsAction(
          key: const ValueKey('image.engine.free'),
          label: context.l10n.ccFreeVram,
          icon: AppIcons.memory,
          iconColor: HudTheme.violetSoft,
          focusNode: drives ? null : _lead,
          onPressed: _free,
        ),
    ];
  }

  /// «Log», with the errors of the container's log since its last start:
  /// their count on a badge, and said to Orca with the button.
  Widget _logButton() {
    final button = SettingsAction(
      key: const ValueKey('image.engine.log'),
      label: context.l10n.ccLog,
      icon: AppIcons.terminal,
      weight: ActionWeight.quiet,
      onPressed: () => ComfyLogPage.open(context),
    );
    final errors = ref.watch(comfyLogErrorsProvider).valueOrNull ?? 0;
    if (errors == 0) return button;
    return MergeSemantics(
      child: Semantics(
        value: context.l10n.ecaLogErrors(errors),
        child: Badge(
          key: const ValueKey('image.engine.log.badge'),
          label: ExcludeSemantics(child: Text('$errors')),
          backgroundColor: HudTheme.danger,
          child: button,
        ),
      ),
    );
  }

  /// The container, read now: the page may close while an action runs or a
  /// dialog is open, and the controller outlives it.
  ProviderContainer get _container =>
      ProviderScope.containerOf(context, listen: false);

  Future<void> _start() async {
    final container = _container;
    _hold();
    await container.read(imageEngineControllerProvider.notifier).start();
    comfyReadAgainAfterAction(container);
  }

  Future<void> _free() async {
    final container = _container;
    _hold();
    await container.read(imageEngineControllerProvider.notifier).freeVram();
    comfyReadAgainAfterAction(container);
  }

  /// «Prova»: [recipe] through the app's one trial controller, which goes
  /// on when the page closes; the button spins until it ends.
  void _try(ModelCatalogEntry recipe) {
    final container = _container;
    _hold();
    unawaited(container.read(imageTrialProvider.notifier).run(recipe));
  }

  /// Ferma: asks first when ComfyUI's queue holds jobs, naming them, or
  /// when the app cannot read it ([comfyWorkNote]); a queue read and empty
  /// asks nothing.
  Future<void> _stop() async {
    final container = _container;
    final queue = container.read(comfyLiveProvider).valueOrNull?.queue;
    final note = comfyWorkNote(queue, restart: false, l10n: context.l10n);
    if (note != null) {
      final keyboard = _area.hasFocus;
      final go = await confirmEngineAction(
        context,
        title: context.l10n.ccStopQ,
        lead: note,
        confirmLabel: context.l10n.ccStop,
      );
      if (!go) return;
      if (keyboard && mounted) _area.requestFocus();
    } else {
      _hold();
    }
    await container.read(imageEngineControllerProvider.notifier).stop();
    comfyReadAgainAfterAction(container);
  }

  /// Riavvia: the one routine of [comfyRestartAsking], here with the
  /// keyboard focus kept on the actions.
  Future<void> _restart() async {
    final keyboard = _area.hasFocus;
    await comfyRestartAsking(
      context,
      _container,
      onConfirmed: () {
        if (keyboard && mounted) _area.requestFocus();
      },
    );
  }

  /// «Non usare»: the image engine back to «Nessuno». A ComfyUI that runs
  /// keeps running; the app no longer asks it anything.
  void _unuse() {
    final settings = ref.read(extendedSettingsProvider);
    ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(
          settings.copyWith(imageBackend: ExtendedAppSettings.imageBackendNone),
        );
  }
}

/// «Prova» of the big card (spec 2026-11-23-image-engine-deck, §7.4, §14):
/// it tries the recipe for the app, with the fixed prompt under it. While
/// it waits it says why, in this order: ComfyUI does not answer, as its
/// pill says it ([trialWaitsFor]); a name written by hand, or no recipe;
/// what ComfyUI's software lacks for it (as «Usa» says it, once ComfyUI's
/// own facts are read); the pill and the trial's plan ([trialCheckOf]),
/// with the note that frees the GPU for a recipe that fits only «a motore
/// fermo». It spins while any trial runs, whichever button started it:
/// one at a time. Nothing while the image engine controller acts: its busy
/// button says so, and it would refuse the trial.
class _TrialAction extends ConsumerStatefulWidget {
  const _TrialAction({
    required this.state,
    required this.acting,
    required this.onTry,
  });

  /// ComfyUI's state, as its pill says it.
  final ComfyState state;

  /// The image engine controller starts, stops, restarts, frees or repairs
  /// ComfyUI.
  final bool acting;

  final void Function(ModelCatalogEntry recipe) onTry;

  @override
  ConsumerState<_TrialAction> createState() => _TrialActionState();
}

class _TrialActionState extends ConsumerState<_TrialAction> {
  /// What the GPU note's button said, while the note is there: a stop of
  /// DS4 or Qwen, an Ollama model taken out, whose outcomes this card does
  /// not show otherwise.
  ({bool ok, String message})? _freed;

  @override
  Widget build(BuildContext context) {
    final running = ref.watch(
      imageTrialProvider.select((s) => trialUnderWay(s.phase)),
    );
    final model = ref.watch(
      extendedSettingsProvider.select((s) => s.imageModel.trim()),
    );
    final recipe = recipeForImageModel(model);
    final TrialCheck check;
    if (running || widget.acting) {
      check = TrialCheck.waits;
    } else if (widget.state != ComfyState.on) {
      check = TrialCheck.because(trialWaitsFor(widget.state, context.l10n));
    } else if (recipe == null) {
      check = TrialCheck.because(
        model.isEmpty
            ? context.l10n.trialChooseRecipe
            : context.l10n.trialAppRecipesOnly,
      );
    } else {
      check = _checkOf(recipe);
    }
    final block = check.block;
    // ComfyUI's own VRAM is freed by the image engine controller, whose
    // outcome the card shows already under its actions: not twice.
    final freed = block == null || block.action == GpuFreeAction.freeComfy
        ? null
        : _freed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            ActionGroup(
              key: const ValueKey('image.engine.group.trial'),
              label: context.l10n.abTrial,
              children: [
                SettingsAction(
                  key: const ValueKey('image.engine.trial'),
                  label: context.l10n.rtTry,
                  icon: AppIcons.flaskConical,
                  iconColor: HudTheme.ok,
                  busy: running,
                  onPressed: check.canRun && recipe != null
                      ? () => widget.onTry(recipe)
                      : null,
                ),
              ],
            ),
            Padding(
              // On the line of the button, not of the group's title.
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                context.l10n.trialPromptLine(kTrialPrompt),
                key: const ValueKey('image.engine.trial.prompt'),
                style: SettingsText.detail,
              ),
            ),
          ],
        ),
        if (check.why case final why?) ...[
          const SizedBox(height: 4),
          Text(
            why,
            key: const ValueKey('image.engine.trial.why'),
            style: SettingsText.helper,
          ),
        ],
        if (block != null) ...[
          const SizedBox(height: 8),
          GpuBlockNote(
            key: const ValueKey('image.engine.trial.block'),
            block: block,
            onStart: () => setState(() => _freed = null),
            onResult: (result) {
              if (mounted) setState(() => _freed = result);
            },
          ),
        ],
        if (freed != null) ...[
          const SizedBox(height: 4),
          Text(
            freed.message,
            style: freed.ok
                ? SettingsText.detail
                : TextStyle(color: SettingsText.errorColor, fontSize: 12),
          ),
        ],
      ],
    );
  }

  /// [recipe] on this machine now, ComfyUI answering.
  TrialCheck _checkOf(ModelCatalogEntry recipe) {
    final endpoint = ref.watch(
      extendedSettingsProvider.select((s) => s.imageEndpoint),
    );
    final profile = ref.watch(machineProfileProvider).valueOrNull;
    FitVerdict? fit;
    if (profile != null) {
      final comfy = ref.watch(comfyFactsProvider);
      RecipeState? state;
      for (final s
          in ref.watch(recipeStatesProvider).valueOrNull ??
              const <RecipeState>[]) {
        if (s.recipe.id == recipe.id) state = s;
      }
      final rated = fitOf(
        recipe,
        profile,
        ref.watch(gpuNowProvider),
        software: SoftwareFacts(comfy: comfy),
        measuredVramBytes: ref.watch(recipeVramProvider)[recipe.id],
        installed:
            state != null &&
            state.files.isNotEmpty &&
            state.missing.isEmpty &&
            state.notRead.isEmpty,
      );
      // Only once ComfyUI's own facts are read: before, «Usa»'s «ComfyUI è
      // spento» would contradict the pill, which the probe keeps fresh.
      final software = rated.useBlocker;
      if (comfy != null && software != null) {
        return TrialCheck.because(software);
      }
      fit = rated;
    }
    final nodes = ref.watch(comfyNodeFactsProvider);
    final TrialPlan? plan = nodes.hasValue || nodes.hasError
        ? trialPlanOf(
            recipe,
            index: ref.watch(modelFolderIndexProvider).valueOrNull,
            loaderNames: ref
                .watch(comfyLoadersProvider(endpoint))
                .valueOrNull
                ?.names,
            nodes: nodes.valueOrNull,
            l10n: ref.watch(appL10nProvider),
          )
        : null;
    return trialCheckOf(fit: fit, plan: plan);
  }
}

/// The command that brings ComfyUI up from ~/ai/compose/comfy.yml, to copy:
/// the app neither creates the container nor reaches a Docker that does
/// not answer. Without comfy.yml, or without Docker installed ([docker]
/// false), the command would not work: only that ComfyUI does not answer
/// at the address.
class _Commands extends ConsumerWidget {
  const _Commands({required this.endpoint, required this.docker});

  final String endpoint;

  /// Docker is installed: there is a `docker` to run the command with.
  final bool docker;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!docker || !ref.watch(comfyComposeExistsProvider)) {
      return Text(
        context.l10n.ccNotAnswering(comfyHostPort(endpoint)),
        key: const ValueKey('image.engine.commands'),
        style: SettingsText.helper,
      );
    }
    return Column(
      key: const ValueKey('image.engine.commands'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.ccStartLead,
          style: TextStyle(color: Colors.white70, fontSize: 12),
        ),
        const SizedBox(height: 2),
        // Selectable: the command is copied from here, not typed again.
        const SelectableText(
          comfyUiStartCommand,
          style: TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontFamily: 'monospace',
          ),
        ),
      ],
    );
  }
}

/// «Avvio… 1:32: ComfyUI si aggiorna e installa le dipendenze»: the time a
/// start or a restart has taken since [since], told again every second
/// while it runs, and why it is long (ruling R38: always, as the Riavvia
/// dialog says).
class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.activity, required this.since});

  final ComfyActivity activity;
  final DateTime since;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final taken = DateTime.now().difference(widget.since);
    final t = taken.isNegative ? Duration.zero : taken;
    final clock =
        '${t.inMinutes}:${(t.inSeconds % 60).toString().padLeft(2, '0')}';
    return Text(
      context.l10n.ccUpdating(widget.activity.label, clock),
      key: const ValueKey('image.engine.elapsed'),
      style: SettingsText.helper,
    );
  }
}
