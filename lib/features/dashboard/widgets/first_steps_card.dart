import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/project_recipes/catalogue.dart';
import '../../../core/graph/source_changes_provider.dart';
import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import '../../../routes/app_routes.dart';
import '../../ai_assistant/controllers/ai_chat_controller.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/services/project_plan_service.dart';
import '../../ai_assistant/widgets/agents/project_agents_section.dart';
import '../controllers/project_run_controller.dart';
import '../providers/project_creation_controller.dart';
import '../providers/project_identity_provider.dart';
import 'hud/hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Whether something answers on 127.0.0.1:[port].
final portListeningProvider = Provider<Future<bool> Function(int port)>(
  (ref) => (port) async {
    try {
      final s = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 300),
      );
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  },
);

/// The newest background task working on [path] — its build agent, for a
/// fresh project.
final latestProjectTaskProvider = Provider.family<BackgroundTask?, String>(
  (ref, path) => ref.watch(
    backgroundAgentQueueProvider.select(
      (s) => s.tasks.where((t) => t.projectPath == path).lastOrNull,
    ),
  ),
);

/// Opens a loopback URL in the browser.
final openUrlProvider = Provider<Future<void> Function(String url)>(
  (ref) => (url) async {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  },
);

/// «Primi passi»: what a project fresh out of the wizard needs next — how
/// it was made, how to start it (by its shape), what the agent is doing on
/// it, and what to ask the assistant. Shown until dismissed, which sets
/// `onboarded` in its manifest.
class FirstStepsCard extends ConsumerStatefulWidget {
  final String projectPath;

  /// The screen's own «Avvia».
  final VoidCallback onRun;

  /// Opens one of the project's panels by id (`identity`). Null when the
  /// host has none to open: the card then leaves out the steps that need it.
  final void Function(String panelId)? onOpenPanel;

  const FirstStepsCard({
    super.key,
    required this.projectPath,
    required this.onRun,
    this.onOpenPanel,
  });

  @override
  ConsumerState<FirstStepsCard> createState() => _FirstStepsCardState();
}

class _FirstStepsCardState extends ConsumerState<FirstStepsCard> {
  late ProjectManifest? _manifest = ProjectManifest.load(widget.projectPath);
  Timer? _poll;
  bool _listening = false;

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _dismiss() {
    final m = _manifest;
    if (m != null) {
      m.copyWith(onboarded: true).save(widget.projectPath);
      // Whoever shows project.json (the Impostazioni panel) reads it again.
      ref
          .read(sourceChangesProvider)
          .wroteFile(ProjectManifest.fileFor(widget.projectPath).path);
    }
    setState(() => _manifest = null);
  }

