import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../controllers/interaction_broker_provider.dart';
import '../../models/interaction.dart';
import '../../models/interaction_draft.dart';
import 'approval_look_view.dart';
import 'card_action_bar.dart';
import 'chrome_link_guide.dart';
import 'handoff_card_body.dart';
import 'interaction_questions_form.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Una domanda o un'approvazione dell'agente, dentro la conversazione
/// (spec 2026-11-05, D2). Risponde al broker: la run che aspetta riparte.
///
/// Più domande si fanno una per volta: in alto a destra i passi (uno per
/// domanda, con la spunta se ha risposta) e ‹ › per spostarsi; una scelta
/// singola passa da sola alla domanda dopo, «Invia» arriva quando tutte
/// hanno una risposta (prova dell'utente 2026-11-06: tutte insieme erano
/// troppe).
///
/// Tastiera: 1-9 scelgono un'opzione della domanda sullo schermo, ← → si
/// spostano tra le domande, Invio va avanti o manda, Esc salta (solo le
/// domande: un'approvazione si decide coi pulsanti).
class InteractionCard extends ConsumerStatefulWidget {
  final InteractionRequest request;

  const InteractionCard({super.key, required this.request});

  @override
  ConsumerState<InteractionCard> createState() => _InteractionCardState();
}

class _InteractionCardState extends ConsumerState<InteractionCard> {
  /// Il fuoco del modulo delle domande: la card lo prende quando appare.
  final _focus = FocusNode(debugLabel: 'interaction-card');
  var _draft = const InteractionDraft();
  // Aperti: chi approva vede cosa esce prima che esca (spec MCP).
  var _showDetail = true;
  // La domanda sullo schermo, quando sono più d'una.
  var _step = 0;

  InteractionRequest get _request => widget.request;
  bool get _isQuestion => _request.kind == InteractionKind.question;

  /// La card aspetta che la persona faccia qualcosa fuori da qui.
  bool get _waitsForHands =>
      _request.handoff != null || _request.chromeLink != null;
  int get _count => _request.questions.length;
  bool get _stepped => _count > 1;
  bool get _onLast => _step >= _count - 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      // Su Linux le regioni vive non arrivano a Orca: lo si dice.
      final view = View.maybeOf(context);
      if (view != null) {
        unawaited(
          SemanticsService.sendAnnouncement(
            view,
            _isQuestion
                ? context.l10n.interactionQuestionSem(_request.title)
                : 'Approvazione: posso ${_request.title}?',
            TextDirection.ltr,
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _goTo(int step) {
    if (step < 0 || step >= _count) return;
    setState(() => _step = step);
  }

  bool _answered(int i) => _draft.answered(_request.questions[i]);

  /// Invio, o Invio in «Altro…»: manda se tutto ha risposta, altrimenti va
  /// alla domanda dopo se questa ne ha una. Mai una risposta a metà.
  void _forward() {
    if (_complete) {
      _send();
    } else if (_stepped && !_onLast && _answered(_step)) {
      _goTo(_step + 1);
    }
  }

  bool get _complete => _draft.complete(_request);

  void _send() {
    if (!_complete) return;
    _answer(_draft.toAnswer());
  }

  void _answer(InteractionAnswer answer) =>
      ref.read(interactionBrokerProvider).answer(_request.id, answer);

  /// Esc salta e Invio va avanti o manda; le cifre e ← → le prende il
  /// modulo delle domande ([InteractionQuestionsForm]).
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    // Il passaggio di controllo e il collegamento si decidono coi pulsanti: un Esc di troppo
    // direbbe «non adesso» all'agente.
    if (event is! KeyDownEvent || !_isQuestion || _waitsForHands) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      _answer(const InteractionAnswer(skipped: true));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _forward();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      // Solo per i tasti che risalgono dal modulo: il fuoco è suo.
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: Semantics(
        container: true,
        label: _isQuestion
            ? context.l10n.interactionAgentQuestion(_request.title)
            : 'Approvazione: posso ${_request.title}?',
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: HudTheme.panel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color:
                  (_isQuestion
                          ? HudTheme.violetSoft
                          : _request.look == null
                          ? HudTheme.amber
                          : ApprovalLookView.riskColor(_request.look!.risk))
                      .withValues(alpha: 0.6),
            ),
          ),
          child: _isQuestion && _request.handoff != null
              ? Focus(
                  focusNode: _focus,
                  child: HandoffCardBody(request: _request, onAnswer: _answer),
                )
              : _isQuestion && _request.chromeLink != null
              ? Focus(
                  focusNode: _focus,
                  child: ChromeLinkCardBody(
                    request: _request,
                    onAnswer: _answer,
                  ),
                )
              : _isQuestion
              ? _questionBody()
              : Focus(
                  focusNode: _focus,
                  child: _request.look == null
                      ? _approvalBody()
                      : ApprovalLookView(
                          request: _request,
                          onAnswer: (scope) =>
                              _answer(InteractionAnswer(approval: scope)),
                        ),
                ),
        ),
      ),
    );
  }

  Widget _questionBody() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      InteractionQuestionsForm(
        request: _request,
        draft: _draft,
        onChanged: (d) => setState(() => _draft = d),
        step: _step,
        onStep: _goTo,
        focusNode: _focus,
        onTextSubmitted: _forward,
      ),
      const SizedBox(height: 14),
      CardActionBar(
        start: BackOffButton(
          key: const ValueKey('ask.skip'),
          label: context.l10n.interactionSkip,
          icon: Icons.redo_rounded,
          onPressed: () => _answer(const InteractionAnswer(skipped: true)),
        ),
        end: _forwardAction(),
      ),
    ],
  );

  /// A destra: «Invia» quando tutto ha risposta, «Avanti» fra le domande,
  /// all'ultima senza tutte le risposte l'invito a rispondere.
  Widget _forwardAction() {
    if (!_stepped || _complete) {
      return ForwardButton(
        key: const ValueKey('ask.send'),
        label: context.l10n.commonSend,
        arrow: Icons.arrow_upward_rounded,
        onPressed: _complete ? _send : null,
      );
    }
    if (!_onLast) {
      return ForwardButton(
        key: const ValueKey('ask.forward'),
        label: context.l10n.commonNext,
        color: HudTheme.violet,
        onPressed: _answered(_step) ? () => _goTo(_step + 1) : null,
      );
    }
    return Text(
      context.l10n.interactionAnswerAll,
      textAlign: TextAlign.right,
      style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
    );
  }

  Widget _approvalBody() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        'Posso ${_request.title}?',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        context.l10n.interactionNothingHappens,
        style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
      ),
      if (_request.detail != null) ...[
        TextButton(
          onPressed: () => setState(() => _showDetail = !_showDetail),
          child: Text(
            _showDetail
                ? context.l10n.interactionHideDetails
                : context.l10n.interactionDetails,
          ),
        ),
        if (_showDetail)
          SelectableText(
            _request.detail!,
            style: const TextStyle(
              color: Colors.white70,
              fontFamily: 'monospace',
              fontSize: 12,
            ),
          ),
      ],
      const SizedBox(height: 12),
      approvalActionBar(
        context,
        risk: InteractionRisk.caution,
        offerAlways: _request.offerAlways,
        onAnswer: (scope) => _answer(InteractionAnswer(approval: scope)),
      ),
    ],
  );
}
