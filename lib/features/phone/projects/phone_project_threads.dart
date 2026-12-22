/// La sezione «Thread» dell'Hub del progetto sul telefono (spec
/// 2026-12-02-project-threads, fase 4): i lavori che il coordinatore del
/// progetto ha aperto sul PC, col loro stato, e il foglio di un thread per
/// leggerne i giri, scrivergli, accettarlo o fermarlo.
///
/// Il telefono non decide niente da sé: stato e permessi (`canMessage`,
/// `canAccept`, `canStop`, `canRunAgent`) li manda il PC, e l'evento
/// `thread.changed` fa rileggere.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../phone_messages.dart';
import '../phone_session_client.dart';
import '../widgets/phone_glass_section.dart';
import 'phone_session_providers.dart';

/// Gli stati di un thread, come li scrive il PC (`ThreadState.name`).
enum PhoneThreadState {
  working,
  blocked,
  reviewReady,
  done,
  failed,
  stopped;

  static PhoneThreadState of(Object? raw) {
    for (final s in values) {
      if (s.name == raw) return s;
    }
    return stopped;
  }

  /// Il neon del pallino: lo stesso significato dei colori del pannello sul
  /// PC, nella tavolozza del mondo cosmico.
  Color get color => switch (this) {
    working => Neon.blue,
    blocked => Neon.orange,
    reviewReady => Neon.magenta,
    done => const Color(0xFF22C55E),
    failed => const Color(0xFFEF4444),
    stopped => Colors.white38,
  };
}

/// Un giro di un thread: il numero, e stato e riassunto se la coda del PC
/// lo ricorda ancora.
class PhoneThreadRound {
  final int number;
  final String? status;
  final String? summary;

  const PhoneThreadRound({required this.number, this.status, this.summary});

  static PhoneThreadRound fromJson(Map<String, Object?> j) => PhoneThreadRound(
    number: (j['number'] as num?)?.toInt() ?? 0,
    status: j['status'] as String?,
    summary: j['summary'] as String?,
  );
}

/// Un thread come lo manda il PC.
class PhoneThread {
  final String id;
  final String title;
  final String goal;
  final PhoneThreadState state;
  final int rounds;
  final String? summary;
  final bool canMessage;
  final bool canAccept;
  final bool canStop;
  final List<PhoneThreadRound> roundList;

  const PhoneThread({
    required this.id,
    required this.title,
    required this.goal,
    required this.state,
    required this.rounds,
    this.summary,
    this.canMessage = false,
    this.canAccept = false,
    this.canStop = false,
    this.roundList = const [],
  });

  static PhoneThread? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final j = raw.cast<String, Object?>();
    final id = j['id'];
    if (id is! String || id.isEmpty) return null;
    final rounds = j['rounds'];
    return PhoneThread(
      id: id,
      title: (j['title'] as String?) ?? '',
      goal: (j['goal'] as String?) ?? '',
      state: PhoneThreadState.of(j['state']),
      rounds: rounds is num
          ? rounds.toInt()
          : rounds is List
          ? rounds.length
          : 0,
      summary: j['summary'] as String?,
      canMessage: j['canMessage'] == true,
      canAccept: j['canAccept'] == true,
      canStop: j['canStop'] == true,
      roundList: rounds is List
          ? [
              for (final r in rounds)
                if (r is Map) PhoneThreadRound.fromJson(r.cast()),
            ]
          : const [],
    );
  }
}

/// La parola di uno stato, la stessa del pannello del PC.
String phoneThreadStateLabel(AppLocalizations t, PhoneThreadState s) =>
    t.thrState(s.name);

/// La sezione «Thread» dell'Hub. Un PC che non conosce ancora i thread la
/// fa sparire: non è un errore da mostrare.
class PhoneHubThreadsSection extends ConsumerStatefulWidget {
  final String project;

  const PhoneHubThreadsSection({super.key, required this.project});

  @override
  ConsumerState<PhoneHubThreadsSection> createState() =>
      _PhoneHubThreadsSectionState();
}

