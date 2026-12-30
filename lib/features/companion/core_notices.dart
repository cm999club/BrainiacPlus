/// What the one Core tells the person, gathered in one list (spec
/// 2026-12-29-one-core-design): what waits for an answer, work that ended or
/// broke, a new version of the app.
///
/// Pure Dart: the list is worked out again from the app's own state each
/// time, never kept beside it, so it cannot say something the app no longer
/// knows. Only what was already read is remembered ([CoreSeen]).
library;

import '../../core/app_update/app_update.dart';
import '../../core/services/close_reminder.dart' show RunningWorkItem;
import '../../core/browser/compact_page.dart' show stripBidi;
import '../ai_assistant/models/background_task.dart';
import '../ai_assistant/models/interaction.dart';

enum CoreNoticeKind {
  /// Waits for the person: it stays until it is answered.
  ask,
  failed,
  done,
  update,
}

/// What a click on a notice opens in the app.
enum CoreNoticeTarget { chat, agents, updates }

/// An approval the Core shows whole and may decide ([approvalHere]).
class CoreApproval {
  final InteractionSubject subject;

  /// Exactly what leaves: the message, or the arguments of the call.
  final String text;

  /// Why it is asked.
  final String note;

  /// The background job that asks, in the person's words; null: the chat.
  final String? askedBy;

  const CoreApproval({
    required this.subject,
    required this.text,
    this.note = '',
    this.askedBy,
  });
}

class CoreNotice {
  /// Of this event, not of the task: the same task that ends again is news.
  final String id;
  final CoreNoticeKind kind;

  /// The person's own words, or the question. Empty for an update.
  final String title;
  final String? detail;
  final String? projectPath;
  final DateTime? at;
  final CoreNoticeTarget target;

  /// The question the Core may answer on the spot, and its answers. Null
  /// when only the app can ([answerableHere], [approvalHere]).
  final String? requestId;
  final List<String> options;

  /// Set with [requestId] when what waits is an approval.
  final CoreApproval? approval;

  const CoreNotice({
    required this.id,
    required this.kind,
    required this.title,
    required this.target,
    this.detail,
    this.projectPath,
    this.at,
    this.requestId,
    this.options = const [],
    this.approval,
  });

  bool get waits => kind == CoreNoticeKind.ask;
}

/// What the person has already read: everything up to [since], and these.
class CoreSeen {
  final DateTime since;
  final List<String> ids;

  const CoreSeen({required this.since, this.ids = const []});

  /// Old ids fall off: their notices are past [kCoreNoticeLife] by then.
  static const _kept = 100;

  CoreSeen reading(Iterable<String> more) {
    final all = {...ids, ...more}.toList();
    return CoreSeen(
      since: since,
      ids: all.length <= _kept ? all : all.sublist(all.length - _kept),
    );
  }

  Map<String, Object?> toJson() => {
    'since': since.millisecondsSinceEpoch,
    'ids': ids,
  };

  static CoreSeen? fromJson(Object? json) {
    if (json is! Map || json['since'] is! int) return null;
    return CoreSeen(
      since: DateTime.fromMillisecondsSinceEpoch(json['since'] as int),
      ids: [
        if (json['ids'] case final List<Object?> ids)
          for (final id in ids)
            if (id is String) id,
      ],
    );
  }
}

/// How long the end of a task is worth telling.
const kCoreNoticeLife = Duration(hours: 24);

/// More than these and a panel is a log: Attività has the rest.
const kCoreNoticesMax = 12;

/// The answers of a question the Core offers as buttons.
const kCoreOptionsMax = 4;

/// The longest text the Core asks to approve: past this it is read in the
/// app.
const kCoreApprovalMax = 1200;

