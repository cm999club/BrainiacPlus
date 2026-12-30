import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/companion/core_notices.dart';
import 'package:brainiac_plus/features/companion/core_talk.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 12, 29, 21);

BackgroundTask _task(
  String id,
  TaskStatus status, {
  int minutesAgo = 5,
  String? summary,
  String? error,
}) => BackgroundTask(
  id: id,
  prompt: 'Lavoro $id',
  projectPath: '/p/sito',
  planMode: false,
  status: status,
  createdAt: _now,
  finishedAt: _now.subtract(Duration(minutes: minutesAgo)),
  summary: summary,
  error: error,
);

InteractionRequest _ask({
  InteractionKind kind = InteractionKind.question,
  bool multi = false,
  int questions = 1,
  InteractionHandoff? handoff,
}) => InteractionRequest(
  id: 'q',
  kind: kind,
  title: 'Quale colore?',
  handoff: handoff,
  questions: [
    for (var i = 0; i < questions; i++)
      InteractionQuestion(
        header: 'Colore',
        question: 'Quale colore $i?',
        multiSelect: multi,
        options: const [
          InteractionOption(label: 'Rosso'),
          InteractionOption(label: 'Blu'),
        ],
      ),
  ],
);

List<CoreNotice> _of({
  List<BackgroundTask> tasks = const [],
  List<InteractionRequest> asks = const [],
  AppUpdateState update = const AppUpdateState(),
  CoreSeen? seen,
}) => coreNoticesOf(
  tasks: tasks,
  asks: asks,
  update: update,
  seen: seen ?? CoreSeen(since: _now.subtract(const Duration(days: 9))),
  now: _now,
);

