import 'dart:io';

import 'chrome_profiles.dart';

/// Il collegamento al Chrome di tutti i giorni (spec 2026-11-18 browser
/// integrato, strada B, fase 1.5).
///
/// Da Chrome 144 la persona accende il debug remoto da
/// `chrome://inspect/#remote-debugging`: Chrome apre allora una porta su
/// loopback e la scrive in `DevToolsActivePort` nella sua cartella dei dati
/// (prima riga la porta, seconda il percorso del WebSocket del browser),
/// come fa per `--remote-debugging-port`. È lo stesso file che legge
/// `chrome-devtools-mcp --autoConnect`; qui lo si legge in Dart, così i due
/// motori (Playwright e Chrome DevTools) si collegano allo stesso indirizzo.
///
/// In questo modo le pagine `/json/*` della porta non rispondono: si passa
/// solo dal WebSocket, e a ogni collegamento Chrome chiede alla persona se
/// lo permette.

/// Perché il Chrome di tutti i giorni non si collega.
class EverydayChromeUnavailable implements Exception {
  final String message;
  const EverydayChromeUnavailable(this.message);

  @override
  String toString() => message;
}

/// La pagina di Chrome dove si accende il debug remoto. Chrome non la apre
/// se gliela passa un altro programma: la persona la incolla.
const kRemoteDebuggingPage = 'chrome://inspect/#remote-debugging';

/// L'interruttore di quella pagina, che Chrome scrive solo in inglese.
const kRemoteDebuggingSwitch =
    'Allow remote debugging for this browser instance';

/// Dove si accende il debug remoto: la frase che la persona legge.
const kEverydayChromeHowTo =
    'Apri $kRemoteDebuggingPage nel tuo Chrome e accendi '
    '«$kRemoteDebuggingSwitch» (serve Chrome 144 o più recente), poi riprova.';

/// L'indirizzo WebSocket letto dal contenuto di un `DevToolsActivePort`,
/// o null se il file non ha la forma attesa. Solo loopback: la porta la
/// apre Chrome su `127.0.0.1`.
Uri? parseDevToolsActivePort(String content) {
  final lines = content
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.length < 2) return null;
  final port = int.tryParse(lines[0]);
  if (port == null || port <= 0 || port > 65535) return null;
  final path = lines[1];
  // Il percorso del browser, niente altro: un file scritto da altri non può
  // portare il collegamento verso un host o una query a sorpresa.
  if (!RegExp(r'^/devtools/browser/[A-Za-z0-9-]+$').hasMatch(path)) {
    return null;
  }
  return Uri.parse('ws://127.0.0.1:$port$path');
}

/// Il file `DevToolsActivePort` del Chrome [flavor] nella home [home].
File everydayActivePortFile(
  String home,
  ChromeFlavor flavor, {
  String? platform,
}) => File(
  '$home/${flavor.dataDirOn(platform ?? Platform.operatingSystem)}'
  '/DevToolsActivePort',
);

/// Chi prova se qualcuno ascolta sulla porta (nei test, finto).
typedef PortProbe = Future<bool> Function(int port);

/// Vero se su `127.0.0.1:[port]` qualcuno accetta un collegamento entro un
/// secondo. Non manda niente: il WebSocket lo apre il motore.
Future<bool> loopbackPortOpen(int port) async {
  try {
    final s = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(seconds: 1),
    );
    s.destroy();
    return true;
  } on SocketException {
    return false;
  }
}

/// L'indirizzo del Chrome di tutti i giorni [flavor], pronto per il motore.
///
/// Lancia [EverydayChromeUnavailable] con la frase per la persona se il
/// file manca (debug remoto spento o Chrome chiuso), se è rovinato, o se la
/// porta che dice non risponde più (Chrome chiuso dopo averlo scritto).
Future<Uri> everydayChromeEndpoint(
  String home,
  ChromeFlavor flavor, {
  PortProbe probe = loopbackPortOpen,
  String? platform,
}) async {
  final file = everydayActivePortFile(home, flavor, platform: platform);
  final String content;
  try {
    content = await file.readAsString();
  } on FileSystemException {
    throw EverydayChromeUnavailable(
      'Il tuo ${flavor.label} non ha il debug remoto acceso, oppure è '
      'chiuso. $kEverydayChromeHowTo',
    );
  }
  final endpoint = parseDevToolsActivePort(content);
  if (endpoint == null) {
    throw EverydayChromeUnavailable(
      'Non capisco il file DevToolsActivePort del tuo ${flavor.label}. '
      'Chiudi e riapri Chrome, poi riprova.',
    );
  }
  if (!await probe(endpoint.port)) {
    throw EverydayChromeUnavailable(
      'Il tuo ${flavor.label} non risponde: forse è chiuso. Aprilo, '
      'controlla che il debug remoto sia acceso '
      '(chrome://inspect/#remote-debugging) e riprova.',
    );
  }
  return endpoint;
}
