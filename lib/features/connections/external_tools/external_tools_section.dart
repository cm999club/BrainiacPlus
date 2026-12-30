import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/external_tools/external_tools.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_action.dart';
import 'external_tools_providers.dart';
import '../../../core/services/stack_logo.dart';
import '../../../core/widgets/stack_mark.dart';

/// «Strumenti esterni» in Connessioni (spec
/// 2026-12-24-external-tools-design): every program of others the app runs,
/// the version in use, whether it is the one BrainiacPlus fixes, and what
/// is newer. Opening the page asks the registries; nothing changes without
/// a click.
class ExternalToolsSection extends ConsumerStatefulWidget {
  const ExternalToolsSection({super.key});

  @override
  ConsumerState<ExternalToolsSection> createState() =>
      _ExternalToolsSectionState();
}

class _ExternalToolsSectionState extends ConsumerState<ExternalToolsSection> {
  @override
  void initState() {
    super.initState();
    // Whenever the list is read (now, or after a server was added) ask for
    // the packages not asked yet.
    ref.listenManual(externalToolsProvider, (_, next) {
      final tools = next.valueOrNull;
      if (tools != null) unawaited(Future.microtask(() => _check(tools)));
    }, fireImmediately: true);
  }

  Future<void> _check(List<ExternalTool> tools, {bool force = false}) async {
    if (!mounted) return;
    await ref.read(latestVersionsProvider.notifier).check([
      for (final t in tools)
        if (t.present) ?t.source,
    ], force: force);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final tools = ref.watch(externalToolsProvider).valueOrNull;
    final latest = ref.watch(latestVersionsProvider);
    final servers = ref.watch(
      extendedSettingsProvider.select((s) => s.mcpServers.length),
    );
    final listed =
        tools?.where((x) => x.change == ToolChange.mcpServer).length ?? 0;
    final news = ref.watch(externalToolNewsCountProvider);

    List<Widget> group(
      String title,
      Set<ToolChange> changes, {
      String? note,
      Widget? after,
    }) {
      final rows = [
        for (final x in tools ?? const <ExternalTool>[])
          if (changes.contains(x.change)) x,
      ];
      if (rows.isEmpty && after == null) return const [];
      return [
        const SizedBox(height: 20),
        _GroupTitle(title, note: note),
        for (final x in rows) ...[
          _ToolRow(
            tool: x,
            asked: latest.versions.containsKey(x.source),
            latest: latest.versions[x.source],
          ),
          const SizedBox(height: 8),
        ],
        ?after,
      ];
    }

    return Column(
      key: const ValueKey('ext.section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t.extIntro, style: _quiet(12)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SettingsAction(
              key: const ValueKey('ext.check'),
              label: t.updCheckNow,
              icon: AppIcons.refresh,
              busy: tools == null || latest.checking,
              onPressed: () {
                ref.invalidate(externalToolsProvider);
                unawaited(_check(tools ?? const [], force: true));
              },
            ),
            Semantics(
              liveRegion: true,
              child: Text(
                latest.checking || tools == null
                    ? t.extChecking
                    : switch (news) {
                        null => t.extNotChecked,
                        0 => t.extNoNews,
                        final n => t.extNews(n),
                      },
                key: const ValueKey('ext.status'),
                style: _quiet(12),
              ),
            ),
          ],
        ),
        ...group(
          t.extGroupMcp,
          {ToolChange.mcpServer},
          after: tools != null && servers > listed
              ? Text(
                  t.extUnread(servers - listed),
                  key: const ValueKey('ext.unread'),
                  style: _quiet(11.5),
                )
              : null,
        ),
        ...group(t.extGroupLocal, {
          ToolChange.npx,
          ToolChange.venv,
          ToolChange.toolchain,
        }),
        ...group(t.extGroupImages, {
          ToolChange.image,
        }, note: t.extGroupImagesNote),
        ...group(t.extGroupApp, {ToolChange.app}, note: t.extGroupAppNote),
        ...group(t.extGroupOutside, {ToolChange.outside}),
      ],
    );
  }
}

TextStyle _quiet(double size) => TextStyle(
  color: Colors.white.withValues(alpha: 0.65),
  fontSize: size,
  height: 1.4,
);

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text, {this.note});
  final String text;
  final String? note;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text.toUpperCase(),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
          ),
        ),
        if (note != null) ...[
          const SizedBox(height: 4),
          Text(note!, style: _quiet(11.5)),
        ],
      ],
    ),
  );
}

class _ToolRow extends ConsumerStatefulWidget {
  const _ToolRow({
    required this.tool,
    required this.asked,
    required this.latest,
  });

  final ExternalTool tool;

  /// Whether the registry was asked, and what it said.
  final bool asked;
  final String? latest;

  @override
  ConsumerState<_ToolRow> createState() => _ToolRowState();
}

class _ToolRowState extends ConsumerState<_ToolRow> {
  bool _busy = false;
  String? _note;
  bool _failed = false;