/// The approval of [request] as the Core may show and decide it, or null
/// when only the app can (spec 2026-12-30-background-connector-approvals).
///
/// Only the connectors whose whole effect is a text one can read there: a
/// WhatsApp message, a call to an MCP server. A command, a package, a click
/// in the browser, a post with its video and a publication are decided in
/// front of the app, and so is whatever is marked dangerous.
///
/// What is shown must be all there is: a text too long, with characters that
/// turn the reading order, or that [isClean] says holds a secret (it would
/// cross to the desktop with a hole in it) goes to the app too.
CoreApproval? approvalHere(
  InteractionRequest request, {
  bool Function(String text)? isClean,
}) {
  final look = request.look;
  final text = look?.code ?? '';
  if (request.kind != InteractionKind.approval ||
      look == null ||
      look.risk == InteractionRisk.danger ||
      !const {
        InteractionSubject.whatsapp,
        InteractionSubject.mcp,
      }.contains(look.subject) ||
      text.trim().isEmpty ||
      text.length > kCoreApprovalMax) {
    return null;
  }
  final shown = '${request.title}\n$text';
  if (stripBidi(shown) != shown ||
      shown.contains(_unseen) ||
      !(isClean?.call(shown) ?? true)) {
    return null;
  }
  return CoreApproval(
    subject: look.subject,
    text: text,
    note: look.note?.trim() ?? '',
    askedBy: request.askedBy,
  );
}

/// Characters a label does not draw, line breaks and tabs apart. The joiner
/// of the emoji is drawn, and stays.
final _unseen = RegExp(
  '[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u200B\u2060\uFEFF]',
);

/// Whether the Core may answer the question [request] on the spot: a plain
/// one, with one choice. An approval has its own road ([approvalHere]),
/// because on Linux an answer crosses the session bus, where any program of
/// the person's session can speak. Nor a handover of the browser, nor a question drawn as a grid (it chooses
/// an account).
bool answerableHere(InteractionRequest request) =>
    request.kind == InteractionKind.question &&
    request.handoff == null &&
    request.questions.length == 1 &&
    !request.questions.single.multiSelect &&
    request.questions.single.groups.isEmpty &&
    request.questions.single.options.isNotEmpty &&
    request.questions.single.options.length <= kCoreOptionsMax;

/// Everything there is to tell now: what waits first, then the news from the
/// latest. [seen] says what was already read; what waits ignores it.
List<CoreNotice> coreNoticesOf({
  required List<BackgroundTask> tasks,
  required List<InteractionRequest> asks,
  required AppUpdateState update,
  required CoreSeen seen,
  required DateTime now,
  bool Function(String text)? isClean,
}) {
  final waiting = <CoreNotice>[
    for (final r in asks)
      CoreNotice(
        id: 'ask:${r.id}',
        kind: CoreNoticeKind.ask,
        title: r.title,
        detail: r.detail,
        target: CoreNoticeTarget.chat,
        requestId:
            answerableHere(r) || approvalHere(r, isClean: isClean) != null
            ? r.id
            : null,
        approval: approvalHere(r, isClean: isClean),
        options: answerableHere(r)
            ? [for (final o in r.questions.single.options) o.label]
            : const [],
      ),
    for (final t in tasks)
      if (t.status == TaskStatus.needsInput)
        CoreNotice(
          id: _taskId(t),
          kind: CoreNoticeKind.ask,
          title: RunningWorkItem.shorten(t.prompt),
          detail: t.summary,
          projectPath: t.projectPath,
          at: t.finishedAt,
          target: CoreNoticeTarget.agents,
        ),
  ];

  final news = <CoreNotice>[
    for (final t in tasks)
      if ((t.status == TaskStatus.completed || t.status == TaskStatus.failed) &&
          t.finishedAt != null &&
          t.finishedAt!.isAfter(seen.since) &&
          now.difference(t.finishedAt!) < kCoreNoticeLife)
        CoreNotice(
          id: _taskId(t),
          kind: t.status == TaskStatus.failed
              ? CoreNoticeKind.failed
              : CoreNoticeKind.done,
          title: RunningWorkItem.shorten(t.prompt),
          detail: t.status == TaskStatus.failed
              ? t.error ?? t.summary
              : t.summary,
          projectPath: t.projectPath,
          at: t.finishedAt,
          target: CoreNoticeTarget.agents,
        ),
  ]..sort((a, b) => b.at!.compareTo(a.at!));

  final release = update.offered ? update.release : null;
  return [
    ...waiting,
    ...[
      if (release != null)
        CoreNotice(
          id: 'update:${release.tag}',
          kind: CoreNoticeKind.update,
          title: '',
          detail: release.version,
          target: CoreNoticeTarget.updates,
        ),
      ...news,
    ].where((n) => !seen.ids.contains(n.id)),
  ].take(kCoreNoticesMax).toList();
}

String _taskId(BackgroundTask t) =>
    'task:${t.id}:${t.status.name}:${t.finishedAt?.millisecondsSinceEpoch}';