void main() {
  test('what waits comes first, then the news from the latest', () {
    final list = _of(
      tasks: [
        _task('a', TaskStatus.completed, minutesAgo: 30),
        _task('b', TaskStatus.failed, minutesAgo: 2, error: 'Porta occupata'),
        _task('c', TaskStatus.needsInput),
        _task('d', TaskStatus.running),
        _task('e', TaskStatus.cancelled),
      ],
      asks: [_ask()],
      update: const AppUpdateState(
        phase: UpdatePhase.available,
        release: AppRelease('v2.3.0'),
      ),
    );
    expect(list.map((n) => n.kind), [
      CoreNoticeKind.ask,
      CoreNoticeKind.ask,
      CoreNoticeKind.update,
      CoreNoticeKind.failed,
      CoreNoticeKind.done,
    ]);
    expect(list[0].options, ['Rosso', 'Blu']);
    expect(list[2].detail, '2.3.0');
    expect(list[3].detail, 'Porta occupata');
  });

  test('read, old and before the first start are not news; what waits is', () {
    final tasks = [
      _task('a', TaskStatus.completed),
      _task('old', TaskStatus.completed, minutesAgo: 60 * 25),
      _task('w', TaskStatus.needsInput),
    ];
    final all = _of(tasks: tasks);
    expect(all.map((n) => n.title), ['Lavoro w', 'Lavoro a']);
    final seen = CoreSeen(
      since: _now.subtract(const Duration(days: 9)),
    ).reading(all.map((n) => n.id));
    expect(_of(tasks: tasks, seen: seen).map((n) => n.title), ['Lavoro w']);
    expect(
      _of(
        tasks: tasks,
        seen: CoreSeen(since: _now),
      ),
      hasLength(1),
    );
    // The same task that ends again is news again.
    expect(
      _of(tasks: [_task('a', TaskStatus.completed, minutesAgo: 1)], seen: seen),
      hasLength(1),
    );
  });

  InteractionRequest approval(
    InteractionSubject subject, {
    String? code = 'Ciao, il sito è online.',
    InteractionRisk risk = InteractionRisk.caution,
    String title = 'WhatsApp: inviare al gruppo Amici del forno',
  }) => InteractionRequest(
    id: 'ap',
    kind: InteractionKind.approval,
    title: title,
    askedBy: 'manda al gruppo',
    look: InteractionLook(
      subject: subject,
      label: 'x',
      risk: risk,
      note: 'Parte dal tuo numero.',
      code: code,
    ),
  );

  test('a message and a server call are decided on the Core, whole', () {
    for (final s in [InteractionSubject.whatsapp, InteractionSubject.mcp]) {
      final here = approvalHere(approval(s))!;
      expect(here.text, 'Ciao, il sito è online.');
      expect(here.askedBy, 'manda al gruppo');
    }
    final notice = _of(asks: [approval(InteractionSubject.whatsapp)]).single;
    expect(notice.requestId, 'ap');
    expect(notice.approval, isNotNull);
    expect(notice.options, isEmpty);
  });

  test('every other approval is decided in the app', () {
    for (final s in InteractionSubject.values) {
      if (s == InteractionSubject.whatsapp || s == InteractionSubject.mcp) {
        continue;
      }
      expect(approvalHere(approval(s)), isNull, reason: s.name);
    }
    const w = InteractionSubject.whatsapp;
    expect(approvalHere(approval(w, risk: InteractionRisk.danger)), isNull);
    expect(approvalHere(approval(w, code: null)), isNull);
    expect(approvalHere(approval(w, code: 'a' * 1201)), isNull);
    expect(approvalHere(approval(w, code: 'a' * 1200)), isNotNull);
    // Text that would read differently from what leaves.
    expect(approvalHere(approval(w, code: 'paga \u202Eoiraminirp')), isNull);
    expect(approvalHere(approval(w, code: 'a\u200Bb')), isNull);
    expect(approvalHere(approval(w, title: 'a \u202Eb')), isNull);
    expect(approvalHere(approval(w, code: 'a\nb\t👩‍🍳')), isNotNull);
    // A secret would cross to the desktop with a hole in it.
    expect(approvalHere(approval(w), isClean: (_) => false), isNull);
  });

  test('an approval is no question', () {
    expect(answerableHere(_ask()), isTrue);
    expect(answerableHere(_ask(kind: InteractionKind.approval)), isFalse);
    expect(answerableHere(_ask(multi: true)), isFalse);
    expect(answerableHere(_ask(questions: 2)), isFalse);
    expect(
      answerableHere(_ask(handoff: const InteractionHandoff(site: 'x.it'))),
      isFalse,
    );
    final notice = _of(asks: [_ask(kind: InteractionKind.approval)]).single;
    expect(notice.requestId, isNull);
    expect(notice.options, isEmpty);
  });

  test('what was read survives the disk, and does not grow for ever', () {
    final seen = CoreSeen(
      since: _now,
    ).reading([for (var i = 0; i < 150; i++) '$i']);
    expect(seen.ids, hasLength(100));
    expect(seen.ids.last, '149');
    final back = CoreSeen.fromJson(seen.toJson())!;
    expect(back.ids, seen.ids);
    expect(back.since, _now);
    expect(CoreSeen.fromJson('x'), isNull);
  });

  test('the talk is one question and one answer, without the steps', () {
    AiMessage m(String role, String content, {String? intent}) => AiMessage(
      id: content,
      role: role,
      content: content,
      timestamp: _now,
      intent: intent,
    );
    final lines = coreTalkOf([
      m('assistant', 'In ascolto.'),
      m('user', 'Primo'),
      m('assistant', 'Uno'),
      m('user', 'Secondo'),
      m('assistant', 'Leggo i file', intent: 'action'),
      m('assistant', '**Fatto**\n```dart\nx();\n```'),
      m('user', 'Terzo'),
      m('assistant', ''),
      m('user', 'Quarto'),
      m('assistant', 'a' * 5000),
    ]);
    expect(lines.map((l) => l.text).take(4), [
      'Secondo',
      'Fatto\n\nx();',
      'Terzo',
      'Quarto',
    ]);
    expect(lines.last.text, hasLength(kCoreLineMax));
  });

  test('a run that only talked answers with its words, not with «no file '
      'changed»', () {
    AiMessage m(String role, String content, String agent) => AiMessage(
      id: '$agent$content',
      role: role,
      content: content,
      timestamp: _now,
      agentId: agent,
      intent: 'action',
    );
    final messages = [
      AiMessage(id: 'q', role: 'user', content: 'Ciao', timestamp: _now),
      m('assistant', 'Ciao! Dimmi cosa ti serve.', 'action'),
      m(
        'assistant',
        'ℹ️ **Finito senza cambiare nessun file.**',
        'coordinator',
      ),
    ];
    expect(coreTalkOf(messages).last.text, 'Ciao! Dimmi cosa ti serve.');
    // Still at work: no answer yet.
    expect(coreTalkOf(messages.take(2).toList(), running: true), hasLength(1));
  });
}
