import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;
import 'artifact_scope.dart';
import 'artifact_view.dart';
import 'chat_file_view.dart';

/// Il pannello dei file della chat: una lastra di vetro sopra lo spazio,
/// con in cima una maniglia. Agganciato sta a destra e la chat gli fa
/// posto; trascinando la maniglia si stacca e va dove vuoi, sopra la chat,
/// e dall'angolo in basso a destra si allarga. Il pulsante accanto alla
/// maniglia (o un doppio clic) lo riaggancia.
///
/// Mostra l'artefatto o il file aperto nel [controller]; il contenuto ha
/// una [GlobalKey] della chat ([contentKey]), così staccarlo o
/// riagganciarlo non perde quello che stavi scrivendo.
class ChatDocPanel extends StatelessWidget {
  final ArtifactController controller;
  final bool floating;
  final GlobalKey contentKey;

  /// La maniglia: inizio, spostamento e fine del trascinamento, nelle
  /// coordinate di chi ospita il pannello.
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final GestureDragUpdateCallback? onResize;
  final VoidCallback onToggleDock;

  const ChatDocPanel({
    super.key,
    required this.controller,
    required this.floating,
    required this.contentKey,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onToggleDock,
    this.onResize,
  });

  static const minWidth = 320.0;
  static const minHeight = 260.0;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final artifact = controller.open;
    final file = controller.openFile;
    final Widget content = artifact != null
        ? ArtifactView(
            key: contentKey,
            artifact: artifact,
            onClose: controller.close,
          )
        : ChatFileView(key: contentKey, path: file!, onClose: controller.close);
    final shape = BorderRadius.circular(22);
    return DecoratedBox(
      key: const ValueKey('artifact.panel'),
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          BoxShadow(
            color: Neon.violet.withValues(alpha: floating ? 0.42 : 0.24),
            blurRadius: floating ? 44 : 30,
            spreadRadius: -8,
          ),
          if (floating)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.55),
              blurRadius: 30,
              offset: const Offset(0, 16),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: shape,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Neon.deep.withValues(alpha: 0.86),
                  Neon.night.withValues(alpha: 0.82),
                ],
              ),
              border: Border.all(
                color: floating
                    ? Neon.magenta.withValues(alpha: 0.45)
                    : Neon.lilac.withValues(alpha: 0.22),
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Grip(
                        floating: floating,
                        onDragStart: onDragStart,
                        onDragUpdate: onDragUpdate,
                        onToggleDock: onToggleDock,
                        dragTip: l10n.chatPanelDrag,
                        dockTip: floating
                            ? l10n.chatPanelDock
                            : l10n.chatPanelFloat,
                      ),
                      Expanded(child: content),
                    ],
                  ),
                  if (floating && onResize != null)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: _ResizeCorner(
                        onResize: onResize!,
                        tip: l10n.chatPanelResize,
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

class _Grip extends StatelessWidget {
  final bool floating;
  final GestureDragStartCallback onDragStart;
  final GestureDragUpdateCallback onDragUpdate;
  final VoidCallback onToggleDock;
  final String dragTip;
  final String dockTip;

  const _Grip({
    required this.floating,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onToggleDock,
    required this.dragTip,
    required this.dockTip,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: Row(
        children: [
          Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: Tooltip(
                message: dragTip,
                waitDuration: const Duration(milliseconds: 900),
                child: GestureDetector(
                  key: const ValueKey('chatpanel.grip'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: onDragStart,
                  onPanUpdate: onDragUpdate,
                  onDoubleTap: onToggleDock,
                  child: Center(
                    child: Container(
                      width: 46,
                      height: 5,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(3),
                        gradient: LinearGradient(
                          colors: [
                            Neon.violet.withValues(alpha: 0.9),
                            Neon.magenta.withValues(alpha: 0.9),
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Neon.magenta.withValues(alpha: 0.5),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('chatpanel.dock'),
            tooltip: dockTip,
            onPressed: onToggleDock,
            icon: Icon(
              floating ? AppIcons.panelDock : AppIcons.panelFloat,
              size: 15,
            ),
            color: Colors.white60,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 34, minHeight: 28),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class _ResizeCorner extends StatelessWidget {
  final GestureDragUpdateCallback onResize;
  final String tip;

  const _ResizeCorner({required this.onResize, required this.tip});

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeDownRight,
    child: Tooltip(
      message: tip,
      waitDuration: const Duration(milliseconds: 900),
      child: GestureDetector(
        key: const ValueKey('chatpanel.resize'),
        behavior: HitTestBehavior.opaque,
        onPanUpdate: onResize,
        child: SizedBox(
          width: 22,
          height: 22,
          child: Icon(
            AppIcons.resize,
            size: 13,
            color: Neon.lilac.withValues(alpha: 0.7),
          ),
        ),
      ),
    ),
  );
}

/// Il pannello staccato resta dentro la chat ([size]): mai più piccolo di
/// [ChatDocPanel.minWidth]×[ChatDocPanel.minHeight], mai più grande della
/// chat, e mai fuori, così la maniglia è sempre a portata di mano.
Rect clampChatPanel(Rect r, Size size) {
  final w = r.width.clamp(ChatDocPanel.minWidth, size.width).toDouble();
  final h = r.height.clamp(ChatDocPanel.minHeight, size.height).toDouble();
  final left = r.left.clamp(0.0, math.max(0.0, size.width - w)).toDouble();
  final top = r.top.clamp(0.0, math.max(0.0, size.height - h)).toDouble();
  return Rect.fromLTWH(left, top, w, h);
}

/// Dove va il pannello quando si stacca col pulsante: in alto a destra,
/// un po' dentro dal bordo, alto quasi quanto la chat.
Rect defaultFloatingPanel(Size size) {
  final w = math.min(560.0, size.width * 0.42);
  return clampChatPanel(
    Rect.fromLTWH(
      size.width - w - 48,
      36,
      w,
      math.max(ChatDocPanel.minHeight, size.height * 0.78),
    ),
    size,
  );
}

/// Il pannello dentro lo `Stack` della chat, sempre allo stesso punto
/// dell'albero: agganciato in [dockRect], staccato dove l'ha lasciato la
/// persona. Così il trascinamento che lo stacca non perde il gesto a metà
/// e il contenuto non perde la bozza.
class ChatDocPanelLayer extends StatelessWidget {
  final ArtifactController controller;

  /// La misura della chat che lo ospita.
  final Size size;
  final Rect dockRect;
  final GlobalKey contentKey;

  const ChatDocPanelLayer({
    super.key,
    required this.controller,
    required this.size,
    required this.dockRect,
    required this.contentKey,
  });

  @override
  Widget build(BuildContext context) {
    final floating = controller.floating;
    return Positioned.fromRect(
      rect: floating == null ? dockRect : clampChatPanel(floating, size),
      child: ChatDocPanel(
        controller: controller,
        floating: floating != null,
        contentKey: contentKey,
        onDragStart: (_) {
          // Il primo trascinamento lo stacca da dove sta, un po' più
          // basso dell'intera chat: alto quanto lei potrebbe solo
          // scorrere di lato.
          if (controller.floating == null) {
            controller.moveTo(
              clampChatPanel(
                Rect.fromLTWH(
                  dockRect.left,
                  dockRect.top,
                  dockRect.width,
                  math.min(dockRect.height, size.height * 0.78),
                ),
                size,
              ),
            );
          }
        },
        onDragUpdate: (d) {
          final r = controller.floating;
          if (r == null) return;
          controller.moveTo(clampChatPanel(r.shift(d.delta), size));
        },
        onResize: (d) {
          final r = controller.floating;
          if (r == null) return;
          controller.moveTo(
            clampChatPanel(
              Rect.fromLTWH(
                r.left,
                r.top,
                r.width + d.delta.dx,
                r.height + d.delta.dy,
              ),
              size,
            ),
          );
        },
        onToggleDock: () {
          if (controller.floating != null) {
            controller.dock();
          } else {
            controller.moveTo(defaultFloatingPanel(size));
          }
        },
      ),
    );
  }
}
