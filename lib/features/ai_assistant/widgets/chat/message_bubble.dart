import 'dart:async';
import 'dart:io';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/unread_image.dart';
import '../../services/attachment_payload.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/answer_meta.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/reasoning_panel.dart';
import 'package:material_ui/material_ui.dart';
import '../../services/agent_registry.dart';
import 'markdown_text.dart';
import '../../artifacts/chat_file_row.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart' show Neon;
import 'run_impact_strip.dart';
import 'chat_view_prefs.dart';
import 'unparsed_tool_call.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'interaction_record_tile.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import '../../services/agent_turn.dart';
import 'agent_turn_steps.dart';
import '../../tool_activity/tool_activity.dart';
import '../../tool_activity/tool_work_card.dart';
import 'tool_presenter.dart';

class MessageBubble extends StatelessWidget {
  final AiMessage message;
  final VoidCallback? onDelete;

  /// Reads THIS reply aloud (local TTS). Assistant bubbles only.
  final VoidCallback? onSpeak;

  /// Asks the last question again. Given only to the last error.
  final VoidCallback? onRetry;

  /// Asks for a different answer to the same question. Given only to the
  /// last reply.
  final VoidCallback? onRegenerate;

  /// What [onRegenerate] does, said on its tooltip: on a task's report it
  /// runs the task again, it does not ask for another answer.
  final String regenerateTooltip;

  /// Puts back the files an agent run changed. Given to the run's report
  /// while its undo record is still available.
  final VoidCallback? onUndo;

  /// Riprende una run fermata al limite di passi da dove era. Dato al
  /// resoconto della run finché la si può ancora riprendere.
  final VoidCallback? onResume;

  /// Come la chat mostra le risposte (compatta · normale · ragionamento).
  final ChatViewMode viewMode;

  /// Il messaggio trovato dalla ricerca nella chat: acceso, e aperto anche
  /// nella vista compatta.
  final bool searchHit;

  /// La run che finisce in questo messaggio: i passaggi stanno in una riga
  /// sopra e il testo mostrato è la sua risposta ([AgentTurn.answer]).
  final AgentTurn? turn;

  /// Il passo di [turn] trovato dalla ricerca nella chat.
  final String? searchHitId;

  /// Chi disegna i box dei risultati sotto la risposta.
  final List<ToolPresenter> presenters;

  const MessageBubble({
    super.key,
    required this.message,
    this.turn,
    this.searchHitId,
    this.presenters = kToolPresenters,
    this.onDelete,
    this.onSpeak,
    this.onRetry,
    this.onRegenerate,
    this.regenerateTooltip = 'Rigenera la risposta',
    this.onUndo,
    this.onResume,
    this.viewMode = ChatViewMode.normal,
    this.searchHit = false,
  });

