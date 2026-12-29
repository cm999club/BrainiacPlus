import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../features/ai_assistant/controllers/ai_chat_controller.dart'
    show activeProjectProvider;
import '../../../features/ai_assistant/controllers/background_agents_provider.dart';
import '../../../features/ai_assistant/controllers/chat_sessions_controller.dart';
import '../../../features/ai_assistant/models/background_task.dart';
import '../../../features/ai_assistant/models/chat_composition.dart';
import '../../../features/ai_assistant/services/composition_dispatch.dart';
import '../../../features/dashboard/widgets/new_project/new_project_wizard.dart';
import '../../theme/app_icons.dart';
import '../../window/window_chrome.dart';
import '../brainiac/brainiac_figure.dart';
import '../glass/glass_kit.dart' show GlassButton, GlassIconButton, KitTone;
import 'app_rail.dart' show BarInk;
import 'bar_agents.dart';
import 'bar_metrics.dart';
import 'bar_panel.dart';
import 'bar_places.dart';

/// The name of the Core's panel on the navigator: pressed again, the Core
/// closes it.
const String corePanelRoute = 'core-panel';

/// Opens the Core beside the Binario: what waits for you, the question «cosa
/// vuoi fare?», what can be created and the work in progress.
Future<void> showCorePanel(
  BuildContext context, {
  required ModalRoute<dynamic>? page,
  WindowChrome? chrome,
}) => showBarPanel(
  context,
  name: corePanelRoute,
  label: context.l10n.barCore,
  page: page,
  chrome: chrome,
  growsFrom: const Alignment(-1, -.4),
  builder: (context, room) {
    final short = room.window.height < BarMetrics.shortWindow;
    // Under the row of the Isola, so the pieces never touch.
    final top = short ? 80.0 : 132.0;
    return Positioned(
      left: BarMetrics.railInset + BarMetrics.margin,
      top: top,
      width: 480,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: room.bottom - top),
        child: CorePanel(page: page),
      ),
    );
  },
);

class CorePanel extends ConsumerStatefulWidget {
  final ModalRoute<dynamic>? page;

  const CorePanel({super.key, this.page});

  @override
  ConsumerState<CorePanel> createState() => _CorePanelState();
}

class _CorePanelState extends ConsumerState<CorePanel> {
  final _words = TextEditingController();
  final _focus = FocusNode();

  /// «Lavoro»: what is written goes to the queue in the background.
  bool _asJob = false;

  bool get _inProject => widget.page?.settings.name == BarPlaces.projectRoute;

  @override
  void dispose() {
    _words.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    final text = _words.text.trim();
    if (text.isEmpty || !ref.read(composerGateProvider).canSend) return;
    dispatchComposition(ref, ChatComposition(text: text), background: _asJob);
    if (_asJob) {
      // It shows up among the jobs below: the panel stays.
      _words.clear();
      setState(() => _asJob = false);
      return;
    }
    // A project's page has its conversation under the panel.
    _inProject ? BarPlaces.leavePanel(context) : BarPlaces.chat(context);
  }

