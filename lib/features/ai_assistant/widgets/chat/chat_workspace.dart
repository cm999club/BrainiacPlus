import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../artifacts/artifact_scope.dart';
import '../../artifacts/doc_panel.dart';
import 'ai_chat_panel.dart';
import 'chat_sessions_sidebar.dart';
import 'chat_view_prefs.dart';
import 'chat_view_toolbar.dart' show ChatLayoutHost;

/// The conversation as the main view, the way desktop assistants and
/// editors show it: in the middle of the window, at a readable width, for
/// as long as you are talking — not a sheet sliding up over the dashboard.
///
/// A column wider than ~900px is a line of text the eye cannot follow; on a
/// narrow window it simply takes the whole width.
class ChatWorkspace extends ConsumerStatefulWidget {
  const ChatWorkspace({super.key});

  static const maxWidth = 920.0;

  /// Il pannello degli artefatti accanto alla chat: non più stretto di
  /// così, o la chat resta senza posto e l'artefatto si apre a pagina
  /// intera.
  static const artifactMinWidth = 380.0;

  @override
  ConsumerState<ChatWorkspace> createState() => _ChatWorkspaceState();
}

class _ChatWorkspaceState extends ConsumerState<ChatWorkspace> {
  /// Le larghezze mentre si trascina un bordo: si salvano a fine gesto.
  double? _liveSidebar;
  double? _livePanel;

  /// Its own node, never shared: the panel can be mounted twice (here and
  /// on a project's screen pushed above), and a FocusNode belongs to one.
  final _composerFocus = FocusNode(debugLabel: 'chat-workspace-composer');
  final _artifacts = ArtifactController();

  /// Dove sta il pannello agganciato, nelle coordinate della chat: lo
  /// scrive il layout a ogni disegno.
  Rect _dockRect = Rect.zero;

  /// Il contenuto del pannello (artefatto o file): la stessa chiave
  /// agganciato e staccato, così il passaggio non perde la bozza in corso.
  final _panelContentKey = GlobalKey(debugLabel: 'chat-panel-content');