  @override
  Widget build(BuildContext context) {
    final interaction = message.interaction;
    if (interaction != null) return InteractionRecordTile(interaction);
    final isUser = message.role == 'user';
    final compact = viewMode == ChatViewMode.compact;
    final turn = this.turn;
    final content = turn?.answer ?? message.content;
    final thinking = content.trim().isEmpty;
    // Come negli assistenti desktop: la tua domanda in una bolla a destra,
    // la risposta a tutta larghezza, come testo di una pagina — niente
    // bolla, avatar o sfocatura (una BackdropFilter per ogni messaggio
    // costava un ridisegno a ogni frame di scorrimento). Gli errori
    // restano incorniciati: devono farsi notare.
    final framed = isUser || message.isError;
    final bubbleContent = Container(
      padding: framed
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
          : const EdgeInsets.symmetric(vertical: 4),
      decoration: !framed
          ? null
          : isUser
          // La tua domanda: vetro col neon dentro, viola che sfuma nel
          // magenta, un alone leggero; l'angolo in basso a destra resta
          // più vivo, come la coda di un fumetto.
          ? BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Neon.violet.withValues(alpha: 0.38),
                  Neon.magenta.withValues(alpha: 0.20),
                ],
              ),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
                bottomLeft: Radius.circular(20),
                bottomRight: Radius.circular(6),
              ),
              border: Border.all(color: Neon.lilac.withValues(alpha: 0.30)),
              boxShadow: [
                BoxShadow(
                  color: Neon.magenta.withValues(alpha: 0.18),
                  blurRadius: 22,
                  spreadRadius: -8,
                ),
              ],
            )
          : BoxDecoration(
              color: HudTheme.danger.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: HudTheme.danger.withValues(alpha: 0.35),
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (turn != null) ...[
            AgentTurnSteps(
              turn: turn,
              viewMode: viewMode,
              searchHitId: searchHitId,
              stats: message.stats,
              presenters: presenters,
            ),
            if (!thinking) const SizedBox(height: 10),
          ] else if (!isUser && message.agentId != null && !compact) ...[
            _buildAgentBadge(context, message.agentId!),
            const SizedBox(height: 8),
          ],
          // Compatta: il ragionamento si vede solo mentre arriva.
          // Ragionamento: aperto in ogni risposta.
          if (turn == null &&
              !isUser &&
              message.reasoning != null &&
              message.reasoning!.isNotEmpty &&
              (!compact || thinking)) ...[
            ReasoningPanel(
              key: ValueKey('reasoning.${message.id}.${viewMode.name}'),
              reasoning: message.reasoning!,
              // Mid-think (answer not here yet): show the reasoning as it
              // streams; once the answer lands, collapse back to quiet.
              initiallyExpanded: thinking || viewMode == ChatViewMode.reasoning,
              live: thinking,
              thinkingMs: message.stats?.thinkingMs,
            ),
            const SizedBox(height: 10),
          ],
          // Una chiamata a strumento che nessuno ha consumato NON è una
          // risposta: mostrarla come prosa è un fallimento silenzioso
          // travestito da risposta. Il controllo sta prima del Markdown.
          if (!isUser &&
              content.isNotEmpty &&
              looksLikeUnconsumedToolCall(content))
            UnparsedToolCallNotice(raw: content, onRetry: onRegenerate)
          else if (content.isNotEmpty)
            // Le risposte dell'assistente sono Markdown: grassetti, elenchi
            // e blocchi di codice si leggono come tali, non come asterischi.
            // Ciò che scrive l'utente resta testo com'è stato scritto.
            isUser
                ? SelectableText(
                    content,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      height: 1.4,
                    ),
                  )
                : ClampedAnswer(
                    key: ValueKey('clamp.${message.id}'),
                    // Compatta: una risposta lunga (una ricerca, un
                    // resoconto) occupa poche righe finché non la apri.
                    enabled:
                        compact &&
                        !searchHit &&
                        !message.isError &&
                        ClampedAnswer.isLong(content),
                    child: _AnswerSurface(
                      framed: turn != null && !message.isError,
                      child: MarkdownText(
                        content,
                        lead: !message.isError,
                        color: message.isError
                            ? Colors.red.shade300
                            : Colors.white,
                      ),
                    ),
                  ),
          if (turn != null) ..._turnExtras(context, turn),
          // Chi dipende dai file che l'esecuzione ha scritto o proposto:
          // dai metadati del resoconto, mai dal testo (spec F4 §5.5). Solo
          // per i resoconti che sanno dove ha lavorato.
          if (message.task case final task? when task.root != null && !compact)
            RunImpactStrip(task: task),
          // I file che la run ha scritto, uno per riga: un clic li apre
          // nel pannello, da leggere o ritoccare a mano.
          if (message.task case final task?
              when task.root != null && task.changed.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildFilesList(
              context,
              [
                for (final f in task.changed)
                  f.startsWith('/') ? f : '${task.root}/$f',
              ],
              title: context.l10n.chatFilesWritten,
              collapsed: compact,
            ),
          ],
          // Il blocco di codice ora sta nel testo, dove il modello l'ha
          // scritto: la copia separata qui sotto serve solo ai messaggi
          // vecchi, salvati prima, che l'avevano tolto dal testo.
          if (onUndo != null || onResume != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (onResume != null)
                  OutlinedButton.icon(
                    onPressed: onResume,
                    icon: const Icon(Icons.play_arrow, size: 16),
                    label: Text(context.l10n.chatContinue),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: HudTheme.accent.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                if (onUndo != null)
                  OutlinedButton.icon(
                    onPressed: onUndo,
                    icon: const Icon(Icons.undo, size: 16),
                    label: Text(context.l10n.chatUndoChanges),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: HudTheme.amber.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 16),
              label: Text(context.l10n.commonRetry),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: HudTheme.danger.withValues(alpha: 0.5)),
              ),
            ),
          ],
          if (message.codeSnippet != null &&
              !message.content.contains('```')) ...[
            const SizedBox(height: 12),
            _buildCodeSnippet(context, message.codeSnippet!),
          ],
          if (message.filesPaths != null && message.filesPaths!.isNotEmpty) ...[
            const SizedBox(height: 12),
            _buildImagePreviews(message.filesPaths!),
            _buildUnreadImages(message.filesPaths!),
            _buildFilesList(
              context,
              message.filesPaths!,
              title: isUser ? null : context.l10n.chatFilesTouched,
              collapsed: compact,
            ),
          ],
          // L'altoparlante aveva una riga tutta sua, 29px sotto ogni
          // risposta: ora sta nella riga delle azioni insieme agli altri.
        ],
      ),
    );

    final sized = isUser
        ? ConstrainedBox(
            // A question is a short thing on the right; it should not
            // stretch across the whole reading column.
            constraints: const BoxConstraints(maxWidth: 620),
            child: bubbleContent,
          )
        : bubbleContent;
    // Il messaggio dove porta la ricerca: un bordo di neon che si vede
    // anche scorrendo veloce.
    final bubble = searchHit
        ? DecoratedBox(
            key: const ValueKey('chat.searchHit'),
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(isUser ? 20 : 12),
              border: Border.all(color: Neon.orange, width: 1.6),
              boxShadow: [
                BoxShadow(
                  color: Neon.orange.withValues(alpha: 0.35),
                  blurRadius: 16,
                ),
              ],
            ),
            child: sized,
          )
        : sized;

    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 8 : 16),
      child: Row(
        mainAxisAlignment: isUser
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: isUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                // Niente tocco-per-copiare sulla bolla: litigava con la
                // selezione del testo. Copiare è il bottone qui sotto.
                bubble,
                // Le azioni costavano il 43% dell'altezza di un filo:
                // misurato, 77px di icone attorno a 31px di parole per
                // ogni risposta, e una riga completa anche attorno a un
                // messaggio ancora vuoto in streaming. Ora si costruisce
                // solo se c'è davvero qualcosa su cui agire.
                if (content.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  // L'ora vive qui, come tooltip della riga: un'icona
                  // dell'orologio su ogni messaggio costava 13px per dire
                  // una cosa che si guarda una volta ogni tanto.
                  Tooltip(
                    message: _formatTime(message.timestamp),
                    waitDuration: const Duration(milliseconds: 700),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!isUser)
                          // Era un'icona decorativa che sembrava un bottone e
                          // non faceva niente.
                          _CopyButton(text: content),
                        // L'ora non ha più un'icona sua: è il tooltip della
                        // riga, che c'è comunque.
                        if (!isUser && onSpeak != null)
                          IconButton(
                            icon: Icon(
                              Icons.volume_up_rounded,
                              size: 16,
                              color: Colors.grey.shade600,
                            ),
                            onPressed: onSpeak,
                            tooltip: context.l10n.chatReadAloud,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 32,
                              minHeight: 32,
                            ),
                          ),
                        if (onRegenerate != null)
                          IconButton(
                            icon: Icon(
                              Icons.refresh,
                              size: 16,
                              color: Colors.grey.shade600,
                            ),
                            onPressed: onRegenerate,
                            tooltip: regenerateTooltip,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                          ),
                        if (!isUser &&
                            message.codeSnippet != null &&
                            !message.content.contains('```')) ...[
                          const SizedBox(width: 8),
                          IconButton(
                            icon: Icon(
                              AppIcons.copy,
                              size: 16,
                              color: Colors.grey.shade600,
                            ),
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: message.codeSnippet!),
                              );
                              HapticFeedback.lightImpact();
                            },
                            tooltip: context.l10n.chatCopyCode,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                          ),
                        ],
                        if (!isUser && message.stats != null)
                          AnswerMeta(stats: message.stats!),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Un programma i cui risultati hanno già un box fatto per loro (Google,
  /// il database) non ne ha un secondo con le operazioni.
  bool _hasOwnBox(BuildContext context, AgentTurn turn, String server) =>
      turn.cardOutcomes.any(
        (o) =>
            o.server == server &&
            toolPresenterFor(o, presenters)?.card(context, o) != null,
      );

  /// Sotto la risposta di una run: i box dei risultati e, in piccolo, cosa
  /// è stato fatto.
  List<Widget> _turnExtras(BuildContext context, AgentTurn turn) {
    final cards = turn.running
        ? const <Widget>[]
        : [
            for (final o in turn.cardOutcomes)
              ?toolPresenterFor(o, presenters)?.card(context, o),
          ];
    return [
      if (!turn.running)
        ToolWorkCards.finished(
          messageIds: [for (final s in turn.steps) s.message.id],
          saved: ToolWork.fromOutcomes(turn.outcomes),
          show: (work) => !_hasOwnBox(context, turn, work.server),
        ),
      for (final card in cards) ...[const SizedBox(height: 10), card],
      if (turn.footnote case final note?) ...[
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: MarkdownText(
            note,
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12.5,
          ),
        ),
      ],
    ];
  }

  Widget _buildCodeSnippet(BuildContext context, String code) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey.shade800, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(LucideIcons.code, size: 14, color: Colors.grey.shade400),
              const SizedBox(width: 6),
              Text(
                context.l10n.chatCode,
                style: TextStyle(
                  color: Colors.grey.shade400,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            code,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 13,
              color: Colors.green.shade300,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  /// Anteprime delle immagini allegate: il solo percorso non dice cosa
  /// è partito. File sparito → riquadro onesto, mai un crash.
  Widget _buildImagePreviews(List<String> files) {
    final images = files.where((p) => imageMime(p) != null).toList();
    if (images.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final path in images)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                File(path),
                height: 110,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stack) => Container(
                  height: 110,
                  width: 110,
                  color: Colors.white10,
                  alignment: Alignment.center,
                  child: const Icon(Icons.broken_image, color: Colors.white38),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Under the previews, the images no model read, each with why
  /// ([unreadImageLabel]): the model gets a note, and the person used to
  /// see nothing. An image with no preview (HEIC, TIFF, BMP, SVG) is
  /// named; so is every one when there is more than one preview, which
  /// look alike and carry no label for a screen reader.
  Widget _buildUnreadImages(List<String> files) {
    final unread = message.unreadImages;
    if (unread == null || unread.isEmpty) return const SizedBox.shrink();
    final previews = files.where((p) => imageMime(p) != null).length;
    final chips = [
      for (final path in files)
        if (unread[path] case final reason?)
          imageMime(path) == null || previews > 1
              ? '${_fileName(path)} · ${unreadImageLabel(reason, path)}'
              : unreadImageLabel(reason, path),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [for (final text in chips) _UnreadImageChip(text)],
      ),
    );
  }

  /// The last segment of [path].
  static String _fileName(String path) =>
      path.substring(path.lastIndexOf('/') + 1);

  /// I file nominati dal messaggio (gli allegati, i file citati), uno per
  /// riga: un clic li apre nel pannello accanto alla chat. Le immagini
  /// hanno già la loro anteprima qui sopra.
  Widget _buildFilesList(
    BuildContext context,
    List<String> files, {
    String? title,
    bool collapsed = false,
  }) {
    final seen = <String>{};
    final rows = [
      for (final f in files)
        if (imageMime(f) == null && seen.add(f)) f,
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6, left: 2),
            child: Text(
              title,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
              ),
            ),
          ),
        FileRowsList(
          key: ValueKey('files.${message.id}.$title.$collapsed'),
          paths: rows,
          shown: collapsed ? 0 : FileRowsList.normalShown,
        ),
      ],
    );
  }

  Widget _buildAgentBadge(BuildContext context, String agentId) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.blueGrey.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.blueGrey.withValues(alpha: 0.5)),
      ),
      child: Text(
        // Il nome, non l'id: la bolla diceva «Agente: ai_assistant»
        // mentre il registry ha già «AI Assistant Agent».
        context.l10n.chatAgentName(AgentRegistry.displayName(agentId)),
        style: TextStyle(
          color: Colors.blueGrey.shade200,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String _formatTime(DateTime time) {
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }
}

/// An image that stayed home: a warning in amber and why, read whole by a
/// screen reader.
class _UnreadImageChip extends StatelessWidget {
  const _UnreadImageChip(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: HudTheme.amber.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.warning, size: 13, color: HudTheme.amber),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                text,
                style: TextStyle(
                  color: Color.lerp(HudTheme.amber, Colors.white, 0.5),
                  fontSize: 11,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Il posto della risposta di una run: un vetro leggero col bordo di neon,
/// che la stacca dai passaggi sopra. Niente sfocatura: una per messaggio
/// costava un ridisegno a ogni frame di scorrimento.
class _AnswerSurface extends StatelessWidget {
  const _AnswerSurface({required this.framed, required this.child});

  final bool framed;
  final Widget child;

  @override
  Widget build(BuildContext context) => !framed
      ? child
      : Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(18, 15, 18, 16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Neon.violet.withValues(alpha: 0.20),
                Neon.magenta.withValues(alpha: 0.06),
              ],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Neon.lilac.withValues(alpha: 0.24)),
          ),
          child: child,
        );
}

