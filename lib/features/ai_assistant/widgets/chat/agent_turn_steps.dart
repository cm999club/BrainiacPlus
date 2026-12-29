import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/agent_tool_call.dart';
import '../../models/answer_stats.dart';
import '../../models/tool_outcome.dart';
import '../../services/agent_turn.dart';
import 'chat_view_prefs.dart';
import 'markdown_text.dart';
import 'tool_presenter.dart';

/// Come la run è arrivata alla risposta: una riga sola («Comando · Google,
/// 2 passaggi · 50 s») che si apre in una linea del tempo coi pensieri, le
/// parole e gli strumenti. Il testo grezzo di uno strumento si vede solo se
/// lo si chiede: prima riempiva la chat e la risposta ci finiva in mezzo.
class AgentTurnSteps extends StatefulWidget {
  const AgentTurnSteps({
    super.key,
    required this.turn,
    this.viewMode = ChatViewMode.normal,
    this.searchHitId,
    this.stats,
    this.presenters = kToolPresenters,
    this.touch = false,
  });

  final AgentTurn turn;
  final ChatViewMode viewMode;

  /// Il passo dove porta la ricerca nella chat: acceso, e tutto aperto.
  final String? searchHitId;
  final AnswerStats? stats;
  final List<ToolPresenter> presenters;

  /// Sul telefono la riga si tocca col dito: alta 48.
  final bool touch;

  /// Mentre lavora si vedono gli ultimi passi, non l'intera run.
  static const liveSteps = 3;

  @override
  State<AgentTurnSteps> createState() => _AgentTurnStepsState();
}

class _AgentTurnStepsState extends State<AgentTurnSteps> {
  /// La scelta della persona; null finché decide la chat.
  bool? _open;
  bool _all = false;

  bool get _hit =>
      widget.searchHitId != null &&
      widget.turn.steps.any((s) => s.message.id == widget.searchHitId);

  bool get _expanded =>
      _hit ||
      (_open ??
          switch (widget.viewMode) {
            ChatViewMode.compact => false,
            ChatViewMode.normal => widget.turn.running,
            ChatViewMode.reasoning => true,
          });