  @override
  void initState() {
    super.initState();
    // Aperta la conversazione si scrive, come in ogni assistente: il
    // cursore è già nel campo. Solo su desktop — sul telefono farebbe
    // saltare su la tastiera sopra la risposta che si vuole leggere.
    final desktop = switch (defaultTargetPlatform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };
    if (desktop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _composerFocus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _composerFocus.dispose();
    _artifacts.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(chatLayoutProvider);
    return ArtifactScope(
      controller: _artifacts,
      child: ListenableBuilder(
        listenable: _artifacts,
        builder: (context, _) => LayoutBuilder(builder: _layout),
      ),
    );
  }

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final size = constraints.biggest;
    final prefs = ref.read(chatLayoutProvider);
    final maxWidth = constraints.maxWidth;
    // Un pannello aperto prende un lato, come in Claude: largo quanto la
    // persona l'ha lasciato (quasi metà finestra se non l'ha mai toccato),
    // mai meno di [ChatWorkspace.artifactMinWidth], e solo se alla chat
    // restano 520 px. Altrimenti la riga apre il file a pagina intera
    // ([ArtifactController.dockable]).
    _artifacts.dockable = maxWidth >= ChatWorkspace.artifactMinWidth + 520;
    final panelOpen = _artifacts.dockable && _artifacts.hasPanel;
    final docked = panelOpen && _artifacts.floating == null;
    final artifactWidth = docked
        ? (_livePanel ?? prefs.panelWidth ?? _autoPanelWidth(maxWidth))
              .clamp(
                ChatWorkspace.artifactMinWidth,
                math.max(ChatWorkspace.artifactMinWidth, maxWidth - 520),
              )
              .toDouble()
        : 0.0;
    final left = prefs.panelSide == ChatPanelSide.left;
    final available = maxWidth - artifactWidth;
    final narrow = available < 600;
    // Largo abbastanza (e se la persona le vuole): le conversazioni a
    // sinistra, sempre in vista, come negli assistenti desktop. Stretto:
    // solo la chat, e le conversazioni restano nel menu della sua
    // intestazione.
    final sidebarWidth = _liveSidebar ?? prefs.sidebarWidth;
    final withSidebar = prefs.sidebarVisible && available >= sidebarWidth + 640;
    final chatArea = withSidebar ? available - sidebarWidth : available;
    final width = math.min(prefs.readingWidth, chatArea);
    final radius = BorderRadius.circular(narrow ? 0 : 26);
    final chat = Padding(
      padding: EdgeInsets.fromLTRB(
        narrow ? 0 : 16,
        narrow ? 0 : 6,
        narrow ? 0 : 16,
        narrow ? 0 : 14,
      ),
      child: Center(
        child: SizedBox(
          width: math.min(width, chatArea - (narrow ? 0 : 32)),
          height: constraints.maxHeight,
          // La colonna della conversazione galleggia sullo spazio: una
          // lastra di vetro sola (una sfocatura per tutta la chat, mai una
          // per messaggio), il bordo che prende la luce e un alone viola.
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: narrow
                  ? null
                  : [
                      BoxShadow(
                        color: Neon.violet.withValues(alpha: 0.22),
                        blurRadius: 40,
                        spreadRadius: -12,
                      ),
                    ],
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Neon.deep.withValues(alpha: 0.50),
                        Neon.night.withValues(alpha: 0.62),
                      ],
                    ),
                    border: narrow
                        ? null
                        : Border.all(
                            color: Colors.white.withValues(alpha: 0.10),
                          ),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: AiChatPanel(
                      composerFocusNode: _composerFocus,
                      showSessionsMenu: !withSidebar,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Sempre una Row, coi figli per chiave: aprire o chiudere un artefatto
    // (o la barra delle conversazioni) non ricrea la chat, che perderebbe
    // il testo nel campo e il punto della conversazione.
    final dockSlot = docked
        ? SizedBox(key: const ValueKey('chat.dock'), width: artifactWidth)
        : null;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (withSidebar)
          ChatSessionsSidebar(
            key: const ValueKey('chat.sidebar'),
            panelWidth: sidebarWidth,
          ),
        if (left) ?dockSlot,
        Expanded(key: const ValueKey('chat.main'), child: chat),
        // Il posto del pannello agganciato: il pannello vero sta sempre
        // nello Stack qui sotto, allo stesso punto dell'albero, così il
        // trascinamento che lo stacca non perde il gesto a metà.
        if (!left) ?dockSlot,
      ],
    );
    final sidebarRight = withSidebar ? sidebarWidth : 0.0;
    _dockRect = left
        ? Rect.fromLTRB(
            sidebarRight + 12,
            6,
            sidebarRight + artifactWidth - 4,
            constraints.maxHeight - 14,
          )
        : Rect.fromLTRB(
            maxWidth - artifactWidth,
            6,
            maxWidth - 16,
            constraints.maxHeight - 14,
          );
    final l10n = context.l10n;
    return ChatLayoutHost(
      child: CosmicBackdrop(
        focus: const Alignment(0.2, -0.6),
        seed: 11,
        child: Stack(
          children: [
            Positioned.fill(child: row),
            // I bordi che si trascinano: la colonna delle conversazioni e
            // il pannello agganciato si allargano e si stringono, e
            // restano così.
            if (withSidebar)
              _ResizeEdge(
                key: const ValueKey('chat.resize.sidebar'),
                x: sidebarWidth,
                tooltip: l10n.chatLayoutResize,
                onDrag: (dx) => setState(
                  () => _liveSidebar = (sidebarWidth + dx).clamp(
                    ChatLayoutPrefs.kMinSidebarWidth,
                    ChatLayoutPrefs.kMaxSidebarWidth,
                  ),
                ),
                onEnd: () {
                  final w = _liveSidebar;
                  _liveSidebar = null;
                  if (w != null) {
                    ref
                        .read(chatLayoutProvider.notifier)
                        .update((p) => p.copyWith(sidebarWidth: w));
                  }
                },
              ),
            if (panelOpen)
              ChatDocPanelLayer(
                key: const ValueKey('chat.panel'),
                controller: _artifacts,
                size: size,
                dockRect: _dockRect,
                contentKey: _panelContentKey,
              ),
            if (docked)
              _ResizeEdge(
                key: const ValueKey('chat.resize.panel'),
                x: left ? _dockRect.right + 2 : _dockRect.left - 2,
                tooltip: l10n.chatLayoutResize,
                onDrag: (dx) => setState(
                  () => _livePanel = (artifactWidth + (left ? dx : -dx)).clamp(
                    ChatWorkspace.artifactMinWidth,
                    math.max(ChatWorkspace.artifactMinWidth, maxWidth - 520),
                  ),
                ),
                onEnd: () {
                  final w = _livePanel;
                  _livePanel = null;
                  if (w != null) {
                    ref
                        .read(chatLayoutProvider.notifier)
                        .update((p) => p.copyWith(panelWidth: w));
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  static double _autoPanelWidth(double maxWidth) => math.max(
    ChatWorkspace.artifactMinWidth,
    math.min(720.0, maxWidth * 0.44),
  );
}

/// Un bordo verticale che si trascina per cambiare una larghezza: sottile,
/// si accende sotto il mouse col cursore delle colonne.
class _ResizeEdge extends StatefulWidget {
  final double x;
  final String tooltip;
  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;

  const _ResizeEdge({
    super.key,
    required this.x,
    required this.tooltip,
    required this.onDrag,
    required this.onEnd,
  });

  @override
  State<_ResizeEdge> createState() => _ResizeEdgeState();
}

class _ResizeEdgeState extends State<_ResizeEdge> {
  bool _hot = false;
  double _dx = 0;

  @override
  Widget build(BuildContext context) => Positioned(
    left: widget.x - 5,
    top: 0,
    bottom: 0,
    width: 10,
    child: Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 800),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _hot = true),
        onExit: (_) => setState(() => _hot = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Dal punto premuto: il bordo segue il mouse senza perdere i
          // primi pixel della soglia del trascinamento.
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: (_) {
            _dx = 0;
            setState(() => _hot = true);
          },
          onHorizontalDragUpdate: (d) {
            _dx += d.delta.dx;
            widget.onDrag(_dx);
          },
          onHorizontalDragEnd: (_) {
            setState(() => _hot = false);
            widget.onEnd();
          },
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: _hot ? 3 : 0,
              margin: const EdgeInsets.symmetric(vertical: 40),
              decoration: BoxDecoration(
                color: Neon.magenta.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
