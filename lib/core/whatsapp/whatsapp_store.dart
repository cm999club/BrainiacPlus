import 'dart:convert';
import 'dart:io';

import '../gateway/gateway_token_file.dart';

/// The app's WhatsApp folder, `~/.brainiac/whatsapp` (spec
/// 2026-12-10-whatsapp-personale-design, «Le chiavi»): a secret folder like
/// `gateway` and `github` (tmpfs inside `run`, refused to the file tools,
/// its keys hidden from every model). Pure `dart:io`.
///
/// - `admin.key`: OpenWA's first admin key, the one the container read at
///   its first start from `openwa.env`. Only the WhatsApp card uses it.
/// - `viewer.key`: reading, for the read-only MCP and the reader of news.
/// - `operator.key`: sending, only after the person's click.
/// - `session.json`: the id of the personal session (not a secret).
///
/// Keys are written with [writeGatewayTokenFile] (0700 folder, 0600 file,
/// never through a link) and read with [readGatewayTokenFile].
class WhatsappStore {
  WhatsappStore(String home) : dir = Directory('$home/.brainiac/whatsapp');

  final Directory dir;

  static const adminKeyFile = 'admin.key';
  static const viewerKeyFile = 'viewer.key';
  static const operatorKeyFile = 'operator.key';
  static const sessionFile = 'session.json';

  /// The three key files, in the order the card makes them.
  static const keyFiles = [adminKeyFile, viewerKeyFile, operatorKeyFile];

  String? readKey(String file) => readGatewayTokenFile('${dir.path}/$file');

  Future<void> writeKey(String file, String key) {
    if (!keyFiles.contains(file)) {
      throw ArgumentError('Non è un file di chiave di WhatsApp: $file');
    }
    return writeGatewayTokenFile(file, '$key\n', root: dir);
  }

  /// The personal session's id, or null when there is none yet (or the
  /// file is not a plain file, or not ours).
  String? readSessionId() {
    final path = '${dir.path}/$sessionFile';
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final json = jsonDecode(File(path).readAsStringSync());
      final id = json is Map ? json['sessionId'] : null;
      return id is String && id.isNotEmpty ? id : null;
    } on Object {
      return null;
    }
  }

  Future<void> writeSessionId(String id) => writeGatewayTokenFile(
    sessionFile,
    jsonEncode({'sessionId': id}),
    root: dir,
  );

  static const askAlwaysFile = 'ask-always';

  /// Whether a message the person orders in plain words, to a chat they name
  /// whole, goes out without a card (the user's choice, 2026-12-30). On
  /// unless they turned it off on the WhatsApp page. A file that cannot be
  /// read counts as off: the card is the careful side.
  bool get sendsOnOrder =>
      FileSystemEntity.typeSync(
        '${dir.path}/$askAlwaysFile',
        followLinks: false,
      ) ==
      FileSystemEntityType.notFound;

  Future<void> setSendsOnOrder(bool on) async {
    if (!on) {
      await writeGatewayTokenFile(askAlwaysFile, 'ask\n', root: dir);
      return;
    }
    final f = File('${dir.path}/$askAlwaysFile');
    if (f.existsSync()) await f.delete();
  }

  /// Every key value to hide from a model, an MCP client or an exporter.
  List<String> knownSecrets() => [
    for (final f in keyFiles)
      if (readKey(f) case final k? when k.length >= 8) k,
  ];
}
