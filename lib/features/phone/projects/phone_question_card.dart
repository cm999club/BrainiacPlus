import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/heading_semantics.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import '../../ai_assistant/models/interaction.dart'
    show kHandoffDecline, kHandoffReturn;
import 'phone_browser_screen.dart';
import 'phone_session_models.dart';
import 'phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Una richiesta in attesa del computer.
///
/// Una **domanda** si risponde qui se il telefono può (`canAnswer`): scelte,
/// «Altro…» dove c'è, «Invia risposta» quando ogni domanda ha la sua. Senza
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

class _PhoneQuestionCardState extends ConsumerState<PhoneQuestionCard> {
  /// Scelte per indice di domanda, e testo di «Altro…».
  final _picked = <int, Set<String>>{};
  final _texts = <int, TextEditingController>{};
  var _sending = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _texts.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _textOf(int qi) =>
      _texts.putIfAbsent(qi, TextEditingController.new);

  bool get _answerable => widget.canAnswer && widget.interaction.answerable;

  bool _answered(int qi) {
    final hasChoice = (_picked[qi] ?? const {}).isNotEmpty;
    final hasText = _texts[qi]?.text.trim().isNotEmpty ?? false;
    return hasChoice || hasText;
  }

  bool get _complete {
    final n = widget.interaction.questions.length;
    return n > 0 && List.generate(n, (i) => i).every(_answered);
  }

  void _toggle(int qi, PhoneQuestion q, String label) {
    setState(() {
      final set = _picked.putIfAbsent(qi, () => <String>{});
      if (set.contains(label)) {
        set.remove(label);
      } else {
        if (!q.multiSelect) set.clear();
        set.add(label);
      }
    });
  }

  Future<void> _send() async {
    if (_sending || !_complete || !_answerable) return;
    final questions = widget.interaction.questions;
    final choices = <String, List<String>>{};
    final texts = <String, String>{};
    for (var qi = 0; qi < questions.length; qi++) {
      final q = questions[qi];
      final picked = _picked[qi];
      if (picked != null && picked.isNotEmpty) {
        choices[q.question] = [
          for (final o in q.options)
            if (picked.contains(o.label)) o.label,
        ];
      }
      final text = _texts[qi]?.text.trim() ?? '';
      if (q.allowText && text.isNotEmpty) texts[q.question] = text;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref.read(phoneSessionClientProvider).call('interaction.answer', {
        'id': widget.interaction.id,
        'choices': choices,
        'texts': texts,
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
    setState(() => _picked[0] = {label});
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
    if (_sending || !widget.canAnswer) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref.read(phoneSessionClientProvider).call('interaction.answer', {
        'id': widget.interaction.id,
        'approve': approve,
      });
      if (mounted) widget.onAnswered();
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      if (e.code == 'gone') {
        setState(() => _error = context.l10n.pqAlreadyAnswered);
        widget.onStale();
      } else if (e.code == 'timeout' || e.code == 'offline') {
        setState(() => _error = context.l10n.pqUnsure);
        widget.onStale();
      } else {
        setState(() => _error = e.reason);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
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
            borderRadius: BorderRadius.circular(12),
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
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              key: ValueKey('phone.wa.${i.id}.deny'),
              onPressed: _sending ? null : () => _decide(false),
              child: Text(context.l10n.pqWaDeny),
            ),
            const SizedBox(width: 8),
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
    final i = widget.interaction;
    final color = i.isApproval ? HudTheme.amber : HudTheme.accent;
    return Container(
      key: ValueKey('phone.interaction.${i.id}'),
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: HudTheme.panel.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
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
          const SizedBox(height: 8),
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
          else ...[
            for (var qi = 0; qi < i.questions.length; qi++)
              _questionBlock(qi, i.questions[qi]),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: const TextStyle(color: HudTheme.amber, fontSize: 14),
                ),
              ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                key: ValueKey('phone.q.${i.id}.send'),
                onPressed: _complete && !_sending ? _send : null,
                child: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(context.l10n.pqSend),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Una domanda che il telefono non può compilare: si legge, con le opzioni
  /// come elenco.
  Widget _readOnlyQuestion(PhoneQuestion q) {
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

  Widget _questionBlock(int qi, PhoneQuestion q) {
    final i = widget.interaction;
    final picked = _picked[qi] ?? const <String>{};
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
          if (q.multiSelect)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                context.l10n.pqMulti,
                style: TextStyle(fontSize: 12.5, color: hudMuted(context, 0.7)),
              ),
            ),
          const SizedBox(height: 8),
          for (var oi = 0; oi < q.options.length; oi++)
            _OptionTile(
              key: ValueKey('phone.q.${i.id}.$qi.$oi'),
              label: q.options[oi].label,
              description: q.options[oi].description,
              selected: picked.contains(q.options[oi].label),
              multi: q.multiSelect,
              onTap: () => _toggle(qi, q, q.options[oi].label),
            ),
          if (q.allowText)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextField(
                key: ValueKey('phone.q.${i.id}.$qi.text'),
                controller: _textOf(qi),
                maxLength: 1000,
                minLines: 1,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: context.l10n.questionOther,
                  labelText: context.l10n.pqOtherLabel(
                    q.header.isEmpty ? q.question : q.header,
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Un'opzione per tutta la larghezza: l'etichetta va a capo, la descrizione
/// sta sotto. Niente chip che tagliano il testo su un telefono stretto.
class _OptionTile extends StatelessWidget {
  final String label;
  final String? description;
  final bool selected;
  final bool multi;
  final VoidCallback onTap;

  const _OptionTile({
    super.key,
    required this.label,
    required this.description,
    required this.selected,
    required this.multi,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      checked: selected,
      label: description == null ? label : '$label. $description',
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected
                  ? HudTheme.accent.withValues(alpha: 0.18)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? HudTheme.accent : Colors.white24,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  multi
                      ? (selected ? AppIcons.check : AppIcons.radioOff)
                      : (selected ? AppIcons.radioOn : AppIcons.radioOff),
                  size: 18,
                  color: selected ? HudTheme.accent : Colors.white70,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.3,
                          color: Colors.white,
                        ),
                      ),
                      if (description != null && description!.isNotEmpty)
                        Text(
                          description!,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.3,
                            color: hudMuted(context, 0.75),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