/// Copies a reply and says so on the icon itself — a check for two
/// seconds. The old snackbar slid over the composer you were about to use.
class _CopyButton extends StatefulWidget {
  final String text;

  const _CopyButton({required this.text});

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    unawaited(HapticFeedback.lightImpact());
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(
        _copied ? Icons.check : AppIcons.copy,
        size: 15,
        color: _copied ? HudTheme.ok : Colors.grey.shade600,
      ),
      onPressed: _copy,
      tooltip: _copied ? context.l10n.chatCopied : context.l10n.chatCopyAnswer,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
    );
  }
}

/// Una risposta lunga nella vista compatta: le prime righe, sfumate, e
/// «Mostra tutto» per aprirla lì dove sta. Spenta, è il testo com'è.
class ClampedAnswer extends StatefulWidget {
  final Widget child;
  final bool enabled;

  const ClampedAnswer({super.key, required this.child, required this.enabled});

  /// L'altezza della risposta chiusa.
  static const double clampedHeight = 200;

  /// Quando una risposta vale la pena di chiuderla: oltre ~12 righe.
  static bool isLong(String content) =>
      content.length > 900 || '\n'.allMatches(content).length >= 12;

  @override
  State<ClampedAnswer> createState() => _ClampedAnswerState();
}

class _ClampedAnswerState extends State<ClampedAnswer> {
  bool _open = false;

