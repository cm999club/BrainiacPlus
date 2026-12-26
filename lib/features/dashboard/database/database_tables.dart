import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/supabase/supabase_cloud.dart';
import '../../../core/supabase/supabase_local.dart';
import '../../../core/theme/app_icons.dart';
import '../widgets/hud/hud_theme.dart';
import 'project_database_provider.dart';
import 'supabase_look.dart';

/// The tables of one side, each a line that opens it.
class DatabaseTables extends StatelessWidget {
  const DatabaseTables({super.key, required this.tables, required this.onOpen});

  /// Null when they could not be read.
  final List<DbTable>? tables;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final all = tables;
    if (all == null) {
      return DbText(t.pdbTablesUnread, color: HudTheme.amber);
    }
    if (all.isEmpty) return DbText(t.pdbNoTables, dim: true);
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, x) in all.indexed) ...[
            if (i > 0) const Divider(height: 1, color: SupabaseLook.line),
            _row(context, x),
          ],
        ],
      ),
    );
  }

  Widget _row(BuildContext context, DbTable x) {
    final t = context.l10n;
    return InkWell(
      key: ValueKey('db.table.${x.name}'),
      borderRadius: BorderRadius.circular(6),
      onTap: () => onOpen(x.name),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
        child: Row(
          children: [
            const Icon(AppIcons.database, size: 14, color: SupabaseLook.muted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                x.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: SupabaseLook.light,
                  fontSize: 13.5,
                ),
              ),
            ),
            if (!x.protected) ...[
              Tooltip(
                message: t.pdbUnprotectedWhy,
                child: DbPill(
                  t.pdbUnprotected,
                  color: HudTheme.amber,
                  icon: AppIcons.shieldOff,
                ),
              ),
              const SizedBox(width: 12),
            ],
            DbText(t.pdbRows(x.rows), dim: true),
            const SizedBox(width: 8),
            const Icon(
              AppIcons.chevronRight,
              size: 14,
              color: SupabaseLook.muted,
            ),
          ],
        ),
      ),
    );
  }
}

/// The first rows of a table, to look at: where Supabase's own page does not
/// open inside the app (macOS, Windows).
class DatabaseRows extends ConsumerWidget {
  const DatabaseRows({
    super.key,
    required this.project,
    required this.table,
    required this.cloud,
    required this.onBack,
  });

  final String project;
  final String table;

  /// The cloud project it is read from; this computer when null.
  final CloudProject? cloud;
  final VoidCallback onBack;

  /// A long text is cut: the whole of it is on Supabase's page.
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
      databaseRowsProvider((project: project, table: table, cloud: cloud)),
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
            Expanded(child: DbHeading(table)),
          ],
        ),
        const SizedBox(height: 8),
        if (read.isLoading)
          const LinearProgressIndicator(minHeight: 2)
        else if (rows == null)
          DbText(t.pdbTablesUnread, color: HudTheme.amber)
        else if (rows.isEmpty)
          DbText(t.pdbNoRows, dim: true)
        else ...[
          SingleChildScrollView(
            key: const ValueKey('db.rows'),
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 36,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 38,
              columnSpacing: 28,
              horizontalMargin: 8,
              columns: [
                for (final c in rows.first.keys)
                  DataColumn(
                    label: Text(
                      c,
                      style: const TextStyle(
                        color: SupabaseLook.muted,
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
                            style: const TextStyle(
                              color: SupabaseLook.light,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          DbText(t.pdbRowsShown(kRowsShown), dim: true),
        ],
      ],
    );
  }
}
