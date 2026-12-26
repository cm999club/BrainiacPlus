import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/local_services/local_services.dart';
import '../../../core/supabase/io/supabase_machine.dart';
import '../../../core/supabase/supabase_local.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/install/system_install_banner.dart';
import '../../ai_assistant/widgets/project/panel_chrome.dart';
import '../../connections/local_services/local_web_screen.dart';
import '../widgets/hud/hud_theme.dart';
import 'project_database_provider.dart';

/// Supabase Studio of the database answering at [studio], as a page the app
/// opens inside itself.
LocalService studioService(Uri studio) => LocalService(
  id: 'supabase',
  name: 'Supabase Studio',
  port: studio.port,
  group: LocalServiceGroup.connections,
  runner: LocalServiceRunner.docker,
  runnerName: 'supabase',
  pagePath: '/project/default/editor',
);

/// «Database» of a project (spec 2026-12-26-project-database-design): its
/// own Supabase on this computer, on and off, with its tables, their rows
/// and the changes the assistant wrote and the person applies.
class ProjectDatabasePanel extends ConsumerStatefulWidget {
  const ProjectDatabasePanel({super.key, required this.projectPath});

  final String projectPath;

  @override
  ConsumerState<ProjectDatabasePanel> createState() =>
      _ProjectDatabasePanelState();
}

class _ProjectDatabasePanelState extends ConsumerState<ProjectDatabasePanel> {
  /// The table whose rows are on screen.
  String? _table;

  ProjectDatabaseController get _db =>
      ref.read(projectDatabaseProvider(widget.projectPath).notifier);

  @override
  void initState() {
    super.initState();
    // Not during the build that mounts the panel.
    Future.microtask(() {
      if (mounted) unawaited(_db.look());
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final db = ref.watch(projectDatabaseProvider(widget.projectPath));
    final state = db.state;
    final busy = db.work != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProjectPanelHeader(
          icon: AppIcons.database,
          title: t.pdDatabase,
          hint: t.pdbOnlyHere,
          trailing: IconButton(
            key: const ValueKey('db.recheck'),
            tooltip: t.cnRecheck,
            visualDensity: VisualDensity.compact,
            onPressed: busy ? null : () => unawaited(_db.look()),
            icon: const Icon(AppIcons.refresh, size: 15),
          ),
        ),
        if (busy) _Working(db.work!),
        if (!busy && db.last != null)
          _Note(
            key: const ValueKey('db.last'),
            text: db.last!.message,
            color: db.last!.ok ? HudTheme.ok : HudTheme.danger,
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            children: switch (state) {
              null => [if (!busy) const LinearProgressIndicator(minHeight: 2)],
              DbNeeds(:final installId) => [
                SystemInstallBanner(
                  key: ValueKey('db.needs.$installId'),
                  id: installId,
                  name: installId == 'docker' ? 'Docker' : 'Node.js',
                  message: installId == 'docker'
                      ? t.pdbNeedsDocker
                      : t.pdbNeedsNode,
                  onInstalled: () => unawaited(_db.look()),
                ),
              ],
              DbTrouble(:final message) => [
                _Text(message, color: HudTheme.amber),
              ],
              DbOff(:final prepared) => _off(context, prepared, busy),
              DbOn() => _on(context, state, busy),
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _off(BuildContext context, bool prepared, bool busy) {
    final t = context.l10n;
    return [
      _Text(prepared ? t.pdbOffPrepared : t.pdbOffNew),
      const SizedBox(height: 12),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: FilledButton.icon(
          key: const ValueKey('db.start'),
          onPressed: busy ? null : () => unawaited(_db.start()),
          icon: const Icon(AppIcons.power, size: 16),
          label: Text(t.pdbTurnOn),
        ),
      ),
      const SizedBox(height: 12),
      _Text(t.pdbWeight, dim: true),
    ];
  }

  List<Widget> _on(BuildContext context, DbOn on, bool busy) {
    final t = context.l10n;
    final table = _table;
    if (table != null && (on.tables?.any((x) => x.name == table) ?? false)) {
      return [
        _Rows(
          project: widget.projectPath,
          table: table,
          onBack: () => setState(() => _table = null),
        ),
      ];
    }
    final pending = on.pending;
    final tables = on.tables;
    return [
      if (on.open) ...[
        _Box(
          key: const ValueKey('db.open-to-network'),
          color: HudTheme.danger,
          text: t.pdbOpen,
          action: t.pdbClose,
          onAction: busy ? null : () => unawaited(_db.restart()),
        ),
        const SizedBox(height: 10),
      ],
      if (pending == null || pending.isNotEmpty) ...[
        _Box(
          key: const ValueKey('db.pending'),
          color: HudTheme.amber,
          text: pending == null
              ? t.pdbPendingUnread
              : t.pdbPending(pending.length),
          action: pending == null ? null : t.pdbApply,
          onAction: busy ? null : () => unawaited(_db.applyChanges()),
        ),
        const SizedBox(height: 10),
      ],
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            key: const ValueKey('db.studio'),
            onPressed: () => unawaited(
              openLocalPage(context, studioService(on.addresses.studio)),
            ),
            icon: const Icon(AppIcons.database, size: 15),
            label: Text(t.pdbStudio),
          ),
          OutlinedButton.icon(
            key: const ValueKey('db.connect'),
            onPressed: busy
                ? null
                : () => unawaited(_db.connectApp(on.addresses)),
            icon: const Icon(AppIcons.key, size: 15),
            label: Text(t.pdbConnect),
          ),
          OutlinedButton.icon(
            key: const ValueKey('db.stop'),
            onPressed: busy ? null : () => unawaited(_db.stop()),
            icon: const Icon(AppIcons.power, size: 15),
            label: Text(t.pdbTurnOff),
          ),
        ],
      ),
      const SizedBox(height: 16),
      Text(
        t.pdbTables,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.6),
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
        ),
      ),
      const SizedBox(height: 8),
      if (tables == null)
        _Text(t.pdbTablesUnread, color: HudTheme.amber)
      else if (tables.isEmpty)
        _Text(t.pdbNoTables, dim: true)
      else
        for (final x in tables) ...[
          _TableRow(x, onTap: () => setState(() => _table = x.name)),
          const SizedBox(height: 6),
        ],
      const SizedBox(height: 8),
      _Text(t.pdbStaysOn, dim: true),
    ];
  }
}

