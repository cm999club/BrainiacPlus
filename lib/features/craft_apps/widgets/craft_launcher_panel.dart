import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../craft_suite.dart';
import '../craft_suite_provider.dart';
import 'craft_app_tiles.dart';
import '../../../core/widgets/app_tiles.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Opens the ArtCraft Launcher; without one, offers to install it. Every
/// «Aggiorna» and «Installa» of an app ends here: the Launcher does them.
Future<void> openLauncherOrOffer(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final suite = ref.read(craftSuiteProvider);
  if (!suite.hasLauncher) {
    await offerLauncherInstall(context, ref);
    return;
  }
  final r = await ref.read(craftSuiteProvider.notifier).launch(craftLauncher);
  if (!r.ok) messenger.showSnackBar(SnackBar(content: Text(r.message)));
}

/// Asks first (a download), then installs, then opens the Launcher.
Future<void> offerLauncherInstall(BuildContext context, WidgetRef ref) async {
  final messenger = ScaffoldMessenger.of(context);
  final yes = await roomConfirm(
    context,
    title: context.l10n.cafInstallLauncherQ,
    body: context.l10n.cafInstallLauncherBody,
    icon: Icons.download,
    keepKey: const ValueKey('craft-launcher-install-cancel'),
    go: RoomAction(
      key: const ValueKey('craft-launcher-install-confirm'),
      label: context.l10n.commonInstall,
      onPressed: () {},
    ),
  );
  if (yes != true) return;
  final r = await ref.read(craftSuiteProvider.notifier).installLauncher();
  if (!r.ok) messenger.showSnackBar(SnackBar(content: Text(r.message)));
}

/// «2 min fa»: how old the versions are, so «tutte aggiornate» is read with
/// its date.
String craftAgo(DateTime at, {DateTime? now, AppLocalizations? l10n}) {
  final t = l10n ?? italianL10n;
  final d = (now ?? DateTime.now()).difference(at);
  if (d.inMinutes < 1) return t.cafSeenNow;
  if (d.inMinutes < 60) return t.cafAgoMinutes('${d.inMinutes}');
  if (d.inHours < 24) return t.cafAgoHours('${d.inHours}');
  if (d.inDays == 1) return t.cafYesterday;
  return t.cafAgoDays('${d.inDays}');
}

/// The Launcher at the top of the ArtCraft page and of Pacchetti → Craft:
/// where it is, what is new, and the one button that matters.
class CraftLauncherPanel extends ConsumerWidget {
  const CraftLauncherPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final suite = ref.watch(craftSuiteProvider);
    final has = suite.hasLauncher;
    final version = suite.installed[craftLauncher.id]?.version ?? '';
    final updates = suite.updates;
    final icon = suite.icons[craftLauncher.id];
    const tint = Color(0xFF2F7BF5);