  @override
  Widget build(BuildContext context) {
    final nodes = _expanded ? _nodes() : const <Widget>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _header(context),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: !_expanded
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 6, left: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: nodes,
                  ),
                ),
        ),
      ],
    );
  }

  List<Widget> _nodes() {
    final turn = widget.turn;
    final steps = [
      for (final s in turn.steps)
        // La prosa già mostrata come risposta non si ripete qui.
        (view: s, prose: identical(s, turn.answerStep) ? '' : s.prose),
    ];
    final hidden = turn.running && !_all && !_hit
        ? (steps.length - AgentTurnSteps.liveSteps).clamp(0, steps.length)
        : 0;
    return [
      if (hidden > 0)
        TextButton(
          key: const ValueKey('turn.earlier'),
          onPressed: () => setState(() => _all = true),
          style: TextButton.styleFrom(
            foregroundColor: Neon.lilac,
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(fontSize: 12.5),
          ),
          child: Text(context.l10n.turnEarlier(hidden)),
        ),
      for (final s in steps.skip(hidden))
        _StepNodes(
          key: ValueKey('turn.step.${s.view.message.id}'),
          step: s.view,
          prose: s.prose,
          hit: s.view.message.id == widget.searchHitId,
          presenters: widget.presenters,
        ),
    ];
  }

  Widget _header(BuildContext context) {
    final l10n = context.l10n;
    final turn = widget.turn;
    final outcomes = turn.outcomes;
    final failed = outcomes.where((o) => !o.ok).length;
    final names = <String>{for (final o in outcomes) toolFamily(context, o)};
    final ms = widget.stats?.totalMs;
    final title = turn.running
        ? l10n.turnWorking
        : names.isEmpty
        ? l10n.chatThought
        : names.length <= 3
        ? names.join(' · ')
        : '${names.take(3).join(' · ')} +${names.length - 3}';
    final facts = [
      if (outcomes.isNotEmpty) l10n.turnSteps(outcomes.length),
      if (!turn.running && ms != null) formatDurationMs(ms),
    ].join(' · ');
    final icons = <String, ToolOutcome>{
      for (final o in outcomes) toolFamily(context, o): o,
    }.values.take(3);
    return Semantics(
      button: true,
      expanded: _expanded,
      child: Tooltip(
        message: _expanded ? l10n.turnHideSteps : l10n.turnShowSteps,
        waitDuration: const Duration(milliseconds: 600),
        child: Material(
          color: Neon.violet.withValues(alpha: 0.12),
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.all(Radius.circular(8)),
            side: BorderSide(color: Neon.lilac.withValues(alpha: 0.18)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('turn.steps.toggle'),
            onTap: () => setState(() => _open = !_expanded),
            child: Padding(
              padding: widget.touch
                  ? const EdgeInsets.symmetric(horizontal: 14, vertical: 15)
                  : const EdgeInsets.fromLTRB(10, 7, 10, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icons.isEmpty)
                    const Icon(LucideIcons.brain, size: 15, color: Neon.lilac),
                  for (final o in icons)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: _ToolIcon(o, widget.presenters, size: 15),
                    ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Neon.lilac,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (facts.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        facts,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 12,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                  if (failed > 0) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        l10n.turnFailed(failed),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: HudTheme.amber,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(
                      LucideIcons.chevronDown,
                      size: 14,
                      color: Colors.white.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Un passo: il pensiero, le parole, gli strumenti, uno sotto l'altro sulla
/// stessa linea.
class _StepNodes extends StatelessWidget {
  const _StepNodes({
    super.key,
    required this.step,
    required this.prose,
    required this.hit,
    required this.presenters,
  });

  final AgentStepView step;
  final String prose;
  final bool hit;
  final List<ToolPresenter> presenters;

  @override
  Widget build(BuildContext context) {
    final dim = Colors.white.withValues(alpha: 0.72);
    final thought = step.message.reasoning?.trim() ?? '';
    final nodes = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (step.note case final note?)
          _Node(
            icon: const Icon(LucideIcons.info, size: 13, color: HudTheme.amber),
            child: Text(note, style: TextStyle(color: dim, fontSize: 13)),
          ),
        if (thought.isNotEmpty)
          _Node(
            icon: const Icon(LucideIcons.brain, size: 13, color: Neon.lilac),
            child: _Thought(thought, open: hit),
          ),
        if (prose.isNotEmpty)
          _Node(
            icon: Icon(LucideIcons.messageSquare, size: 13, color: dim),
            child: MarkdownText(prose, color: dim, fontSize: 13.5),
          ),
        for (final o in step.outcomes)
          _Node(
            icon: _ToolIcon(o, presenters, size: 13),
            child: _ToolRow(o, presenters: presenters, open: hit),
          ),
      ],
    );
    if (!hit) return nodes;
    return DecoratedBox(
      key: const ValueKey('chat.searchHit'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Neon.orange, width: 1.6),
      ),
      child: nodes,
    );
  }
}

/// Un punto della linea del tempo: l'icona nel suo cerchio, il filo che
/// scende, il contenuto a destra.
class _Node extends StatelessWidget {
  const _Node({required this.icon, required this.child});

  final Widget icon;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned(
        left: 12,
        top: 26,
        bottom: 0,
        child: Container(width: 1, color: Neon.lilac.withValues(alpha: 0.16)),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 25,
              height: 25,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Neon.violet.withValues(alpha: 0.16),
              ),
              child: icon,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 3),
                child: child,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// Il pensiero di un passo: due righe, tutte con un clic.
class _Thought extends StatefulWidget {
  const _Thought(this.text, {required this.open});

  final String text;
  final bool open;

  @override
  State<_Thought> createState() => _ThoughtState();
}

class _ThoughtState extends State<_Thought> {
  late bool _open = widget.open;

  @override
  Widget build(BuildContext context) {
    final color = Colors.white.withValues(alpha: 0.72);
    return InkWell(
      onTap: () => setState(() => _open = !_open),
      borderRadius: BorderRadius.circular(6),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 160),
        alignment: Alignment.topCenter,
        child: _open
            ? MarkdownText(
                widget.text,
                color: color,
                fontSize: 13,
                artifacts: false,
              )
            : Text(
                // Chiuso è un assaggio: gli a capo lo farebbero di due
                // parole, i segni del Markdown lo sporcano.
                widget.text.replaceAll(RegExp(r'\s+|\*\*'), ' '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: color, fontSize: 13, height: 1.45),
              ),
      ),
    );
  }
}

/// Uno strumento: cosa, su cosa, com'è andata. Con un clic, la risposta
/// com'è arrivata, che va a capo invece di scorrere di lato.
class _ToolRow extends StatefulWidget {
  const _ToolRow(this.outcome, {required this.presenters, required this.open});

  final ToolOutcome outcome;
  final List<ToolPresenter> presenters;
  final bool open;

  @override
  State<_ToolRow> createState() => _ToolRowState();
}

class _ToolRowState extends State<_ToolRow> {
  late bool _open = widget.open;
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final o = widget.outcome;
    final title =
        toolPresenterFor(o, widget.presenters)?.title(context, o) ??
        toolTitle(context, o);
    // Una riga breve («Wrote lib/main.dart») si legge subito: aprirla
    // sarebbe un clic per niente.
    final inline =
        o.output.isNotEmpty &&
        o.output.length <= 120 &&
        !o.output.contains('\n');
    final canOpen = o.output.isNotEmpty && !inline;
    final head = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                if (o.target case final target? when target.isNotEmpty)
                  TextSpan(
                    text: '  ${target.replaceAll(RegExp(r'\s+'), ' ')}',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.62),
                    ),
                  ),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ),
        if (!o.ok) ...[
          const SizedBox(width: 8),
          Text(
            l10n.turnFailed(1),
            style: const TextStyle(color: HudTheme.amber, fontSize: 12),
          ),
        ],
        if (canOpen) ...[
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              _open ? LucideIcons.chevronUp : LucideIcons.chevronDown,
              size: 14,
              color: Colors.white.withValues(alpha: 0.55),
            ),
          ),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!canOpen)
          head
        else
          Tooltip(
            message: _open ? l10n.turnHideOutput : l10n.turnShowOutput,
            waitDuration: const Duration(milliseconds: 600),
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              borderRadius: BorderRadius.circular(6),
              child: head,
            ),
          ),
        if (inline)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: SelectableText(
              o.output,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.62),
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ),
        if (canOpen && _open) _raw(context, o),
      ],
    );
  }

  Widget _raw(BuildContext context, ToolOutcome o) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 6),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.32),
      borderRadius: BorderRadius.circular(7),
      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: Scrollbar(
            controller: _scroll,
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: SizedBox(
                width: double.infinity,
                child: SelectableText(
                  o.output,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.78),
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ),
            ),
          ),
        ),
        Row(
          children: [
            const SizedBox(width: 12),
            Expanded(
              child: o.truncated
                  ? Text(
                      context.l10n.turnTruncated,
                      style: const TextStyle(
                        color: HudTheme.amber,
                        fontSize: 12,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            IconButton(
              icon: Icon(
                LucideIcons.copy,
                size: 14,
                color: Colors.white.withValues(alpha: 0.6),
              ),
              tooltip: context.l10n.artifactCopy,
              onPressed: () => Clipboard.setData(ClipboardData(text: o.output)),
              constraints: const BoxConstraints(minWidth: 36, minHeight: 32),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              padding: EdgeInsets.zero,
            ),
          ],
        ),
      ],
    ),
  );
}

