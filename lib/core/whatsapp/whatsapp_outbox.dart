import 'dart:convert';
import 'dart:io';

import '../gateway/gateway_token_file.dart';

/// One message the person asked to send at a given time, already confirmed
/// (spec 2026-12-10-whatsapp-personale-design, «Invio mirato»). The text
/// goes out as it is: nobody rewrites it.
class ScheduledSend {
  const ScheduledSend({
    required this.id,
    required this.chatId,
    required this.chatName,
    required this.text,
    required this.at,
    required this.confirmedAt,
  });

  final String id;
  final String chatId;
  final String chatName;
  final String text;
  final DateTime at;
  final DateTime confirmedAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'chatId': chatId,
    'chatName': chatName,
    'text': text,
    'at': at.toUtc().toIso8601String(),
    'confirmedAt': confirmedAt.toUtc().toIso8601String(),
  };

  static ScheduledSend? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = DateTime.tryParse('${j['at']}');
    final confirmed = DateTime.tryParse('${j['confirmedAt']}');
    if (j['id'] is! String ||
        j['chatId'] is! String ||
        j['text'] is! String ||
        at == null ||
        confirmed == null) {
      return null;
    }
    return ScheduledSend(
      id: j['id'] as String,
      chatId: j['chatId'] as String,
      chatName: j['chatName'] is String ? j['chatName'] as String : '',
      text: j['text'] as String,
      at: at.toLocal(),
      confirmedAt: confirmed.toLocal(),
    );
  }
}

/// A reply the person asked the model to propose; it waits on the WhatsApp
/// page until the person sends it, changes it or throws it away.
class WhatsappDraft {
  const WhatsappDraft({
    required this.id,
    required this.chatId,
    required this.chatName,
    required this.text,
    required this.createdAt,
    this.replyTo,
  });

  final String id;
  final String chatId;
  final String chatName;
  final String text;
  final DateTime createdAt;

  /// The message it answers, as the person read it.
  final String? replyTo;

  WhatsappDraft withText(String t) => WhatsappDraft(
    id: id,
    chatId: chatId,
    chatName: chatName,
    text: t,
    createdAt: createdAt,
    replyTo: replyTo,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'chatId': chatId,
    'chatName': chatName,
    'text': text,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'replyTo': ?replyTo,
  };

  static WhatsappDraft? fromJson(Object? j) {
    if (j is! Map) return null;
    final created = DateTime.tryParse('${j['createdAt']}');
    if (j['id'] is! String ||
        j['chatId'] is! String ||
        j['text'] is! String ||
        created == null) {
      return null;
    }
    return WhatsappDraft(
      id: j['id'] as String,
      chatId: j['chatId'] as String,
      chatName: j['chatName'] is String ? j['chatName'] as String : '',
      text: j['text'] as String,
      createdAt: created.toLocal(),
      replyTo: j['replyTo'] is String ? j['replyTo'] as String : null,
    );
  }
}

/// One line of the send log: what went out, when, to whom, and how it was
/// asked (`chat`: a yes on the card; `order`: the person's own words;
/// `scheduled`, `draft`, `phone`).
class SentRecord {
  const SentRecord({
    required this.at,
    required this.chatId,
    required this.chatName,
    required this.text,
    required this.via,
    this.error,
  });

  final DateTime at;
  final String chatId;
  final String chatName;
  final String text;
  final String via;

  /// Why it did not go out; null when it did.
  final String? error;

  bool get ok => error == null;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'chatId': chatId,
    'chatName': chatName,
    'text': text,
    'via': via,
    'error': ?error,
  };

  static SentRecord? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = DateTime.tryParse('${j['at']}');
    if (at == null || j['chatId'] is! String || j['text'] is! String) {
      return null;
    }
    return SentRecord(
      at: at.toLocal(),
      chatId: j['chatId'] as String,
      chatName: j['chatName'] is String ? j['chatName'] as String : '',
      text: j['text'] as String,
      via: j['via'] is String ? j['via'] as String : 'chat',
      error: j['error'] is String ? j['error'] as String : null,
    );
  }
}

/// The app's WhatsApp lists in `~/.brainiac/whatsapp`: scheduled sends,
/// drafts and the send log. Written whole each time (temporary file and
/// rename, 0600, never through a link: [writeGatewayTokenFile]); read only
/// from a plain file. Pure `dart:io`.
class WhatsappOutbox {
  WhatsappOutbox(String home) : dir = Directory('$home/.brainiac/whatsapp');

  final Directory dir;

  static const scheduledFile = 'scheduled.json';
  static const draftsFile = 'drafts.json';
  static const logFile = 'sent.json';

  /// The log keeps the last [logKeep] lines; drafts older than
  /// [draftDays] days go.
  static const logKeep = 500;
  static const draftDays = 30;

  List<ScheduledSend> scheduled() =>
      [for (final j in _read(scheduledFile)) ?ScheduledSend.fromJson(j)]
        ..sort((a, b) => a.at.compareTo(b.at));

  Future<void> saveScheduled(List<ScheduledSend> list) =>
      _write(scheduledFile, [for (final s in list) s.toJson()]);

  Future<void> addScheduled(ScheduledSend s) =>
      saveScheduled([...scheduled().where((e) => e.id != s.id), s]);

  Future<void> removeScheduled(String id) =>
      saveScheduled(scheduled().where((e) => e.id != id).toList());

  List<WhatsappDraft> drafts({DateTime? now}) {
    final limit = (now ?? DateTime.now()).subtract(
      const Duration(days: draftDays),
    );
    return [
      for (final j in _read(draftsFile))
        if (WhatsappDraft.fromJson(j) case final d?
            when d.createdAt.isAfter(limit))
          d,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<void> saveDraft(WhatsappDraft d) => _write(draftsFile, [
    for (final e in drafts().where((e) => e.id != d.id)) e.toJson(),
    d.toJson(),
  ]);

  Future<void> removeDraft(String id) => _write(draftsFile, [
    for (final e in drafts().where((e) => e.id != id)) e.toJson(),
  ]);

  List<SentRecord> log() =>
      [for (final j in _read(logFile)) ?SentRecord.fromJson(j)]
        ..sort((a, b) => b.at.compareTo(a.at));

  Future<void> record(SentRecord r) {
    final all = [r, ...log()];
    return _write(logFile, [for (final e in all.take(logKeep)) e.toJson()]);
  }

  List<Object?> _read(String name) {
    final path = '${dir.path}/$name';
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return const [];
      }
      final j = jsonDecode(File(path).readAsStringSync());
      return j is List ? j : const [];
    } on Object {
      return const [];
    }
  }

  Future<void> _write(String name, List<Object?> items) =>
      writeGatewayTokenFile(name, jsonEncode(items), root: dir);
}
