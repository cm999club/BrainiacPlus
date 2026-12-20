import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/ollama_service_control.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/engine_controller.dart';
import '../../providers/engines_live_provider.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/local_server_providers.dart';
import '../../providers/ollama_service_providers.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../settings_action.dart';
import '../settings_text.dart';
import 'engine_confirm.dart';
import 'model_params/model_params_text.dart' show engineShortName;

/// «Avvia», «Ferma» and «Riavvia» for one engine, through the app's one
/// engine controller (spec 2026-11-21-engine-deck, §5 and §7).
///
/// - Nothing for Personalizzato, which the app neither starts nor stops,
///   for DS4 or Qwen without their script, and for Ollama unless
///   `ollama.service` is there and not masked.
/// - While the controller acts on the engine, one busy button with its
///   activity («Avvio…», «Arresto…», «Riavvio…»), whatever the probe says
///   meanwhile: a DS4 that answers mid-start stays «Avvio…».
/// - Up: «Ferma» and «Riavvia», neither primary — stopping is undone by
///   starting again. Down: «Avvia», the page's action only for the engine
///   in use ([inUse]).
/// - «Ferma» and «Riavvia» ask through [confirmEngineStop]; «Avvia» never
///   asks.
///
/// Pressed from the keyboard, the button gives way to a disabled one that
/// cannot hold the focus: the focus waits on the actions themselves, and
/// comes back to the row's first button when the controller is done,
/// instead of falling to another control. Orca hears the start and the
/// outcome, announced: on Linux it hears nothing else.
///
/// Keys: `engine.<name>.start`, `.stop`, `.restart` and `.busy`.
class EngineLifecycleActions extends ConsumerStatefulWidget {
  const EngineLifecycleActions({
    super.key,
    required this.engine,
    this.inUse = false,
  });

  final LocalAiBackend engine;

  /// The engine in use: down, the chat has nothing to talk to, and «Avvia»
  /// is the action of the page.
  final bool inUse;

  @override
  ConsumerState<EngineLifecycleActions> createState() =>
      _EngineLifecycleActionsState();
}

