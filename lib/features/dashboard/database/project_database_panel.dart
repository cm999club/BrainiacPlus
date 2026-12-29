import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/supabase/io/supabase_machine.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../ai_assistant/widgets/project/panel_chrome.dart';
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
    return GlassPane(
      child: ProjectPanelBody(
        top: [
          ProjectPanelHeader(
            icon: AppIcons.database,
            title: 'Database',
            hint: t.pdbPanelHint,
          ),
        ],
        content: [
          const Padding(
            padding: EdgeInsets.only(bottom: 14),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SupabaseWordmark(height: 22),
            ),
          ),
          GlassTile(
            key: const ValueKey('db.panel.local'),
            icon: AppIcons.home,
            title: t.pdbLocal,
            subtitle: switch (here) {
              DbOn(:final tables?, :final pending?) =>
                '${t.pdbTableCount(tables.length)} · '
                    '${t.pdbToApply(pending.length)}',
              _ => t.pdbLocalHint,
            },
            padding: _roomy,
            trailing: GlassPill(
              here is DbOn ? t.pdbOn : t.pdbOff,
              color: here is DbOn ? SupabaseLook.green : null,
            ),
            onTap: () => _open(DbPlace.local),
          ),
          GlassTile(
            key: const ValueKey('db.panel.cloud'),
            icon: AppIcons.cloud,
            title: t.pdbCloud,
            subtitle: t.pdbCloudHint,
            padding: _roomy,
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: GlassPill(
                cloud?.name ?? t.pdbCloudNone,
                color: cloud == null ? null : SupabaseLook.production,
              ),
            ),
            onTap: () => _open(DbPlace.cloud),
          ),
          const SizedBox(height: 8),
          GlassButton(
            key: const ValueKey('db.open'),
            icon: AppIcons.database,
            label: t.pdbOpenPage,
            tone: SupabaseLook.green,
            expand: true,
            onPressed: () => _open(DbPlace.local),
          ),
        ],
      ),
    );
  }

  static const _roomy = EdgeInsets.fromLTRB(16, 18, 14, 18);
}
