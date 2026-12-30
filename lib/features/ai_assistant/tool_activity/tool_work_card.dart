import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart'
    show Neon, cosmicMotion;
import '../../craft_apps/craft_suite.dart';
import '../../craft_apps/craft_suite_provider.dart';
import '../../craft_apps/widgets/craft_app_logo.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/ai/mcp/mcp_server_avatar.dart';
import '../../settings/widgets/ai/mcp/mcp_server_brand.dart';
import '../models/answer_stats.dart' show formatDurationMs;
import '../tool_boxes/tool_box_frame.dart';
import 'document_marks.dart';
import 'marked_picture.dart';
import 'tool_activity.dart';

/// The cards of the programs an agent works in, one per program: live for
/// the run of [scope], or closed for the run that wrote [messageIds].
class ToolWorkCards extends StatelessWidget {
  /// While the run goes on.
  const ToolWorkCards.live({super.key, required int this.scope, this.feed})
    : messageIds = const [],
      saved = const [],
      show = null;

  /// When it is over. [saved] is what the conversation itself remembers, for
  /// a run of before this session; [show] keeps out the programs that have a
  /// box of their own for the result.
  const ToolWorkCards.finished({
    super.key,
    required this.messageIds,
    required this.saved,
    this.show,
    this.feed,
  }) : scope = null;

  final int? scope;
  final Iterable<String> messageIds;
  final List<ToolWork> saved;
  final bool Function(ToolWork work)? show;
  final ToolActivity? feed;

  @override
  Widget build(BuildContext context) {
    final feed = this.feed ?? ToolActivity.instance;
    return ListenableBuilder(
      listenable: feed,
      builder: (context, _) {
        final live = scope != null;
        var works = live
            ? feed.worksOf(scope)
            : feed.worksOfMessages(messageIds);
        if (works.isEmpty) works = saved;
        if (show case final keep?) works = works.where(keep).toList();
        if (works.isEmpty) return const SizedBox.shrink();
        // One program at a time holds the agent's hands: that one is open.
        final busy = !live
            ? null
            : works
                  .reduce(
                    (a, b) =>
                        (b.operations.lastOrNull?.id ?? -1) >
                            (a.operations.lastOrNull?.id ?? -1)
                        ? b
                        : a,
                  )
                  .server;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final w in works)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: ToolWorkCard(
                  key: ValueKey('tool-work.${w.server}'),
                  work: w,
                  live: w.server == busy,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// What the agent did, or is doing, inside one program: the operations in
/// order, how each went, and the document as the program draws it.
class ToolWorkCard extends ConsumerStatefulWidget {
  const ToolWorkCard({super.key, required this.work, required this.live});

  final ToolWork work;

  /// The agent may still ask for more.
  final bool live;

  /// The operations in sight while it works; the others are one click away.
  static const liveOperations = 4;

  @override
  ConsumerState<ToolWorkCard> createState() => _ToolWorkCardState();
}

class _ToolWorkCardState extends ConsumerState<ToolWorkCard> {
  /// The person's choice; null while the card decides: open when it works.
  bool? _open;
  bool _all = false;
  Timer? _clock;

  bool get _expanded => _open ?? widget.live;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _setClock();
  }

  @override
  void didUpdateWidget(ToolWorkCard old) {
    super.didUpdateWidget(old);
    _setClock();
  }

  /// Ticks only while an operation is open and the page is on screen.
  void _setClock() {
    final needed =
        widget.live &&
        widget.work.operations.any((o) => o.open) &&
        TickerMode.valuesOf(context).enabled;
    if (!needed) {
      _clock?.cancel();
      _clock = null;
    } else {
      _clock ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final work = widget.work;
    final app = craftAppById(work.server);
    final brand = mcpBrandOf(
      name: work.server,
      command: work.server,
      args: const [],
    );
    final name =
        app?.name ??
        (brand.label.isNotEmpty ? brand.label : _pretty(work.server));
    final place = switch (work.place) {
      WorkPlace.openWindow => t.taInWindow,
      WorkPlace.noWindow => t.taNoWindow,
      null => null,
    };
    return ToolBoxFrame(
      name: place == null ? name : '$name · $place',
      mark: app == null
          ? McpServerAvatar(brand: brand, size: 34)
          : CraftAppLogo(
              app: app,
              size: 34,
              iconPath: ref.watch(
                craftSuiteProvider.select((s) => s.icons[app.id]),
              ),
            ),
      status: _status(work),
      headline: _headline(context, work),
      action: IconButton(
        key: const ValueKey('tool-work.toggle'),
        tooltip: _expanded ? t.taHide : t.taShow,
        onPressed: () => setState(() => _open = !_expanded),
        icon: Icon(
          _expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
          size: 18,
          color: Colors.white.withValues(alpha: 0.7),
        ),
      ),
      child: _expanded ? _body(context, work) : null,
    );
  }

  (IconData, Color)? _status(ToolWork work) {
    final now = work.current;
    if (widget.live && now != null) {
      return switch (now.phase) {
        OperationPhase.waiting => (LucideIcons.hand, HudTheme.amber),
        OperationPhase.running => (LucideIcons.play, Neon.magenta),
        _ => (LucideIcons.brain, Neon.lilac),
      };
    }
    final last = work.operations.lastOrNull;
    return switch (last?.phase) {
      null => null,
      OperationPhase.stopped => (LucideIcons.square, HudTheme.amber),
      OperationPhase.failed ||
      OperationPhase.refused => (LucideIcons.triangleAlert, HudTheme.amber),
      // «43 operations · 2 failed» is not a green tick, whatever came last.
      _ when work.failed > 0 => (LucideIcons.triangleAlert, HudTheme.amber),
      _ => (LucideIcons.check, HudTheme.ok),
    };
  }

  String _headline(BuildContext context, ToolWork work) {
    final t = context.l10n;
    final now = work.current;
    if (widget.live && now != null) {
      return switch (now.phase) {
        OperationPhase.waiting => '${t.taWaiting}: ${now.words.title}',
        OperationPhase.running => _capital(now.words.title),
        _ => t.taThinking,
      };
    }
    final ms = work.took.inMilliseconds;
    return [
      if (work.operations.lastOrNull?.phase == OperationPhase.stopped)
        t.taStopped,
      t.taOperations(work.count),
      if (work.failed > 0) t.taFailed(work.failed),
      if (ms >= _worthSaying) formatDurationMs(ms),
    ].join(' · ');
  }

  Widget _body(BuildContext context, ToolWork work) {
    final t = context.l10n;
    final all = work.operations;
    final hidden = widget.live && !_all
        ? (all.length - ToolWorkCard.liveOperations).clamp(0, all.length)
        : 0;
    final earlier = hidden + work.dropped;
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (earlier > 0)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('tool-work.earlier'),
              // The dropped ones are gone: only the hidden ones come back.
              onPressed: hidden == 0 ? null : () => setState(() => _all = true),
              style: TextButton.styleFrom(
                foregroundColor: Neon.lilac,
                disabledForegroundColor: Colors.white54,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                textStyle: Theme.of(
                  context,
                ).textTheme.labelLarge?.copyWith(fontSize: 12.5),
              ),
              child: Text(t.taEarlier(earlier)),
            ),
          ),
        for (final o in all.skip(hidden)) _OperationRow(o),
      ],
    );
    final image = work.image;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: image == null
          ? list
          : LayoutBuilder(
              builder: (context, box) => box.maxWidth < 520
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _Picture(image, marks: work.marks, height: 170),
                        const SizedBox(height: 10),
                        list,
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 5, child: list),
                        const SizedBox(width: 14),
                        Expanded(
                          flex: 4,
                          child: _Picture(
                            image,
                            marks: work.marks,
                            height: 190,
                          ),
                        ),
                      ],
                    ),
            ),
    );
  }
}

