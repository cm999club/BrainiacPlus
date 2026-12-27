import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import 'console_dock.dart';
import 'console_inventory.dart';
import 'console_theme.dart';
import 'project_console.dart';
import 'project_packages.dart';
import 'version_range.dart';

/// The packages the project names: what is there, what is missing, what has
/// a newer version. Every change is a command that shows in the output.
class ConsolePackagesTab extends ConsumerStatefulWidget {
  final String projectPath;
  const ConsolePackagesTab({super.key, required this.projectPath});

  @override
  ConsumerState<ConsolePackagesTab> createState() => _ConsolePackagesTabState();
}

class _ConsolePackagesTabState extends ConsumerState<ConsolePackagesTab> {
  final _name = TextEditingController();
  bool _dev = false;
  bool _badName = false;

  ConsoleInventoryController get _inventory =>
      ref.read(consoleInventoryProvider(widget.projectPath).notifier);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _add(PackageManager pm) {
    final typed = parsePackageInput(pm, _name.text);
    setState(() => _badName = typed == null);
    if (typed == null) return;
    _name.clear();
    unawaited(
      _inventory.changePackage(
        '${context.l10n.conPkgAdd} ${typed.name}',
        PackageChange.add,
        typed.name,
        version: typed.version,
        dev: _dev && pm.hasDev,
      ),
    );
  }

  Future<void> _update(ProjectPackage p) async {
    final t = context.l10n;
    final latest = p.latest!;
    if (isBigStep(latest, p.installed ?? latest) &&
        !await roomConfirm(
          context,
          title: t.conBigStepTitle(p.name, latest),
          body: t.conBigStepBody,
          keepLabel: t.commonCancel,
          go: RoomAction(
            key: const ValueKey('console.bigStep'),
            label: t.conUpdate,
            tone: RoomActionTone.primary,
            onPressed: () {},
          ),
        )) {
      return;
    }
    await _inventory.changePackage(
      '${t.conUpdate} ${p.name}',
      PackageChange.update,
      p.name,
      version: latest,
      dev: p.dev,
    );
  }

