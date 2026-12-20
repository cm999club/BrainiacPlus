# Ricerca — telefono come microfono

Fonte: conoscenza diretta del codebase, costruito e verificato in questa
sessione. Non una scansione: i punti d'innesto qui sotto sono stati scritti
oggi e i loro test girano.

## Cosa esiste già e non va rifatto

L'intera pipeline vocale a valle della cattura è pronta e testata:

| Pezzo | File | Stato |
|---|---|---|
| VAD (segmentazione del parlato) | `lib/core/services/ambient_listening.dart` | puro, 12 test |
| Wake word + tolleranza d'errore | idem | puro, 8 test |
| Finestra di conversazione | idem | puro, 5 test |
| Livello vocale per la HUD | `LevelMeter` | puro, 6 test |
| Trascrizione | `VoiceInputService.transcribeFile` | whisper.cpp locale |
| Sintesi | `VoiceOutputService.speak` | piper locale |
| Comandi deterministici | `voice_commands.dart` | puro, 12 test |
| Anti-retroazione (sordo mentre parla) | `AmbientListeningController` | 4 test |

**Conseguenza progettuale:** il telefono non deve replicare niente di tutto
questo. Deve solo diventare **un'altra sorgente di frame PCM**.

## Il punto d'innesto esatto

`AmbientListener.start()` fa una cosa sola di specifico: lancia
`pw-record --raw --rate 16000 --channels 1 --format s16 -` e legge PCM
grezzo dal suo stdout, a frame da 640 byte (20 ms).

Tutto ciò che serve è che quei byte arrivino da un'altra parte. Il
`PcmSpawner` iniettabile esiste già per i test — la stessa cucitura regge
una sorgente di rete.

## Vincoli verificati

- **Nessuna dipendenza nuova.** `dart:io` ha `HttpServer` e
  `WebSocketTransformer` nella libreria standard. `pubspec.yaml` è un file
  bloccato: non poterlo toccare non è un ostacolo.
- **Formato già fissato:** 16 kHz, mono, s16 little-endian. Il telefono deve
  produrre esattamente questo, o il VAD legge rumore.
- **Build Android mai verificata in questa sessione.** L'app dichiara Android
  come piattaforma secondaria ma non è stata compilata: va trattato come
  rischio, non come dato.
- **Osservabilità pronta:** metriche su :9464, errori in
  `~/.local/share/brainiac_plus/errors.log`, verdetti sulle run nel grafo.

## Il rischio che domina tutto il resto

Un endpoint audio in ascolto sulla rete locale **è un microfono che chiunque
sulla rete può aprire**. Oggi il microfono è locale e fisico: per ascoltare
la stanza bisogna essere nella stanza.

Non è un dettaglio da rifinire in fondo: decide l'architettura. Requisiti
non negoziabili, da trattare come parte della definizione di «fatto»:

1. spento per difetto, acceso da una scelta esplicita;
2. **appaiamento con codice**: nessun flusso accettato senza un token che
   l'utente ha visto sullo schermo del desktop;
3. bind dichiarato — mai `0.0.0.0` per comodità;
4. l'indicatore dell'orecchio deve dire **quale** microfono è aperto: quello
   locale o il telefono. «In ascolto» senza dire da dove sarebbe la stessa
   disonestà che abbiamo tolto tre volte oggi;
5. la chiusura dell'orecchio deve chiudere anche il flusso di rete.

## Precedenti utili

- `MetricsHttpServer` (in-app, :9464, loopback + bridge docker) è già un
  `HttpServer` di `dart:io` con bind esplicito: stesso schema, già nostro.
- `MCP client` con **fiducia per server** e rifiuto in run non presidiate:
  il modello di consenso da riusare per l'appaiamento.
