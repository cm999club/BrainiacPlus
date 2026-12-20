import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../features/ai_assistant/knowledge/knowledge_graph.dart';
import '../../features/ai_assistant/models/run_tone.dart';
import '../../features/dashboard/widgets/hud/hud_theme.dart';
import 'app_icons.dart';
import 'run_tone_style.dart';

/// What a node of the code graph stands for, as its style says it (spec F3
/// §6.4): a folder, a file of code, a test or a document, a library, a
/// graphify symbol.
enum CodeNodeKind { folder, code, test, doc, library, symbol }

/// How a graph node of a given [NodeType] looks: its colour and its Lucide
/// glyph. One table for every graph view (the knowledge graph, the code
/// map), so a file is the same green with the same icon everywhere.
@immutable
class GraphNodeStyle {
  const GraphNodeStyle({required this.color, required this.icon});

  final Color color;
  final IconData icon;

  /// Types without a colour of their own (agent, note, unknown): a pale
  /// lavender that still reads on the HUD night (AA on [HudTheme.background]).
  static const Color neutral = Color(0xFFC4C1E6);

  /// A node no colour group takes, while some group paints (spec F3 §6.4):
  /// [neutral] at 0.55, #7976A0 on the map (3.74:1). The group carries the
  /// colour and the glyph the type, as in Obsidian.
  static final Color rest = neutral.withValues(alpha: 0.55);

  /// The colour groups' colours, from the HUD tokens, in the order «+
  /// Gruppo» hands them out. Each reads at 3:1 on the map and on a panel,
  /// any two are ΔE ≥ 15 apart and each is ΔE ≥ 35 from [rest]. No cyan.
  static const List<Color> groupColors = [
    HudTheme.danger,
    HudTheme.accentGlow,
    HudTheme.amber,
    HudTheme.ok,
    HudTheme.indigo,
    HudTheme.violetSoft,
  ];

  /// [groupColors] as the colour picker names them.
  static const List<String> groupColorNames = [
    'rosso',
    'arancio',
    'ambra',
    'verde',
    'indaco',
    'viola',
  ];

  /// Below this contrast on the map a group's colour gets a warning.
  static const double minGroupContrast = 3;

  /// Whether an opaque [color] reads on the map ([HudTheme.background]) at
  /// [minGroupContrast].
  static bool readsOnMap(Color color) {
    final a = color.computeLuminance();
    final b = HudTheme.background.computeLuminance();
    return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05) >=
        minGroupContrast;
  }

  /// The style of a node a group (or the [rest]) paints [color]: the glyph
  /// stays the one of its [type] style.
  static GraphNodeStyle grouped(Color color, GraphNodeStyle type) =>
      GraphNodeStyle(color: color, icon: type.icon);

  static GraphNodeStyle of(NodeType type) => palette[type.index];

  /// One style per [NodeType], in declaration order: `palette[t.index]`. The
  /// canvas takes a style index per node and this list.
  static final List<GraphNodeStyle> palette = List.unmodifiable([
    for (final type in NodeType.values) _styleOf(type),
  ]);

  static GraphNodeStyle _styleOf(NodeType type) => switch (type) {
    NodeType.task => const GraphNodeStyle(
      color: HudTheme.accent,
      icon: AppIcons.zap,
    ),
    NodeType.project => const GraphNodeStyle(
      color: HudTheme.accentGlow,
      icon: AppIcons.folder,
    ),
    NodeType.file => const GraphNodeStyle(
      color: HudTheme.ok,
      icon: AppIcons.fileText,
    ),
    // Indaco, non ambra: con lo stesso colore dei comandi, un file di
    // configurazione e un comando eseguito non si distinguevano.
    NodeType.config => const GraphNodeStyle(
      color: HudTheme.indigo,
      icon: AppIcons.settings,
    ),
    NodeType.command => const GraphNodeStyle(
      color: HudTheme.amber,
      icon: AppIcons.terminal,
    ),
    NodeType.agent => const GraphNodeStyle(color: neutral, icon: AppIcons.ai),
    NodeType.note => const GraphNodeStyle(
      color: neutral,
      icon: AppIcons.stickyNote,
    ),
    NodeType.unknown => const GraphNodeStyle(
      color: neutral,
      icon: AppIcons.circle,
    ),
  };

  /// The style of a code graph node of [kind] (spec F3 §6.4).
  static GraphNodeStyle code(CodeNodeKind kind) => codePalette[kind.index];

  /// One style per [CodeNodeKind], in declaration order: the code graph's
  /// palette. A file of code is the same green with a code glyph as a file
  /// is in the memory; a folder takes the project's orange.
  static const List<GraphNodeStyle> codePalette = [
    GraphNodeStyle(color: HudTheme.accentGlow, icon: AppIcons.folder),
    GraphNodeStyle(color: HudTheme.ok, icon: AppIcons.fileCode),
    GraphNodeStyle(color: HudTheme.indigo, icon: AppIcons.flaskConical),
    GraphNodeStyle(color: neutral, icon: AppIcons.stickyNote),
    GraphNodeStyle(color: neutral, icon: AppIcons.library),
    GraphNodeStyle(color: HudTheme.indigo, icon: AppIcons.braces),
  ];

  /// The presence ring around a node an agent's run wrote (F4 spec §3.7,
  /// D6): opaque white, 16:1 on the map and ΔE ≥ 25 from every fill a node
  /// can have (the nearest is [neutral], 29). Never a fill's colour, nor
  /// the selection's, which is the node's own: a ring in the node's colour
  /// blended in or read as a selection. A dark gap always parts it from
  /// the node.
  static const Color runRing = Color(0xFFFFFFFF);

  /// The badge of each tone, by [RunTone.index] (a mark is the index + 1):
  /// a disc of the tone's colour with its glyph (✓ ! ✕ ⏻) in [runBadgeInk].
  /// The meaning is in the glyph's shape, the colour repeats it. Null for a
  /// run without a verdict, which has the ring only. The same table as
  /// every other surface of a run's tone ([RunToneStyle]).
  static final List<GraphNodeStyle?> runBadges = List.unmodifiable([
    for (final tone in RunTone.values)
      if (RunToneStyle.of(tone) case final s when s.hasBadge)
        GraphNodeStyle(color: s.color, icon: s.icon)
      else
        null,
  ]);

  /// A badge's glyph and its 1 px outline: the map's own colour.
  static const Color runBadgeInk = HudTheme.background;

  @override
  bool operator ==(Object other) =>
      other is GraphNodeStyle && other.color == color && other.icon == icon;

  @override
  int get hashCode => Object.hash(color, icon);
}
