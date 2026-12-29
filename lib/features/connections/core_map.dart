import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/services/model_maker.dart';
import '../../core/services/service_logo.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/brand.dart';
import '../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../core/widgets/logo_tile.dart';
import '../../core/widgets/page_nav.dart';
import '../../core/window/app_title_bar.dart';
import '../../core/window/page_title.dart';
import '../dashboard/widgets/hud/hud_theme.dart';
import 'connections_screen.dart' show ConnectionsSection;
import 'git/git_providers.dart' show GitTab, gitTabProvider;
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The family of a node on the map: its ring and its colour.
enum CoreMapGroup { engines, services, assistants, tools }

/// Where a click on a node goes in Connessioni; null = nowhere yet.
typedef CoreMapTarget = ({ConnectionsSection section, String? assistant});

/// One service around the Core, with its own logo.
class CoreMapNode {
  const CoreMapNode(
    this.label,
    this.asset,
    this.group, [
    this.target,
    this.gitTab,
  ]);

  final String label;
  final String asset;
  final CoreMapGroup group;
  final CoreMapTarget? target;

  /// Which of the three tabs a node of the Git section opens.
  final GitTab? gitTab;
}

/// Everything that turns around BrainiacPlus (the user's request of
/// 2026-12-13): the AI engines on the inner ring, the services, the
/// external assistants and the tools on the outer one. Each with its
/// official logo from [ServiceLogo] or [ModelMaker].
final List<CoreMapNode> coreMapNodes = [
  CoreMapNode(
    ServiceLogo.ollama.label,
    ServiceLogo.ollama.asset,
    CoreMapGroup.engines,
  ),
  CoreMapNode(
    ServiceLogo.dwarfStar.label,
    ServiceLogo.dwarfStar.asset,
    CoreMapGroup.engines,
  ),
  CoreMapNode(
    ModelMaker.qwen.label,
    ModelMaker.qwen.asset,
    CoreMapGroup.engines,
  ),
  CoreMapNode(
    ServiceLogo.comfyUi.label,
    ServiceLogo.comfyUi.asset,
    CoreMapGroup.engines,
  ),
  CoreMapNode(
    ServiceLogo.github.label,
    ServiceLogo.github.asset,
    CoreMapGroup.services,
    (section: ConnectionsSection.git, assistant: null),
    GitTab.github,
  ),
  CoreMapNode(
    ServiceLogo.gitlab.label,
    ServiceLogo.gitlab.asset,
    CoreMapGroup.services,
    (section: ConnectionsSection.git, assistant: null),
    GitTab.gitlab,
  ),
  CoreMapNode(
    ServiceLogo.git.label,
    ServiceLogo.git.asset,
    CoreMapGroup.services,
    (section: ConnectionsSection.git, assistant: null),
    GitTab.git,
  ),
  CoreMapNode(
    ServiceLogo.docker.label,
    ServiceLogo.docker.asset,
    CoreMapGroup.services,
  ),
  CoreMapNode(
    ServiceLogo.openWa.label,
    ServiceLogo.openWa.asset,
    CoreMapGroup.services,
  ),
  CoreMapNode(
    ServiceLogo.instagram.label,
    ServiceLogo.instagram.asset,
    CoreMapGroup.services,
    (section: ConnectionsSection.instagram, assistant: null),
  ),
  CoreMapNode(
    ServiceLogo.artCraft.label,
    ServiceLogo.artCraft.asset,
    CoreMapGroup.services,
  ),
  CoreMapNode(
    ServiceLogo.claude.label,
    ServiceLogo.claude.asset,
    CoreMapGroup.assistants,
    (section: ConnectionsSection.assistants, assistant: 'Claude Code'),
  ),
  CoreMapNode(
    ServiceLogo.chatGpt.label,
    ServiceLogo.chatGpt.asset,
    CoreMapGroup.assistants,
    (section: ConnectionsSection.assistants, assistant: 'Codex CLI'),
  ),
  CoreMapNode(
    ServiceLogo.chrome.label,
    ServiceLogo.chrome.asset,
    CoreMapGroup.tools,
  ),
  CoreMapNode(
    ServiceLogo.mcp.label,
    ServiceLogo.mcp.asset,
    CoreMapGroup.tools,
    (section: ConnectionsSection.mcpServers, assistant: null),
  ),
  CoreMapNode(
    ServiceLogo.playwright.label,
    ServiceLogo.playwright.asset,
    CoreMapGroup.tools,
    (section: ConnectionsSection.mcpServers, assistant: null),
  ),
  CoreMapNode(
    ServiceLogo.blender.label,
    ServiceLogo.blender.asset,
    CoreMapGroup.tools,
    (section: ConnectionsSection.mcpServers, assistant: null),
  ),
];