    final String status;
    if (!suite.loaded) {
      status = context.l10n.cafFindingLauncher;
    } else if (!has) {
      status = context.l10n.cafLauncherMissing;
    } else if (updates.isEmpty && suite.checkError != null) {
      // «Tutte aggiornate» next to a failed check would be a guess.
      status = suite.feedAt == null
          ? context.l10n.cafUpdatesUnknown
          : context.l10n.cafCheckFailed;
    } else if (updates.isEmpty) {
      status = suite.feedAt == null
          ? context.l10n.cafVersionWord(
              version.isEmpty ? context.l10n.cafVersionUnknown : version,
            )
          : context.l10n.cafAllUpToDate;
    } else {
      final names = updates.map((a) => a.name).join(', ');
      status = context.l10n.cafUpdatesList(names, updates.length);
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      key: const ValueKey('craft-launcher-panel'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tint.withValues(alpha: 0.20),
            HudTheme.violet.withValues(alpha: 0.10),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tint.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: icon == null
                    ? Container(
                        width: 46,
                        height: 46,
                        color: tint.withValues(alpha: 0.25),
                        child: const Icon(
                          Icons.rocket_launch_outlined,
                          color: Colors.white,
                        ),
                      )
                    : Image.file(
                        File(icon),
                        width: 46,
                        height: 46,
                        errorBuilder: (_, _, _) => const SizedBox(
                          width: 46,
                          height: 46,
                          child: Icon(Icons.rocket_launch_outlined),
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'ArtCraft Launcher',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (has && version.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            'v$version',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Text(
                        status,
                        key: ValueKey(status),
                        style: TextStyle(
                          color: updates.isNotEmpty
                              ? HudTheme.amber
                              : Colors.white.withValues(alpha: 0.75),
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                    if (suite.feedAt != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        context.l10n.cafVersionsRead(
                          craftAgo(suite.feedAt!, l10n: context.l10n),
                        ),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (suite.launcherInstalling) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                key: const ValueKey('craft-launcher-progress'),
                value: suite.launcherInstall,
                minHeight: 5,
                color: tint,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              suite.launcherInstall == null
                  ? context.l10n.cafVerifying
                  : context.l10n.cafDownloadingPct(
                      '${(suite.launcherInstall! * 100).round()}',
                    ),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 11.5,
              ),
            ),
          ],
          for (final why in [?suite.launcherError, ?suite.checkError]) ...[
            const SizedBox(height: 8),
            Text(
              why,
              style: const TextStyle(color: HudTheme.danger, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (has)
                FilledButton.icon(
                  key: const ValueKey('craft-launcher-open'),
                  onPressed: () => openLauncherOrOffer(context, ref),
                  icon: Icon(
                    updates.isEmpty ? Icons.open_in_new : Icons.system_update,
                    size: 16,
                  ),
                  label: Text(
                    updates.isEmpty
                        ? context.l10n.cafOpenLauncher
                        : context.l10n.cafUpdateInLauncher,
                  ),
                  style: FilledButton.styleFrom(backgroundColor: tint),
                )
              else
                FilledButton.icon(
                  key: const ValueKey('craft-launcher-install'),
                  onPressed: suite.loaded && !suite.launcherInstalling
                      ? () => offerLauncherInstall(context, ref)
                      : null,
                  icon: const Icon(Icons.download, size: 16),
                  label: Text(context.l10n.cafInstallLauncher),
                  style: FilledButton.styleFrom(backgroundColor: tint),
                ),
              TextButton.icon(
                key: const ValueKey('craft-check-now'),
                onPressed: suite.checking
                    ? null
                    : () => ref.read(craftSuiteProvider.notifier).checkNow(),
                icon: suite.checking
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync, size: 16),
                label: Text(context.l10n.cafCheckNow),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A button on an app's card that sends the user to the Launcher: to
/// update the app, or to install one that is missing.
class CraftLauncherButton extends ConsumerWidget {
  const CraftLauncherButton({
    super.key,
    required this.app,
    required this.label,
  });

  final CraftApp app;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: ValueKey('craft-launcher-for-${app.id}'),
        onPressed: () => openLauncherOrOffer(context, ref),
        icon: const Icon(Icons.rocket_launch_outlined, size: 15),
        label: Text(label),
        style: TextButton.styleFrom(
          foregroundColor: HudTheme.accentGlow,
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
      ),
    );
  }
}

/// Pacchetti → «Craft»: the Launcher panel and the installed apps with their
/// versions. Updates happen in the Launcher.
class CraftLauncherTab extends ConsumerStatefulWidget {
  const CraftLauncherTab({
    super.key,
    this.query = '',
    this.view = AppTilesView.grid,
  });

  /// The search of the Pacchetti page, applied to ArtCraft's apps.
  final String query;
  final AppTilesView view;

  @override
  ConsumerState<CraftLauncherTab> createState() => _CraftLauncherTabState();
}

class _CraftLauncherTabState extends ConsumerState<CraftLauncherTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ref.read(craftSuiteProvider).loading) return;
      ref.read(craftSuiteProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final suite = ref.watch(craftSuiteProvider);
    final matching = [
      for (final a in suite.apps)
        if (craftAppMatches(a, widget.query)) a,
    ];
    // Installed first, catalogue order inside each group.
    final apps = [
      for (final a in matching)
        if (suite.isInstalled(a)) a,
      for (final a in matching)
        if (!suite.isInstalled(a)) a,
    ];
    final unknown = suite.error != null && !suite.flatpakKnown;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        const CraftLauncherPanel(),
        const SizedBox(height: 16),
        if (!suite.loaded)
          Text(
            context.l10n.cafCheckingApps,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 12.5,
            ),
          )
        else if (apps.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(
              context.l10n.cafNoMatch(widget.query),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          )
        else
          CraftAppTiles(
            apps: apps,
            view: widget.view,
            statusUnknown: unknown,
            unavailable: ref.watch(craftSuiteServiceProvider).unavailableReason,
          ),
      ],
    );
  }
}
