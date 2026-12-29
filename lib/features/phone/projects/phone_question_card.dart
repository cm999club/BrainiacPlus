import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/heading_semantics.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import '../../ai_assistant/models/interaction.dart'
    show InteractionQuestion, kHandoffDecline, kHandoffReturn;
import '../../ai_assistant/models/interaction_draft.dart';
import '../../ai_assistant/widgets/chat/interaction_questions_form.dart';
import 'phone_browser_screen.dart';
import 'phone_session_models.dart';
import 'phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Una richiesta in attesa del computer.
///
/// Una **domanda** si risponde qui se il telefono può (`canAnswer`): una alla
/// volta col modulo della chat del computer (consigliata, anteprime, «Altro…»),
/// «Invia risposta» quando ogni domanda ha la sua, o «Salta». Senza
/// il permesso, o senza domande dentro, la card si legge soltanto. Una
/// **approvazione** si legge sempre: la decide il computer.
class PhoneQuestionCard extends ConsumerStatefulWidget {
  final PhoneInteraction interaction;

  /// Il computer lascia rispondere da questo telefono (`canRunAgent`).
  final bool canAnswer;

  /// Risposta accettata: la card esce subito dall'elenco.
  final VoidCallback onAnswered;

  /// La risposta non è più attesa (già data al PC, scaduta) o non si sa: chi
  /// tiene l'elenco lo rilegge.
  final VoidCallback onStale;

  const PhoneQuestionCard({
    super.key,
    required this.interaction,
    required this.canAnswer,
    required this.onAnswered,
    required this.onStale,
  });

  @override
  ConsumerState<PhoneQuestionCard> createState() => _PhoneQuestionCardState();
}

