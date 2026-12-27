import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/supabase/io/supabase_cloud_machine.dart';
import '../../../core/supabase/io/supabase_machine.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/install/system_install_banner.dart';
import '../widgets/hud/hud_theme.dart';
import 'database_changes.dart';
import 'database_tables.dart';
import 'project_database_provider.dart';
import 'supabase_look.dart';

/// The way of a project's database, always in sight: work here, prepare the
/// changes, go to production. Each step opens its place.
class DatabasePath extends ConsumerWidget {
  const DatabasePath({
    super.key,
    required this.projectPath,
    required this.onLocal,
    required this.onChanges,
    required this.onCloud,
  });

  final String projectPath;
  final VoidCallback onLocal;
  final VoidCallback onChanges;
  final VoidCallback onCloud;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final here = ref.watch(projectDatabaseProvider(projectPath)).state;
    final there = ref.watch(projectCloudProvider(projectPath)).state;
    final pending = here is DbOn ? here.pending : null;
    final steps = [
      _Step(
        key: const ValueKey('db.step.local'),
        number: 1,
        title: t.pdbStepWork,
        text: switch (here) {
          DbOn(:final tables?) =>
            '${t.pdbOn} · ${t.pdbTableCount(tables.length)}',
          DbOn() => t.pdbOn,
          _ => t.pdbOff,
        },
        done: here is DbOn,
        onTap: onLocal,
      ),
      _Step(
        key: const ValueKey('db.step.changes'),
        number: 2,
        title: t.pdbStepChanges,
        text: pending == null ? t.pdbTabChanges : t.pdbToApply(pending.length),
        done: pending != null && pending.isEmpty,
        onTap: onChanges,
      ),
      _Step(
        key: const ValueKey('db.step.cloud'),
        number: 3,
        title: t.pdbStepPublish,
        text: switch (there) {
          CloudOn(:final project, :final pending?) =>
            '${project.name} · ${t.pdbToPublish(pending.length)}',
          CloudOn(:final project) => project.name,
          _ => t.pdbCloudNone,
        },
        done: there is CloudOn && (there.pending?.isEmpty ?? false),
        onTap: onCloud,
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 640
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in steps) ...[s, const SizedBox(height: 8)],
              ],
            )
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, s) in steps.indexed) ...[
                    if (i > 0)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 8),
                        child: Icon(
                          AppIcons.chevronRight,
                          size: 16,
                          color: SupabaseLook.muted,
                        ),
                      ),
                    Expanded(child: s),
                  ],
                ],
              ),
            ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    super.key,
    required this.number,
    required this.title,
    required this.text,
    required this.done,
    required this.onTap,
  });

  final int number;
  final String title;
  final String text;
  final bool done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    return Material(
      color: SupabaseLook.dark,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(
          color: done
              ? SupabaseLook.green.withValues(alpha: 0.5)
              : SupabaseLook.line,
        ),
      ),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? SupabaseLook.green : Colors.transparent,
                  border: Border.all(
                    color: done ? SupabaseLook.green : SupabaseLook.muted,
                  ),
                ),
                child: done
                    ? const Icon(
                        AppIcons.check,
                        size: 15,
                        color: SupabaseLook.dark,
                      )
                    : Text(
                        '$number',
                        style: const TextStyle(
                          color: SupabaseLook.light,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    DbHeading(title),
                    const SizedBox(height: 2),
                    DbText(text, dim: true),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The overview of the database on this computer.
class LocalDatabaseHome extends ConsumerWidget {
  const LocalDatabaseHome({
    super.key,
    required this.projectPath,
    required this.onTable,
  });

  final String projectPath;
  final ValueChanged<String> onTable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final db = ref.watch(projectDatabaseProvider(projectPath));
    final go = ref.read(projectDatabaseProvider(projectPath).notifier);
    final busy = db.work != null;
    return switch (db.state) {
      null =>
        busy ? const SizedBox() : const LinearProgressIndicator(minHeight: 2),
      DbNeeds(:final installId) => DatabaseNeeds(
        installId,
        onInstalled: () => unawaited(go.look()),
      ),
      DbTrouble(:final message) => DbNotice(
        color: HudTheme.amber,
        text: message,
        action: t.cnRecheck,
        onAction: busy ? null : () => unawaited(go.look()),
      ),
      DbOff(:final prepared) => DbCard(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        child: Column(
          children: [
            const SupabaseSymbol(size: 56),
            const SizedBox(height: 18),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                children: [
                  Text(
                    prepared ? t.pdbOffPrepared : t.pdbOffNew,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: SupabaseLook.light,
                      fontSize: 15,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    key: const ValueKey('db.start'),
                    onPressed: busy ? null : () => unawaited(go.start()),
                    icon: const Icon(AppIcons.power, size: 16),
                    label: Text(t.pdbTurnOn),
                  ),
                  const SizedBox(height: 14),
                  DbText(t.pdbWeight, dim: true),
                ],
              ),
            ),
          ],
        ),
      ),
      final DbOn on => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (on.open) ...[
            DbNotice(
              key: const ValueKey('db.open-to-network'),
              color: HudTheme.danger,
              text: t.pdbOpen,
              action: t.pdbClose,
              onAction: busy ? null : () => unawaited(go.restart()),
            ),
            const SizedBox(height: 12),
          ],
          if (on.pending == null || on.pending!.isNotEmpty) ...[
            DbNotice(
              key: const ValueKey('db.pending'),
              color: HudTheme.amber,
              text: on.pending == null
                  ? t.pdbPendingUnread
                  : t.pdbPending(on.pending!.length),
              action: on.pending == null ? null : t.pdbApply,
              onAction: busy ? null : () => unawaited(go.applyChanges()),
            ),
            const SizedBox(height: 12),
          ],
          DbCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DbHeading(t.pdbTabTables),
                const SizedBox(height: 8),
                DatabaseTables(tables: on.tables, onOpen: onTable),
              ],
            ),
          ),
          const SizedBox(height: 12),
          DbCard(
            child: _Connect(
              text: t.pdbConnectLocalWhy,
              onConnect: busy
                  ? null
                  : () => unawaited(go.connectApp(on.addresses)),
            ),
          ),
          const SizedBox(height: 12),
          DbText(t.pdbStaysOn, dim: true),
        ],
      ),
    };
  }
}

