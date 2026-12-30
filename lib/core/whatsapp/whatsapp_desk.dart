import 'dart:math';

import 'openwa_client.dart';
import 'whatsapp_outbox.dart';
import 'whatsapp_store.dart';

/// The person's WhatsApp as the app uses it once linked (spec
/// 2026-12-10-whatsapp-personale-design, F1–F3): reading with the reading
/// key, sending with the sending key, and the outbox (scheduled sends,
/// drafts, log). Pure Dart. Nothing here asks the person: whoever calls
/// [send] has already had their click.
class WhatsappDesk {
  WhatsappDesk({
    required this.store,
    required this.outbox,
    required this.clientFor,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final WhatsappStore store;
  final WhatsappOutbox outbox;
  final OpenWaClient Function(String apiKey) clientFor;
  final DateTime Function() _now;

  static final _random = Random.secure();

  /// Whether the app has what reading needs: a session and the reading key.
  bool get canRead =>
      store.readSessionId() != null &&
      store.readKey(WhatsappStore.viewerKeyFile) != null;

  bool get canSend =>
      store.readSessionId() != null &&
      store.readKey(WhatsappStore.operatorKeyFile) != null;

  static const notLinked =
      'WhatsApp non è collegato: la persona lo collega da Connessioni → '
      'WhatsApp.';

  Future<T> _reading<T>(
    Future<T> Function(OpenWaClient c, String session) f,
  ) async {
    final session = store.readSessionId();
    final key = store.readKey(WhatsappStore.viewerKeyFile);
    if (session == null || key == null) {
      throw const OpenWaException(notLinked);
    }
    final c = clientFor(key);
    try {
      return await f(c, session);
    } finally {
      c.close();
    }
  }

  Future<List<WaChat>> chats({int limit = 50}) =>
      _reading((c, s) => c.chats(s, limit: limit));

  Future<List<WaMessage>> messages(String chatId, {int limit = 20}) =>
      _reading((c, s) => c.messages(s, chatId: chatId, limit: limit));

  /// The chats [who] names: an exact chat id, a phone number (digits are
  /// compared, so `+39 333…` and `39333…` match), or a name containing
  /// [who], case aside. An exact name wins over partial ones.
  Future<List<WaChat>> find(String who, {int limit = 200}) async {
    final all = await chats(limit: limit);
    return matchChats(all, who);
  }

  static List<WaChat> matchChats(List<WaChat> all, String who) {
    final q = who.trim();
    if (q.isEmpty) return const [];
    final byId = all.where((c) => c.id == q).toList();
    if (byId.isNotEmpty) return byId;
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length >= 6 &&
        digits.length == q.replaceAll(RegExp(r'[\s+\-().]'), '').length) {
      final byPhone = all
          .where(
            (c) =>
                (c.phone ?? '')
                    .replaceAll(RegExp(r'[^0-9]'), '')
                    .endsWith(digits) ||
                c.id.startsWith(digits),
          )
          .toList();
      if (byPhone.isNotEmpty) return byPhone;
    }
    final lower = q.toLowerCase();
    final exact = all.where((c) => c.name.toLowerCase() == lower).toList();
    if (exact.isNotEmpty) return exact;
    return all.where((c) => c.name.toLowerCase().contains(lower)).toList();
  }

  /// Sends [text] to [chat] with the sending key and writes the log line.
  /// Only to a chat already in the list, a person or a group the person is
  /// in: never a channel, never a number nobody wrote to before. Throws [OpenWaException] when it does
  /// not go out; the log keeps the failure too.
  Future<SentRecord> send(
    WaChat chat,
    String text, {
    required String via,
  }) async {
    final why = refusalToSend(chat, text);
    if (why != null) throw OpenWaException(why);
    final session = store.readSessionId();
    final key = store.readKey(WhatsappStore.operatorKeyFile);
    if (session == null || key == null) {
      throw const OpenWaException(notLinked);
    }
    final c = clientFor(key);
    try {
      await c.sendText(
        session,
        chatId: chat.id,
        text: text,
        idempotencyKey: _id(),
      );
      final r = SentRecord(
        at: _now(),
        chatId: chat.id,
        chatName: chat.name,
        text: text,
        via: via,
      );
      await outbox.record(r);
      return r;
    } on OpenWaException catch (e) {
      await outbox.record(
        SentRecord(
          at: _now(),
          chatId: chat.id,
          chatName: chat.name,
          text: text,
          via: via,
          error: e.message,
        ),
      );
      rethrow;
    } finally {
      c.close();
    }
  }

  /// Whether something already went to [chat], or waits to, since [since]:
  /// a second message there is never sent on its own.
  bool writtenSince(WaChat chat, DateTime since) =>
      outbox.log().any(
        (r) => r.ok && r.chatId == chat.id && !r.at.isBefore(since),
      ) ||
      outbox.scheduled().any(
        (s) => s.chatId == chat.id && !s.confirmedAt.isBefore(since),
      );

  /// The longest text the app sends in one message.
  static const maxText = 4000;

  /// Why [text] may not go to [chat]; null when it may.
  static String? refusalToSend(WaChat chat, String text) {
    if (!chat.canReceive) {
      return 'Si scrive solo a una persona o a un gruppo, mai a un canale o '
          'a uno stato.';
    }
    final t = text.trim();
    if (t.isEmpty) return 'Il messaggio è vuoto.';
    if (t.length > maxText) {
      return 'Il messaggio è troppo lungo (massimo $maxText caratteri).';
    }
    return null;
  }

  /// Puts a confirmed send aside for [at].
  Future<ScheduledSend> schedule(WaChat chat, String text, DateTime at) async {
    final why = refusalToSend(chat, text);
    if (why != null) throw OpenWaException(why);
    if (!at.isAfter(_now())) {
      throw const OpenWaException('L\'ora dell\'invio è già passata.');
    }
    final s = ScheduledSend(
      id: _id(),
      chatId: chat.id,
      chatName: chat.name,
      text: text.trim(),
      at: at,
      confirmedAt: _now(),
    );
    await outbox.addScheduled(s);
    return s;
  }

  /// Sends every scheduled message whose time has come, once: it leaves
  /// the list before it is sent, so a crash never sends it twice. Returns
  /// what was tried.
  Future<List<SentRecord>> sendDue() async {
    final now = _now();
    final due = outbox.scheduled().where((s) => !s.at.isAfter(now)).toList();
    final done = <SentRecord>[];
    for (final s in due) {
      await outbox.removeScheduled(s.id);
      final chat = WaChat.saved(id: s.chatId, name: s.chatName);
      try {
        done.add(await send(chat, s.text, via: 'scheduled'));
      } on OpenWaException catch (e) {
        done.add(
          SentRecord(
            at: now,
            chatId: s.chatId,
            chatName: s.chatName,
            text: s.text,
            via: 'scheduled',
            error: e.message,
          ),
        );
      }
    }
    return done;
  }

  /// Keeps a draft the person asked for.
  Future<WhatsappDraft> draft(
    WaChat chat,
    String text, {
    String? replyTo,
  }) async {
    final why = refusalToSend(chat, text);
    if (why != null) throw OpenWaException(why);
    final d = WhatsappDraft(
      id: _id(),
      chatId: chat.id,
      chatName: chat.name,
      text: text.trim(),
      createdAt: _now(),
      replyTo: replyTo,
    );
    await outbox.saveDraft(d);
    return d;
  }

  static String _id() => List.generate(
    12,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
