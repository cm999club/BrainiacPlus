import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../gateway/gateway_token_file.dart';
import 'echo_crypto.dart';
import 'echo_link.dart';

/// An Echo the person linked.
class EchoDevice {
  const EchoDevice({
    required this.name,
    required this.host,
    required this.key,
    this.port = kEchoApiPort,
    this.model = '',
    this.node = '',
  });

  final String name;
  final String host;
  final int port;
  final Uint8List key;
  final String model;

  /// The name it announces itself with on the network: how it is found
  /// again when the router gives it another address.
  final String node;

  /// Stays the same whatever its name and address; says nothing of the key.
  String get id => echoSha256(
    key,
  ).take(6).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  EchoDevice copyWith({String? name, String? host, int? port}) => EchoDevice(
    name: name ?? this.name,
    host: host ?? this.host,
    port: port ?? this.port,
    key: key,
    model: model,
    node: node,
  );

  static EchoDevice? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'], host = json['host'], key = json['key'];
    final port = json['port'], model = json['model'], node = json['node'];
    if (name is! String || host is! String || key is! String) return null;
    final bytes = echoKeyFromText(key);
    if (bytes == null || !isEchoHost(host)) return null;
    return EchoDevice(
      name: name,
      host: host,
      port: port is int && port > 0 && port < 65536 ? port : kEchoApiPort,
      key: bytes,
      model: model is String ? model : '',
      node: node is String ? node : '',
    );
  }

  Map<String, Object?> toJson() => {
    'name': name,
    'host': host,
    'port': port,
    'model': model,
    'node': node,
    'key': base64.encode(key),
  };
}

/// The linked Echos in `~/.brainiac/echo/devices.json`: a secret folder like
/// `whatsapp` (0700 and 0600, empty inside `run`, refused to the file
/// tools), because whoever has a key listens in that room.
class EchoStore {
  EchoStore(String home) : dir = Directory('$home/.brainiac/echo');

  final Directory dir;

  static const file = 'devices.json';

  List<EchoDevice> read() {
    final path = '${dir.path}/$file';
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.file) {
        return const [];
      }
      final json = jsonDecode(File(path).readAsStringSync());
      return [
        if (json is List)
          for (final d in json) ?EchoDevice.fromJson(d),
      ];
    } on Object {
      return const [];
    }
  }

  Future<void> write(List<EchoDevice> devices) => writeGatewayTokenFile(
    file,
    jsonEncode([for (final d in devices) d.toJson()]),
    root: dir,
  );

  /// Every key, to hide from a model, an MCP client or an exporter.
  List<String> knownSecrets() => [for (final d in read()) base64.encode(d.key)];
}
