// Il registro dei widget della plancia (spec 2026-10-26-dashboard-board §5 e
// §6): quali tipi questa versione sa disegnare, con quale nome, quanto grandi
// di default e dentro quali limiti. Un provider, così i test lo sostituiscono.
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import 'board_layout.dart';
import 'tiles/autonomy_tile.dart';
import 'tiles/core_tile.dart';
import 'tiles/custom_panel_tile.dart';
import 'tiles/last_project_tile.dart';
import 'tiles/machine_tile.dart';
import 'tiles/projects_tile.dart';
import 'tiles/quick_actions_tile.dart';
import 'tiles/recap_tile.dart';
import 'tiles/usage_tile.dart';

/// Disegna il widget [tile] nello spazio che la griglia gli dà.
typedef TileBuilder = Widget Function(BuildContext context, BoardTile tile);

/// Le impostazioni di [tile]; [onChanged] riceve la config nuova.
typedef TileSettingsBuilder =
    Widget Function(
      BuildContext context,
      BoardTile tile,
      ValueChanged<Map<String, Object?>> onChanged,
    );

/// Un tipo di widget: il nome nel catalogo, l'icona, le dimensioni e come
/// si disegna.
@immutable
class TileType {
  const TileType({
    required this.id,
    required this.label,
    required this.icon,
    required this.defaultSpan,
    required this.minSpan,
    required this.maxSpan,
    this.removable = true,
    this.multiInstance = false,
    required this.builder,
    this.settingsBuilder,
  });

  final String id;
  final String label;
  final IconData icon;
  final TileSpan defaultSpan, minSpan, maxSpan;
  final bool removable;

  /// Più widget di questo tipo sulla stessa plancia, con id diversi.
  final bool multiInstance;

  final TileBuilder builder;
  final TileSettingsBuilder? settingsBuilder;

  /// [span] dentro [minSpan]..[maxSpan], e al più [kBoardMaxLanes] corsie.
  TileSpan clamp(TileSpan span) => span.clampTo(
    min: minSpan,
    max: TileSpan(min(maxSpan.w, kBoardMaxLanes), maxSpan.h),
  );
}

/// I tipi di widget disponibili, in ordine di catalogo.
class TileRegistry {
  const TileRegistry(this.types);

  final List<TileType> types;

  TileType? byId(String id) {
    for (final t in types) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// La dimensione di [tile] dentro i limiti del suo tipo; di un tipo
  /// sconosciuto, quella salvata.
  TileSpan spanOf(BoardTile tile) =>
      byId(tile.type)?.clamp(tile.span) ??
      tile.span.clampTo(
        min: const TileSpan(1, 1),
        max: const TileSpan(kBoardMaxLanes, kBoardMaxRows),
      );

  Set<String> get ids => {for (final t in types) t.id};
}

/// Il nome di un tipo nella lingua dell'interfaccia; [TileType.label] resta
/// il nome italiano, per chi non ha un contesto.
extension TileTypeLabel on TileType {
  String labelIn(BuildContext context) =>
      context.l10n.boardTileLabel(id, label);
}

/// I widget che questa versione sa disegnare. Le dimensioni di default sono
/// quelle della disposizione predefinita ([kDesignedBoard]).
final List<TileType> builtInTileTypes = List.unmodifiable([
  TileType(
    id: 'lastProject',
    label: 'Ultimo progetto',
    icon: AppIcons.folderOpen,
    defaultSpan: const TileSpan(2, 4),
    minSpan: const TileSpan(2, 3),
    maxSpan: const TileSpan(4, 4),
    builder: (_, _) => const LastProjectTile(),
  ),
  TileType(
    id: 'core',
    label: 'Core',
    icon: AppIcons.radar,
    defaultSpan: const TileSpan(1, 4),
    minSpan: const TileSpan(1, 3),
    maxSpan: const TileSpan(3, 5),
    builder: (_, _) => const CoreTile(),
  ),
  TileType(
    id: 'quickActions',
    label: 'Azioni rapide',
    icon: AppIcons.zap,
    defaultSpan: const TileSpan(1, 4),
    minSpan: const TileSpan(1, 2),
    maxSpan: const TileSpan(2, 4),
    builder: (_, tile) => QuickActionsTile(tile: tile),
    settingsBuilder: quickActionsSettings,
  ),
  TileType(
    id: 'autonomy',
    label: 'Autonomia',
    icon: AppIcons.slidersHorizontal,
    defaultSpan: const TileSpan(1, 4),
    minSpan: const TileSpan(1, 3),
    maxSpan: const TileSpan(2, 4),
    builder: (_, _) => const AutonomyTile(),
  ),
  TileType(
    id: 'recap',
    label: 'Riepilogo del giorno',
    icon: AppIcons.history,
    defaultSpan: const TileSpan(2, 2),
    minSpan: const TileSpan(2, 2),
    maxSpan: const TileSpan(4, 3),
    builder: (_, _) => const RecapTile(),
  ),
  TileType(
    id: 'projects',
    label: 'Progetti',
    icon: AppIcons.folder,
    defaultSpan: const TileSpan(4, 5),
    minSpan: const TileSpan(2, 4),
    // La spec dice 6×10; la plancia ha al più 4 corsie.
    maxSpan: const TileSpan(4, 10),
    builder: (_, tile) => ProjectsTile(tile: tile),
  ),
  // Solo nel catalogo: non è in kDesignedBoard, quindi non compare da solo
  // sulle plance già salvate.
  TileType(
    id: 'machine',
    label: 'Macchina',
    icon: AppIcons.activity,
    defaultSpan: const TileSpan(1, 4),
    minSpan: const TileSpan(1, 3),
    maxSpan: const TileSpan(2, 5),
    builder: (_, _) => const MachineTile(),
  ),
  // Solo nel catalogo, come «Macchina».
  TileType(
    id: 'usage',
    label: 'Risparmio',
    icon: AppIcons.savings,
    defaultSpan: const TileSpan(1, 4),
    minSpan: const TileSpan(1, 3),
    maxSpan: const TileSpan(2, 5),
    builder: (_, _) => const UsageTile(),
  ),
  // I pannelli propri: quanti se ne vuole, ognuno con la sua config. Si
  // creano da «Crea pannello», non si scelgono fra i widget.
  TileType(
    id: kCustomTileType,
    label: 'Pannello',
    icon: AppIcons.appWindow,
    defaultSpan: const TileSpan(1, 4),
    minSpan: const TileSpan(1, 2),
    maxSpan: const TileSpan(4, 10),
    multiInstance: true,
    builder: (_, tile) => CustomPanelTile(tile: tile),
    settingsBuilder: customPanelSettings,
  ),
]);

/// I widget di BrainiacPlus fra [types], senza i pannelli della persona: per
/// chi offre un tipo e non un pannello già fatto.
List<TileType> widgetTypesOf(Iterable<TileType> types) => [
  for (final t in types)
    if (t.id != kCustomTileType) t,
];

final tileRegistryProvider = Provider<TileRegistry>(
  (ref) => TileRegistry(builtInTileTypes),
);
