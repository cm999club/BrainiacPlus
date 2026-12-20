import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Where the Claude Desktop bridge token lives (written by the app, 0600).
/// The bridges 1.1.0 and 1.2.0 read `desktop.token` instead
/// ([gatewayDesktopTokenPath]); this file they never find.
String gatewayClaudeDesktopTokenPath(String home) =>
    '$home/.brainiac/gateway/claude-desktop.token';

/// The OLD Claude Desktop token file, read by the 1.1.0 and 1.2.0 bridges.
/// The app no longer writes it and deletes it at startup, so those bridges
/// find no token and use their stdio fallback.
String gatewayDesktopTokenPath(String home) =>
    '$home/.brainiac/gateway/desktop.token';

/// Where the Claude Code bridge token lives (written by the app, 0600).
String gatewayClaudeCodeTokenPath(String home) =>
    '$home/.brainiac/gateway/claude-code.token';

final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

/// Che tipo di programma è un client del gateway.
enum GatewayClientKind { claudeCode, claudeDesktop, other }

/// Cosa può chiedere un client oltre alle letture. Tutto spento per difetto.
class GatewayPermissions {
  /// «Può chiedere pubblicazioni social» (restano soggette ad approvazione).
  final bool socialPublish;

  /// «Può far lavorare l'agente» (`chat_send`).
  final bool runAgent;

  const GatewayPermissions({this.socialPublish = false, this.runAgent = false});

  GatewayPermissions copyWith({bool? socialPublish, bool? runAgent}) =>
      GatewayPermissions(
        socialPublish: socialPublish ?? this.socialPublish,
        runAgent: runAgent ?? this.runAgent,
      );

  Map<String, dynamic> toJson() => {
    'socialPublish': socialPublish,
    'runAgent': runAgent,
  };

  factory GatewayPermissions.fromJson(Object? json) {
    if (json is! Map) return const GatewayPermissions();
    return GatewayPermissions(
      socialPublish: json['socialPublish'] == true,
      runAgent: json['runAgent'] == true,
    );
  }
}

/// Un client registrato. Il token non si salva mai: solo la sua impronta
/// SHA-256 ([tokenSha256]), che è anche ciò che riceve il gateway.
class GatewayClient {
  final String id;
  final String name;
  final GatewayClientKind kind;
  final String tokenSha256;
  final DateTime createdAt;
  final DateTime? lastSeenAt;
  final GatewayPermissions permissions;

  const GatewayClient({
    required this.id,
    required this.name,
    required this.kind,
    required this.tokenSha256,
    required this.createdAt,
    this.lastSeenAt,
    this.permissions = const GatewayPermissions(),
  });

  GatewayClient copyWith({
    String? name,
    DateTime? lastSeenAt,
    GatewayPermissions? permissions,
  }) => GatewayClient(
    id: id,
    name: name ?? this.name,
    kind: kind,
    tokenSha256: tokenSha256,
    createdAt: createdAt,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    permissions: permissions ?? this.permissions,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'tokenSha256': tokenSha256,
    'createdAt': createdAt.toIso8601String(),
    if (lastSeenAt != null) 'lastSeenAt': lastSeenAt!.toIso8601String(),
    'permissions': permissions.toJson(),
  };

  /// Null per una voce senza id o con un'impronta che non è di 64 cifre
  /// esadecimali minuscole (la regola di Go: una sola voce storta farebbe
  /// rifiutare l'intero `clients.set` e una revoca non arriverebbe): un client che nessun
  /// token può raggiungere sarebbe solo una riga bugiarda. Un tipo
  /// sconosciuto diventa [GatewayClientKind.other].
  static GatewayClient? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final id = json['id']?.toString() ?? '';
    final hash = json['tokenSha256']?.toString() ?? '';
    if (id.isEmpty || !_sha256Hex.hasMatch(hash)) return null;
    return GatewayClient(
      id: id,
      name: json['name']?.toString() ?? '',
      kind: GatewayClientKind.values.firstWhere(
        (k) => k.name == json['kind'],
        orElse: () => GatewayClientKind.other,
      ),
      tokenSha256: hash,
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      lastSeenAt: DateTime.tryParse(json['lastSeenAt']?.toString() ?? ''),
      permissions: GatewayPermissions.fromJson(json['permissions']),
    );
  }

  /// Come lo vuole `clients.set` (senza date: il gateway non le usa).
  Map<String, dynamic> toGatewayJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'tokenSha256': tokenSha256,
    'permissions': permissions.toJson(),
  };
}

/// Un client Claude Code della parte A: HTTP con il token nel comando, senza
/// controllo di chi ascolta. Dal ponte con file di token, il solo Claude Code
/// valido è quello la cui impronta è quella di `claude-code.token`
/// ([currentTokenSha256]; null = file assente o illeggibile). Un client
/// Claude Desktop non è mai vecchio in questo senso.
bool isLegacyClaudeCodeClient(GatewayClient c, String? currentTokenSha256) {
  if (c.kind == GatewayClientKind.claudeDesktop) return false;
  final isCode =
      c.kind == GatewayClientKind.claudeCode ||
      (c.kind == GatewayClientKind.other && c.name == 'Claude Code');
  return isCode && c.tokenSha256 != currentTokenSha256;
}

/// Un client Claude Desktop della parte A (o con un token di prima): il solo
/// valido è quello la cui impronta è quella di `claude-desktop.token`
/// ([currentTokenSha256]; null = file assente o illeggibile).
bool isLegacyClaudeDesktopClient(GatewayClient c, String? currentTokenSha256) {
  final isDesktop =
      c.kind == GatewayClientKind.claudeDesktop ||
      (c.kind == GatewayClientKind.other && c.name == 'Claude Desktop');
  return isDesktop && c.tokenSha256 != currentTokenSha256;
}

/// Un token nuovo: `bpgw_` più 32 byte casuali in base64url senza `=`
/// (43 caratteri dopo il prefisso). [random] solo per i test.
String newGatewayToken({Random? random}) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
  return 'bpgw_${base64Url.encode(bytes).replaceAll('=', '')}';
}

/// L'impronta di un token: SHA-256 in esadecimale minuscolo.
String gatewayTokenSha256(String token) =>
    sha256.convert(utf8.encode(token)).toString();