  /// Misurata, la risposta sta già nell'altezza chiusa: niente sfumatura
  /// né «Mostra tutto» (un artefatto conta righe che non si vedono).
  bool _fits = false;

  void _measured(Size size) {
    final fits = size.height <= ClampedAnswer.clampedHeight + 48;
    if (fits != _fits && mounted) setState(() => _fits = fits);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _fits) return widget.child;
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_open)
          widget.child
        else
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0.55, 1],
              colors: [Colors.white, Colors.transparent],
            ).createShader(rect),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxHeight: ClampedAnswer.clampedHeight,
              ),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                primary: false,
                child: _SizeReport(onSize: _measured, child: widget.child),
              ),
            ),
          ),
        TextButton.icon(
          key: const ValueKey('chat.clamp.toggle'),
          onPressed: () => setState(() => _open = !_open),
          icon: Icon(
            _open ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
            size: 16,
          ),
          label: Text(_open ? l10n.chatShowLess : l10n.chatShowAll),
          style: TextButton.styleFrom(
            foregroundColor: Neon.lilac,
            textStyle: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
            visualDensity: VisualDensity.compact,
          ),
        ),
      ],
    );
  }
}

/// I file di un messaggio, una riga ciascuno: oltre [shown] restano dietro
/// «Altri N file». Con [shown] 0 (vista compatta) tutto sta in una riga.
class FileRowsList extends StatefulWidget {
  final List<String> paths;
  final int shown;

