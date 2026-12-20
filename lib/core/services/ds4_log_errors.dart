/// Le parole che in una riga del log ds4 segnalano un guasto. Pubbliche:
/// le usa anche il pannello del log, che legge la stessa coda e deve
/// chiamare errore le stesse righe.
const ds4ErrorMarkers = [
  'out of memory',
  'failed',
  'error',
  'refusing',
  'cannot select',
  'unavailable',
  'not device-cached',
  'panic',
];

/// Righe che contengono un marcatore ma NON sono un guasto del backend.
///
/// - il warning libxml2 di ROCm accompagna ogni link, non ha mai
///   spiegato niente;
/// - «client stream write failed» e «final stream failed» dicono che il
///   CLIENT se n'è andato a metà risposta (finestra chiusa, richiesta
///   annullata, curl interrotto). Il server sta benissimo: mostrarlo
///   come errore del backend manda a cercare un guasto che non c'è.
const ds4LogNoise = [
  'no version information available',
  'client stream write failed',
  'final stream failed',
];

/// Le righe del log ds4 che spiegano un guasto, dalla più recente.
///
/// Il pannello del log mostra la coda grezza: centinaia di righe di
/// decoding in mezzo alle quali la riga che conta — `ROCm model arena
/// alloc failed for stream_span (1728.00 MiB request): out of memory` —
/// passa inosservata. Questa la tira fuori.
///
/// Funzione pura: prende testo, restituisce testo. Nessun file, nessun
/// processo, testabile con una stringa.
List<String> ds4ErrorLines(String log, {int max = 5}) {
  final hits = <String>[];
  final seen = <String>{};
  for (final raw in log.split('\n').reversed) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final lower = line.toLowerCase();
    if (ds4LogNoise.any(lower.contains)) continue;
    if (!ds4ErrorMarkers.any(lower.contains)) continue;
    // Lo stesso errore si ripete a ogni tentativo: interessa una volta.
    if (!seen.add(lower)) continue;
    hits.add(line);
    if (hits.length >= max) break;
  }
  return hits;
}