  Future<void> _move(String version) async {
    final t = context.l10n;
    final tool = widget.tool;
    setState(() {
      _busy = true;
      _note = null;
    });
    final refusal = await ExternalToolsEditor(ref.read).move(tool, version);
    if (!mounted) return;
    ref.invalidate(externalToolsProvider);
    setState(() {
      _busy = false;
      _failed = refusal != null;
      _note = switch (refusal) {
        null when tool.change == ToolChange.mcpServer => t.extMcpDone(
          tool.name,
          version,
        ),
        null => t.extDone(tool.name, version),
        ToolBusy() => t.extFailed(tool.name, t.extBusy),
        ToolFailed(:final reason) => t.extFailed(tool.name, reason),
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final tool = widget.tool;
    final latest = widget.latest;
    final standing = standingOf(tool);
    final moves = movesOf(tool, latest);
    final now = tool.inUse ?? '';
    final ours = tool.ours ?? '';
    final grey = Colors.white.withValues(alpha: 0.4);
    final (String line, Color tone) = switch (standing) {
      ToolStanding.absent when tool.ours != null => (
        t.extAbsentOurs(ours),
        grey,
      ),
      ToolStanding.absent => (t.extAbsent, grey),
      ToolStanding.ours when tool.tried => (t.extTried(ours), HudTheme.ok),
      ToolStanding.ours => (t.extChosen(ours), HudTheme.ok),
      ToolStanding.behind => (t.extBehind(now, ours), HudTheme.amber),
      ToolStanding.ahead => (t.extAhead(now, ours), HudTheme.amber),
      ToolStanding.own => (t.extOwn(now), grey),
      ToolStanding.floating => (t.extFloating, HudTheme.amber),
      ToolStanding.unknown => (t.extUnknown, grey),
    };
    // What is newer than both what is here and what we fix.
    final newer =
        latest != null &&
        hasNews(tool, latest) &&
        (tool.ours == null || compareToolVersions(latest, ours) > 0);
    final package = tool.source?.name;

    // The command for the newest, when there is one: the person runs it.
    final command = tool.command?.replaceAll(ours, newer ? latest : ours);

    Widget button(String key, String label, String version, ActionWeight w) =>
        SettingsAction(
          key: ValueKey('ext.$key.${tool.id}'),
          label: label,
          weight: w,
          busy: _busy,
          onPressed: () => unawaited(_move(version)),
        );

    final actions = <Widget>[
      if (moves.toOurs case final v?)
        button(
          'ours',
          switch (standing) {
            ToolStanding.behind => t.extUpdateTo(v),
            ToolStanding.floating => t.extFixAt(v),
            _ => t.extBackTo(v),
          },
          v,
          ActionWeight.secondary,
        ),
      if (moves.back case final v?)
        button('back', t.extBackTo(v), v, ActionWeight.secondary),
      if (moves.toLatest case final v?)
        button(
          'latest',
          standing == ToolStanding.floating ? t.extFixAt(v) : t.extGoTo(v),
          v,
          moves.toOurs == null ? ActionWeight.secondary : ActionWeight.quiet,
        ),
      if (command != null && (newer || standing != ToolStanding.ours))
        SettingsAction(
          key: ValueKey('ext.copy.${tool.id}'),
          label: t.extCopyCommand,
          icon: AppIcons.copy,
          weight: ActionWeight.quiet,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: command));
            if (!mounted) return;
            setState(() {
              _failed = false;
              _note = '${t.extCopied}: $command';
            });
          },
        ),
      if (tool.source case final s?)
        IconButton(
          key: ValueKey('ext.page.${tool.id}'),
          tooltip: t.extWhatsNew,
          icon: const Icon(AppIcons.externalLink, size: 15),
          color: Colors.white.withValues(alpha: 0.7),
          onPressed: () => unawaited(
            launchUrl(s.page, mode: LaunchMode.externalApplication),
          ),
        ),
    ];

    return Container(
      key: ValueKey('ext.row.${tool.id}'),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: tone,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    StackMark(toolLogo(tool.id)),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            package == null ||
                                    package.toLowerCase() ==
                                        tool.name.toLowerCase()
                                ? tool.name
                                : '${tool.name}  ·  $package',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(line, style: _quiet(11.5)),
                          if (newer)
                            Text(
                              t.extLatest(latest),
                              key: ValueKey('ext.news.${tool.id}'),
                              style: const TextStyle(
                                color: HudTheme.amber,
                                fontSize: 11.5,
                                height: 1.4,
                              ),
                            )
                          else if (tool.present &&
                              widget.asked &&
                              latest == null &&
                              tool.source != null)
                            Text(t.extNoAnswer, style: _quiet(11.5)),
                          if (tool.change == ToolChange.image &&
                              moves.toOurs != null)
                            Text(t.extImageMoves, style: _quiet(11.5)),
                          if (tool.id == 'blood') ...[
                            Text(
                              t.nppAlphaShort,
                              style: const TextStyle(
                                color: HudTheme.amber,
                                fontSize: 11.5,
                                height: 1.4,
                              ),
                            ),
                            if (tool.present)
                              Text(t.extBloodProjects, style: _quiet(11.5)),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: actions,
              ),
            ],
          ),
          if (_note != null) ...[
            const SizedBox(height: 6),
            Semantics(
              liveRegion: true,
              child: SelectableText(
                _note!,
                key: ValueKey('ext.note.${tool.id}'),
                style: TextStyle(
                  color: _failed ? HudTheme.amber : HudTheme.ok,
                  fontSize: 11.5,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