  const FileRowsList({super.key, required this.paths, required this.shown});

  /// Quante righe si vedono nella vista normale prima di «Altri N file».
  static const normalShown = 6;

  @override
  State<FileRowsList> createState() => _FileRowsListState();
}

class _FileRowsListState extends State<FileRowsList> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final paths = widget.paths;
    final limit = _all ? paths.length : widget.shown.clamp(0, paths.length);
    final hidden = paths.length - limit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final f in paths.take(limit))
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: DiskFileRow(path: f),
          ),
        if (hidden > 0)
          TextButton.icon(
            key: const ValueKey('chat.files.more'),
            onPressed: () => setState(() => _all = true),
            icon: const Icon(Icons.unfold_more_rounded, size: 16),
            label: Text(
              limit == 0
                  ? context.l10n.chatFilesCount(hidden)
                  : context.l10n.chatFilesMore(hidden),
            ),
            style: TextButton.styleFrom(
              foregroundColor: Neon.lilac,
              textStyle: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
              visualDensity: VisualDensity.compact,
            ),
          ),
      ],
    );
  }
}

/// Dice la misura del figlio dopo ogni layout (fuori dal layout stesso).
class _SizeReport extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onSize;
  const _SizeReport({required this.onSize, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSizeReport(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderSizeReport render) =>
      render.onSize = onSize;
}

class _RenderSizeReport extends RenderProxyBox {
  _RenderSizeReport(this.onSize);
  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size != _last) {
      _last = size;
      final s = size;
      WidgetsBinding.instance.addPostFrameCallback((_) => onSize(s));
    }
  }
}
