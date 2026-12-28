import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/utils/relative_future.dart' show formatClock;
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../ai_assistant/models/agent_task_record.dart';
import '../../ai_assistant/models/ai_message.dart';
import '../../ai_assistant/models/answer_stats.dart';
import '../../ai_assistant/services/agent_turn.dart';
import '../../ai_assistant/services/tool_result_format.dart';
import '../../ai_assistant/widgets/chat/agent_turn_steps.dart';
import '../../ai_assistant/widgets/chat/interaction_record_tile.dart';
import '../../ai_assistant/widgets/chat/markdown_text.dart';
import '../../ai_assistant/widgets/chat/tool_presenter.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'phone_session_models.dart';

/// Come la chat del telefono mostra i messaggi del computer: le stesse
/// regole della chat del PC (`groupChat`), così una run dell'agente è una
/// risposta sola coi passaggi chiusi, e le risposte sono testo formattato.

final _asAi = Expando<AiMessage>('phone-message');

/// Un messaggio del telefono come lo legge `groupChat`. Resta legato al suo
/// [PhoneMessage]: la lista si ridisegna a ogni parola che arriva.
AiMessage phoneMessageAsAi(PhoneMessage m) => _asAi[m] ??= _convert(m);

AiMessage _convert(PhoneMessage m) {
  // Un computer di prima non dice la parte: un passo si riconosce dalle
  // intestazioni dei suoi strumenti.
  final run =
      m.run ??
      (!m.isUser && !m.isError && splitToolResults(m.content).$2.isNotEmpty
          ? 'step'
          : null);
  return AiMessage(
    id: m.id,
    role: m.role,
    content: m.content,
    timestamp: m.at ?? DateTime.fromMillisecondsSinceEpoch(0),
    isError: m.isError,
    agentId: switch (run) {
      'step' => 'action',
      'note' || 'report' => 'coordinator',
      _ => null,
    },
    intent: switch (run) {
      'note' || 'report' => 'action',
      'added' => kMidRunIntent,
      _ => null,
    },
    task: run == 'report'
        ? const AgentTaskRecord(request: '', digest: '')
        : null,
    stats: m.ms == null ? null : AnswerStats(totalMs: m.ms!),
    toolArgs: m.args,
    interaction: m.interaction,
  );
}

/// Le voci della chat, dalla più vecchia. [running]: il computer lavora
/// adesso in questa chat.
List<ChatEntry> phoneChatEntries(
  List<PhoneMessage> messages, {
  bool running = false,
}) => groupChat([
  for (final m in messages) phoneMessageAsAi(m),
], running: running);

/// Il giorno che si apre con [at], se [previous] era di un altro giorno.
String? phoneDayLabel(
  BuildContext context,
  DateTime? at,
  DateTime? previous, {
  DateTime? now,
}) {
  if (at == null || at.millisecondsSinceEpoch == 0) return null;
  final day = _day(at);
  if (previous != null &&
      previous.millisecondsSinceEpoch != 0 &&
      _day(previous) == day) {
    return null;
  }
  final today = _day(now ?? DateTime.now());
  return switch (today.difference(day).inDays) {
    0 => context.l10n.histToday,
    1 => context.l10n.histYesterday,
    _ => MaterialLocalizations.of(context).formatMediumDate(at.toLocal()),
  };
}

// In UTC, dove un giorno dura sempre 24 ore.
DateTime _day(DateTime at) {
  final l = at.toLocal();
  return DateTime.utc(l.year, l.month, l.day);
}

/// La riga del giorno fra due messaggi.
class PhoneDayDivider extends StatelessWidget {
  const PhoneDayDivider(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(color: hudMuted(context, 0.8), fontSize: 12.5),
        ),
      ),
    ),
  );
}

/// Una voce della chat: la domanda della persona, una risposta, un errore o
/// una run intera dell'agente.
class PhoneChatEntryView extends StatelessWidget {
  const PhoneChatEntryView({super.key, required this.entry});

  final ChatEntry entry;

  @override
  Widget build(BuildContext context) {
    final turn = entry.turn;
    if (turn != null) return _TurnView(turn: turn);
    final m = entry.message!;
    if (m.role == 'user') return _Question(message: m);
    if (m.interaction case final record?) {
      return _BiggerWords(child: InteractionRecordTile(record));
    }
    return _Answer(message: m, text: m.content);
  }
}

/// La domanda: vetro col neon dentro, come nella chat del computer.
class _Question extends StatelessWidget {
  const _Question({required this.message});

  final AiMessage message;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final facts = [
      if (message.isMidRun) t.pcvAddedMidRun,
      ?_clock(message),
    ].join(' · ');
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Semantics(
              container: true,
              label: '${t.pcvYou}: ${message.content}',
              child: ExcludeSemantics(
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.84,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Neon.violet.withValues(alpha: 0.5),
                        Neon.magenta.withValues(alpha: 0.28),
                      ],
                    ),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(20),
                      topRight: Radius.circular(20),
                      bottomLeft: Radius.circular(20),
                      bottomRight: Radius.circular(6),
                    ),
                    border: Border.all(
                      color: Neon.lilac.withValues(alpha: 0.35),
                    ),
                  ),
                  child: SelectableText(
                    message.content,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ),
            if (facts.isNotEmpty) _Facts(facts),
          ],
        ),
      ),
    );
  }
}