class _ToolIcon extends StatelessWidget {
  const _ToolIcon(this.outcome, this.presenters, {required this.size});

  final ToolOutcome outcome;
  final List<ToolPresenter> presenters;
  final double size;

  @override
  Widget build(BuildContext context) =>
      toolPresenterFor(outcome, presenters)?.icon(context, outcome, size) ??
      Icon(
        toolIcon(outcome.tool),
        size: size,
        color: outcome.ok ? Neon.lilac : HudTheme.amber,
      );
}

/// La famiglia di uno strumento, per la riga chiusa: «Comando», «Google».
String toolFamily(BuildContext context, ToolOutcome o) =>
    o.server == null ? _toolName(context.l10n, o.tool) : _pretty(o.server!);

/// La riga generica di un passaggio: «Comando», «Google · get events».
String toolTitle(BuildContext context, ToolOutcome o) => o.name == null
    ? toolFamily(context, o)
    : '${toolFamily(context, o)} · ${o.name!.replaceAll(RegExp('[_-]+'), ' ')}';

/// «google-colab» → «Google Colab».
String _pretty(String slug) => [
  for (final w in slug.split(RegExp('[_-]+')))
    if (w.isNotEmpty) '${w[0].toUpperCase()}${w.substring(1)}',
].join(' ');

