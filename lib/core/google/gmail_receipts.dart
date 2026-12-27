/// The receipts Google Play sends by mail, read from Gmail with the access
/// the person has already given to the suite. No model and no MCP server in
/// between: from Gmail to this computer, and nowhere else.
library;

import 'dart:async';
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

import 'google_health.dart';

/// Who sends them: the only sender that is ever read.
const kPlayReceiptSender = 'googleplay-noreply@google.com';

/// One mail of Google Play.
class PlayMail {
  const PlayMail({
    required this.received,
    required this.subject,
    required this.texts,
  });

  final DateTime received;
  final String subject;

  /// The same message in the forms it was sent in, the plain one first.
  final List<String> texts;
}

enum GmailProblem {
  /// The permission has expired: sign in again.
  expired,
  clientRejected,

  /// The Gmail API is off in the person's Google Cloud project.
  apiOff,

  /// At the last sign-in reading the mail was not allowed.
  noPermission,
  offline,
}

class GmailException implements Exception {
  const GmailException(this.problem);
  final GmailProblem problem;
}

class GmailReceipts {
  GmailReceipts({
    required this.home,
    http.Client? client,
    this.limit = const Duration(seconds: 20),
    this.pause = const Duration(seconds: 2),
  }) : _http = client ?? http.Client();

  final String home;
  final Duration limit;

  /// Before asking again when Google says «too many requests».
  final Duration pause;
  final http.Client _http;

  /// Over a year, so that a yearly subscription has its last receipt.
  static const _days = 400;
  static const _most = 400;
  static const _together = 5;
  static const _maxBody = 512 * 1024;

  void close() => _http.close();

  /// The mails of the last [_days] days, the newest first. [onProgress] says
  /// how many of them have been read. Throws [GmailException].
  Future<List<PlayMail>> read({
    void Function(int done, int total)? onProgress,
  }) async {
    final entry = await refreshGoogleAccess(_http, home, limit: limit);
    final token = entry.token;
    if (token == null) {
      throw GmailException(switch (entry.access) {
        GoogleAccess.expired => GmailProblem.expired,
        GoogleAccess.clientRejected => GmailProblem.clientRejected,
        _ => GmailProblem.offline,
      });
    }
    final ids = <String>[];
    String? page;
    do {
      final json = await _get(token, '', {
        'q': 'from:$kPlayReceiptSender newer_than:${_days}d',
        'maxResults': '100',
        'fields': 'messages/id,nextPageToken',
        'pageToken': ?page,
      });
      if (json['messages'] case final List<Object?> found) {
        for (final m in found) {
          // It becomes part of an address.
          if (m case {
            'id': final String id,
          } when RegExp(r'^[0-9A-Za-z_-]{1,64}$').hasMatch(id)) {
            ids.add(id);
          }
        }
      }
      page = json['nextPageToken'] is String
          ? json['nextPageToken']! as String
          : null;
    } while (page != null && ids.length < _most);
    if (ids.length > _most) ids.length = _most;

    final mails = <PlayMail>[];
    onProgress?.call(0, ids.length);
    for (var i = 0; i < ids.length; i += _together) {
      final some = await Future.wait([
        for (final id in ids.skip(i).take(_together))
          _get(token, '/$id', const {
            'format': 'full',
            'fields': 'internalDate,payload',
          }),
      ]);
      mails.addAll(some.map(playMail).nonNulls);
      onProgress?.call(i + some.length, ids.length);
    }
    return mails..sort((a, b) => b.received.compareTo(a.received));
  }

