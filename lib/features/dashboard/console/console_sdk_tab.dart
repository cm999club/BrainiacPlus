import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../widgets/first_steps_card.dart' show openUrlProvider;
import 'console_inventory.dart';
import 'console_packages_tab.dart';
import 'console_theme.dart';
import 'project_console.dart';
import 'project_sdks.dart';
import 'project_toolbox.dart';
import '../../../core/services/stack_logo.dart';
import '../../../core/widgets/stack_mark.dart';

/// The programs the project is made with: which version is here, which one
/// the project asks for and where it says so, and how to get or renew it.
class ConsoleSdkTab extends ConsumerWidget {
  final String projectPath;
  const ConsoleSdkTab({super.key, required this.projectPath});

  Future<void> _change(
    BuildContext context,
    WidgetRef ref,
    SdkStatus sdk,
    SdkWay way,
  ) async {
    if (way case SdkPage(:final url)) {
      await ref.read(openUrlProvider)(url);
      return;
    }
    final t = context.l10n;
    final name = sdk.need.name;
    final yes = await roomConfirm(
      context,
      title: sdk.missing
          ? t.conSdkInstallTitle(name)
          : t.conSdkUpdateTitle(name),
      body: t.conSdkUpdateBody,
      detail: Text(switch (way) {
        SdkCommand(:final command) => command,
        SdkApt(:final packages) => 'apt-get install ${packages.join(' ')}',
        SdkDownload(:final recipe) => recipe.command ?? '',
        SdkPage(:final url) => url,
      }, style: ConsoleInk.mono.copyWith(color: ConsoleInk.orange)),
      keepLabel: t.commonCancel,
      icon: Icons.download,
      go: RoomAction(
        key: const ValueKey('console.sdk.go'),
        label: sdk.missing ? t.conSdkInstall : t.conUpdate,
        tone: RoomActionTone.primary,
        onPressed: () {},
      ),
    );
    if (!yes) return;
    await ref
        .read(consoleInventoryProvider(projectPath).notifier)
        .changeSdk('${sdk.missing ? t.conSdkInstall : t.conUpdate} $name', way);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final inventory = ref.watch(consoleInventoryProvider(projectPath));
    final busy = ref.watch(
      projectConsoleProvider(projectPath).select(
        (s) =>
            s.tasks.any((x) => x.run.running && x.source == ConsoleSource.sdk),
      ),
    );
    final sdks = inventory.sdks;
    if (sdks == null) return ConsoleNote(t.conPkgReading);
    if (sdks.isEmpty) return ConsoleNote(t.conSdkNone);
    final checking = inventory.sdkCheck == UpdateCheck.checking;
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: ConsoleAction(
            key: const ValueKey('console.checkSdks'),
            icon: Icons.update,
            label: checking ? t.conChecking : t.conCheckUpdates,
            onPressed: checking
                ? null
                : () => unawaited(
                    ref
                        .read(consoleInventoryProvider(projectPath).notifier)
                        .checkSdks(),
                  ),
          ),
        ),
        if (inventory.sdkCheck == UpdateCheck.failed)
          ConsoleHint(t.conCheckFailed, color: ConsoleInk.warning),
        const SizedBox(height: 4),
        for (final sdk in sdks) _row(context, ref, sdk, busy),
      ],
    );
  }

  Widget _row(BuildContext context, WidgetRef ref, SdkStatus sdk, bool busy) {
    final t = context.l10n;
    final need = sdk.need;
    final (Color color, IconData mark, String verdict) = sdk.missing
        ? (ConsoleInk.error, Icons.close, t.conSdkMissing)
        : sdk.outOfRange
        ? (ConsoleInk.warning, Icons.warning_amber_rounded, t.conSdkOut)
        : sdk.outdated
        ? (ConsoleInk.orange, Icons.arrow_upward, t.conSdkNewer(sdk.latest!))
        : (ConsoleInk.violet, Icons.check, t.conSdkOk);
    final way = ref.read(projectToolboxProvider).wayFor(sdk);
    // A version nobody asked to change shows no button: «a posto».
    final offered = sdk.missing || sdk.outOfRange || sdk.outdated ? way : null;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x1F7D44F1))),
      ),
      child: Row(
        children: [
          StackMark(toolLogo(need.id), size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      need.name,
                      style: const TextStyle(
                        color: ConsoleInk.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (sdk.version != null) ...[
                      const SizedBox(width: 8),
                      Text(sdk.version!, style: ConsoleInk.mono),
                    ],
                    const SizedBox(width: 10),
                    Icon(mark, size: 14, color: color),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        verdict,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: color, fontSize: 12),
                      ),
                    ),
                  ],
                ),
                if (need.range != null)
                  Text(
                    t.conSdkWants(need.range!, need.saidBy ?? ''),
                    style: const TextStyle(
                      color: ConsoleInk.dim,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                if (sdk.path != null)
                  Text(
                    sdk.path!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ConsoleInk.mono.copyWith(
                      color: ConsoleInk.dim,
                      fontSize: 11.5,
                    ),
                  ),
              ],
            ),
          ),
          if (offered != null)
            ConsoleAction(
              key: ValueKey('console.sdk.${need.id}'),
              icon: offered is SdkPage ? Icons.open_in_new : Icons.download,
              label: offered is SdkPage
                  ? t.conSdkPage
                  : sdk.missing
                  ? t.conSdkInstall
                  : t.conUpdate,
              strong: sdk.missing,
              onPressed: busy
                  ? null
                  : () => unawaited(_change(context, ref, sdk, offered)),
            ),
        ],
      ),
    );
  }
}