String _toolName(AppLocalizations t, ToolType tool) => switch (tool) {
  ToolType.readFile => t.toolReadFile,
  ToolType.writeFile => t.toolWriteFile,
  ToolType.editFile => t.toolEditFile,
  ToolType.listDir => t.toolListDir,
  ToolType.codeMap => t.toolCodeMap,
  ToolType.grep => t.toolGrep,
  ToolType.run => t.toolRun,
  ToolType.fetch => t.toolFetch,
  ToolType.search => t.toolSearch,
  ToolType.status => t.toolStatus,
  ToolType.verify => t.toolVerify,
  ToolType.remember => t.toolRemember,
  ToolType.proposeUpdate => t.toolPropose,
  ToolType.schedule => t.toolSchedule,
  ToolType.projects => t.toolProjects,
  ToolType.package => t.toolPackage,
  ToolType.apps => t.toolApps,
  ToolType.ask => t.toolAsk,
  ToolType.skill => t.toolSkill,
  ToolType.phone => t.toolPhone,
  ToolType.threads => t.toolThreads,
  ToolType.room => t.toolRoom,
  ToolType.computer => t.toolComputer,
  ToolType.generate => t.toolGenerate,
  ToolType.images => t.toolImages,
  ToolType.github => t.toolPublish,
  ToolType.done => t.toolDone,
  ToolType.mcpScript => t.toolMcpScript,
  ToolType.mcpSearch => t.toolMcpSearch,
  // Nomi propri, uguali in ogni lingua.
  ToolType.browser => 'Browser',
  ToolType.whatsapp => 'WhatsApp',
  ToolType.instagram => 'Instagram',
  ToolType.seo => 'SEO',
  ToolType.mcp || ToolType.unknown => t.toolMcp,
};

IconData toolIcon(ToolType tool) => switch (tool) {
  ToolType.readFile => LucideIcons.fileText,
  ToolType.writeFile => LucideIcons.filePlus,
  ToolType.editFile => LucideIcons.pencil,
  ToolType.listDir || ToolType.projects => LucideIcons.folder,
  ToolType.codeMap => LucideIcons.map,
  ToolType.grep || ToolType.mcpSearch => LucideIcons.search,
  ToolType.run => LucideIcons.terminal,
  ToolType.fetch || ToolType.search || ToolType.browser => LucideIcons.globe,
  ToolType.status => LucideIcons.gauge,
  ToolType.verify => LucideIcons.shieldCheck,
  ToolType.remember => LucideIcons.bookmark,
  ToolType.proposeUpdate => LucideIcons.lightbulb,
  ToolType.schedule => LucideIcons.clock,
  ToolType.package => LucideIcons.package,
  ToolType.apps => LucideIcons.palette,
  ToolType.ask => LucideIcons.messageCircleQuestionMark,
  ToolType.skill => LucideIcons.bookOpen,
  ToolType.phone => LucideIcons.smartphone,
  ToolType.github => LucideIcons.gitBranch,
  ToolType.threads || ToolType.whatsapp => LucideIcons.messagesSquare,
  ToolType.room => LucideIcons.box,
  ToolType.seo => LucideIcons.chartLine,
  ToolType.computer => LucideIcons.mousePointer2,
  ToolType.generate => LucideIcons.image,
  ToolType.images => LucideIcons.images,
  ToolType.instagram => LucideIcons.clapperboard,
  ToolType.done => LucideIcons.check,
  ToolType.mcp || ToolType.mcpScript || ToolType.unknown => LucideIcons.plug,
};
