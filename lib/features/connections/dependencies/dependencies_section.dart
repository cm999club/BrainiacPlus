import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/platform/dependencies.dart';
import '../../../core/platform/dependency_probe.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/install/system_install_flow.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/settings_action.dart';
import 'dependencies_providers.dart';
import 'dependency_words.dart';
import '../../../core/services/stack_logo.dart';
import '../../../core/widgets/stack_mark.dart';

/// «Dipendenze» in Connessioni (spec 2026-12-28-dependencies-design): every
/// program of others this system can have, whether it is here, what it is
/// for, and «Installa» for what is missing.
class DependenciesSection extends ConsumerWidget {
  const DependenciesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final all = ref.watch(dependencyStatesProvider);
    final here = all.where((d) => d.present).length;
    final basics = [
      for (final d in all)
        if (d.dependency.basic && !d.present) d.dependency.id,
    ];
    return Column(
      key: const ValueKey('dep.section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t.depIntro, style: _quiet(12)),
        const SizedBox(height: 12),
        _Summary(here: here, all: all.length, basics: basics),
        for (final group in DependencyGroup.values)
          if ([
                for (final d in all)
                  if (d.dependency.group == group) d,
              ]
              case final rows when rows.isNotEmpty) ...[
            const SizedBox(height: 20),
            Semantics(
              header: true,
              child: Text(
                dependencyGroupName(t, group).toUpperCase(),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            const SizedBox(height: 8),
            for (final d in rows) ...[
              _DependencyRow(
                key: ValueKey('dep.row.${d.dependency.id}'),
                state: d,
              ),
              const SizedBox(height: 8),
            ],
          ],
      ],
    );
  }
}

TextStyle _quiet(double size) => TextStyle(
  color: Colors.white.withValues(alpha: 0.65),
  fontSize: size,
  height: 1.4,
);

/// One install from this page: asks, runs, looks again, keeps what to say.
mixin _Installs<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  bool failed = false;
  String? note;

  Future<void> install(List<String> ids, String name) async {
    final t = context.l10n;
    setState(() {
      busy = true;
      note = null;
    });
    final result = await runSystemInstall(context, ref, ids: ids, name: name);
    if (!mounted) return;
    recheckDependencies(ref);
    final unseen =
        result?.ok == true &&
        ref
            .read(dependencyStatesProvider)
            .any((d) => ids.contains(d.dependency.id) && !d.present);
    setState(() {
      busy = false;
      failed = result?.ok == false || unseen;
      note = unseen ? t.depNotSeen : result?.message;
    });
  }

  /// Installing from here right now: not yet while it is still asking.
  bool get working => busy && ref.watch(systemInstallRunningProvider);

  /// The bar of a download, or of something nobody can measure.
  Widget? get progress => working
      ? Padding(
          padding: const EdgeInsets.only(top: 8),
          child: LinearProgressIndicator(
            key: const ValueKey('dep.progress'),
            value: ref.watch(systemInstallProgressProvider),
            minHeight: 4,
            backgroundColor: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(2),
          ),
        )
      : null;

  Widget? noteLine(String id) => note == null
      ? null
      : Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Semantics(
            liveRegion: true,
            child: SelectableText(
              note!,
              key: ValueKey('dep.note.$id'),
              style: TextStyle(
                color: failed ? HudTheme.amber : HudTheme.ok,
                fontSize: 11.5,
              ),
            ),
          ),
        );
}

class _Summary extends ConsumerStatefulWidget {
  const _Summary({required this.here, required this.all, required this.basics});

  final int here;
  final int all;

  /// The recommended ones that are missing.
  final List<String> basics;

  @override
  ConsumerState<_Summary> createState() => _SummaryState();
}

class _SummaryState extends ConsumerState<_Summary> with _Installs<_Summary> {
  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final running = ref.watch(systemInstallRunningProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.basics.isNotEmpty)
              SettingsAction(
                key: const ValueKey('dep.basics'),
                label: t.depInstallBasics(widget.basics.length),
                icon: AppIcons.download,
                weight: ActionWeight.primary,
                busy: working,
                onPressed: running
                    ? null
                    : () => install(widget.basics, t.depBasicsName),
              ),
            SettingsAction(
              key: const ValueKey('dep.recheck'),
              label: t.wzRecheck,
              icon: AppIcons.refresh,
              onPressed: () => recheckDependencies(ref),
            ),
            Text(
              widget.here == widget.all
                  ? t.depAllHere
                  : t.depHere(widget.here, widget.all),
              key: const ValueKey('dep.count'),
              style: _quiet(12),
            ),
          ],
        ),
        ?progress,
        ?noteLine('basics'),
      ],
    );
  }
}

class _DependencyRow extends ConsumerStatefulWidget {
  const _DependencyRow({super.key, required this.state});
  final DependencyState state;

  @override
  ConsumerState<_DependencyRow> createState() => _DependencyRowState();
}

class _DependencyRowState extends ConsumerState<_DependencyRow>
    with _Installs<_DependencyRow> {
  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final state = widget.state;
    final d = state.dependency;
    final running = ref.watch(systemInstallRunningProvider);
    final offer = installOfferFor(ref.watch(systemInstallerProvider), [d.id]);
    final tone = state.present
        ? HudTheme.ok
        : d.basic
        ? HudTheme.amber
        : Colors.white.withValues(alpha: 0.35);

    Widget? action;
    if (state.newer case final v?) {
      action = SettingsAction(
        key: ValueKey('dep.update.${d.id}'),
        label: t.depUpdate(v),
        icon: AppIcons.download,
        busy: working,
        onPressed: running ? null : () => install([d.id], d.name),
      );
    } else if (!state.present && offer.recipe != null) {
      action = SettingsAction(
        key: ValueKey('dep.install.${d.id}'),
        label: offer.isPage ? t.sysInstallOpenPage : t.commonInstall,
        icon: offer.isPage ? AppIcons.externalLink : AppIcons.download,
        busy: working,
        onPressed: running ? null : () => install([d.id], d.name),
      );
    }

    // Beside the words only where they keep room to be read.
    final narrow = MediaQuery.sizeOf(context).width < 660;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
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
              StackMark(toolLogo(d.id)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          d.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (!state.present)
                          Text(
                            d.basic
                                ? '${t.depMissing} · ${t.depBasic}'
                                : t.depMissing,
                            key: ValueKey('dep.missing.${d.id}'),
                            style: d.basic
                                ? TextStyle(color: tone, fontSize: 11.5)
                                : _quiet(11.5),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(dependencyUse(t, d.id), style: _quiet(11.5)),
                    if (state.present)
                      Text(
                        state.ours == null
                            ? state.path!
                            : t.depOurs(state.ours!),
                        key: ValueKey('dep.where.${d.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.65),
                          fontSize: 11,
                          height: 1.4,
                        ),
                      )
                    else if (offer.reason != null)
                      Text(
                        offer.reason!,
                        key: ValueKey('dep.reason.${d.id}'),
                        style: const TextStyle(
                          color: HudTheme.amber,
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                  ],
                ),
              ),
              if (action != null && !narrow) ...[
                const SizedBox(width: 12),
                action,
              ],
            ],
          ),
          if (action != null && narrow)
            Padding(
              padding: const EdgeInsets.only(left: 21, top: 8),
              child: Align(alignment: Alignment.centerLeft, child: action),
            ),
          ?progress,
          ?noteLine(d.id),
        ],
      ),
    );
  }
}
