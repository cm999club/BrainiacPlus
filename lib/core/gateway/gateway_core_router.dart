/// Le richieste del gateway al cuore (Dart puro, nessun import di Flutter).
///
/// `hello` e le richieste `mcp.*` arrivano sul canale JSON-RPC; il router le
/// registra e passa le risposte di [GatewayMcpBackend] così come sono, senza
/// riformattarle. La notifica `client.seen` dice quale client si è fatto
/// vivo. Contratto: `gateway/contract/`.
library;

import 'gateway_mcp_backend.dart';
import 'gateway_rpc_channel.dart';

class GatewayCoreRouter {
  GatewayCoreRouter({
    required GatewayMcpBackend mcp,
    required void Function(String clientId, DateTime at) seen,
    required String coreVersion,
    void Function(GatewayRpcChannel channel)? onHello,
  }) : _mcp = mcp,
       _seen = seen,
       _coreVersion = coreVersion,
       _onHello = onHello;

  final GatewayMcpBackend _mcp;
  final void Function(String clientId, DateTime at) _seen;
  final String _coreVersion;
  final void Function(GatewayRpcChannel channel)? _onHello;

  void attach(GatewayRpcChannel channel) {
    channel.handle('hello', (params) async {
      // Il seguito (segnare l'hello, mandare `clients.set`) lo decide chi
      // possiede il processo; la risposta parte comunque per prima.
      _onHello?.call(channel);
      return {'protocol': kGatewayProtocol, 'core': _coreVersion};
    });
    channel.handle('mcp.server.info', (_) => _mcp.serverInfo());
    channel.handle('mcp.tools.list', (_) => _mcp.listTools());
    channel.handle('mcp.tools.call', (params) async {
      final name = params['name'];
      if (name is! String || name.isEmpty) throw _invalid('name');
      final args = params['arguments'];
      return _mcp.callTool(
        name,
        args is Map ? Map<String, Object?>.from(args) : null,
      );
    });
    channel.handle('mcp.resources.list', (_) => _mcp.listResources());
    channel.handle(
      'mcp.resources.templates',
      (_) => _mcp.listResourceTemplates(),
    );
    channel.handle('mcp.resources.read', (params) async {
      final uri = params['uri'];
      if (uri is! String || uri.isEmpty) throw _invalid('uri');
      return _mcp.readResource(uri);
    });
    channel.handle('client.seen', (params) async {
      final id = params['client'];
      final at = DateTime.tryParse('${params['at']}');
      if (id is String && id.isNotEmpty && at != null) _seen(id, at);
      return {};
    });
  }

  GatewayRpcError _invalid(String field) => GatewayRpcError(
    code: 'invalidParams',
    message: 'Parametro mancante o non valido: $field.',
  );
}
