import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/supabase/io/supabase_machine.dart';
import '../../../core/theme/app_icons.dart';
import 'project_database_provider.dart';
import 'project_database_screen.dart';
import 'supabase_look.dart';

/// «Database» among the panels of a project: Supabase's name, how its two
/// sides are, and the way in ([ProjectDatabaseScreen]).
class ProjectDatabasePanel extends ConsumerStatefulWidget {
  const ProjectDatabasePanel({super.key, required this.projectPath});

  final String projectPath;

  @override
  ConsumerState<ProjectDatabasePanel> createState() =>
      _ProjectDatabasePanelState();
}

class _ProjectDatabasePanelState extends ConsumerState<ProjectDatabasePanel> {
  @override
  void initState() {
    super.initState();
    // Not during the build that mounts the panel.
    Future.microtask(() {
      if (!mounted) return;
      unawaited(
        ref.read(projectDatabaseProvider(widget.projectPath).notifier).look(),
      );
    });
  }

  void _open(DbPlace place) =>
      unawaited(openProjectDatabase(context, widget.projectPath, place: place));

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final db = ref.watch(projectDatabaseProvider(widget.projectPath));
    final here = db.state;
    // The choice only: the account is asked when its side is opened.
    final cloud = ref
        .watch(supabaseCloudProvider)
        .store
        .read(widget.projectPath);
    return Theme(
      data: SupabaseLook.theme(Theme.of(context)),
      child: ColoredBox(
        color: SupabaseLook.page,
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: SupabaseWordmark(height: 24),
            ),
            const SizedBox(height: 18),
            _Side(
              key: const ValueKey('db.panel.local'),
              icon: AppIcons.home,
              name: t.pdbLocal,
              text: switch (here) {
                DbOn(:final tables?, :final pending?) =>
                  '${t.pdbTableCount(tables.length)} · '
                      '${t.pdbToApply(pending.length)}',
                _ => t.pdbLocalHint,
              },
              state: here is DbOn ? t.pdbOn : t.pdbOff,
              color: here is DbOn ? SupabaseLook.green : SupabaseLook.muted,
              onTap: () => _open(DbPlace.local),
            ),
            const SizedBox(height: 10),
            _Side(
              key: const ValueKey('db.panel.cloud'),
              icon: AppIcons.cloud,
              name: t.pdbCloud,
              text: t.pdbCloudHint,
              state: cloud?.name ?? t.pdbCloudNone,
              color: cloud == null
                  ? SupabaseLook.muted
                  : SupabaseLook.production,
              onTap: () => _open(DbPlace.cloud),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('db.open'),
              onPressed: () => _open(DbPlace.local),
              icon: const Icon(AppIcons.database, size: 16),
              label: Text(t.pdbOpenPage),
            ),
          ],
        ),
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({
    super.key,
    required this.icon,
    required this.name,
    required this.text,
    required this.state,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String name;
  final String text;
  final String state;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    return Material(
      color: SupabaseLook.dark,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: const BorderSide(color: SupabaseLook.line),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DbHeading(name),
                    const SizedBox(height: 2),
                    DbText(text, dim: true),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: DbPill(state, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
