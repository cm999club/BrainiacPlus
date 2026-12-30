import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../research/context_field.dart';
import '../../research/project_research_link.dart';
import '../../research/research_controller.dart';
import '../../research/research_pipeline.dart';
import 'notebook_access.dart' show NotebookMark;

/// What the button says while another research holds the model.

/// The full button's label, and the compact one's tooltip.

/// «Approfondisci»: asks for a research on one field of a project (or on one
/// skill, [skill]) and hands it to the app's [researchControllerProvider].
/// Disabled while a research runs anywhere in the app, or when [enabled] is
/// false (then [disabledHint] says why). [compact] is the icon alone, for
/// rows of a list.
class ResearchButton extends ConsumerWidget {
  final String projectPath;
  final ContextField field;

  /// The skill's name, for [ContextField.skill].
  final String? skill;
  final bool compact;
  final bool enabled;

  /// The tooltip when [enabled] is false.
  final String? disabledHint;

  const ResearchButton({
    super.key,
    required this.projectPath,
    required this.field,
    this.skill,
    this.compact = false,
    this.enabled = true,
    this.disabledHint,
  });

  /// What the full button takes beside its label: the padding it is given
  /// (12 before, 16 after), the 16 px icon and the gap of at most 8 that
  /// `TextButton.icon` leaves between them.
  static const double _chrome = 12 + 16 + 16 + 8;

  /// The label's style, given to the button and measured by [fullWidth].
  static TextStyle? _labelStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelLarge;

  /// The width the button needs to show «Approfondisci» in full, at the
  /// text size and weight of [context] — what [ResearchHeaderTrailing]
  /// holds the room it has against.
  static double fullWidth(BuildContext context) {
    final glass = GlassPane.of(context);
    var style = glass ? GlassButton.labelStyle : _labelStyle(context);
    if (MediaQuery.boldTextOf(context)) {
      style = (style ?? const TextStyle()).merge(
        const TextStyle(fontWeight: FontWeight.bold),
      );
    }
    final painter = TextPainter(
      text: TextSpan(text: context.l10n.resLabel, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return (width + (glass ? GlassButton.chromeWidth : _chrome)).ceilToDouble();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(
      researchControllerProvider.select((s) => s.running),
    );
    final onPressed = enabled && !running
        ? () => showResearchDialog(
            context,
            ref,
            projectPath: projectPath,
            field: field,
            skill: skill,
          )
        : null;
    final hint = running
        ? context.l10n.resBusy
        : (enabled ? null : disabledHint);

    if (GlassPane.of(context)) {
      // The Kit's own button, and round when there is no room for the word.
      return compact
          ? GlassIconButton(
              key: const Key('research-open'),
              icon: AppIcons.teamResearch,
              tooltip: hint ?? context.l10n.resLabel,
              onPressed: onPressed,
            )
          : GlassButton(
              key: const Key('research-open'),
              icon: AppIcons.teamResearch,
              label: context.l10n.resLabel,
              tooltip: hint,
              onPressed: onPressed,
            );
    }
    if (compact) {
      return IconButton(
        key: const Key('research-open'),
        tooltip: hint ?? context.l10n.resLabel,
        onPressed: onPressed,
        iconSize: 16,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        icon: const Icon(Icons.travel_explore),
      );
    }
    final button = TextButton.icon(
      key: const Key('research-open'),
      onPressed: onPressed,
      icon: const Icon(Icons.travel_explore, size: 16),
      label: Text(context.l10n.resLabel),
      // Padding and text set here, not left to the theme: [fullWidth]
      // measures with them.
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 16, 8),
        textStyle: _labelStyle(context),
      ),
    );
    return hint == null ? button : Tooltip(message: hint, child: button);
  }
}

/// A Kit panel header's trailing widget: «Approfondisci» and, after it,
/// [badge] (where the panel's text comes from).
///
/// The header gives its trailing widget at most 60 % of the title row. The
/// button keeps its label while that room holds it ([ResearchButton.
/// fullWidth]); in less — a floating window dragged towards its 240 px — it
/// is the icon alone, with the label as its tooltip. The badge takes what is
/// left, cut with an ellipsis.
class ResearchHeaderTrailing extends StatelessWidget {
  final String projectPath;
  final ContextField field;
  final Widget? badge;

  const ResearchHeaderTrailing({
    super.key,
    required this.projectPath,
    required this.field,
    this.badge,
  });

  static const double _gap = 4;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // The badge may shrink to nothing, the gap before it may not.
        final room = constraints.maxWidth - (badge == null ? 0 : _gap);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ResearchButton(
              projectPath: projectPath,
              field: field,
              compact: room < ResearchButton.fullWidth(context),
            ),
            if (badge != null) ...[
              const SizedBox(width: _gap),
              Flexible(child: badge!),
            ],
          ],
        );
      },
    );
  }
}

/// Asks what to focus on and starts the research. A research that cannot
/// start (another one began while the dialog was open) is said in a snackbar.
Future<void> showResearchDialog(
  BuildContext context,
  WidgetRef ref, {
  required String projectPath,
  required ContextField field,
  String? skill,
}) async {
  // Taken before the dialog: the button may be gone when it closes.
  final controller = ref.read(researchControllerProvider.notifier);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final choice = await showDialog<_ResearchChoice>(
    context: context,
    builder: (_) =>
        _ResearchDialog(projectPath: projectPath, field: field, skill: skill),
  );
  if (choice == null) return;
  final reason = controller.start(
    ResearchRequest(
      projectPath: projectPath,
      field: field,
      skill: skill,
      focus: choice.focus.isEmpty ? null : choice.focus,
      useNotebook: choice.useNotebook,
      feedNotebook: choice.feedNotebook,
    ),
  );
  if (reason != null) {
    messenger?.showSnackBar(SnackBar(content: Text(reason)));
  }
}