  Future<void> _newChat() async {
    final sessions = ref.read(
      chatSessionsProvider(ref.read(activeProjectProvider)).notifier,
    );
    await sessions.newSession();
    if (!mounted) return;
    _inProject ? BarPlaces.leavePanel(context) : await BarPlaces.chat(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final question = ref.watch(barQuestionProvider);
    final gate = ref.watch(composerGateProvider);
    final jobs = ref.watch(
      backgroundAgentQueueProvider.select(
        (queue) => [
          for (final task in queue.tasks)
            if (task.isActive || task.status == TaskStatus.needsInput) task,
        ],
      ),
    );
    // What waits for the person first, then what works, then the queue.
    int turn(BackgroundTask task) => switch (task.status) {
      TaskStatus.needsInput => 0,
      TaskStatus.running => 1,
      _ => 2,
    };
    jobs.sort((a, b) => turn(a).compareTo(turn(b)));

    return BarSheet(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Says(
              question: question,
              onAnswer: question == null
                  ? null
                  : () =>
                        BarPlaces.answer(context, question, page: widget.page),
            ),
            const SizedBox(height: 12),
            BarField(
              controller: _words,
              focusNode: _focus,
              hint: _asJob ? t.barWhatJob : t.barWriteHere,
              onSubmitted: _send,
              maxLines: 5,
              trailing: ListenableBuilder(
                listenable: _words,
                builder: (context, _) => GlassIconButton(
                  icon: AppIcons.arrowUp,
                  tooltip: t.barSend,
                  size: 40,
                  tone: KitTone.action,
                  selected: _words.text.trim().isNotEmpty && gate.canSend,
                  onPressed: _words.text.trim().isEmpty || !gate.canSend
                      ? null
                      : _send,
                ),
              ),
            ),
            const SizedBox(height: 14),
            BarLabel(t.barCreate),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: GlassButton(
                    label: t.barNewProject,
                    icon: AppIcons.add,
                    expand: true,
                    onPressed: () => NewProjectWizard.show(
                      BarPlaces.leavePanel(context).context,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GlassButton(
                    label: t.barNewChat,
                    icon: AppIcons.chat,
                    expand: true,
                    onPressed: _newChat,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GlassButton(
                    label: t.barNewJob,
                    icon: AppIcons.listChecks,
                    expand: true,
                    tooltip: t.barNewJobTip,
                    tone: _asJob ? KitTone.going : null,
                    onPressed: () {
                      setState(() => _asJob = !_asJob);
                      _focus.requestFocus();
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            BarLabel(t.barJobs),
            const SizedBox(height: 4),
            if (jobs.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  t.barNoJobs,
                  style: TextStyle(color: BarInk.dim, fontSize: 13.5),
                ),
              )
            else
              for (final task in jobs.take(3)) _Job(task: task),
          ],
        ),
      ),
    );
  }
}

/// «Lei», with what she has to say.
class _Says extends StatelessWidget {
  final BarQuestion? question;
  final VoidCallback? onAnswer;

  const _Says({required this.question, required this.onAnswer});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final question = this.question;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        ExcludeSemantics(
          child: Image.asset(
            brainiacAsset(BrainiacPose.saluto),
            height: 148,
            fit: BoxFit.contain,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(
              color: const Color(0x8C0A041C),
              borderRadius: BorderRadius.circular(BarMetrics.cardRadius),
              border: Border.all(
                color: question == null
                    ? Colors.white.withValues(alpha: 0.24)
                    : BarInk.orange.withValues(alpha: 0.8),
                width: 1.4,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  question == null ? t.barImHere : t.barIHaveQuestion,
                  style: TextStyle(color: BarInk.dim, fontSize: 13),
                ),
                const SizedBox(height: 4),
                Text(
                  question?.title ?? t.barWhat,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (question != null) ...[
                  const SizedBox(height: 10),
                  GlassButton(
                    label: t.barAnswer,
                    icon: AppIcons.arrowRight,
                    primary: true,
                    onPressed: onAnswer,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Job extends StatelessWidget {
  final BackgroundTask task;

  const _Job({required this.task});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final (word, tone) = switch (task.status) {
      TaskStatus.needsInput => (t.barJobWaits, BarInk.peach),
      TaskStatus.running => (t.barJobWorking, const Color(0xFFB9C5FF)),
      _ => (t.barJobQueued, BarInk.quiet),
    };
    final project = task.projectPath;
    return InkWell(
      borderRadius: BorderRadius.circular(BarMetrics.rowRadius),
      onTap: () => BarPlaces.agents(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.prompt.trim().split('\n').first,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (project != null)
                    Text(
                      p.basename(project),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: BarInk.dim, fontSize: 12.5),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: tone.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(BarMetrics.rowRadius),
                border: Border.all(color: tone.withValues(alpha: 0.5)),
              ),
              child: Text(
                word,
                style: TextStyle(
                  color: tone,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
