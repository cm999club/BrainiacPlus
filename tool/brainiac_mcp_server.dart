/// Cablaggio stdio del server MCP di BrainiacPlus.
///
/// La logica sta in `lib/features/ai_assistant/mcp/brainiac_mcp_server.dart`,
/// dove la suite la guida messaggio per messaggio; qui restano soltanto le
/// tubature: righe JSON da stdin, risposte su stdout, diagnostica su
/// stderr.
///
/// **Dart puro, non Flutter.** Gira come processo figlio del client, quindi
/// non esiste un motore Flutter: `path_provider` non è disponibile e il
/// percorso XDG si ricostruisce a mano. Tutti i servizi usati dal server
/// sono Dart puro, e per questo riusa il codice vero dell'app invece di
/// reimplementare il formato dei suoi file.
///
/// Claude Code e Claude Desktop **non** registrano questo binario: passano dal
/// ponte del gateway (`brainiac-gateway bridge`, pagina Connessioni → Client
/// collegati), che controlla chi ascolta la porta prima di mandare un token.
/// Questo resta per Codex CLI e Cursor (blocco `mcpServers` con il suo
/// percorso) e come riserva del ponte quando l'app è chiusa.
///
/// ```bash
/// dart compile exe tool/brainiac_mcp_server.dart -o build/brainiac-mcp
/// ```
///
/// Il binario porta nei byte quanto nasconde: il marcatore
/// `brainiac-mcp scrub=N` (`mcp_scrub_level.dart`), che `--version` stampa
/// per le persone. La pagina Connessioni lo cerca nel file senza eseguirlo, e
/// un binario senza marcatore, o con un livello più basso di quello dell'app,
/// è vecchio: ricompilalo col comando qui sopra. Nessun file accanto lo
/// timbra.
library;

import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/brainiac_mcp_factory.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_scrub_level.dart';

/// stdout è il canale del protocollo: una riga che non è JSON-RPC rompe il
/// client. Ogni diagnostica va su stderr — il client dell'app ha un
/// commento proprio su questo, perché i server ci sbagliano spesso.
void _log(String message) => stderr.writeln('[brainiac-mcp] $message');

void main(List<String> args) async {
  if (args.contains('--version')) {
    // The scrub level this build was compiled with (mcp_scrub_level.dart).
    stdout.writeln(mcpScrubMarker);
    return;
  }
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(
      'Server MCP di BrainiacPlus (stdio). Lo lancia un client MCP, non si '
      'usa a mano.\n'
      'Claude Code e Claude Desktop passano dal ponte del gateway '
      '(BrainiacPlus → Connessioni → Client collegati): non registrare '
      'questo binario lì.\n'
      'Questo binario serve a Codex CLI e Cursor, e come riserva del ponte.\n'
      '--version stampa quanto nasconde (brainiac-mcp scrub=N, lo stesso '
      'marcatore che il binario porta nei byte): uno senza marcatore, o con '
      'un livello più basso di quello dell\'app, è vecchio e va ricompilato '
      'con '
      'dart compile exe tool/brainiac_mcp_server.dart -o build/brainiac-mcp.',
    );
    return;
  }

  final server = buildBrainiacMcpServer(
    input: stdin,
    output: stdout,
    paths: McpServerPaths.fromEnvironment(Platform.environment),
  );

  _log('avviato');
  // Il server vive finché il client tiene aperto il canale: quando stdin
  // si chiude, `done` si completa.
  await server.done;
  _log('stdin chiuso, esco');
}