class _PhoneHubThreadsSectionState
    extends ConsumerState<PhoneHubThreadsSection> {
  List<PhoneThread>? _threads;
  bool _canRunAgent = false;
  bool _unreadable = false;
  bool _unsupported = false;
  String? _error;
  StreamSubscription<PhoneEvent>? _events;

  @override
  void initState() {
    super.initState();
    _events = ref.read(phoneSessionClientProvider).events.listen((e) {
      if (e.event == 'thread.changed') unawaited(_load());
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(phoneSessionClientProvider).call(
        'threads.list',
        {'project': widget.project},
      );
      if (!mounted) return;
      final raw = r['threads'];
      setState(() {
        _threads = [if (raw is List) ...raw.map(PhoneThread.fromJson).nonNulls];
        _canRunAgent = r['canRunAgent'] == true;
        _unreadable = r['unreadable'] == true;
        _error = null;
      });
    } on PhoneApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _unsupported = e.code == 'unknownMethod';
        _error = phoneFailureText(e, context.l10n);
      });
    }
  }

  Future<void> _open(PhoneThread thread) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Neon.deep,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) =>
          PhoneThreadSheet(project: widget.project, threadId: thread.id),
    );
    if (mounted) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    if (_unsupported) return const SizedBox.shrink();
    final t = context.l10n;
    final threads = _threads;
    final open = threads?.where((x) => x.state.index <= 2).length ?? 0;
    final needsYou =
        threads?.any(
          (x) =>
              x.state == PhoneThreadState.blocked ||
              x.state == PhoneThreadState.reviewReady,
        ) ??
        false;
    final muted = TextStyle(
      fontSize: 13.5,
      height: 1.35,
      color: hudMuted(context, 0.75),
    );
    return PhoneGlassSection(
      key: const ValueKey('phone.hub.threads'),
      icon: AppIcons.listChecks,
      title: t.phbThreads,
      color: Neon.periwinkle,
      glow: needsYou,
      trailing: open == 0
          ? null
          : Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Text(
                '$open',
                style: const TextStyle(
                  color: Neon.lilac,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (threads == null && _error == null)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Center(
                child: SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
          if (_error != null && threads == null) Text(_error!, style: muted),
          if (_unreadable)
            Text(
              t.thrUnreadable,
              key: const ValueKey('phone.hub.threads.unreadable'),
              style: muted,
            ),
          if (threads != null && threads.isEmpty && !_unreadable)
            Text(
              t.phbThreadsEmpty,
              key: const ValueKey('phone.hub.threads.empty'),
              style: muted,
            ),
          for (final th in threads ?? const <PhoneThread>[])
            _PhoneThreadRow(thread: th, onTap: () => _open(th)),
          if (threads != null && threads.isNotEmpty && !_canRunAgent)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                t.phbThreadsReadOnly,
                key: const ValueKey('phone.hub.threads.readOnly'),
                style: muted.copyWith(fontSize: 12.5),
              ),
            ),
        ],
      ),
    );
  }
}

class _PhoneThreadRow extends StatelessWidget {
  final PhoneThread thread;
  final VoidCallback onTap;