class _Working extends StatelessWidget {
  const _Working(this.work);
  final DbWork work;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final text = switch (work) {
      DbWork.starting => t.pdbStarting,
      DbWork.stopping => t.pdbStopping,
      DbWork.applying => t.pdbApplying,
      DbWork.connecting => t.pdbConnecting,
    };
    return Column(
      key: const ValueKey('db.working'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LinearProgressIndicator(minHeight: 2),
        _Note(text: text, color: HudTheme.violetSoft),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
    child: Semantics(liveRegion: true, child: _Text(text, color: color)),
  );
}

class _Text extends StatelessWidget {
  const _Text(this.text, {this.color, this.dim = false});
  final String text;
  final Color? color;
  final bool dim;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: color ?? Colors.white.withValues(alpha: dim ? 0.6 : 0.85),
      fontSize: dim ? 12 : 13,
      height: 1.4,
    ),
  );
}

/// Something to know, with the button that deals with it.
class _Box extends StatelessWidget {
  const _Box({
    super.key,
    required this.color,
    required this.text,
    this.action,
    this.onAction,
  });

  final Color color;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: 0.4)),
    ),
    child: Row(
      children: [
        Expanded(child: _Text(text)),
        if (action != null) ...[
          const SizedBox(width: 8),
          TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ],
    ),
  );
}

class _TableRow extends StatelessWidget {
  const _TableRow(this.table, {required this.onTap});
  final DbTable table;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final radius = BorderRadius.circular(10);
    return Material(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: radius,
      child: InkWell(
        key: ValueKey('db.table.${table.name}'),
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  table.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
              ),
              if (!table.protected) ...[
                Tooltip(
                  message: t.pdbUnprotectedWhy,
                  child: Text(
                    t.pdbUnprotected,
                    style: const TextStyle(
                      color: HudTheme.amber,
                      fontSize: 11.5,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Text(
                t.pdbRows(table.rows),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The first rows of a table, to look at. Changing them is Studio's.
class _Rows extends ConsumerWidget {
  const _Rows({
    required this.project,
    required this.table,
    required this.onBack,
  });

  final String project;
  final String table;
  final VoidCallback onBack;

  /// A long text is cut: the whole of it is in Studio.
  static const _cell = 80;

  static String _show(Object? v) {
    if (v == null) return '—';
    final s = '$v'.replaceAll('\n', ' ');
    return s.length > _cell ? '${s.substring(0, _cell)}…' : s;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final read = ref.watch(
      databaseRowsProvider((project: project, table: table)),
    );
    final rows = read.valueOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            TextButton.icon(
              key: const ValueKey('db.back'),
              onPressed: onBack,
              icon: const Icon(AppIcons.arrowBack, size: 15),
              label: Text(t.pdbBack),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                table,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (read.isLoading)
          const LinearProgressIndicator(minHeight: 2)
        else if (rows == null)
          _Text(t.pdbTablesUnread, color: HudTheme.amber)
        else if (rows.isEmpty)
          _Text(t.pdbNoRows, dim: true)
        else ...[
          SingleChildScrollView(
            key: const ValueKey('db.rows'),
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 34,
              dataRowMinHeight: 30,
              dataRowMaxHeight: 36,
              columnSpacing: 24,
              horizontalMargin: 8,
              columns: [
                for (final c in rows.first.keys)
                  DataColumn(
                    label: Text(
                      c,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
              rows: [
                for (final r in rows)
                  DataRow(
                    cells: [
                      for (final c in rows.first.keys)
                        DataCell(
                          Text(
                            _show(r[c]),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _Text(t.pdbRowsShown(kRowsShown), dim: true),
        ],
      ],
    );
  }
}