class _PhoneQuestionCardState extends ConsumerState<PhoneQuestionCard>
    with AutomaticKeepAliveClientMixin {
  var _draft = const InteractionDraft();

  /// La domanda sullo schermo, quando sono più d'una.
  var _step = 0;
  var _sending = false;
  String? _error;

  /// Sta nella conversazione: scorrendo via, le risposte già scelte restano.
  @override
  bool get wantKeepAlive => true;

  late final _request = widget.interaction.asRequest;

  bool get _answerable => widget.canAnswer && widget.interaction.answerable;
  bool get _complete => _draft.complete(_request);
  int get _count => widget.interaction.questions.length;

  Future<void> _send() async {
    if (!_complete || !_answerable) return;
    final answer = _draft.toAnswer();
    await _call({'choices': answer.choices, 'texts': answer.texts});
  }

  /// Manda una risposta al computer e dice com'è andata.
  Future<void> _call(Map<String, Object?> answer) async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref.read(phoneSessionClientProvider).call('interaction.answer', {
        'id': widget.interaction.id,
        ...answer,
      });
      if (mounted) widget.onAnswered();
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'gone') {
        // Il PC l'ha già avuta da un'altra parte: non c'è più niente da inviare.
        setState(() => _error = context.l10n.pqAlreadyAnswered);
        widget.onStale();
      } else if (e.code == 'timeout' || e.code == 'offline') {
        // Può essere arrivata lo stesso: prima si rilegge, poi si decide.
        setState(() => _error = context.l10n.pqUnsure);
        widget.onStale();
      } else {
        setState(() => _error = e.reason);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Il passaggio del browser: una delle sue due risposte.
  Future<void> _handBack(String label) async {
    if (_sending || !_answerable) return;
    setState(() => _draft = _draft.pick(_request.questions.first, label));
    await _send();
  }

  Future<void> _takeBrowser() async {
    final giveBack = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            PhoneBrowserScreen(interactionId: widget.interaction.id),
      ),
    );
    if (!mounted) return;
    // «Restituisci» nella pagina, o il passaggio finito altrove.
    if (giveBack == true) await _handBack(kHandoffReturn);
    if (giveBack == false) widget.onStale();
  }

  Widget _handoffBody(PhoneHandoff h) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          h.remote ? context.l10n.hoPrivate : context.l10n.hoOnPcOnly,
          style: TextStyle(fontSize: 13.5, color: hudMuted(context, 0.8)),
        ),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            _error!,
            style: const TextStyle(color: HudTheme.amber, fontSize: 14),
          ),
        ),
      const SizedBox(height: 10),
      if (h.remote)
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: ValueKey('phone.ho.${widget.interaction.id}.take'),
            onPressed: _sending ? null : _takeBrowser,
            icon: const Icon(AppIcons.hand, size: 18),
            label: Text(context.l10n.hoTake),
          ),
        ),
      OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.end,
        children: [
          TextButton(
            key: ValueKey('phone.ho.${widget.interaction.id}.decline'),
            onPressed: _sending ? null : () => _handBack(kHandoffDecline),
            child: Text(context.l10n.hoNotNow),
          ),
          TextButton(
            key: ValueKey('phone.ho.${widget.interaction.id}.return'),
            onPressed: _sending ? null : () => _handBack(kHandoffReturn),
            child: Text(context.l10n.hoReturn),
          ),
        ],
      ),
    ],
  );

  /// A WhatsApp send decided from here: «Invia» or «Non inviare».
  Future<void> _decide(bool approve) async {
    if (widget.canAnswer) await _call({'approve': approve});
  }

  /// Le domande col modulo del computer, una alla volta, e sotto «Avanti» o
  /// «Invia».
  Widget _questions() {
    final t = context.l10n;
    final id = widget.interaction.id;
    final last = _step >= _count - 1;
    final next = !_complete && !last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InteractionQuestionsForm(
          request: _request,
          draft: _draft,
          enabled: !_sending,
          digitKeys: false,
          touch: true,
          step: _step,
          onStep: (step) => setState(() => _step = step),
          onChanged: (draft) => setState(() => _draft = draft),
        ),
        if (_error case final e?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              e,
              style: const TextStyle(color: HudTheme.amber, fontSize: 14),
            ),
          ),
        const SizedBox(height: 14),
        OverflowBar(
          alignment: widget.interaction.canSkip
              ? MainAxisAlignment.spaceBetween
              : MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          children: [
            if (widget.interaction.canSkip)
              TextButton(
                key: ValueKey('phone.q.$id.skip'),
                onPressed: _sending ? null : () => _call({'skipped': true}),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white.withValues(alpha: 0.85),
                  minimumSize: const Size(48, 48),
                ),
                child: Text(t.interactionSkip),
              ),
            FilledButton.icon(
              key: ValueKey('phone.q.$id.${next ? 'next' : 'send'}'),
              onPressed: _sending
                  ? null
                  : next
                  ? _draft.answered(_request.questions[_step])
                        ? () => setState(() => _step++)
                        : null
                  : _complete
                  ? _send
                  : null,
              style: FilledButton.styleFrom(
                backgroundColor: HudTheme.violet,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
                disabledForegroundColor: Colors.white.withValues(alpha: 0.5),
                minimumSize: const Size(120, 48),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.all(Radius.circular(12)),
                ),
              ),
              iconAlignment: IconAlignment.end,
              icon: _sending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      next ? AppIcons.chevronRight : AppIcons.arrowUp,
                      size: 18,
                    ),
              label: Text(next ? t.commonNext : t.pqSend),
            ),
          ],
        ),
      ],
    );
  }

  Widget _whatsappDecision(PhoneInteraction i) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (i.detail case final d?)
        Container(
          key: ValueKey('phone.wa.${i.id}.text'),
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: HudTheme.ok.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            d,
            style: const TextStyle(fontSize: 14.5, color: Colors.white),
          ),
        ),
      if (!widget.canAnswer)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            context.l10n.pqNoPermission,
            style: TextStyle(fontSize: 13.5, color: hudMuted(context, 0.8)),
          ),
        )
      else ...[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              style: const TextStyle(color: HudTheme.amber, fontSize: 14),
            ),
          ),
        const SizedBox(height: 10),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          children: [
            TextButton(
              key: ValueKey('phone.wa.${i.id}.deny'),
              onPressed: _sending ? null : () => _decide(false),
              child: Text(context.l10n.pqWaDeny),
            ),
            FilledButton(
              key: ValueKey('phone.wa.${i.id}.send'),
              onPressed: _sending ? null : () => _decide(true),
              child: Text(context.l10n.pqWaSend),
            ),
          ],
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final i = widget.interaction;
    final color = i.isApproval ? HudTheme.amber : HudTheme.violetSoft;
    final asks = i.answerable && widget.canAnswer && i.handoff == null;
    return Container(
      key: ValueKey('phone.interaction.${i.id}'),
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                i.isApproval ? AppIcons.shieldAlert : AppIcons.hand,
                size: 18,
                color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  i.phoneDecides
                      ? context.l10n.pqWaAsks
                      : i.isApproval
                      ? context.l10n.pqAwaitsPc
                      : context.l10n.pqCoreAsks,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Il titolo di una domanda è la domanda stessa: sta nel modulo.
          if (!asks)
            HeadingSemantics(
              level: 3,
              child: Text(
                i.title,
                style: const TextStyle(
                  fontSize: 16,
                  height: 1.35,
                  color: Colors.white,
                ),
              ),
            ),
          if (i.isApproval && i.phoneDecides)
            _whatsappDecision(i)
          else if (i.isApproval)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                context.l10n.pqApprovalsPc,
                style: TextStyle(fontSize: 13.5, color: hudMuted(context, 0.8)),
              ),
            )
          else if (!i.answerable)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                context.l10n.pqNotShown,
                style: TextStyle(fontSize: 13.5, color: hudMuted(context, 0.8)),
              ),
            )
          else if (!widget.canAnswer) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                context.l10n.pqNoPermission,
                style: TextStyle(fontSize: 13.5, color: hudMuted(context, 0.8)),
              ),
            ),
            for (final q in i.questions) _readOnlyQuestion(q),
          ] else if (i.handoff case final h?)
            _handoffBody(h)
          else
            _questions(),
        ],
      ),
    );
  }

  /// Una domanda che il telefono non può compilare: si legge, con le opzioni
  /// come elenco.
  Widget _readOnlyQuestion(InteractionQuestion q) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (q.header.isNotEmpty)
            Text(
              q.header,
              style: TextStyle(fontSize: 13, color: hudMuted(context, 0.75)),
            ),
          Text(
            q.question,
            style: const TextStyle(
              fontSize: 15,
              height: 1.35,
              color: Colors.white,
            ),
          ),
          for (final o in q.options)
            Text(
              '• ${o.label}${o.description == null ? '' : ' — ${o.description}'}',
              style: TextStyle(
                fontSize: 14,
                height: 1.3,
                color: hudMuted(context, 0.85),
              ),
            ),
        ],
      ),
    );
  }
}