  const _PhoneThreadRow({required this.thread, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final s = thread.state;
    return Material(
      key: ValueKey('phone.hub.thread.${thread.id}'),
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: PhoneStatusDot(color: s.color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      thread.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      '${phoneThreadStateLabel(t, s)} · '
                      '${t.thrRounds(thread.rounds)}',
                      style: TextStyle(color: s.color, fontSize: 12.5),
                    ),
                    if (thread.summary != null)
                      Text(
                        thread.summary!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12.5,
                        ),
                      ),
                  ],
                ),
              ),
              const Icon(
                AppIcons.chevronRight,
                size: 16,
                color: Colors.white38,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Il foglio di un thread: obiettivo, giri, e quello che il telefono può
/// fare adesso. Ogni azione torna il thread com'è dopo, e il foglio lo
/// ridisegna.
class PhoneThreadSheet extends ConsumerStatefulWidget {
  final String project;
  final String threadId;

  const PhoneThreadSheet({
    super.key,
    required this.project,
    required this.threadId,
  });

  @override
  ConsumerState<PhoneThreadSheet> createState() => _PhoneThreadSheetState();
}

class _PhoneThreadSheetState extends ConsumerState<PhoneThreadSheet> {
  final _message = TextEditingController();
  PhoneThread? _thread;
  bool _canRunAgent = false;
  bool _busy = false;
  String? _error;
  StreamSubscription<PhoneEvent>? _events;

  @override
  void initState() {
    super.initState();
    _events = ref.read(phoneSessionClientProvider).events.listen((e) {
      if (e.event == 'thread.changed' && !_busy) {
        unawaited(_call('threads.get'));
      }
    });
    unawaited(_call('threads.get'));
  }

  @override
  void dispose() {
    _events?.cancel();
    _message.dispose();
    super.dispose();
  }

  Future<void> _call(
    String method, [
    Map<String, Object?> extra = const {},
  ]) async {
    final write = method != 'threads.get';
    if (write) setState(() => _busy = true);
    try {
      final r = await ref.read(phoneSessionClientProvider).call(method, {
        'project': widget.project,
        'thread': widget.threadId,
        ...extra,
      });
      if (!mounted) return;
      setState(() {
        _thread = PhoneThread.fromJson(r['thread']) ?? _thread;
        _canRunAgent = r['canRunAgent'] == true;
        _error = null;
        if (method == 'threads.message') _message.clear();
      });
    } on PhoneApiException catch (e) {
      if (mounted) {
        setState(() => _error = phoneActionFailureText(e, context.l10n));
      }
    } finally {
      if (write && mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final th = _thread;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottom),
      child: th == null
          ? SizedBox(
              height: 160,
              child: Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Text(
                        _error!,
                        style: TextStyle(color: hudMuted(context, 0.8)),
                      ),
              ),
            )
          : ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.8,
              ),
              child: ListView(
                key: const ValueKey('phone.thread.sheet'),
                shrinkWrap: true,
                children: [
                  Row(
                    children: [
                      PhoneStatusDot(color: th.state.color, size: 11),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          th.title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${phoneThreadStateLabel(t, th.state)} · '
                    '${t.thrRounds(th.rounds)}',
                    key: const ValueKey('phone.thread.state'),
                    style: TextStyle(color: th.state.color, fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  NeonGlass(
                    padding: const EdgeInsets.all(12),
                    radius: 16,
                    fill: 0.08,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NeonEyebrow(t.phbThreadGoal),
                        const SizedBox(height: 4),
                        Text(
                          th.goal,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (final r in th.roundList.reversed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: NeonGlass(
                        key: ValueKey('phone.thread.round.${r.number}'),
                        padding: const EdgeInsets.all(12),
                        radius: 16,
                        fill: 0.06,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.phbThreadRound(r.number),
                              style: const TextStyle(
                                color: Neon.lilac,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (r.summary != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                r.summary!,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13.5,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _error!,
                        key: const ValueKey('phone.thread.error'),
                        style: const TextStyle(color: Color(0xFFFCA5A5)),
                      ),
                    ),
                  if (!_canRunAgent)
                    Text(
                      t.phbThreadsReadOnly,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: hudMuted(context, 0.6),
                      ),
                    )
                  else ...[
                    if (th.canMessage)
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('phone.thread.message'),
                              controller: _message,
                              minLines: 1,
                              maxLines: 4,
                              style: const TextStyle(color: Colors.white),
                              decoration: InputDecoration(
                                hintText: t.thrMessage,
                                hintStyle: const TextStyle(
                                  color: Colors.white60,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('phone.thread.send'),
                            tooltip: t.thrSend,
                            color: Neon.periwinkle,
                            onPressed: _busy
                                ? null
                                : () => _call('threads.message', {
                                    'text': _message.text,
                                  }),
                            icon: const Icon(AppIcons.send),
                          ),
                        ],
                      )
                    else
                      Text(
                        t.thrBusy,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: hudMuted(context, 0.6),
                        ),
                      ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 10,
                      alignment: WrapAlignment.end,
                      children: [
                        if (th.canStop)
                          OutlinedButton(
                            key: const ValueKey('phone.thread.stop'),
                            onPressed: _busy
                                ? null
                                : () => _call('threads.resolve', {
                                    'accepted': false,
                                  }),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white70,
                              side: const BorderSide(color: Colors.white24),
                            ),
                            child: Text(t.thrStop),
                          ),
                        if (th.canAccept)
                          FilledButton(
                            key: const ValueKey('phone.thread.accept'),
                            onPressed: _busy
                                ? null
                                : () => _call('threads.resolve', {
                                    'accepted': true,
                                  }),
                            style: FilledButton.styleFrom(
                              backgroundColor: Neon.magenta,
                            ),
                            child: Text(t.thrAccept),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
