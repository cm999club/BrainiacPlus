import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import '../projects/phone_chat_view.dart';
import '../projects/phone_session_models.dart';
import '../projects/phone_session_providers.dart';
import '../widgets/phone_glass_section.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Una domanda in attesa vista dalla Home: la richiesta e il titolo della sua
/// chat, se il computer lo dice.
typedef PhoneWaitingQuestion = ({
  PhoneInteraction interaction,
  String? chatTitle,
});

/// Le domande e le approvazioni in attesa in **tutte** le chat del computer,
/// lette con `interactions.list`. Si rilegge quando il computer apre o chiude
/// una card (`interaction.changed`) e quando il collegamento torna. Un
/// computer che non conosce il metodo, o una lettura fallita, non ha domande:
/// la sezione semplicemente non c'è.
final phoneWaitingQuestionsProvider =
    FutureProvider.autoDispose<
      ({List<PhoneWaitingQuestion> items, bool canAnswer})
    >((ref) async {
      final client = ref.read(phoneSessionClientProvider);
      final events = client.events.listen((e) {
        if (e.event == 'interaction.changed') ref.invalidateSelf();
      });
      final link = ref.listen(phoneLinkProvider.select((s) => s.connected), (
        _,
        connected,
      ) {
        if (connected) ref.invalidateSelf();
      });
      ref.onDispose(() {
        events.cancel();
        link.close();
      });
      const none = (items: <PhoneWaitingQuestion>[], canAnswer: false);
      if (!client.isConnected) return none;
      try {
        final result = await client.call('interactions.list');
        final raw = result['interactions'];
        final items = <PhoneInteraction>[
          if (raw is List)
            for (final r in raw) ?PhoneInteraction.fromJson(r),
        ].where((i) => i.sessionId != null).toList();
        if (items.isEmpty) return none;
        final titles = await _chatTitles(client, {
          for (final i in items) i.project,
        });
        return (
          items: [
            for (final i in items)
              (interaction: i, chatTitle: titles[(i.project, i.sessionId)]),
          ],
          canAnswer: result['canAnswer'] == true,
        );
      } on PhoneApiException {
        return none;
      }
    });

/// I titoli delle chat dei progetti nominati, una `chats.list` per progetto.
/// Un progetto che non risponde resta senza titoli: la riga mostra la
/// domanda e basta.
Future<Map<(PhoneScope, String), String>> _chatTitles(
  PhoneSessionClient client,
  Set<PhoneScope> projects,
) async {
  final titles = <(PhoneScope, String), String>{};
  for (final project in projects) {
    try {
      final result = await client.call('chats.list', {'project': project});
      final sessions = result['sessions'];
      if (sessions is! List) continue;
      for (final s in sessions) {
        final chat = PhoneChat.fromJson(s);
        if (chat != null && chat.title.isNotEmpty) {
          titles[(project, chat.id)] = chat.title;
        }
      }
    } on PhoneApiException {
      continue;
    }
  }
  return titles;
}

/// La sezione «Domande per te» della Home: ogni domanda dell'agente che
/// aspetta una risposta, in qualunque chat. Un tocco apre la chat, dove la
/// card si risponde. Senza domande non si vede.
class PhoneWaitingQuestions extends ConsumerWidget {
  /// Quante righe al massimo: le altre si contano nel titolo.
  static const maxRows = 4;

  const PhoneWaitingQuestions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waiting = ref.watch(phoneWaitingQuestionsProvider).valueOrNull;
    if (waiting == null || waiting.items.isEmpty) {
      return const SizedBox.shrink();
    }
    final t = context.l10n;
    final items = waiting.items;
    return PhoneGlassSection(
      key: const ValueKey('phone.home.questions'),
      icon: AppIcons.chat,
      title: t.phhQuestions(items.length),
      color: HudTheme.amber,
      glow: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final q in items.take(maxRows))
            _QuestionRow(question: q, canAnswer: waiting.canAnswer),
          if (items.length > maxRows)
            Text(
              t.phhQuestionsMore(items.length - maxRows),
              style: TextStyle(color: hudMuted(context, 0.7), fontSize: 12.5),
            ),
        ],
      ),
    );
  }
}

class _QuestionRow extends StatelessWidget {
  final PhoneWaitingQuestion question;
  final bool canAnswer;

  const _QuestionRow({required this.question, required this.canAnswer});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final i = question.interaction;
    final project = i.project;
    final where = project == null ? t.pptFreeChats : project.split('/').last;
    final chat = question.chatTitle;
    // Chi decide: il telefono risponde alle domande (e agli invii WhatsApp),
    // le altre approvazioni restano sul computer.
    final mine = canAnswer && (i.answerable || i.phoneDecides);
    final state = mine ? t.phhQuestionAnswerHere : t.phhQuestionOnComputer;
    final title = i.title.isNotEmpty
        ? i.title
        : (i.questions.isNotEmpty ? i.questions.first.question : '');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Semantics(
        button: true,
        child: InkWell(
          key: ValueKey('phone.home.question.${i.id}'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PhoneChatView(
                project: project,
                projectName: where,
                sessionId: i.sessionId!,
                title: chat ?? title,
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Icon(
                  mine ? AppIcons.hand : AppIcons.typeDesktop,
                  size: 16,
                  color: mine ? HudTheme.amber : hudMuted(context, 0.7),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        [where, ?chat, state].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: hudMuted(context, 0.7),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  AppIcons.chevronRight,
                  size: 16,
                  color: hudMuted(context, 0.6),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