  Future<Map<String, Object?>> _get(
    String token,
    String path,
    Map<String, String> query,
  ) async {
    for (var again = 0; ; again++) {
      final answer = await sendToGoogle(
        () => _http.get(
          Uri.https(
            'gmail.googleapis.com',
            '/gmail/v1/users/me/messages$path',
            query,
          ),
          headers: {'authorization': 'Bearer $token'},
        ),
        limit,
      );
      if (answer == null) throw const GmailException(GmailProblem.offline);
      if (answer.statusCode == 200) {
        try {
          final json = jsonDecode(utf8.decode(answer.bodyBytes));
          if (json is Map<String, Object?>) return json;
        } on FormatException {
          // Not an answer of Gmail.
        }
        throw const GmailException(GmailProblem.offline);
      }
      // Deleted between the list and now: one mail less.
      if (answer.statusCode == 404 && path.isNotEmpty) return const {};
      if (answer.statusCode == 401) {
        throw const GmailException(GmailProblem.expired);
      }
      switch (googleAnswerHealth(answer)) {
        case GoogleServiceHealth.apiOff:
          throw const GmailException(GmailProblem.apiOff);
        case GoogleServiceHealth.noPermission:
          throw const GmailException(GmailProblem.noPermission);
        case _:
          if (again == 3) throw const GmailException(GmailProblem.offline);
          await Future<void>.delayed(pause * (again + 1));
      }
    }
  }

  /// A message as the API gives it; null when Google Play did not send it.
  static PlayMail? playMail(Map<String, Object?> json) {
    final payload = json['payload'];
    final at = int.tryParse('${json['internalDate']}');
    if (payload is! Map || at == null) return null;
    String header(String name) {
      final all = payload['headers'];
      for (final h in all is List ? all : const <Object?>[]) {
        if (h case {
          'name': final String n,
          'value': final String v,
        } when n.toLowerCase() == name) {
          return v;
        }
      }
      return '';
    }

    // The search also finds the address inside a sender's name.
    final from = header('from').trim().toLowerCase();
    if (from != kPlayReceiptSender && !from.endsWith('<$kPlayReceiptSender>')) {
      return null;
    }
    final plain = <String>[], rich = <String>[];
    var budget = _maxBody;
    void part(Object? p, int depth) {
      if (p is! Map || depth > 6) return;
      final data = switch (p['body']) {
        {'data': final String d} => d,
        _ => null,
      };
      final type = '${p['mimeType']}'.toLowerCase();
      if (data != null && data.length <= budget && type.startsWith('text/')) {
        budget -= data.length;
        try {
          final text = utf8.decode(
            base64Url.decode(base64Url.normalize(data)),
            allowMalformed: true,
          );
          if (type == 'text/plain') plain.add(text);
          if (type == 'text/html') rich.add(htmlLines(text));
        } on FormatException {
          // A part that does not open is not there.
        }
      }
      for (final inner in p['parts'] is List ? p['parts'] as List : const []) {
        part(inner, depth + 1);
      }
    }

    part(payload, 0);
    return PlayMail(
      received: DateTime.fromMillisecondsSinceEpoch(at),
      subject: header('subject'),
      texts: [
        if (plain.isNotEmpty) plain.join('\n'),
        if (rich.isNotEmpty) rich.join('\n'),
      ],
    );
  }
}

const _blocks = {
  'address', 'article', 'br', 'div', 'h1', 'h2', 'h3', 'h4', 'hr', 'li', //
  'p', 'section', 'table', 'td', 'th', 'tr', 'ul',
};

/// The words of a page, a line for each block or cell.
String htmlLines(String html) {
  final out = StringBuffer();
  void walk(dom.Node node, int depth) {
    if (node is dom.Text) {
      out.write(node.text.replaceAll(RegExp(r'\s+'), ' '));
    } else if (node is dom.Element || node is dom.DocumentFragment) {
      final name = node is dom.Element ? node.localName : null;
      if (name == 'style' || name == 'script' || name == 'title') return;
      if (depth > 200) return;
      final block = _blocks.contains(name);
      if (block) out.write('\n');
      for (final child in node.nodes) {
        walk(child, depth + 1);
      }
      if (block) out.write('\n');
    }
  }

  walk(html_parser.parseFragment(html), 0);
  return out.toString();
}
