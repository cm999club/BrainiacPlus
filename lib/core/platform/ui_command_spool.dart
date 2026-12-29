/// La buca delle lettere per guidare l'interfaccia dal di fuori.
///
/// Nasce da un vicolo cieco misurato, non da un'idea: su GNOME/Wayland un
/// processo esterno non può dare la tastiera a questa finestra. Mutter non
/// instrada XTEST alle finestre native, `wmctrl -i -R` fallisce
/// (`_NET_CURRENT_DESKTOP` non esiste), e perfino con l'app su XWayland e
/// `ydotool` che inietta davvero a livello kernel — provato: una finestra
/// zenity riceve — i tasti non arrivano qui, perché `gtk_window_present()`
/// **alza** la finestra ma non le dà il fuoco: senza un timestamp di
/// interazione umana GNOME la segna «richiede attenzione» e basta.
///
/// Simulare un tasto era comunque la strada storta. Un comando che l'app
/// esegue da sé non ha bisogno di fuoco, non compete col lavoro di chi sta
/// usando la macchina, e vale identico su Wayland nativo — cioè anche il
/// giorno in cui `GDK_BACKEND=x11` sparirà dal launcher.
///
/// Stessa forma di `mcp_spool.dart`, per la stessa ragione: un file per
/// richiesta in una cartella che l'app sorveglia, e il formato scritto una
/// volta sola così i due lati non divergono su un nome di campo.
///
/// **Chi può scrivere qui guida l'interfaccia.** È lo stesso confine di
/// fiducia della buca MCP, che può già accodare task all'agente: la
/// cartella dati dell'app appartiene all'utente, e chi la scrive è già
/// dentro.
library;

import 'dart:convert';
import 'dart:io';

/// Cosa si chiede all'interfaccia.
///
/// Elenco chiuso, e corto di proposito: ogni voce è un'azione che l'app sa
/// già fare per conto suo. Niente «clicca a queste coordinate» — sarebbe
/// di nuovo un tasto finto, con un altro nome.
enum UiAction {
  /// Apre l'Isola su tutte le sezioni (il nome è quello del vecchio menu).
  openSidebar,

  /// Torna alla plancia, chat chiusa.
  goHome,

  /// Apre le impostazioni.
  openSettings,

  /// Apre la conversazione al centro della finestra.
  openChat,

  /// Apre la pagina delle connessioni agli altri assistenti.
  openConnections,

  /// Apre la pagina delle app creative (la suite ArtCraft).
  openCraftApps,

  /// Apre il wizard del nuovo progetto, come Ctrl+N.
  newProject,

  /// Apre le impostazioni sulla scheda Telefoni.
  openPhones,

  /// Scheda Telefoni e, sopra, il foglio «Collega un telefono» col QR:
  /// come il clic su quel pulsante. L'invito nasce dal foglio, quindi vale
  /// una volta e scade in 10 minuti come sempre.
  linkPhone;

  static UiAction? byName(String raw) {
    for (final a in UiAction.values) {
      if (a.name == raw) return a;
    }
    return null;
  }
}

/// Una richiesta depositata da fuori.
class UiCommand {
  final UiAction action;

  /// Quando è stata scritta.
  final DateTime requestedAt;

  /// Chi l'ha chiesta, per il registro.
  final String source;

  const UiCommand({
    required this.action,
    required this.requestedAt,
    this.source = 'external',
  });

  Map<String, Object?> toJson() => {
    'action': action.name,
    'requestedAt': requestedAt.toIso8601String(),
    'source': source,
  };

  /// Null quando il file non è un comando valido. Un'azione sconosciuta
  /// non diventa un no-op silenzioso: chi l'ha scritta deve poter capire
  /// che non esiste.
  static UiCommand? tryParse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final action = UiAction.byName(decoded['action']?.toString() ?? '');
      if (action == null) return null;
      final at = DateTime.tryParse(decoded['requestedAt']?.toString() ?? '');
      if (at == null) return null;
      return UiCommand(
        action: action,
        requestedAt: at,
        source: decoded['source']?.toString() ?? 'external',
      );
    } catch (_) {
      return null;
    }
  }
}

/// Esito di un drenaggio, da raccontare invece di indovinare.
class UiCommandDrain {
  final List<UiAction> executed;

  /// I file scartati, col motivo: restano in `rejected/` perché un
  /// comando buttato in silenzio è un'azione che non parte e nessuno sa
  /// perché.
  final List<String> rejected;

  const UiCommandDrain({this.executed = const [], this.rejected = const []});

  bool get isEmpty => executed.isEmpty && rejected.isEmpty;
}

/// Chi esegue davvero. Iniettata: il drenaggio si prova senza un'app viva.
typedef UiCommandExecutor = void Function(UiAction action);

/// Scrive e svuota la buca dei comandi.
class UiCommandSpool {
  final Directory dir;

  const UiCommandSpool(this.dir);

  /// Il timestamp davanti tiene l'ordine di arrivo senza un indice da
  /// mantenere.
  static String fileName(DateTime at, [int salt = 0]) =>
      '${at.microsecondsSinceEpoch}${salt == 0 ? '' : '-$salt'}.json';

  Directory get _rejectedDir => Directory('${dir.path}/rejected');

  /// Deposita un comando. Usata da chi sta fuori dall'app.
  File write(UiCommand command) {
    dir.createSync(recursive: true);
    var file = File('${dir.path}/${fileName(command.requestedAt)}');
    // Due comandi nello stesso microsecondo sono improbabili ma non
    // impossibili: il secondo non deve sovrascrivere il primo.
    for (var salt = 1; file.existsSync(); salt++) {
      file = File('${dir.path}/${fileName(command.requestedAt, salt)}');
    }
    file.writeAsStringSync(jsonEncode(command.toJson()));
    return file;
  }

  /// Svuota la buca, eseguendo ogni comando valido in ordine di arrivo.
  UiCommandDrain drain(UiCommandExecutor execute) {
    if (!dir.existsSync()) return const UiCommandDrain();

    final files =
        dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.json'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    final executed = <UiAction>[];
    final rejected = <String>[];

    for (final file in files) {
      String raw;
      try {
        raw = file.readAsStringSync();
      } catch (e) {
        rejected.add('${file.path}: illeggibile ($e)');
        continue;
      }

      final command = UiCommand.tryParse(raw);
      if (command == null) {
        rejected.add('${file.path}: non è un comando valido');
        _reject(file);
        continue;
      }

      // Il file si consuma PRIMA di eseguire: se eseguire lancia, il
      // comando non resta a ripartire a ogni avvio.
      _consume(file);
      try {
        execute(command.action);
        executed.add(command.action);
      } catch (e) {
        rejected.add('${file.path}: esecuzione fallita ($e)');
      }
    }

    return UiCommandDrain(executed: executed, rejected: rejected);
  }

  void _consume(File file) {
    try {
      file.deleteSync();
    } catch (_) {
      // Non cancellabile: meglio un comando ripetuto di un drenaggio che
      // si interrompe.
    }
  }

  /// Mette da parte un file illeggibile invece di cancellarlo, così si può
  /// guardare cosa era stato scritto.
  void _reject(File file) {
    try {
      _rejectedDir.createSync(recursive: true);
      file.renameSync('${_rejectedDir.path}/${file.uri.pathSegments.last}');
    } catch (_) {
      // Se non si riesce a spostarlo si cancella: lasciarlo lì lo farebbe
      // rifiutare a ogni drenaggio, per sempre.
      _consume(file);
    }
  }
}