/// The overview of the cloud project [on].
class CloudDatabaseHome extends ConsumerWidget {
  const CloudDatabaseHome({
    super.key,
    required this.projectPath,
    required this.on,
    required this.onTable,
    required this.onDashboard,
  });

  final String projectPath;
  final CloudOn on;
  final ValueChanged<String> onTable;
  final VoidCallback onDashboard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final busy = ref.watch(projectCloudProvider(projectPath)).work != null;
    final go = ref.read(projectCloudProvider(projectPath).notifier);
    final pending = on.pending;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (on.project.asleep)
          DbNotice(
            key: const ValueKey('db.cloud.asleep'),
            color: HudTheme.amber,
            text: t.pdbAsleep,
            action: t.pdbDashboard,
            onAction: onDashboard,
          )
        else ...[
          if (pending == null || pending.isNotEmpty) ...[
            DbNotice(
              key: const ValueKey('db.cloud.pending'),
              color: HudTheme.amber,
              text: pending == null
                  ? t.pdbPendingUnread
                  : t.pdbToPublish(pending.length),
              action: pending == null ? null : t.pdbPublish,
              onAction: busy
                  ? null
                  : () => unawaited(
                      publishChanges(context, ref, projectPath, on.project),
                    ),
            ),
            const SizedBox(height: 12),
          ],
          DbCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DbHeading(t.pdbTabTables),
                const SizedBox(height: 8),
                DatabaseTables(tables: on.tables, onOpen: onTable),
              ],
            ),
          ),
          const SizedBox(height: 12),
          DbCard(
            child: _Connect(
              text: t.pdbConnectCloudWhy,
              onConnect: busy
                  ? null
                  : () => unawaited(go.connectApp(on.project)),
              copies: [
                (
                  const ValueKey('db.copy.address'),
                  t.pdbCopyAddress,
                  () async => '${on.project.api}',
                ),
                (
                  const ValueKey('db.copy.key'),
                  t.pdbCopyKey,
                  () => ref
                      .read(supabaseCloudProvider)
                      .publishableKey(on.project),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        DatabaseAccount(projectPath: projectPath),
      ],
    );
  }
}

/// The way back from a cloud project or from the account.
class DatabaseAccount extends ConsumerWidget {
  const DatabaseAccount({
    super.key,
    required this.projectPath,
    this.change = true,
  });

  final String projectPath;

  /// Whether another project can be chosen: one is chosen now.
  final bool change;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final busy = ref.watch(projectCloudProvider(projectPath)).work != null;
    final go = ref.read(projectCloudProvider(projectPath).notifier);
    return Wrap(
      spacing: 8,
      children: [
        if (change)
          TextButton(
            key: const ValueKey('db.cloud.change'),
            onPressed: busy ? null : () => unawaited(go.choose(null)),
            child: Text(t.pdbChangeProject),
          ),
        TextButton(
          key: const ValueKey('db.cloud.signout'),
          onPressed: busy ? null : () => unawaited(go.signOut()),
          child: Text(t.pdbSignOut),
        ),
      ],
    );
  }
}

/// What is missing, with the button that installs it.
class DatabaseNeeds extends StatelessWidget {
  const DatabaseNeeds(this.installId, {super.key, required this.onInstalled});

  final String installId;
  final VoidCallback onInstalled;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final docker = installId == 'docker';
    return SystemInstallBanner(
      key: ValueKey('db.needs.$installId'),
      id: installId,
      name: docker ? 'Docker' : 'Node.js',
      message: docker ? t.pdbNeedsDocker : t.pdbNeedsNode,
      onInstalled: onInstalled,
    );
  }
}

/// A value to copy: its button's key, its label, and how to get it.
typedef _Copy = (Key, String, Future<String?> Function());

class _Connect extends StatelessWidget {
  const _Connect({
    required this.text,
    required this.onConnect,
    this.copies = const [],
  });

  final String text;
  final VoidCallback? onConnect;
  final List<_Copy> copies;

  Future<void> _copy(BuildContext context, _Copy c) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final t = context.l10n;
    final value = await c.$3();
    if (value != null) await Clipboard.setData(ClipboardData(text: value));
    messenger?.showSnackBar(
      SnackBar(content: Text(value == null ? t.pdbUnknown : t.pdbCopied)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DbHeading(t.pdbConnect),
        const SizedBox(height: 6),
        DbText(text, dim: true),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('db.connect'),
              onPressed: onConnect,
              icon: const Icon(AppIcons.key, size: 15),
              label: Text(t.pdbConnect),
            ),
            for (final c in copies)
              TextButton.icon(
                key: c.$1,
                onPressed: () => unawaited(_copy(context, c)),
                icon: const Icon(AppIcons.copy, size: 14),
                label: Text(c.$2),
              ),
          ],
        ),
      ],
    );
  }
}