  /// Starts the project; a server is watched for its port for up to 60 s.
  void _start(ProjectManifest m) {
    widget.onRun();
    final port = m.port;
    if (m.shape != RunShape.server || port == null) return;
    _poll?.cancel();
    var tries = 0;
    _poll = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (++tries > 60) t.cancel();
      final up = await ref.read(portListeningProvider)(port);
      if (!mounted) return t.cancel();
      if (up != _listening) setState(() => _listening = up);
      if (up) t.cancel();
    });
  }

  @override
  Widget build(BuildContext context) {
    final m = _manifest;
    if (m == null || m.onboarded) return const SizedBox.shrink();
    final recipe = recipeById(m.recipe);
    final made = outcomeOfProject(outcome: m.outcome, recipe: m.recipe);
    final running = ref.watch(
      projectRunProvider(widget.projectPath).select((r) => r.running),
    );
    if (!running && _listening) _listening = false;
    final creation = ref.watch(projectCreationProvider);
    final verify = creation.projectPath == widget.projectPath
        ? creation.verifyOk
        : null;
    final task = ref.watch(latestProjectTaskProvider(widget.projectPath));
    final plan = const ProjectPlanService().load(widget.projectPath);
    final openPanel = widget.onOpenPanel;
    final noIdentity =
        ref.watch(projectIdentityProvider(widget.projectPath)) == null;

    return Container(
      key: const ValueKey('firstSteps'),
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.fromLTRB(14, 2, 2, 2),
      decoration: BoxDecoration(
        color: HudTheme.accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HudTheme.accent.withValues(alpha: 0.35)),
      ),
      // One line, scrolling sideways: the workspace below is what the user
      // works in, and a card that wraps steals its height (with the console
      // open, the panels overflowed).
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (i, w) in <Widget>[
                    Text(
                      context.l10n.fsTitle,
                      style: TextStyle(
                        color: HudTheme.accent,
                        fontFamily: 'monospace',
                        fontSize: 11,
                        letterSpacing: 2,
                      ),
                    ),
                    _line(
                      AppIcons.check,
                      HudTheme.ok,
                      // Code says its stack, files what they are.
                      made != null && made.creative
                          ? context.l10n.fsMade(made.labelIn(context.l10n))
                          : context.l10n.fsCreatedWith(
                              recipe?.label ?? m.recipe,
                            ),
                    ),
                    // Files have nothing to check, unless it went wrong.
                    if (verify != null && !(verify && made?.creative == true))
                      _line(
                        verify ? AppIcons.check : AppIcons.warning,
                        verify ? HudTheme.ok : HudTheme.amber,
                        verify
                            ? context.l10n.fsVerifyOk
                            : context.l10n.fsVerifyFail,
                      ),
                    // A project of files starts from the chat below, not
                    // from a command.
                    if (m.shape != RunShape.none && made?.creative != true)
                      _runPart(m, running),
                    if (task != null) _agentPart(task, plan),
                    if (noIdentity && openPanel != null)
                      TextButton.icon(
                        key: const ValueKey('firstSteps.identity'),
                        onPressed: () => openPanel('identity'),
                        icon: const Icon(AppIcons.palette, size: 14),
                        label: Text(context.l10n.fsIdentity),
                      ),
                    // What to ask for a known thing is on the empty chat,
                    // right below.
                    for (final s
                        in made == null
                            ? recipe?.suggestions ?? const <String>[]
                            : const <String>[])
                      ActionChip(
                        avatar: const Icon(AppIcons.ai, size: 14),
                        label: Text(s, overflow: TextOverflow.ellipsis),
                        onPressed: () =>
                            ref.read(composerPrefillProvider.notifier).state =
                                s,
                      ),
                  ].indexed)
                    Padding(
                      padding: EdgeInsets.only(left: i == 0 ? 0 : 16),
                      child: w,
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('firstSteps.dismiss'),
            tooltip: context.l10n.fsDismiss,
            icon: const Icon(AppIcons.close, size: 16),
            color: Colors.white70,
            onPressed: _dismiss,
          ),
        ],
      ),
    );
  }

  Widget _line(IconData icon, Color color, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 14, color: color),
      const SizedBox(width: 6),
      Text(text, style: const TextStyle(color: Colors.white)),
    ],
  );

  Widget _runPart(ProjectManifest m, bool running) {
    final url = isLoopbackUrl(m.open) ? m.open : null;
    if (running && _listening && m.port != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _line(
            AppIcons.network,
            HudTheme.ok,
            context.l10n.fsListening('http://127.0.0.1:${m.port}'),
          ),
          if (url != null)
            TextButton(
              key: const ValueKey('firstSteps.open'),
              onPressed: () => ref.read(openUrlProvider)(url),
              child: Text(context.l10n.srcOpenInBrowser),
            ),
        ],
      );
    }
    if (running) {
      return _line(AppIcons.play, HudTheme.accent, context.l10n.fsStarting);
    }
    return TextButton.icon(
      key: const ValueKey('firstSteps.run'),
      onPressed: () => _start(m),
      icon: const Icon(AppIcons.play, size: 14),
      label: Text(switch (m.shape) {
        RunShape.device => context.l10n.fsRunDevice,
        RunShape.oneShot => context.l10n.fsRunOnce,
        _ => context.l10n.fsRun,
      }),
    );
  }

  Widget _agentPart(BackgroundTask task, PlanChecklist? plan) {
    final (icon, color, text) = switch (task.status) {
      TaskStatus.queued => (
        AppIcons.history,
        Colors.white70,
        context.l10n.fsAgentQueued,
      ),
      TaskStatus.running => (
        AppIcons.ai,
        HudTheme.accent,
        plan == null || plan.steps.isEmpty
            ? context.l10n.fsAgentBuilding
            : context.l10n.fsAgentBuildingN(plan.doneCount, plan.steps.length),
      ),
      TaskStatus.completed when task.partsLeft == 0 => (
        AppIcons.check,
        HudTheme.ok,
        context.l10n.fsAgentDone,
      ),
      TaskStatus.failed => (
        AppIcons.warning,
        HudTheme.amber,
        context.l10n.fsAgentFailed(task.error ?? context.l10n.fsError),
      ),
      _ => (AppIcons.warning, HudTheme.amber, context.l10n.fsAgentStopped),
    };
    return Row(
      key: const ValueKey('firstSteps.agent'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _line(icon, color, text),
        TextButton(
          key: const ValueKey('firstSteps.follow'),
          onPressed: () {
            final page = ProjectAgentsScope.maybeOf(context);
            if (page != null) return page.openTask(task.id);
            Navigator.of(context).pushNamed(AppRoutes.agentRuns);
          },
          child: Text(context.l10n.rowFollow),
        ),
      ],
    );
  }
}
