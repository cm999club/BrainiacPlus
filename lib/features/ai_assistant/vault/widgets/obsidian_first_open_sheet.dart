import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../../core/theme/app_icons.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../settings/widgets/settings_action.dart';
import '../../../settings/widgets/settings_text.dart';
import '../../../settings/widgets/settings_warning.dart';
import '../obsidian_app.dart';
import '../vault_exporter.dart' show tildePath;
import '../vault_settings.dart';
import '../vault_sync.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

// «Apri in Obsidian», the one way (F6 spec §9.2, §9.3, §16 commit 21):
// every «Obsidian» button — the card's, the run detail's, the runs
// header's, the graphs' — calls [openInObsidian]. A note not on disk yet
// is written first (the queue's flush); then Obsidian's registry, read and
// never written (D10), decides: a vault it knows opens the note; one it
// does not know yet gets [ObsidianFirstOpenSheet], which says how to open
// the folder once. Obsidian opens only the folders it has opened as a
// vault: an `obsidian://open` on another one does nothing useful.

void _log(String message) => developer.log(message, name: 'vault');

/// Reads Obsidian's registry for [vault], with [home] the user's (§9.1).
typedef ObsidianRegistryCheck =
    Future<ObsidianVaultKnown> Function(String vault, String home);

/// How [openInObsidian] asks whether Obsidian knows the vault: a seam, so
/// no test reads the user's own registry.
final obsidianVaultKnownProvider = Provider<ObsidianRegistryCheck>(
  (ref) =>
      (vault, home) async => obsidianKnowsVault(
        vault,
        home: home,
        environment: Platform.environment,
      ),
);

/// Opens [notePath] — a path in the vault, as its manifest has it — in
/// Obsidian; with [view], that view of a Bases file. A note not on disk
/// yet is written first; a vault Obsidian does not know gets the sheet of
/// §9.2 instead. Never throws at the screen that asked: what fails is
/// logged.
Future<void> openInObsidian(
  BuildContext context,
  WidgetRef ref,
  String notePath, {
  String? view,
}) async {
  try {
    final places = await ref.read(vaultPlacesNowProvider)();
    if (!context.mounted) return;
    final settings = ref.read(vaultSettingsProvider.notifier);
    await settings.loaded;
    if (!context.mounted) return;
    final root = ref.read(vaultSettingsProvider).rootIn(places.documents);
    final path = p.join(root, notePath);
    if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
      // A run just recorded: its note waits in the queue's 5 s.
      await ref.read(vaultSyncProvider.notifier).flush();
      if (!context.mounted) return;
    }
    final note = obsidianOpenUri(path, view: view);
    final check = ref.read(obsidianVaultKnownProvider);
    final launch = ref.read(obsidianLauncherProvider);
    final known = await check(root, places.home);
    if (known == ObsidianVaultKnown.yes) {
      await launch(note);
      return;
    }
    if (!context.mounted) return;
    await showObsidianFirstOpenSheet(
      context,
      vault: root,
      home: places.home,
      note: note,
      known: known,
    );
  } catch (e, stack) {
    _log('obsidian: cannot open $notePath: $e\n$stack');
  }
}

