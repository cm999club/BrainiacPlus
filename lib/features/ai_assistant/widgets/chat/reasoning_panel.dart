import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../models/answer_stats.dart';
import 'markdown_text.dart';

/// Collapsible view of a THINKING model's chain-of-thought.
///
/// Design intent: reasoning is secondary to the answer, so it stays a quiet
/// one-line affordance until asked for. Tapping expands it into dimmed prose
/// beside a violet thread. While the answer is still empty (the model is
/// mid-think) the panel opens itself on its last lines, so you can watch it
/// reason without the thought filling the chat.
class ReasoningPanel extends StatefulWidget {
  final String reasoning;

  /// Start expanded — used while the answer hasn't arrived yet, so live
  /// reasoning is visible as it streams.
  final bool initiallyExpanded;

  /// The reasoning is still growing. The panel then follows its end, the
  /// part being written, and lays out only the last [liveTailChars]
  /// characters: a long think (Qwen reached 40k tokens in a stress test)
  /// used to be laid out whole on every repaint while the panel kept
  /// showing its first lines.
  final bool live;

  static const int liveTailChars = 6000;

  /// How long the model has been (or was) thinking. Null for answers saved
  /// before the chat timed them: the header then just says «Ragionamento».
  final int? thinkingMs;

  /// Called with the new state when the user opens or closes the panel
  /// from its header — never when it closes by itself as the answer lands.
  /// The task card uses it to go back to its one-line thought row.
  final ValueChanged<bool>? onExpandedChanged;

  const ReasoningPanel({
    super.key,
    required this.reasoning,
    this.initiallyExpanded = false,
    this.live = false,
    this.thinkingMs,
    this.onExpandedChanged,
  });

  /// What the body shows: all of [reasoning], or its tail while [live].
  static String visibleText(String reasoning, {required bool live}) {
    final text = reasoning.trim();
    if (!live || text.length <= liveTailChars) return text;
    return '…${text.substring(text.length - liveTailChars)}';
  }

  @override
  State<ReasoningPanel> createState() => _ReasoningPanelState();
}

class _ReasoningPanelState extends State<ReasoningPanel> {
  late bool _expanded = widget.initiallyExpanded;

  /// Vero quando è stato l'utente a decidere, non lo streaming.
  ///
  /// Serve perché il richiudersi da solo non deve mai riaprire — o
  /// peggio, richiudere — un pannello che hai aperto tu per leggerlo.
  bool _userDecided = false;

  /// Il pannello si apre da solo mentre il modello pensa e si richiude
  /// quando la risposta arriva. Senza questo non si richiudeva **mai**:
  /// `_expanded` veniva inizializzato una volta sola, e il widget viene
  /// ricostruito con `initiallyExpanded: false` appena il contenuto
  /// arriva — un `late` non si rivaluta. Restava spalancato il
  /// ragionamento di ogni risposta, in contraddizione col commento di
  /// MessageBubble, «once the answer lands, collapse back to quiet».
  @override
  void didUpdateWidget(ReasoningPanel old) {
    super.didUpdateWidget(old);
    if (_userDecided) return;
    if (widget.initiallyExpanded != old.initiallyExpanded) {
      setState(() => _expanded = widget.initiallyExpanded);
    }
  }

  static const _accent = Color(0xFFB794F6); // soft violet — "thought"

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _header(),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: _expanded ? _body() : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Widget _header() {
    return InkWell(
      onTap: () {
        setState(() {
          _expanded = !_expanded;
          // Da qui in poi comanda l'utente: lo streaming non gli richiude
          // più sotto il naso quello che stava leggendo.
          _userDecided = true;
        });
        widget.onExpandedChanged?.call(_expanded);
      },
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.brain, size: 14, color: _accent),
            const SizedBox(width: 6),
            Text(
              widget.thinkingMs == null
                  ? context.l10n.chatThought
                  : (widget.live
                        ? context.l10n.chatThinkingNow
                        : context.l10n.chatThoughtDone),
              style: TextStyle(
                color: _accent,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (widget.thinkingMs case final ms?) ...[
              const SizedBox(width: 6),
              // Loose: inside the task card at 320 px the header must give
              // way before it overflows.
              Flexible(
                child: Text(
                  '· ${formatDurationMs(ms)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
            const SizedBox(width: 4),
            AnimatedRotation(
              turns: _expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 180),
              child: Icon(
                LucideIcons.chevronDown,
                size: 14,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    final ink = Colors.white.withValues(alpha: 0.72);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6, left: 8),
      padding: const EdgeInsets.fromLTRB(16, 2, 8, 4),
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: _accent.withValues(alpha: 0.45), width: 1.5),
        ),
      ),
      constraints: BoxConstraints(maxHeight: widget.live ? 112 : 340),
      child: ShaderMask(
        // While live the view sits on the newest line and the oldest one is
        // cut at the top edge mid-glyph; a short fade says «there is more
        // above» instead of showing half a line.
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            widget.live ? Colors.transparent : Colors.white,
            Colors.white,
          ],
          stops: const [0, 0.12],
        ).createShader(rect),
        blendMode: BlendMode.dstIn,
        child: SingleChildScrollView(
          // Anchored at the bottom while live: the newest line stays in view.
          reverse: widget.live,
          // Prose, not code: the monospace made long reasoning tiring to
          // read and looked like a log dump. While live it stays plain
          // text: parsing Markdown at every word costs, and shows nothing.
          child: SizedBox(
            width: double.infinity,
            child: widget.live
                ? SelectableText(
                    ReasoningPanel.visibleText(widget.reasoning, live: true),
                    style: TextStyle(color: ink, fontSize: 13, height: 1.5),
                  )
                : MarkdownText(
                    ReasoningPanel.visibleText(widget.reasoning, live: false),
                    color: ink,
                    fontSize: 13,
                    artifacts: false,
                  ),
          ),
        ),
      ),
    );
  }
}
