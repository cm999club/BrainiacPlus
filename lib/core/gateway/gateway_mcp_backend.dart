/// Il server MCP di BrainiacPlus dentro l'app (Dart puro, nessun import di
/// Flutter).
///
/// Il gateway Go non reimplementa gli strumenti: li chiede al cuore. Qui il
/// cuore monta lo stesso `BrainiacMcpServer` del wrapper stdio e lo
/// interroga con un `MCPClient` di `dart_mcp` attraverso due flussi in
/// memoria. I risultati sono le mappe JSON di `dart_mcp`, **mai
/// riformattate**: è questo che rende l'uscita del gateway identica byte per
/// byte a quella del server stdio. Design:
/// `docs/superpowers/specs/2026-11-22-go-gateway-design.md`.
library;

import 'dart:async';

import 'package:dart_mcp/client.dart';
import 'package:dart_mcp/stdio.dart';

import '../../features/ai_assistant/mcp/app_control.dart';
import '../../features/ai_assistant/mcp/brainiac_mcp_factory.dart';
import '../../features/ai_assistant/mcp/brainiac_mcp_server.dart'
    show BackendProbe, BrainiacMcpServer;

class _Live {
  _Live(
    this.server,
    this.client,
    this.connection,
    this.toServer,
    this.fromServer,
  );

  /// Cosa il server ha risposto a `initialize` (nome, versione, istruzioni).
  Map<String, Object?> serverInfo = const {};

  final BrainiacMcpServer server;
  final MCPClient client;
  final ServerConnection connection;
  final StreamController<List<int>> toServer;
  final StreamController<List<int>> fromServer;

  Future<void> close() async {
    try {
      await client.shutdown();
    } on Object {
      // Già chiuso.
    }
    await server.shutdown();
    await toServer.close();
    await fromServer.close();
  }
}

class GatewayMcpBackend {
  GatewayMcpBackend._(
    this._paths,
    this._appRunning,
    this._probe, [
    this._control,
  ]);

  final McpServerPaths _paths;

  /// L'app aperta: con lei il server porta gli strumenti che la guidano.
  final AppControl? _control;
  final bool Function()? _appRunning;
  final BackendProbe? _probe;
  Future<_Live>? _live;
  bool _closed = false;

  /// Monta il server sulle cartelle di [paths] e fa la stretta di mano.
  ///
  /// [appRunning] vale `true` per difetto: il cuore è l'app, che è viva.
  /// [probe] è iniettabile per le prove.
  static Future<GatewayMcpBackend> start(
    McpServerPaths paths, {
    bool Function()? appRunning,
    BackendProbe? probe,
    AppControl? control,
  }) async {
    final backend = GatewayMcpBackend._(paths, appRunning, probe, control);
    await backend._ensure();
    return backend;
  }

  /// Come [start], ma il server si monta alla prima richiesta: serve al
  /// cablaggio dell'app, dove il router nasce prima di sapere se un client
  /// chiederà mai qualcosa.
  factory GatewayMcpBackend.lazy(
    McpServerPaths paths, {
    bool Function()? appRunning,
    BackendProbe? probe,
    AppControl? control,
  }) => GatewayMcpBackend._(paths, appRunning, probe, control);

  Future<_Live> _ensure() {
    if (_closed) return Future.error(StateError('backend closed'));
    final live = _live ??= _mount();
    live.ignore();
    return live.onError<Object>((e, st) {
      if (identical(_live, live)) _live = null;
      Error.throwWithStackTrace(e, st);
    });
  }

  Future<_Live> _mount() async {
    final toServer = StreamController<List<int>>();
    final fromServer = StreamController<List<int>>();
    final server = buildBrainiacMcpServer(
      input: toServer.stream,
      output: fromServer.sink,
      paths: _paths,
      appRunning: _appRunning ?? () => true,
      probe: _probe,
      control: _control,
    );
    final client = MCPClient(
      Implementation(name: 'brainiac-gateway-core', version: '1.0.0'),
    );
    final connection = client.connectServer(
      stdioChannel(input: fromServer.stream, output: toServer.sink),
    );
    final live = _Live(server, client, connection, toServer, fromServer);
    try {
      final init = await connection.initialize(
        InitializeRequest(
          protocolVersion: ProtocolVersion.latestSupported,
          capabilities: ClientCapabilities(),
          clientInfo: Implementation(
            name: 'brainiac-gateway-core',
            version: '1.0.0',
          ),
        ),
      );
      connection.notifyInitialized();
      live.serverInfo = {
        'name': init.serverInfo.name,
        'version': init.serverInfo.version,
        'instructions': init.instructions ?? '',
      };
    } on Object {
      await live.close();
      rethrow;
    }
    return live;
  }

  // Le classi di risultato di dart_mcp sono extension type sopra la mappa
  // JSON decodificata: sotto, a runtime, c'è proprio quella mappa.
  Map<String, Object?> _map(dynamic result) =>
      Map<String, Object?>.from(result as Map);

  /// Nome, versione e istruzioni del server, come li dice il suo `initialize`:
  /// il gateway li ripete ai client, che vedono lo stesso server dell'exe stdio.
  Future<Map<String, Object?>> serverInfo() async =>
      Map<String, Object?>.from((await _ensure()).serverInfo);

  Future<Map<String, Object?>> listTools() async =>
      _map(await (await _ensure()).connection.listTools());

  Future<Map<String, Object?>> callTool(
    String name,
    Map<String, Object?>? arguments,
  ) async => _map(
    await (await _ensure()).connection.callTool(
      CallToolRequest(name: name, arguments: arguments),
    ),
  );

  Future<Map<String, Object?>> listResources() async =>
      _map(await (await _ensure()).connection.listResources());

  Future<Map<String, Object?>> listResourceTemplates() async =>
      _map(await (await _ensure()).connection.listResourceTemplates());

  Future<Map<String, Object?>> readResource(String uri) async => _map(
    await (await _ensure()).connection.readResource(
      ReadResourceRequest(uri: uri),
    ),
  );

  Future<void> close() async {
    if (_closed) return;
    final live = _live;
    _closed = true;
    if (live == null) return;
    try {
      await (await live).close();
    } on Object {
      // Non si era montato: niente da chiudere.
    }
  }
}
