import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/whatsapp/openwa_client.dart';
import '../../../core/whatsapp/whatsapp_outbox.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'whatsapp_page_bar.dart';
import 'whatsapp_providers.dart';

/// The WhatsApp page (spec 2026-12-10-whatsapp-personale-design, F3): the
/// drafts the person asked for, the sends waiting for their time, who is
/// waiting for a reply, and the log. Every button here is the person's own
/// click: «Invia» on a draft sends it, nothing else does.
class WhatsappPage extends ConsumerStatefulWidget {
  const WhatsappPage({super.key});

  @override
  ConsumerState<WhatsappPage> createState() => _WhatsappPageState();
}

class _WhatsappPageState extends ConsumerState<WhatsappPage> {
  List<WaChat>? _waiting;
  String? _readError;
  String? _note;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _readChats();
  }

  Future<void> _readChats() async {
    try {
      final all = await ref.read(whatsappDeskProvider).chats(limit: 100);
      if (!mounted) return;
      setState(() {
        _waiting = all.where((c) => c.isPerson && c.unread > 0).toList();
        _readError = null;
      });
    } on OpenWaException catch (e) {
      if (!mounted) return;
      setState(() => _readError = e.message);
    }
  }

  void _changed() => ref.read(whatsappOutboxVersionProvider.notifier).state++;

  Future<void> _sendDraft(WhatsappDraft d) async {
    final desk = ref.read(whatsappDeskProvider);
    setState(() => _busy.add(d.id));
    String? note;
    try {
      await desk.send(
        WaChat.saved(id: d.chatId, name: d.chatName),
        d.text,
        via: 'draft',
      );
      await desk.outbox.removeDraft(d.id);
      if (mounted) note = context.l10n.wapSent(d.chatName);
    } on OpenWaException catch (e) {
      if (mounted) note = context.l10n.waActionFailed(e.message);
    }
    if (!mounted) return;
    setState(() {
      _busy.remove(d.id);
      _note = note;
    });
    _changed();
  }

  Future<void> _editDraft(WhatsappDraft d) async {
    final controller = TextEditingController(text: d.text);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.wapEditTitle(d.chatName)),
        content: SizedBox(
          width: 420,
          child: TextField(
            key: const ValueKey('wap.edit.field'),
            controller: controller,
            maxLines: 6,
            minLines: 3,
            autofocus: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.l10n.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('wap.edit.save'),
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text(context.l10n.wapSave),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.trim().isEmpty) return;
    await ref.read(whatsappDeskProvider).outbox.saveDraft(d.withText(text));
    _changed();
  }

  Future<void> _dropDraft(WhatsappDraft d) async {
    await ref.read(whatsappDeskProvider).outbox.removeDraft(d.id);
    _changed();
  }

  Future<void> _cancelScheduled(ScheduledSend s) async {
    await ref.read(whatsappDeskProvider).outbox.removeScheduled(s.id);
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(whatsappOutboxVersionProvider);
    final t = context.l10n;
    final outbox = ref.read(whatsappDeskProvider).outbox;
    final drafts = outbox.drafts();
    final scheduled = outbox.scheduled();
    final log = outbox.log().take(30).toList();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: WhatsappPageBar(
        title: t.wapTitle,
        actions: [
          IconButton(
            key: const ValueKey('wap.refresh'),
            tooltip: t.cnRecheck,
            icon: const Icon(AppIcons.refresh, size: 18),
            onPressed: () {
              _readChats();
              _changed();
            },
          ),
        ],
      ),
      body: Container(
        decoration: AppTheme.backgroundGradient(isDark),
        child: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Text(
                t.wapIntro,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.65),
                  fontSize: 12.5,
                  height: 1.45,
                ),
              ),
              if (_note case final n?) ...[
                const SizedBox(height: 10),
                Text(
                  n,
                  key: const ValueKey('wap.note'),
                  style: const TextStyle(color: HudTheme.ok, fontSize: 12.5),
                ),
              ],
              const SizedBox(height: 14),
              Material(
                color: Colors.white.withValues(alpha: 0.05),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                ),
                child: SwitchListTile(
                  key: const ValueKey('wap.onOrder'),
                  value: ref.read(whatsappDeskProvider).store.sendsOnOrder,
                  onChanged: (on) async {
                    await ref
                        .read(whatsappDeskProvider)
                        .store
                        .setSendsOnOrder(on);
                    _changed();
                  },
                  title: Text(
                    t.wapOnOrder,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                  ),
                  subtitle: Text(
                    t.wapOnOrderNote,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
              _heading(t.wapDrafts),
              if (drafts.isEmpty) _empty(t.wapNoDrafts),
              for (final d in drafts)
                _Box(
                  key: ValueKey('wap.draft.${d.id}'),
                  title: d.chatName,
                  subtitle: d.replyTo == null ? null : '«${d.replyTo}»',
                  body: d.text,
                  actions: [
                    FilledButton(
                      key: ValueKey('wap.draft.send.${d.id}'),
                      onPressed: _busy.contains(d.id)
                          ? null
                          : () => _sendDraft(d),
                      child: Text(t.wapSend),
                    ),
                    OutlinedButton(
                      key: ValueKey('wap.draft.edit.${d.id}'),
                      onPressed: () => _editDraft(d),
                      child: Text(t.wapEdit),
                    ),
                    TextButton(
                      key: ValueKey('wap.draft.drop.${d.id}'),
                      onPressed: () => _dropDraft(d),
                      child: Text(t.wapDrop),
                    ),
                  ],
                ),
              _heading(t.wapScheduled),
              if (scheduled.isEmpty) _empty(t.wapNoScheduled),
              for (final s in scheduled)
                _Box(
                  key: ValueKey('wap.scheduled.${s.id}'),
                  title: '${s.chatName} · ${_when(s.at)}',
                  body: s.text,
                  actions: [
                    TextButton(
                      key: ValueKey('wap.scheduled.cancel.${s.id}'),
                      onPressed: () => _cancelScheduled(s),
                      child: Text(t.commonCancel),
                    ),
                  ],
                ),
              _heading(t.wapWaiting),
              if (_readError case final e?)
                _empty(e)
              else if (_waiting == null)
                _empty(t.cnChecking)
              else if (_waiting!.isEmpty)
                _empty(t.wapNoneWaiting)
              else
                for (final c in _waiting!)
                  _Box(
                    key: ValueKey('wap.waiting.${c.id}'),
                    title: '${c.name} · ${t.wapUnread(c.unread)}',
                    body: c.lastMessage ?? '',
                  ),
              _heading(t.wapLog),
              if (log.isEmpty) _empty(t.wapNoLog),
              for (final r in log)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        r.ok ? AppIcons.check : AppIcons.warning,
                        size: 13,
                        color: r.ok ? HudTheme.ok : HudTheme.danger,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${_when(r.at)} · ${r.chatName} · '
                          '${r.ok ? r.text : t.waActionFailed(r.error!)}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 10),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 10,
        letterSpacing: 2.4,
        fontWeight: FontWeight.w700,
        color: Colors.white.withValues(alpha: 0.6),
      ),
    ),
  );

  Widget _empty(String text) => Text(
    text,
    style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 12),
  );

  static String _when(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
  }
}

class _Box extends StatelessWidget {
  const _Box({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final String body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (subtitle case final s?) ...[
          const SizedBox(height: 2),
          Text(
            s,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 11.5,
            ),
          ),
        ],
        if (body.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            body,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ],
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, children: actions),
        ],
      ],
    ),
  );
}
