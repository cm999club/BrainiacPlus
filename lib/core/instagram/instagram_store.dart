import 'dart:convert';
import 'dart:io';

import '../gateway/gateway_token_file.dart';
import 'instagram_api.dart' show instagramLink;
import 'instagram_key.dart';
import 'instagram_post.dart';

/// One line of the log: what went out, when and where to see it.
class InstagramRecord {
  const InstagramRecord({
    required this.at,
    required this.username,
    required this.kind,
    required this.fileName,
    this.caption = '',
    this.link,
    this.madeWithAi = false,
    this.fromChat = false,
    this.sha256 = '',
  });

  final DateTime at;
  final String username;
  final InstagramPostKind kind;
  final String fileName;
  final String caption;
  final Uri? link;
  final bool madeWithAi;

  /// Asked in the chat, rather than on the page.
  final bool fromChat;

  /// The video's fingerprint: the same one twice on a profile is worth a
  /// word before the yes. Empty when it is not known.
  final String sha256;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(),
    'username': username,
    'kind': kind.name,
    'file': fileName,
    'caption': caption,
    'link': ?link?.toString(),
    'ai': madeWithAi,
    'chat': fromChat,
    'sha256': sha256,
  };

  static InstagramRecord? fromJson(Object? json) {
    if (json case {
      'at': final String at,
      'username': final String username,
      'kind': final String kind,
      'file': final String file,
    }) {
      final when = DateTime.tryParse(at);
      final what = InstagramPostKind.values.asNameMap()[kind];
      if (when == null || what == null) return null;
      return InstagramRecord(
        at: when.toLocal(),
        username: username,
        kind: what,
        fileName: file,
        caption: switch (json['caption']) {
          final String caption => caption,
          _ => '',
        },
        link: switch (json['link']) {
          final String link => instagramLink(link),
          _ => null,
        },
        madeWithAi: json['ai'] == true,
        fromChat: json['chat'] == true,
        sha256: switch (json['sha256']) {
          final String sha256 => sha256,
          _ => '',
        },
      );
    }
    return null;
  }
}

/// The last time the video of [post] went out on the same profile, from the
/// app's own [log].
InstagramRecord? sentBefore(List<InstagramRecord> log, InstagramPost post) =>
    log
        .where(
          (r) =>
              r.username == post.account.username &&
              r.sha256 == post.video.sha256,
        )
        .firstOrNull;

/// The app's Instagram folder, `~/.brainiac/social`: a secret folder like
/// `gateway` and `whatsapp` (an empty one inside `run`, refused to the file
/// tools, its key hidden from every model).
///
/// - `instagram.key`: Meta's key, one for all the profiles it was given.
/// - `instagram_accounts.json`: those profiles, so a page opens without
///   asking Meta.
/// - `instagram_log.json`: what went out. Never the key.
class InstagramStore {
  InstagramStore(String home)
    : dir = Directory('$home/.brainiac/social'),
      _elsewhere = '$home/.config/instagram-mcp/ig_token';

  final Directory dir;

  /// Where the `instagram-mcp` server for Claude keeps its own key.
  final String _elsewhere;

  static const keyFile = 'instagram.key';
  static const accountsFile = 'instagram_accounts.json';
  static const logFile = 'instagram_log.json';

  /// How many lines the log keeps.
  static const logKeep = 500;

  String? readKey() => _usable('${dir.path}/$keyFile');

  /// The key already on this computer for another program: the person can
  /// take it with a click instead of making a new one.
  String? readKeyElsewhere() => _usable(_elsewhere);

  String? _usable(String path) {
    final key = readInstagramKey(readGatewayTokenFile(path)).key;
    return key.isEmpty ? null : key;
  }

  /// Keeps a key that Meta has just accepted, with its profiles. Throws a
  /// [FileSystemException] whose message is for the person.
  Future<void> connect(String key, List<InstagramAccount> accounts) async {
    await _write(
      accountsFile,
      jsonEncode([for (final a in accounts) a.toJson()]),
    );
    await _write(keyFile, '$key\n');
  }

  /// Forgets the key and its profiles. The log stays: it is the person's.
  void disconnect() {
    for (final name in const [keyFile, accountsFile]) {
      final path = '${dir.path}/$name';
      // A link is removed as a link, whatever it points to.
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.link) Link(path).deleteSync();
      if (type == FileSystemEntityType.file) File(path).deleteSync();
    }
  }

  List<InstagramAccount> accounts() => [
    for (final one in _read(accountsFile)) ?InstagramAccount.fromJson(one),
  ];

  /// Newest first.
  List<InstagramRecord> log() => [
    for (final one in _read(logFile)) ?InstagramRecord.fromJson(one),
  ];

  Future<void> record(InstagramRecord record) => _write(
    logFile,
    jsonEncode([
      for (final one in [record, ...log()].take(logKeep)) one.toJson(),
    ]),
  );

  /// The key to hide from a model, an MCP client or an exporter.
  List<String> knownSecrets() => [?readKey()];

  List<Object?> _read(String name) {
    final path = '${dir.path}/$name';
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return const [];
      }
      final json = jsonDecode(File(path).readAsStringSync());
      return json is List ? json : const [];
    } on Object {
      return const [];
    }
  }

  /// Whatever stops it is an error of the disk for who calls: a folder that
  /// is a link has its own kind, and nobody here has to know it.
  Future<void> _write(String name, String text) async {
    try {
      await writeGatewayTokenFile(name, text, root: dir);
    } on GatewayTokenFileException catch (e) {
      throw FileSystemException(e.message, dir.path);
    }
  }
}
