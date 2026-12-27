import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/supabase/io/supabase_cloud_machine.dart';
import '../../../core/supabase/io/supabase_machine.dart';
import '../../../core/supabase/supabase_cloud.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../widgets/hud/hud_theme.dart';
import 'project_database_provider.dart';
import 'supabase_look.dart';

/// «Modifiche»: every change of the project's database, whether it is here
/// and whether it is in production, and the two buttons that move them.
class DatabaseChanges extends ConsumerWidget {
  const DatabaseChanges({super.key, required this.projectPath});

  final String projectPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final db = ref.watch(projectDatabaseProvider(projectPath));
    final cloud = ref.watch(projectCloudProvider(projectPath));
    final here = db.state is DbOn ? (db.state! as DbOn).pending : null;
    final on = cloud.state is CloudOn ? cloud.state! as CloudOn : null;
    final busy = db.work != null || cloud.work != null;
    // Read at every build: each look rebuilds the page.
    final changes = readChanges(projectPath);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 12,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: DbText(t.pdbChangesWhy, dim: true),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('db.apply'),
                  onPressed: busy || (here?.isEmpty ?? true)
                      ? null
                      : () => unawaited(
                          ref
                              .read(
                                projectDatabaseProvider(projectPath).notifier,
                              )
                              .applyChanges(),
                        ),
                  icon: const Icon(AppIcons.check, size: 15),
                  label: Text(t.pdbApplyHere),
                ),
                FilledButton.icon(
                  key: const ValueKey('db.publish'),
                  onPressed:
                      busy ||
                          on == null ||
                          on.project.asleep ||
                          (on.pending?.isEmpty ?? false)
                      ? null
                      : () => unawaited(
                          publishChanges(context, ref, projectPath, on.project),
                        ),
                  icon: const Icon(AppIcons.upload, size: 15),
                  label: Text(t.pdbPublish),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (changes.isEmpty)
          DbCard(child: DbText(t.pdbNoChanges, dim: true))
        else
          for (final c in changes.reversed) ...[
            _Change(c, here: here, there: on?.pending),
            const SizedBox(height: 8),
          ],
      ],
    );
  }
}

class _Change extends StatelessWidget {
  const _Change(this.change, {required this.here, required this.there});

  final DbChange change;

  /// What is still to apply on this computer and in the cloud; null when
  /// not known.
  final List<String>? here;
  final List<String>? there;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    Widget where(String name, IconData icon, List<String>? pending) {
      final waiting = pending?.contains(change.version);
      return DbPill(
        '$name: ${switch (waiting) {
          null => t.pdbUnknown,
          true => t.pdbWaiting,
          false => t.pdbDone,
        }}',
        icon: icon,
        color: switch (waiting) {
          null => SupabaseLook.muted,
          true => HudTheme.amber,
          false => SupabaseLook.green,
        },
      );
    }

    final at = change.at;
    return DbCard(
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            key: ValueKey('db.change.${change.version}'),
            iconColor: SupabaseLook.muted,
            collapsedIconColor: SupabaseLook.muted,
            title: Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                DbText(change.title),
                where(t.pdbLocal, AppIcons.home, here),
                where(t.pdbCloud, AppIcons.cloud, there),
                if (change.losesData)
                  DbPill(
                    t.pdbLosesData,
                    color: HudTheme.danger,
                    icon: AppIcons.warning,
                  ),
              ],
            ),
            subtitle: at == null
                ? null
                : DbText(
                    MaterialLocalizations.of(context).formatMediumDate(at),
                    dim: true,
                  ),
            children: [_Sql(change.sql)],
          ),
        ),
      ),
    );
  }
}

class _Sql extends StatelessWidget {
  const _Sql(this.sql);
  final String sql;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    constraints: const BoxConstraints(maxHeight: 280),
    color: SupabaseLook.page,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: SelectableText(
        sql.trim(),
        style: const TextStyle(
          color: SupabaseLook.light,
          fontFamily: 'monospace',
          fontSize: 12.5,
          height: 1.5,
        ),
      ),
    ),
  );
}

/// Asks the cloud what would change, shows it, and only after a yes that
/// names the cloud project puts it in production.
Future<void> publishChanges(
  BuildContext context,
  WidgetRef ref,
  String projectPath,
  CloudProject to,
) async {
  final cloud = ref.read(projectCloudProvider(projectPath).notifier);
  final here = switch (ref.read(projectDatabaseProvider(projectPath)).state) {
    DbOn(:final pending) => pending,
    _ => null,
  };
  final plan = await cloud.plan(to);
  if (plan == null || !context.mounted) return;
  final yes = await showRoomDialog<bool>(
    context,
    builder: (_) => _PublishDialog(plan: plan, pendingHere: here),
  );
  if (yes ?? false) await cloud.publish(plan);
}

class _PublishDialog extends StatelessWidget {
  const _PublishDialog({required this.plan, required this.pendingHere});

  final CloudPlan plan;
  final List<String>? pendingHere;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final all = plan.toPublish;
    final untried =
        pendingHere == null || all.any((c) => pendingHere!.contains(c.version));
    return RoomDialog(
      title: t.pdbPublishTitle(roomName(plan.to.name)),
      icon: AppIcons.upload,
      iconColor: SupabaseLook.production,
      size: RoomDialogSize.wide,
      cancel: RoomAction(
        key: const ValueKey('db.publish.cancel'),
        label: t.commonCancel,
        onPressed: () => Navigator.of(context).pop(false),
      ),
      primary: all.isEmpty
          ? null
          : RoomAction(
              key: const ValueKey('db.publish.go'),
              label: t.pdbPublishGo,
              icon: AppIcons.upload,
              tone: all.any((c) => c.losesData)
                  ? RoomActionTone.danger
                  : RoomActionTone.primary,
              onPressed: () => Navigator.of(context).pop(true),
            ),
      body: [
        if (all.isEmpty)
          roomNote(t.pdbNothingToPublish)
        else ...[
          roomNote(t.pdbPublishBody(all.length)),
          for (final c in all) ...[
            const SizedBox(height: 6),
            DbCard(
              padding: EdgeInsets.zero,
              border: c.losesData ? HudTheme.danger : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                    child: Row(
                      children: [
                        Expanded(child: DbText(c.title)),
                        if (c.losesData)
                          DbPill(
                            t.pdbLosesData,
                            color: HudTheme.danger,
                            icon: AppIcons.warning,
                          ),
                      ],
                    ),
                  ),
                  _Sql(c.sql),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (untried)
            roomNote(
              t.pdbPublishUntried,
              key: const ValueKey('db.publish.untried'),
              color: HudTheme.amber,
            ),
          if (all.any((c) => c.losesData))
            roomNote(
              t.pdbPublishLoses,
              key: const ValueKey('db.publish.loses'),
              color: HudTheme.danger,
            ),
        ],
      ],
    );
  }
}