/// What the dialog answers: what to look into and, for a project linked to
/// NotebookLM, whether to ask it and whether to add to it the pages that were useful.
class _ResearchChoice {
  final String focus;
  final bool useNotebook;
  final bool feedNotebook;

  const _ResearchChoice({
    required this.focus,
    required this.useNotebook,
    required this.feedNotebook,
  });
}

class _ResearchDialog extends StatefulWidget {
  final String projectPath;
  final ContextField field;
  final String? skill;

  const _ResearchDialog({
    required this.projectPath,
    required this.field,
    this.skill,
  });

  @override
  State<_ResearchDialog> createState() => _ResearchDialogState();
}

class _ResearchDialogState extends State<_ResearchDialog> {
  final _focus = TextEditingController();

  /// The project has a NotebookLM notebook: the options are offered.
  late final bool _linked =
      const ProjectResearchLinkService().read(widget.projectPath) != null;
  // Both off until the person ticks them: the questions go to Google, and
  // the pages change a notebook of their account.
  bool _useNotebook = false;
  bool _feed = false;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _start() => Navigator.of(context).pop(
    _ResearchChoice(
      focus: _focus.text.trim(),
      useNotebook: _linked && _useNotebook,
      feedNotebook: _linked && _useNotebook && _feed,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final skill = widget.skill?.trim();
    return AlertDialog(
      title: Text(
        context.l10n.resTitle(widget.field.label) +
            (skill == null || skill.isEmpty ? '' : ' · $skill'),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.l10n.resIntro,
              style: TextStyle(fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('research-focus'),
              controller: _focus,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _start(),
              decoration: InputDecoration(
                hintText: context.l10n.resFocusHint,
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_linked) ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                key: const Key('research-use-notebook'),
                value: _useNotebook,
                onChanged: (v) => setState(() => _useNotebook = v ?? false),
                secondary: const NotebookMark(size: 24),
                title: Text(context.l10n.resUseNlm),
                subtitle: Text(
                  context.l10n.resNlmHint,
                  style: TextStyle(fontSize: 11),
                ),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
              ),
              CheckboxListTile(
                key: const Key('research-feed'),
                value: _useNotebook && _feed,
                onChanged: _useNotebook
                    ? (v) => setState(() => _feed = v ?? false)
                    : null,
                title: Text(context.l10n.resFeed),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          key: const Key('research-start'),
          onPressed: _start,
          child: Text(context.l10n.cmdRun),
        ),
      ],
    );
  }
}

/// Where the research on this field stands: the step it is at with a way to
/// stop it, or how it ended with a way to dismiss that. Renders nothing when
/// the app's research is about something else.
class ResearchStatusLine extends ConsumerWidget {
  final String projectPath;
  final ContextField field;
  final String? skill;

  /// Space around the line.
  final EdgeInsetsGeometry margin;

  const ResearchStatusLine({
    super.key,
    required this.projectPath,
    required this.field,
    this.skill,
    this.margin = const EdgeInsets.fromLTRB(12, 0, 12, 8),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(researchControllerProvider);
    if (!state.isFor(projectPath, field, skill: skill)) {
      return const SizedBox.shrink();
    }
    final controller = ref.read(researchControllerProvider.notifier);
    final progress = state.progress;
    final outcome = state.outcome;
    if (progress != null) {
      return _frame(
        context,
        AppColors.systemBlue,
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(progress.message, style: const TextStyle(fontSize: 12)),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: progress.total > 0
                        ? progress.done / progress.total
                        : null,
                    minHeight: 3,
                  ),
                ],
              ),
            ),
            IconButton(
              key: const Key('research-cancel'),
              tooltip: context.l10n.resStop,
              onPressed: controller.cancel,
              icon: const Icon(Icons.stop, size: 18),
            ),
          ],
        ),
      );
    }
    if (outcome == null) return const SizedBox.shrink();
    final (icon, color) = _look(outcome.kind);
    return _frame(
      context,
      color,
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 9),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(outcome.message, style: const TextStyle(fontSize: 12)),
                  for (final w in outcome.warnings)
                    Text(
                      w,
                      style: const TextStyle(
                        color: AppColors.systemOrange,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const Key('research-dismiss'),
            tooltip: context.l10n.commonClose,
            onPressed: controller.dismiss,
            icon: const Icon(Icons.close, size: 16),
          ),
        ],
      ),
    );
  }

  Widget _frame(BuildContext context, Color color, Widget child) {
    final glass = GlassPane.of(context);
    return Container(
      margin: glass ? const EdgeInsets.fromLTRB(16, 0, 16, 10) : margin,
      padding: EdgeInsets.fromLTRB(glass ? 14 : 10, 2, 4, 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: glass ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(glass ? 16 : 10),
        border: Border.all(color: color.withValues(alpha: glass ? 0.7 : 0.45)),
      ),
      child: child,
    );
  }

  static (IconData, Color) _look(ResearchOutcomeKind kind) => switch (kind) {
    ResearchOutcomeKind.proposed => (
      Icons.check_circle_outline,
      AppColors.systemGreen,
    ),
    ResearchOutcomeKind.failed ||
    ResearchOutcomeKind.timedOut ||
    ResearchOutcomeKind.modelUnavailable => (
      Icons.error_outline,
      AppColors.systemRed,
    ),
    ResearchOutcomeKind.noSources ||
    ResearchOutcomeKind.nothingToChange ||
    ResearchOutcomeKind.cancelled => (Icons.info_outline, AppColors.systemGray),
  };
}
