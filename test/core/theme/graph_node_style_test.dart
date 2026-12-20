import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  double contrast(Color fg, Color bg) {
    final a = Color.alphaBlend(fg, bg).computeLuminance();
    final b = bg.computeLuminance();
    final hi = a > b ? a : b;
    final lo = a > b ? b : a;
    return (hi + 0.05) / (lo + 0.05);
  }

  test('keeps the constellation colours of each node type', () {
    expect(GraphNodeStyle.of(NodeType.task).color, HudTheme.accent);
    expect(GraphNodeStyle.of(NodeType.project).color, HudTheme.accentGlow);
    expect(GraphNodeStyle.of(NodeType.file).color, HudTheme.ok);
    expect(GraphNodeStyle.of(NodeType.config).color, HudTheme.indigo);
    expect(GraphNodeStyle.of(NodeType.command).color, HudTheme.amber);
    for (final t in [NodeType.agent, NodeType.note, NodeType.unknown]) {
      expect(GraphNodeStyle.of(t).color, GraphNodeStyle.neutral);
    }
  });

  test('the neutral colour reads on the HUD background', () {
    expect(
      contrast(GraphNodeStyle.neutral, HudTheme.background),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('every type has its own Lucide glyph, no Material Icons', () {
    expect(GraphNodeStyle.of(NodeType.task).icon, AppIcons.zap);
    expect(GraphNodeStyle.of(NodeType.project).icon, AppIcons.folder);
    expect(GraphNodeStyle.of(NodeType.file).icon, AppIcons.fileText);
    expect(GraphNodeStyle.of(NodeType.config).icon, AppIcons.settings);
    expect(GraphNodeStyle.of(NodeType.command).icon, AppIcons.terminal);
    expect(GraphNodeStyle.of(NodeType.agent).icon, AppIcons.ai);
    expect(GraphNodeStyle.of(NodeType.note).icon, AppIcons.stickyNote);
    expect(GraphNodeStyle.of(NodeType.unknown).icon, AppIcons.circle);
    final glyphs = {for (final t in NodeType.values) GraphNodeStyle.of(t).icon};
    expect(glyphs, hasLength(NodeType.values.length));
    for (final g in glyphs) {
      expect(g.fontPackage, 'lucide_icons_flutter');
    }
  });

  test('the palette is indexed by NodeType.index', () {
    expect(GraphNodeStyle.palette, hasLength(NodeType.values.length));
    for (final t in NodeType.values) {
      expect(GraphNodeStyle.palette[t.index], GraphNodeStyle.of(t));
    }
  });

  test('the code graph\'s styles (spec F3 §6.4): colour and glyph per '
      'kind, indexed by CodeNodeKind.index', () {
    expect(
      GraphNodeStyle.code(CodeNodeKind.folder),
      const GraphNodeStyle(color: HudTheme.accentGlow, icon: AppIcons.folder),
    );
    expect(
      GraphNodeStyle.code(CodeNodeKind.code),
      const GraphNodeStyle(color: HudTheme.ok, icon: AppIcons.fileCode),
    );
    expect(
      GraphNodeStyle.code(CodeNodeKind.test),
      const GraphNodeStyle(color: HudTheme.indigo, icon: AppIcons.flaskConical),
    );
    expect(
      GraphNodeStyle.code(CodeNodeKind.doc),
      const GraphNodeStyle(
        color: GraphNodeStyle.neutral,
        icon: AppIcons.stickyNote,
      ),
    );
    expect(
      GraphNodeStyle.code(CodeNodeKind.library),
      const GraphNodeStyle(
        color: GraphNodeStyle.neutral,
        icon: AppIcons.library,
      ),
    );
    expect(
      GraphNodeStyle.code(CodeNodeKind.symbol),
      const GraphNodeStyle(color: HudTheme.indigo, icon: AppIcons.braces),
    );
    expect(GraphNodeStyle.codePalette, hasLength(CodeNodeKind.values.length));
    for (final k in CodeNodeKind.values) {
      expect(GraphNodeStyle.codePalette[k.index], GraphNodeStyle.code(k));
      expect(GraphNodeStyle.code(k).icon.fontPackage, 'lucide_icons_flutter');
    }
  });
}
