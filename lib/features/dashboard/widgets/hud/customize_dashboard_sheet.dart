import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../board/board_controller.dart';
import '../../board/board_layout.dart';
import '../../board/tile_registry.dart';
import 'hud_theme.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Apre il foglio «Personalizza plancia».
Future<void> showCustomizeDashboardSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const CustomizeDashboardSheet(),
  );
}

/// Riordina, toglie e rimette i widget della plancia. Ogni gesto si applica
/// e si scrive subito: non c'è un «Salva» da dimenticare, e un'app chiusa
/// appena dopo non perde la modifica.
class CustomizeDashboardSheet extends ConsumerWidget {
  const CustomizeDashboardSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = ref.watch(boardControllerProvider);
    final controller = ref.read(boardControllerProvider.notifier);
    final registry = ref.watch(tileRegistryProvider);
    final isDefault = layout == BoardLayout.defaults(controller.available);

    // Ogni gesto scrive subito, senza aspettare la scrittura differita.
    void edit(void Function() change) {
      change();
      unawaited(controller.flush());
    }

    final offBoard = [
      for (final type in registry.types)
        if (!type.multiInstance && !layout.tiles.any((t) => t.type == type.id))
          type,
    ];

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(12),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          maxWidth: 560,
        ),
        decoration: BoxDecoration(
          color: HudTheme.background.withValues(alpha: 0.97),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.dashboard_customize_outlined,
                      color: HudTheme.accent,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.l10n.cuTitle,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: isDefault
                          ? null
                          : () => edit(controller.reset),
                      child: Text(context.l10n.commonRestore),
                    ),
                    IconButton(
                      tooltip: context.l10n.commonClose,
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close, color: Colors.white54),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  context.l10n.cuHint.withKeys,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ),
              Flexible(
                child: ReorderableListView.builder(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                  itemCount: layout.tiles.length,
                  onReorderItem: (from, to) =>
                      edit(() => controller.move(from, to)),
                  itemBuilder: (context, i) {
                    final tile = layout.tiles[i];
                    final type = registry.byId(tile.type);
                    return ListTile(
                      key: ValueKey(tile.id),
                      leading: Icon(
                        type?.icon ?? AppIcons.info,
                        color: HudTheme.accent,
                      ),
                      title: Text(
                        type?.label ?? context.l10n.cuUnavailable,
                        style: const TextStyle(color: Colors.white),
                      ),
                      subtitle: Text(
                        '${tile.span}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: true,
                            onChanged: type?.removable == false
                                ? null
                                : (_) => edit(() => controller.remove(tile.id)),
                          ),
                          ReorderableDragStartListener(
                            index: i,
                            child: const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(
                                Icons.drag_indicator,
                                color: Colors.white38,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                  footer: offBoard.isEmpty
                      ? null
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                              child: Text(
                                context.l10n.cuOff,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.6),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            for (final type in offBoard)
                              ListTile(
                                key: ValueKey('off:${type.id}'),
                                leading: Icon(type.icon, color: Colors.white38),
                                title: Text(
                                  type.label,
                                  style: const TextStyle(color: Colors.white60),
                                ),
                                subtitle: Text(
                                  '${type.defaultSpan}',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.6),
                                    fontSize: 11,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                                trailing: Switch(
                                  value: false,
                                  onChanged: (_) => edit(
                                    () => controller.add(
                                      type.id,
                                      span: type.defaultSpan,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
