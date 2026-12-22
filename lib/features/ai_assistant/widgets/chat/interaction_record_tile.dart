import 'package:material_ui/material_ui.dart';

import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/interaction.dart';
import 'approval_look_view.dart';
import 'interaction_option_grid.dart';

/// Una domanda (o un'approvazione) già decisa, nella cronologia: una
/// tessera piccola con il tipo, la domanda e la risposta come gettoni
/// (l'avatar o il logo della scelta, la stella se era la consigliata), non
/// la card intera e non una riga di testo. Il modello rilegge
/// [InteractionRecord.transcriptText], che non cambia.
class InteractionRecordTile extends StatelessWidget {
  final InteractionRecord record;

  const InteractionRecordTile(this.record, {super.key});

  InteractionRequest get _request => record.request;
  bool get _approval => _request.kind == InteractionKind.approval;

  /// Il colore della tessera: l'esito per un'approvazione, il viola per
  /// una domanda.
  Color get _tone {
    if (!_approval) return HudTheme.violetSoft;
    return switch (record.answer?.approval) {
      ApprovalScope.once || ApprovalScope.project => HudTheme.ok,
      ApprovalScope.never => HudTheme.danger,
      null => Colors.white54,
    };
  }

  @override
  Widget build(BuildContext context) {
    final look = _request.look;
    final kicker = _approval
        ? look?.label
        : _request.questions.length == 1
        ? _request.questions.first.header
        : null;
    return Semantics(
      label: record.transcriptText,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Container(
              key: const ValueKey('record.tile'),
              padding: const EdgeInsets.fromLTRB(10, 9, 12, 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _tone.withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _icon(look),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (kicker != null && kicker.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              kicker,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                        Text(
                          _approval
                              ? 'Posso ${_request.title}?'
                              : _request.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.85),
                            fontSize: 13.5,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 7),
                        ..._answers(context),
                      ],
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

  Widget _icon(InteractionLook? look) => Container(
    width: 28,
    height: 28,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: _tone.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(8),
    ),
    child: _approval
        ? look != null
              ? ApprovalLookView.subjectIcon(look.subject, _tone, size: 15)
              : Icon(Icons.shield_outlined, size: 15, color: _tone)
        : Icon(Icons.help_outline, size: 15, color: _tone),
  );

  List<Widget> _answers(BuildContext context) {
    final l10n = context.l10n;
    final a = record.answer;
    if (_approval) {
      final (icon, text) = switch (a?.approval) {
        _ when a == null => (Icons.remove, l10n.recordNoAnswer),
        ApprovalScope.once => (Icons.check_rounded, l10n.recordAllowedOnce),
        ApprovalScope.project => (
          Icons.verified_outlined,
          l10n.recordAllowedProject,
        ),
        ApprovalScope.never || null => (Icons.close_rounded, l10n.recordDenied),
      };
      return [_StatusChip(icon: icon, text: text, tone: _tone)];
    }
    if (a == null) {
      return [_muted(Icons.remove, l10n.recordNoAnswer)];
    }
    if (a.unseen) return [_muted(Icons.auto_awesome, l10n.recordUnseen)];
    if (a.skipped) return [_muted(Icons.redo_rounded, l10n.recordSkipped)];
    final many = _request.questions.length > 1;
    final rows = <Widget>[];
    for (final q in _request.questions) {
      final chips = <Widget>[
        for (final label in a.choices[q.question] ?? const <String>[])
          _choiceChip(q, label),
        if ((a.texts[q.question] ?? '').trim() case final typed
            when typed.isNotEmpty)
          _AnswerChip(
            leading: Icon(
              Icons.edit_outlined,
              size: 13,
              color: Colors.white.withValues(alpha: 0.7),
            ),
            text: '«$typed»',
          ),
      ];
      if (chips.isEmpty) continue;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (many)
                Text(
                  q.header,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: 11.5,
                  ),
                ),
              ...chips,
            ],
          ),
        ),
      );
    }
    return rows.isEmpty ? [_muted(Icons.remove, l10n.recordNoAnswer)] : rows;
  }

  Widget _choiceChip(InteractionQuestion q, String label) {
    final option = q.options.where((o) => o.label == label).firstOrNull;
    final group = q.groups.where((g) => g.id == option?.group).firstOrNull;
    final tone = InteractionOptionGrid.toneColor(
      group?.tone ?? InteractionTone.violet,
    );
    final mark = option == null
        ? null
        : InteractionOptionGrid.markOf(option, tone, 18);
    return _AnswerChip(
      key: ValueKey('record.choice.$label'),
      leading:
          mark ??
          Icon(Icons.check_rounded, size: 14, color: HudTheme.violetSoft),
      text: option?.title ?? label,
      tone: tone,
      starred: option?.recommended ?? false,
    );
  }

  Widget _muted(IconData icon, String text) =>
      _StatusChip(icon: icon, text: text, tone: Colors.white54);
}

/// Una scelta della persona: segno, nome, e la stella se era la
/// consigliata.
class _AnswerChip extends StatelessWidget {
  final Widget leading;
  final String text;
  final Color tone;
  final bool starred;

  const _AnswerChip({
    super.key,
    required this.leading,
    required this.text,
    this.tone = HudTheme.violetSoft,
    this.starred = false,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
    decoration: BoxDecoration(
      color: tone.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: tone.withValues(alpha: 0.45)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(dimension: 18, child: Center(child: leading)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (starred) ...[
          const SizedBox(width: 5),
          const Icon(
            Icons.star_rounded,
            key: ValueKey('record.star'),
            size: 13,
            color: HudTheme.ok,
          ),
        ],
      ],
    ),
  );
}

/// L'esito di un'approvazione, o una domanda rimasta senza scelta.
class _StatusChip extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color tone;

  const _StatusChip({
    required this.icon,
    required this.text,
    required this.tone,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('record.status'),
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: tone.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: tone.withValues(alpha: 0.45)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: tone),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            text,
            style: TextStyle(
              color: tone,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}