class _EngineLifecycleActionsState
    extends ConsumerState<EngineLifecycleActions> {
  /// Around the buttons: holds the focus while the one pressed gives way.
  /// Never a Tab stop of its own.
  final _area = FocusNode(
    debugLabel: 'engine-lifecycle.area',
    skipTraversal: true,
  );

  /// The row's first button, «Avvia» or «Ferma»: where the focus goes back.
  final _lead = FocusNode(debugLabel: 'engine-lifecycle.lead');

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

  LocalAiBackend get engine => widget.engine;

  /// The focus is on the actions, not on a button: once the controller is
  /// done (its button back, or the one after it once the probe catches up),
  /// on to the row's first button.
  void _backToTheButtons() {
    if (!_area.hasPrimaryFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_area.hasPrimaryFocus) return;
      final acting =
          ref.read(engineControllerProvider).activityOf(engine) != null;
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

  @override
  Widget build(BuildContext context) {
    final name = engineShortName(engine, context.l10n);
    // From wherever it starts (this card, a GPU note, the GPU page): Orca
    // hears what the engine is doing, and how it ended.
    ref.listen(engineControllerProvider.select((s) => s.activityOf(engine)), (
      before,
      now,
    ) {
      if (now != null && before == null) {
        _say(_inProgress(now, name, context.l10n));
      } else if (now == null && _area.hasPrimaryFocus) {
        _backToTheButtons();
      }
    });
    ref.listen(engineControllerProvider.select((s) => s.lastOf(engine)), (
      before,
      now,
    ) {
      if (now != null && !identical(before, now)) _say(now.message);
    });
    final controller = ref.watch(engineControllerProvider.notifier);
    if (!controller.canControl(engine)) return const SizedBox.shrink();
    if (engine == LocalAiBackend.ollama &&
        ref.watch(ollamaUnitProvider).valueOrNull != OllamaUnit.present) {
      return const SizedBox.shrink();
    }
    return Focus(
      focusNode: _area,
      includeSemantics: false,
      child: _buttons(controller, name),
    );
  }

  Widget _buttons(EngineController controller, String name) {
    final key = 'engine.${engine.name}';
    final activity = ref.watch(
      engineControllerProvider.select((s) => s.activityOf(engine)),
    );
    if (activity != null) {
      return SettingsAction(
        key: ValueKey('$key.busy'),
        label: activity.labelIn(context.l10n),
        busy: true,
        onPressed: null,
      );
    }
    final up = ref.watch(
      enginesLiveProvider.select(
        (live) => live.valueOrNull?.isUp(engine) ?? false,
      ),
    );
    if (!up) {
      return SettingsAction(
        key: ValueKey('$key.start'),
        label: context.l10n.elStart(name),
        icon: AppIcons.play,
        weight: widget.inUse ? ActionWeight.primary : ActionWeight.secondary,
        focusNode: _lead,
        onPressed: () {
          _hold();
          controller.start(engine);
        },
      );
    }
    final inGroup = ActionGroup.isInside(context);
    return Wrap(
      spacing: inGroup ? 2 : 12,
      runSpacing: inGroup ? 2 : 8,
      children: [
        SettingsAction(
          key: ValueKey('$key.stop'),
          label: context.l10n.elStop(name),
          icon: AppIcons.stop,
          iconColor: Color.lerp(HudTheme.danger, Colors.white, 0.35),
          focusNode: _lead,
          onPressed: () => _stopOrRestart(restart: false),
        ),
        SettingsAction(
          key: ValueKey('$key.restart'),
          label: context.l10n.elRestart(name),
          icon: AppIcons.refresh,
          iconColor: Color.lerp(HudTheme.amber, Colors.white, 0.2),
          onPressed: () => _stopOrRestart(restart: true),
        ),
      ],
    );
  }

  /// Asks where §5.2 says so, then stops or restarts through the
  /// controller. Everything is read before the dialog: the page may close
  /// while it is open, and the controller outlives it.
  Future<void> _stopOrRestart({required bool restart}) async {
    final controller = ref.read(engineControllerProvider.notifier);
    final work = ref.read(engineRunningWorkProvider)(engine);
    final settings = ref.read(extendedSettingsProvider);
    // Asked now: the dialog takes the focus, and gives it back later.
    final keyboard = _area.hasFocus;
    final go = await confirmEngineStop(
      context,
      engine: engine,
      work: work,
      settings: settings,
      restart: restart,
    );
    if (!go) return;
    if (keyboard && mounted) _area.requestFocus();
    await (restart ? controller.restart(engine) : controller.stop(engine));
  }

  /// The activity as a noun: «Avvio di DS4 in corso».
  static String _inProgress(
    EngineActivity a,
    String name,
    AppLocalizations t,
  ) => switch (a) {
    EngineActivity.starting => t.elInProgressStart(name),
    EngineActivity.stopping => t.elInProgressStop(name),
    EngineActivity.restarting => t.elInProgressRestart(name),
  };
}

/// How the controller's last start, stop or restart of [engine] ended, in
/// its own words: white at 60 % when it worked or the person closed the
/// password dialog (an answer, not a failure), the error red when it
/// failed; nothing before the first action. Key `engine.<name>.outcome`.
class EngineOutcomeLine extends ConsumerWidget {
  const EngineOutcomeLine({super.key, required this.engine});

  final LocalAiBackend engine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final last = ref.watch(
      engineControllerProvider.select((s) => s.lastOf(engine)),
    );
    if (last == null) return const SizedBox.shrink();
    final failed = !last.ok && !last.cancelled;
    return SelectableText(
      last.message,
      key: ValueKey('engine.${engine.name}.outcome'),
      style: TextStyle(
        color: failed
            ? SettingsText.errorColor
            : Colors.white.withValues(alpha: 0.6),
        fontSize: 12,
        height: 1.4,
      ),
    );
  }
}
