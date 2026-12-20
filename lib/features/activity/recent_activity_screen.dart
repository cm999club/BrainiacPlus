import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/colors.dart';
import '../../core/theme/glass_chips.dart';
import '../../core/theme/glassmorphism.dart';
import '../dashboard/dashboard_screen.dart';
import 'controllers/activity_log_controller.dart';
import 'models/activity_entry.dart';
import '../../core/utils/relative_time.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import '../../core/widgets/page_nav.dart';
import '../../core/window/app_title_bar.dart';
import '../../core/window/page_title.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

class RecentActivityScreen extends ConsumerStatefulWidget {
  const RecentActivityScreen({super.key});

  @override
  ConsumerState<RecentActivityScreen> createState() =>
      _RecentActivityScreenState();
}

class _RecentActivityScreenState extends ConsumerState<RecentActivityScreen> {
  /// Null = tutte. Il filtro era un bottone con un TODO dentro: ora è una
  /// fila di chip, solo per i tipi che nel registro ci sono davvero.
  ActivityType? _filter;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final all = ref.watch(activityLogProvider);
    final types = {for (final a in all) a.type};
    final filter = types.contains(_filter) ? _filter : null;
    final activities = filter == null
        ? all
        : [
            for (final a in all)
              if (a.type == filter) a,
          ];

    return PageEscapeScope(
      child: Scaffold(
        body: Container(
          decoration: AppTheme.backgroundGradient(isDark),
          child: SafeArea(
            child: Column(
              children: [
                _buildHeader(context),
                if (types.length > 1) _buildFilters(types, filter),
                Expanded(child: _buildActivityList(activities)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return AppTitleBar(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            const PageNavCluster(),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PageTitle(
                    child: Text(
                      context.l10n.raTitle,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    context.l10n.raSubtitle,
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilters(Set<ActivityType> types, ActivityType? selected) {
    Widget chip(String label, ActivityType? value) => ChoiceChip(
      label: Text(label),
      selected: selected == value,
      onSelected: (_) => setState(() => _filter = value),
      labelStyle: const TextStyle(fontSize: 12),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      // I colori dei chip delle altre schermate. Il chip scelto era corallo
      // sul corallo al 25%, 3,2:1 nel tema scuro; nel chiaro sotto c'era il
      // quasi bianco del tema, e le etichette bianche al 70% sparivano.
      child: GlassChipTheme(
        restInk: Colors.white70,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            chip(context.l10n.runsAll, null),
            for (final t in ActivityType.values)
              if (types.contains(t)) chip(context.l10n.raType(t.name), t),
          ],
        ),
      ),
    );
  }

  Widget _buildActivityList(List<ActivityEntry> activities) {
    if (activities.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.history, color: Colors.white38, size: 48),
            SizedBox(height: 12),
            Text(
              context.l10n.raEmpty,
              style: TextStyle(color: Colors.white70, fontSize: 16),
            ),
            SizedBox(height: 4),
            Text(
              context.l10n.raEmptyBody,
              style: TextStyle(color: Colors.white60, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, kBottomNavHeight),
      itemCount: activities.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        return _buildActivityItem(activities[index]);
      },
    );
  }

  IconData _getIcon(ActivityType type) {
    switch (type) {
      case ActivityType.terminal:
        return Icons.terminal;
      case ActivityType.file:
        return Icons.folder_open;
      case ActivityType.ai:
        return Icons.auto_awesome;
      case ActivityType.automation:
        return Icons.play_circle;
      case ActivityType.settings:
        return Icons.settings;
      case ActivityType.packages:
        return Icons.inventory_2;
    }
  }

  Widget _buildActivityItem(ActivityEntry activity) {
    return GlassCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: _getGradientColors(activity.type),
                ),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                _getIcon(activity.type),
                color: Colors.white,
                size: 24,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activity.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    activity.description,
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    formatRelativeTime(activity.timestamp),
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Color> _getGradientColors(ActivityType type) {
    switch (type) {
      case ActivityType.terminal:
        return [
          AppColors.systemGreen,
          AppColors.systemGreen.withValues(alpha: 0.6),
        ];
      case ActivityType.file:
        return [
          AppColors.systemBlue,
          AppColors.systemBlue.withValues(alpha: 0.6),
        ];
      case ActivityType.ai:
        return [HudTheme.violet, HudTheme.indigo];
      case ActivityType.automation:
        return [
          AppColors.systemOrange,
          AppColors.systemOrange.withValues(alpha: 0.6),
        ];
      case ActivityType.settings:
        return [Colors.grey.shade700, Colors.grey.shade600];
      case ActivityType.packages:
        return [HudTheme.ok, HudTheme.ok.withValues(alpha: 0.6)];
    }
  }
}