  Future<void> _remove(ProjectPackage p) async {
    final t = context.l10n;
    final yes = await roomConfirm(
      context,
      title: t.conPkgRemoveTitle(p.name),
      body: t.conPkgRemoveBody,
      keepLabel: t.commonCancel,
      go: RoomAction(
        key: const ValueKey('console.remove'),
        label: t.conRemove,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!yes) return;
    await _inventory.changePackage(
      t.conPkgRemove(p.name),
      PackageChange.remove,
      p.name,
      dev: p.dev,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final inventory = ref.watch(consoleInventoryProvider(widget.projectPath));
    final busy = ref.watch(
      projectConsoleProvider(
        widget.projectPath,
      ).select((s) => s.changingPackages),
    );
    final reading = inventory.packages;
    if (reading == null) return ConsoleNote(t.conPkgReading);
    final pm = reading.manager;
    if (pm == null) return ConsoleNote(t.conPkgNone);
    final checking = inventory.packageCheck == UpdateCheck.checking;
    final all = [...reading.packages]
      ..sort((a, b) => _rank(a).compareTo(_rank(b)));
    final summary = [
      pm.label,
      t.conPkgCount(all.length),
      if (reading.missing > 0) t.conPkgMissing(reading.missing),
      if (reading.outdated > 0) t.conPkgOutdated(reading.outdated),
      if (inventory.packageCheck == UpdateCheck.done && reading.outdated == 0)
        t.conAllFresh,
    ].join(' · ');
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              summary,
              style: const TextStyle(color: ConsoleInk.text, fontSize: 12.5),
            ),
            ConsoleAction(
              key: const ValueKey('console.installAll'),
              icon: Icons.download,
              label: t.conPkgInstallAll,
              strong: reading.missing > 0,
              onPressed: busy
                  ? null
                  : () => unawaited(_inventory.installAll(t.conPkgInstallAll)),
            ),
            ConsoleAction(
              key: const ValueKey('console.checkPackages'),
              icon: Icons.update,
              label: checking ? t.conChecking : t.conCheckUpdates,
              onPressed: checking || busy || reading.needsVenv
                  ? null
                  : () => unawaited(_inventory.checkPackages()),
            ),
            if (busy)
              Text(
                t.conPkgBusy,
                style: const TextStyle(color: ConsoleInk.orange, fontSize: 12),
              ),
          ],
        ),
        if (inventory.packageCheck == UpdateCheck.failed)
          ConsoleHint(t.conCheckFailed, color: ConsoleInk.warning),
        if (reading.needsVenv) ConsoleHint(t.conPkgVenv),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 30,
                child: ConsoleField(
                  key: const ValueKey('console.addPackage'),
                  controller: _name,
                  hint: t.conPkgAddHint,
                  icon: Icons.add,
                  onChanged: (_) {
                    if (_badName) setState(() => _badName = false);
                  },
                  onSubmitted: busy ? null : (_) => _add(pm),
                ),
              ),
            ),
            if (pm.hasDev) ...[
              const SizedBox(width: 6),
              Checkbox(
                value: _dev,
                visualDensity: VisualDensity.compact,
                activeColor: const Color(0xFF7D44F1),
                onChanged: (v) => setState(() => _dev = v ?? false),
                semanticLabel: t.conPkgDev,
              ),
              GestureDetector(
                onTap: () => setState(() => _dev = !_dev),
                child: Text(
                  t.conPkgDev,
                  style: const TextStyle(color: ConsoleInk.dim, fontSize: 12),
                ),
              ),
            ],
            const SizedBox(width: 8),
            ConsoleAction(
              icon: Icons.add,
              label: t.conPkgAdd,
              onPressed: busy ? null : () => _add(pm),
            ),
          ],
        ),
        if (_badName)
          ConsoleHint(t.conPkgBadName(pm.label), color: ConsoleInk.error),
        const SizedBox(height: 6),
        if (all.isEmpty) ConsoleHint(t.conPkgEmpty(pm.manifest)),
        for (final p in all) _row(p, busy),
      ],
    );
  }

  /// What needs a hand comes first.
  static int _rank(ProjectPackage p) => p.missing
      ? 0
      : p.outdated
      ? 1
      : p.dev
      ? 3
      : 2;

  Widget _row(ProjectPackage p, bool busy) {
    final t = context.l10n;
    return Container(
      height: 32,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x1F7D44F1))),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ConsoleInk.mono,
                  ),
                ),
                if (p.dev) ConsoleTag(t.conPkgDevTag),
                if (p.local) ConsoleTag(t.conPkgLocalTag),
                if (p.missing)
                  ConsoleTag(t.conPkgMissingTag, color: ConsoleInk.error),
              ],
            ),
          ),
          Expanded(
            flex: 1,
            child: Text(
              p.installed ?? p.wanted ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ConsoleInk.mono.copyWith(color: ConsoleInk.dim),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: p.outdated
                ? Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      key: ValueKey('console.update.${p.name}'),
                      style: TextButton.styleFrom(
                        foregroundColor: ConsoleInk.orange,
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: busy ? null : () => unawaited(_update(p)),
                      child: Text(
                        t.conUpdateTo(p.latest!),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  )
                : const SizedBox(),
          ),
          ConsoleButton(
            Icons.delete_outline,
            t.conPkgRemove(p.name),
            busy ? null : () => unawaited(_remove(p)),
            color: ConsoleInk.dim,
            size: 16,
          ),
        ],
      ),
    );
  }
}

/// A sentence in the middle of a tab.
class ConsoleNote extends StatelessWidget {
  final String text;
  const ConsoleNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: ConsoleInk.dim,
          fontSize: 12.5,
          height: 1.5,
        ),
      ),
    ),
  );
}

/// A line of explanation inside a tab.
class ConsoleHint extends StatelessWidget {
  final String text;
  final Color color;
  const ConsoleHint(this.text, {super.key, this.color = ConsoleInk.dim});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 12, height: 1.4),
    ),
  );
}

class ConsoleTag extends StatelessWidget {
  final String text;
  final Color color;
  const ConsoleTag(this.text, {super.key, this.color = ConsoleInk.violet});

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(left: 8),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(5),
      border: Border.all(color: color.withValues(alpha: 0.5)),
    ),
    child: Text(text, style: TextStyle(color: color, fontSize: 10.5)),
  );
}

/// A button with a word, in the console's colours.
class ConsoleAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool strong;
  final VoidCallback? onPressed;

  const ConsoleAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.strong = false,
  });

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      foregroundColor: strong ? ConsoleInk.night : ConsoleInk.text,
      backgroundColor: strong && onPressed != null ? ConsoleInk.orange : null,
      disabledForegroundColor: ConsoleInk.dim,
      side: BorderSide(
        color: strong && onPressed != null
            ? ConsoleInk.orange
            : ConsoleInk.violet.withValues(alpha: 0.4),
      ),
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      minimumSize: const Size(0, 30),
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 15),
    label: Text(
      label,
      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    ),
  );
}
