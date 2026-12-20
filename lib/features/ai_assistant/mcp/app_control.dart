/// Cosa un client MCP esterno (Claude Code, Claude Desktop) può fare
/// sull'app **aperta**: guardarla, spostarla, scriverle in chat, usare i
/// comandi che le pagine registrano per la voce.
///
/// **Dart puro**: il server MCP (`brainiac_mcp_server.dart`) gira anche nel
/// wrapper stdio senza motore Flutter, dove non c'è un'app da guidare e
/// questi strumenti non esistono. Dentro l'app li porta
/// `features/connections/gateway/app_control_host.dart`, sopra gli stessi
/// controller che usano i clic, la voce e il telefono: nessuna strada nuova
/// per cambiare lo stato.
///
/// Le regole di sicurezza stanno qui accanto ai nomi, perché le leggono
/// sia il server sia l'host:
/// - leggere (stato, pagine, azioni, screenshot) non chiede niente;
/// - spostare la vista (pagina, progetto) non chiede niente: è ciò che fa un
///   clic, e una pagina con modifiche non salvate chiede da sé;
/// - un'azione che la voce farebbe confermare con un clic
///   ([AppControlAction.needsClick]) lo chiede anche qui;
/// - un messaggio in chat che farebbe **lavorare l'agente** (modalità Piano
///   o Agente) parte solo dopo il clic della persona sul PC.
library;

import 'dart:typed_data';

/// Una pagina che un client può aprire.
class AppControlPage {
  const AppControlPage(this.id, this.label);

  /// L'identificativo che `app_open_page` accetta.
  final String id;

  /// Come la persona la chiama nell'app.
  final String label;
}

/// Un comando che l'app offre adesso (registrato per la voce).
class AppControlAction {
  const AppControlAction({
    required this.id,
    required this.label,
    this.needsClick = false,
    this.blocked,
  });

  final String id;
  final String label;

  /// Distruttiva: la persona conferma con un clic sul PC.
  final bool needsClick;

  /// Perché adesso non si può; null se si può.
  final String? blocked;
}

/// Una fotografia dell'app.
class AppControlShot {
  const AppControlShot({
    required this.png,
    required this.width,
    required this.height,
  });

  final Uint8List png;
  final int width;
  final int height;
}

/// Un'operazione che l'app ha rifiutato, detta per una persona. Il server
/// la porta al client come `isError` col solo messaggio.
class AppControlRefusal implements Exception {
  const AppControlRefusal(this.message);
  final String message;

  @override
  String toString() => message;
}

/// L'app aperta, vista da un client MCP.
abstract interface class AppControl {
  /// Le pagine che [openPage] accetta.
  List<AppControlPage> get pages;

  /// Cosa mostra l'app adesso: pagina, progetto, chat, modalità, coda.
  /// Chiavi e valori semplici (stringhe, numeri, bool, liste), già pronti
  /// per il JSON.
  Future<Map<String, Object?>> state();

  /// Apre la pagina [id] (una di [pages]). Rifiuta con [AppControlRefusal].
  Future<String> openPage(String id);

  /// Chiude la pagina in cima (come Esc o la freccia indietro).
  Future<String> back();

  /// Apre la pagina del progetto [projectPath], già controllato dal server.
  Future<String> openProject(String projectPath);

  /// I comandi che le pagine aperte offrono adesso, quella in cima prima.
  List<AppControlAction> actions();

  /// Esegue il comando [id]. Uno con [AppControlAction.needsClick] aspetta
  /// il clic della persona; un no è un [AppControlRefusal].
  Future<String> runAction(String id);

  /// Scrive [text] nella chat. [projectPath] (già controllato) sposta la
  /// chat su quel progetto, null la lascia dov'è; [newChat] ne apre una
  /// nuova prima. Torna progetto e sessione dove il messaggio è andato.
  Future<Map<String, Object?>> chatSend(
    String text, {
    String? projectPath,
    bool newChat = false,
  });

  /// Ferma la risposta o il compito della chat che l'app mostra.
  Future<String> chatStop();

  /// Una fotografia dell'app larga al più [width] pixel; null se non c'è
  /// niente da fotografare (finestra chiusa nella tray).
  Future<AppControlShot?> screenshot({int width});
}

/// I limiti dello screenshot: abbastanza per leggere il testo, abbastanza
/// piccolo per viaggiare nel canale del gateway (16 MiB per riga).
const kAppShotMinWidth = 320;
const kAppShotMaxWidth = 2560;
const kAppShotDefaultWidth = 1280;

/// Un messaggio in chat al più così lungo: quello che si scrive, non un
/// file incollato.
const kAppChatMaxChars = 20000;