/// The service logos the map shows (for the test that every logo is used).
final Set<ServiceLogo> coreMapLogos = {
  for (final l in ServiceLogo.values)
    if (coreMapNodes.any((n) => n.asset == l.asset)) l,
};

Color _toneOf(CoreMapGroup g) => switch (g) {
  CoreMapGroup.engines => HudTheme.accent,
  CoreMapGroup.services => HudTheme.ok,
  CoreMapGroup.assistants => Brand.ember,
  CoreMapGroup.tools => Brand.indigo,
};

String _groupName(BuildContext context, CoreMapGroup g) => switch (g) {
  CoreMapGroup.engines => context.l10n.cmEngines,
  CoreMapGroup.services => context.l10n.cmServices,
  CoreMapGroup.assistants => context.l10n.cnSecAssistants,
  CoreMapGroup.tools => context.l10n.cmTools,
};

/// The button at the foot of the Connessioni menu that opens the map.
class CoreMapButton extends StatelessWidget {
  const CoreMapButton({super.key, required this.onTap, this.selected = false});

  final VoidCallback onTap;

  /// True while the map is open on the right.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('connections.coreMap'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Brand.violet.withValues(alpha: 0.28),
                Brand.coral.withValues(alpha: 0.18),
              ],
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? HudTheme.accent.withValues(alpha: 0.6)
                  : Colors.white.withValues(alpha: 0.14),
            ),
          ),
          child: Row(
            children: [
              const BrandMark(size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.cmTitle,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      context.l10n.cmButtonSub(coreMapNodes.length),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 11.5,
                      ),
                    ),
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

/// The map of the Core as a page of its own, for windows too narrow for
/// the two columns of Connessioni. A click on a node Connessioni manages
/// pops with its [CoreMapTarget].
class CoreMapPage extends StatelessWidget {
  const CoreMapPage({super.key});

  static Future<CoreMapTarget?> open(BuildContext context) => Navigator.of(
    context,
  ).push<CoreMapTarget>(MaterialPageRoute(builder: (_) => const CoreMapPage()));

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return PageEscapeScope(
      child: Scaffold(
        body: Container(
          decoration: AppTheme.backgroundGradient(isDark),
          child: CosmicBackdrop(
            child: SafeArea(
              child: Column(
                children: [
                  AppTitleBar(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(
                        children: [
                          const PageNavCluster(),
                          const SizedBox(width: 4),
                          Flexible(
                            child: PageTitle(
                              child: Text(
                                context.l10n.cmTitle.toUpperCase(),
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 3,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: CoreMapView(
                      onSelect: (t) => Navigator.of(context).pop(t),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The map of the Core: the BrainiacPlus mark in the middle, the AI
/// engines on the inner ring and everything else on the outer one, turning
/// slowly (still with «Rimuovi animazioni» and in tests). It fills the
/// space it is given: the right column of Connessioni, or [CoreMapPage].
/// [onSelect] hears a click on a node Connessioni manages.
class CoreMapView extends ConsumerStatefulWidget {
  const CoreMapView({super.key, required this.onSelect});

  final ValueChanged<CoreMapTarget> onSelect;

  @override
  ConsumerState<CoreMapView> createState() => _CoreMapViewState();
}

class _CoreMapViewState extends ConsumerState<CoreMapView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 160),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (cosmicMotion(context)) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _legend(context),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => _orbit(context, box.biggest),
          ),
        ),
      ],
    );
  }

  Widget _legend(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
    child: Wrap(
      alignment: WrapAlignment.center,
      spacing: 18,
      runSpacing: 6,
      children: [
        for (final g in CoreMapGroup.values)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: _toneOf(g),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _groupName(context, g),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
      ],
    ),
  );

  Widget _orbit(BuildContext context, Size size) {
    final inner = coreMapNodes
        .where((n) => n.group == CoreMapGroup.engines)
        .toList();
    final outer = coreMapNodes
        .where((n) => n.group != CoreMapGroup.engines)
        .toList();
    final side = math.min(size.width, size.height);
    final center = Offset(size.width / 2, size.height / 2);
    final rIn = side * 0.22;
    final rOut = side * 0.40;
    final node = (side * 0.085).clamp(40.0, 64.0);

    return AnimatedBuilder(
      animation: _spin,
      builder: (context, _) {
        final turn = _spin.value * 2 * math.pi;
        Offset at(int i, int n, double r, double phase) {
          final a = -math.pi / 2 + phase + i * 2 * math.pi / n;
          return center + Offset(math.cos(a) * r, math.sin(a) * r);
        }

        final placed = [
          for (var i = 0; i < inner.length; i++)
            (inner[i], at(i, inner.length, rIn, -turn * 1.6)),
          for (var i = 0; i < outer.length; i++)
            (outer[i], at(i, outer.length, rOut, turn)),
        ];
        return Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _OrbitPainter(
                  center: center,
                  rings: [rIn, rOut],
                  spokes: [for (final (n, p) in placed) (p, _toneOf(n.group))],
                ),
              ),
            ),
            Positioned(
              left: center.dx - side * 0.09,
              top: center.dy - side * 0.09,
              width: side * 0.18,
              height: side * 0.18,
              child: _Core(size: side * 0.18),
            ),
            for (final (n, p) in placed)
              Positioned(
                left: p.dx - node,
                top: p.dy - node / 2,
                width: node * 2,
                child: _Node(
                  key: ValueKey('coreMap.${n.label}'),
                  node: n,
                  size: node,
                  onTap: n.target == null
                      ? null
                      : () {
                          if (n.gitTab case final tab?) {
                            ref.read(gitTabProvider.notifier).state = tab;
                          }
                          widget.onSelect(n.target!);
                        },
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Core extends StatelessWidget {
  const _Core({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            Brand.violet.withValues(alpha: 0.55),
            Brand.night.withValues(alpha: 0.2),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: Brand.violet.withValues(alpha: 0.55),
            blurRadius: size * 0.45,
            spreadRadius: size * 0.04,
          ),
          BoxShadow(
            color: Brand.coral.withValues(alpha: 0.25),
            blurRadius: size * 0.9,
          ),
        ],
        border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
      ),
      padding: EdgeInsets.all(size * 0.16),
      child: const FittedBox(child: BrandMark(size: 120)),
    );
  }
}

class _Node extends StatelessWidget {
  const _Node({
    super.key,
    required this.node,
    required this.size,
    required this.onTap,
  });

  final CoreMapNode node;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tone = _toneOf(node.group);
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: size,
          height: size,
          padding: EdgeInsets.all(size * 0.16),
          decoration: BoxDecoration(
            color: Brand.duskGlass.withValues(alpha: 0.92),
            shape: BoxShape.circle,
            border: Border.all(color: tone.withValues(alpha: 0.8), width: 1.6),
            boxShadow: [
              BoxShadow(color: tone.withValues(alpha: 0.35), blurRadius: 14),
            ],
          ),
          child: LogoTile(
            asset: node.asset,
            label: node.label,
            size: size * 0.68,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          node.label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.9),
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
    return Semantics(
      button: onTap != null,
      label: node.label,
      child: Tooltip(
        message: '${node.label} · ${_groupName(context, node.group)}',
        child: onTap == null
            ? body
            : MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(onTap: onTap, child: body),
              ),
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  _OrbitPainter({
    required this.center,
    required this.rings,
    required this.spokes,
  });

  final Offset center;
  final List<double> rings;
  final List<(Offset, Color)> spokes;

  @override
  void paint(Canvas canvas, Size size) {
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: 0.12);
    for (final r in rings) {
      canvas.drawCircle(center, r, ring);
    }
    for (final (p, tone) in spokes) {
      final line = Paint()
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          colors: [tone.withValues(alpha: 0.05), tone.withValues(alpha: 0.5)],
        ).createShader(Rect.fromPoints(center, p));
      canvas.drawLine(center, p, line);
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter old) =>
      old.center != center || old.spokes != spokes || old.rings != rings;
}