/// La risposta del Core: testo formattato su un vetro a tutta larghezza (su
/// un telefono una bolla stretta taglia tabelle e codice), e sotto l'ora,
/// quanto ci ha messo e «Copia».
class _Answer extends StatelessWidget {
  const _Answer({required this.message, required this.text, this.footnote});

  final AiMessage message;
  final String text;
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final error = message.isError;
    final ms = message.stats?.totalMs;
    final facts = [
      ?_clock(message),
      if (ms != null && ms >= 1000) formatDurationMs(ms),
    ].join(' · ');
    final who = error ? t.pcvError : 'Core';
    final body = error
        ? SelectableText(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15.5,
              height: 1.4,
            ),
          )
        : MarkdownText(text, fontSize: 15.5);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
            decoration: BoxDecoration(
              // Senza sfocatura: una lista lunga di vetri sfocati scatta sui
              // telefoni modesti.
              color: error
                  ? HudTheme.amber.withValues(alpha: 0.1)
                  : Neon.deep.withValues(alpha: 0.72),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(6),
                topRight: Radius.circular(20),
                bottomLeft: Radius.circular(20),
                bottomRight: Radius.circular(20),
              ),
              border: Border.all(
                color: error
                    ? HudTheme.amber.withValues(alpha: 0.5)
                    : Colors.white.withValues(alpha: 0.12),
              ),
            ),
            // Chi parla, detto a TalkBack una volta sola. Dove c'è qualcosa
            // da toccare (un link, «Copia» del codice, un artefatto) i figli
            // restano raggiungibili.
            child: _touchable(text)
                ? Semantics(
                    container: true,
                    explicitChildNodes: true,
                    label: who,
                    child: body,
                  )
                : Semantics(
                    container: true,
                    label: '$who: $text',
                    child: ExcludeSemantics(child: body),
                  ),
          ),
          if (footnote != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
              child: Text(
                footnote!,
                style: TextStyle(
                  color: hudMuted(context, 0.7),
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ),
          Row(
            children: [
              if (facts.isNotEmpty) Expanded(child: _Facts(facts)),
              if (facts.isEmpty) const Spacer(),
              _CopyButton(text: text),
            ],
          ),
        ],
      ),
    );
  }

  static bool _touchable(String text) =>
      text.contains('```') ||
      text.contains('](http') ||
      text.contains('<artifact');
}

/// Una run dell'agente: la riga dei passaggi, che si apre con un tocco, e la
/// risposta.
class _TurnView extends StatelessWidget {
  const _TurnView({required this.turn});

  final AgentTurn turn;

  @override
  Widget build(BuildContext context) {
    final last = turn.report ?? turn.steps.last.message;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AgentTurnSteps(turn: turn, stats: turn.report?.stats, touch: true),
          if (turn.answer.isNotEmpty)
            _Answer(message: last, text: turn.answer, footnote: turn.footnote),
          if (!turn.running)
            for (final o in turn.cardOutcomes)
              if (toolPresenterFor(o)?.card(context, o) case final box?)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: _BiggerWords(child: box),
                ),
        ],
      ),
    );
  }
}

/// Un pezzo che nasce per il computer: sul telefono le sue righe piccole
/// crescono un poco, insieme alla scelta di sistema.
class _BiggerWords extends StatelessWidget {
  const _BiggerWords({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: _PhoneBoxText(MediaQuery.textScalerOf(context))),
    child: child,
  );
}

/// Le parole di un box sul telefono: un decimo più grandi, sopra la misura
/// scelta dalla persona nel sistema.
class _PhoneBoxText extends TextScaler {
  const _PhoneBoxText(this.system);

  final TextScaler system;

  @override
  double scale(double fontSize) => system.scale(fontSize) * 1.1;

  @override
  // ignore: deprecated_member_use
  double get textScaleFactor => system.textScaleFactor * 1.1;

  @override
  bool operator ==(Object other) =>
      other is _PhoneBoxText && other.system == system;

  @override
  int get hashCode => system.hashCode;
}

class _Facts extends StatelessWidget {
  const _Facts(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 5, 6, 0),
    child: Text(
      text,
      style: TextStyle(
        color: hudMuted(context, 0.6),
        fontSize: 12,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
  );
}

class _CopyButton extends StatefulWidget {
  const _CopyButton({required this.text});

  final String text;

  @override
  State<_CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<_CopyButton> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('phone.chat.copy'),
    onPressed: _copy,
    tooltip: _copied ? context.l10n.pcvCopied : context.l10n.pcvCopyAnswer,
    icon: Icon(
      _copied ? AppIcons.check : AppIcons.copy,
      size: 17,
      color: _copied ? HudTheme.ok : hudMuted(context, 0.7),
    ),
  );
}

String? _clock(AiMessage m) =>
    m.timestamp.millisecondsSinceEpoch == 0 ? null : formatClock(m.timestamp);