/// Shows [ObsidianFirstOpenSheet] over [context].
Future<void> showObsidianFirstOpenSheet(
  BuildContext context, {
  required String vault,
  required String home,
  required Uri note,
  required ObsidianVaultKnown known,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  builder: (context) => ObsidianFirstOpenSheet(
    vault: vault,
    home: home,
    note: note,
    known: known,
  ),
);

/// «Obsidian non conosce ancora questo vault» (§9.2): how to open the
/// folder once, and «Riprova», which reads the registry again and, once
/// Obsidian knows the folder, opens [note]. When the registry does not
/// read ([known] is [ObsidianVaultKnown.unknown]) «Prova comunque» opens
/// it anyway.
class ObsidianFirstOpenSheet extends ConsumerStatefulWidget {
  const ObsidianFirstOpenSheet({
    super.key,
    required this.vault,
    required this.home,
    required this.note,
    required this.known,
  });

  /// The vault's folder, as the user chose it.
  final String vault;

  /// `$HOME`, to write the folder with `~`.
  final String home;

  /// What opens once Obsidian knows the folder.
  final Uri note;

  /// What the registry said when the button was pressed.
  final ObsidianVaultKnown known;

  @override
  ConsumerState<ObsidianFirstOpenSheet> createState() =>
      _ObsidianFirstOpenSheetState();
}

class _ObsidianFirstOpenSheetState
    extends ConsumerState<ObsidianFirstOpenSheet> {
  late ObsidianVaultKnown _known = widget.known;

  /// «Riprova» found the folder still unknown.
  var _notYet = false;
  var _checking = false;
  var _copied = false;

  /// Closes the sheet, then opens [uri] (the launcher is read first: the
  /// sheet's `ref` goes with it).
  Future<void> _closeAndLaunch(Uri uri) async {
    final launch = ref.read(obsidianLauncherProvider);
    Navigator.of(context).pop();
    await launch(uri);
  }

  Future<void> _retry() async {
    setState(() => _checking = true);
    final known = await ref.read(obsidianVaultKnownProvider)(
      widget.vault,
      widget.home,
    );
    if (!mounted) return;
    if (known == ObsidianVaultKnown.yes) {
      await _closeAndLaunch(widget.note);
      return;
    }
    setState(() {
      _checking = false;
      _known = known;
      _notYet = true;
    });
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.vault));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final folder = tildePath(widget.vault, widget.home);
    final unknown = _known == ObsidianVaultKnown.unknown;
    final body = TextStyle(
      color: Colors.white.withValues(alpha: 0.85),
      fontSize: 13,
      height: 1.45,
    );
    return SafeArea(
      top: false,
      child: Container(
        key: const ValueKey('obsidian.firstOpen'),
        margin: const EdgeInsets.all(12),
        constraints: const BoxConstraints(maxWidth: 640),
        decoration: BoxDecoration(
          color: const Color(0xF0101418),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(AppIcons.vault, size: 18, color: HudTheme.accent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.l10n.ofTitle,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(context.l10n.ofIntro, style: body),
                const SizedBox(height: 10),
                _Step(1, Text(context.l10n.ofStep1, style: body)),
                const SizedBox(height: 8),
                _Step(
                  2,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.l10n.ofStep2, style: body),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SelectableText(
                            folder,
                            key: const ValueKey('obsidian.firstOpen.folder'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontFamily: 'monospace',
                              fontSize: 12.5,
                            ),
                          ),
                          SettingsAction(
                            key: const ValueKey('obsidian.firstOpen.copy'),
                            label: _copied
                                ? context.l10n.ofCopied
                                : context.l10n.ofCopyPath,
                            icon: _copied ? AppIcons.check : AppIcons.copy,
                            weight: ActionWeight.quiet,
                            onPressed: _copy,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(context.l10n.ofThen, style: body),
                if (unknown) ...[
                  const SizedBox(height: 12),
                  Text(
                    context.l10n.ofUnknown,
                    key: const ValueKey('obsidian.firstOpen.unknown'),
                    style: SettingsText.helper,
                  ),
                ],
                if (_notYet && !unknown) ...[
                  const SizedBox(height: 12),
                  SettingsWarning(
                    context.l10n.ofNotYet,
                    key: ValueKey('obsidian.firstOpen.notYet'),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    SettingsAction(
                      key: const ValueKey('obsidian.firstOpen.close'),
                      label: context.l10n.commonClose,
                      weight: ActionWeight.quiet,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    if (unknown)
                      SettingsAction(
                        key: const ValueKey('obsidian.firstOpen.anyway'),
                        label: context.l10n.ofAnyway,
                        icon: AppIcons.open,
                        onPressed: () => _closeAndLaunch(widget.note),
                      ),
                    SettingsAction(
                      key: const ValueKey('obsidian.firstOpen.retry'),
                      label: context.l10n.commonRetry,
                      icon: AppIcons.refresh,
                      busy: _checking,
                      onPressed: _retry,
                    ),
                    SettingsAction(
                      key: const ValueKey('obsidian.firstOpen.chooseVault'),
                      label: context.l10n.ofOpen,
                      icon: AppIcons.vault,
                      weight: ActionWeight.primary,
                      onPressed: () => ref.read(obsidianLauncherProvider)(
                        obsidianChooseVaultUri,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One numbered step of the guide.
class _Step extends StatelessWidget {
  const _Step(this.number, this.child);

  final int number;
  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 20,
        height: 20,
        margin: const EdgeInsets.only(top: 1),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: HudTheme.accent),
        ),
        child: Text(
          '$number',
          style: TextStyle(
            color: HudTheme.accent,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(child: child),
    ],
  );
}
