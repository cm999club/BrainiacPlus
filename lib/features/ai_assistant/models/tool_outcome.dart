import 'agent_tool_call.dart';

/// Una chiamata a uno strumento come la mostra la chat: cosa è stato usato,
/// su cosa, com'è andata e cosa ha risposto. Si legge dal testo del passo
/// salvato (`parseAgentStep`), quindi vale anche per le conversazioni di
/// prima. Dart puro.
class ToolOutcome {
  const ToolOutcome({
    required this.tool,
    required this.ok,
    this.target,
    this.server,
    this.name,
    this.args = const {},
    this.output = '',
  });

  final ToolType tool;
  final bool ok;

  /// Su cosa: il comando, il file, l'indirizzo, le parole cercate. Null se
  /// lo strumento non ne ha uno (sempre per un server MCP).
  final String? target;

  /// Il server MCP e il suo strumento («google», «get_events»). Null per
  /// gli strumenti dell'app e per i passi MCP salvati prima che la chat
  /// scrivesse il nome.
  final String? server;
  final String? name;

  /// Gli argomenti della chiamata a un server MCP; per uno strumento
  /// dell'app ciò che il suo box chiede (`appToolArgs`), o vuoti.
  final Map<String, Object?> args;

  /// La risposta dello strumento. Un JSON può arrivare reindentato.
  final String output;

  /// Come finisce una risposta che il client MCP o la lettura di un file ha
  /// tagliato: chi la disegna non deve mostrarla come completa.
  static const truncatedMark = '…[truncated]';
  bool get truncated => output.trimRight().endsWith(truncatedMark);

  ToolOutcome withArgs(Map<String, Object?> args) => ToolOutcome(
    tool: tool,
    ok: ok,
    target: target,
    server: server,
    name: name,
    args: args,
    output: output,
  );
}