/// Below a second a time tells nothing: most operations take 0,1 s.
const _worthSaying = 1000;

String _capital(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

String _pretty(String slug) => [
  for (final w in slug.split(RegExp('[_-]+')))
    if (w.isNotEmpty) '${w[0].toUpperCase()}${w.substring(1)}',
].join(' ');

class _Picture extends StatelessWidget {
  const _Picture(this.bytes, {required this.marks, required this.height});

  final Uint8List bytes;
  final List<WorkMark> marks;
  final double height;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: context.l10n.taPicture,
    child: Container(
      height: height,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      clipBehavior: Clip.antiAlias,
      child: MarkedPicture(bytes, marks: marks),
    ),
  );
}

class _OperationRow extends StatelessWidget {
  const _OperationRow(this.operation);

  final ToolOperation operation;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final o = operation;
    final quiet = Colors.white.withValues(alpha: 0.62);
    final (icon, tone, said) = switch (o.phase) {
      OperationPhase.waiting => (LucideIcons.hand, HudTheme.amber, t.taWaiting),
      OperationPhase.running => (null, Neon.magenta, t.turnWorking),
      OperationPhase.done => (LucideIcons.check, HudTheme.ok, t.taDone),
      OperationPhase.failed => (LucideIcons.x, HudTheme.amber, t.taFailedOne),
      OperationPhase.refused => (LucideIcons.ban, HudTheme.amber, t.taRefused),
      OperationPhase.stopped => (LucideIcons.square, quiet, t.taStopped),
    };
    final time = switch (o) {
      ToolOperation(:final took?) when took.inMilliseconds >= _worthSaying =>
        formatDurationMs(took.inMilliseconds),
      ToolOperation(phase: OperationPhase.running, :final startedAt?) =>
        '${DateTime.now().difference(startedAt).inSeconds} s',
      _ => null,
    };
    final trouble =
        o.phase == OperationPhase.failed ||
        o.phase == OperationPhase.refused ||
        o.phase == OperationPhase.stopped;
    return Semantics(
      container: true,
      label: '${o.words.line}: $said',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: icon != null
                  ? Icon(icon, size: 15, color: tone)
                  : Padding(
                      padding: const EdgeInsets.all(2),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: tone,
                        // Still in tests and with «Remove animations».
                        value:
                            o.progress ?? (cosmicMotion(context) ? null : 0.3),
                      ),
                    ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: o.words.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (o.words.target.isNotEmpty)
                          TextSpan(
                            text: '  ${o.words.target}',
                            style: TextStyle(color: quiet),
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
                  if (o.open && o.note != null)
                    Text(
                      o.note!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: quiet, fontSize: 12),
                    ),
                  if (o.open && o.progress != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 5, bottom: 2),
                      child: LinearProgressIndicator(
                        value: o.progress,
                        minHeight: 4,
                        borderRadius: BorderRadius.circular(2),
                        color: Neon.magenta,
                        backgroundColor: Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                ],
              ),
            ),
            if (trouble || time != null) ...[
              const SizedBox(width: 10),
              Text(
                trouble ? said : time!,
                style: TextStyle(
                  color: trouble ? HudTheme.amber : quiet,
                  fontSize: 12,
                  height: 1.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
