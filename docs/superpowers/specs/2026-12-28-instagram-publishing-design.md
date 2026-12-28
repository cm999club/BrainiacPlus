# Pubblicare su Instagram dall'app (2026-12-28)

Domanda dell'utente: meglio un MCP di Instagram, i nuovi MCP di Meta o le API
con la chiave? Risposta: le **API ufficiali di Meta dentro l'app**, e l'MCP
ufficiale di Meta quando apre. Prima tappa: reel e storie **video** da un file
del computer, con l'anteprima e il sì della persona a ogni pubblicazione.

## Perché non le altre strade

| Strada | Perché no, il 2026-12-28 |
|---|---|
| MCP ufficiale di Meta (`mcp.facebook.com/instagram`) | risponde, ma la sua pagina è vuota e rifiuta un client che non conosce. Da ricontrollare |
| MCP di terzi | codice di altri con la chiave dell'account |
| Postiz | AGPL, vuole Postgres, Redis e Temporal, e un'app di Meta lo stesso |
| Modulo Go del gateway (piano 2026-11-22) | il gateway non è nei pacchetti macOS e Windows |

## Cosa dice Meta (documentazione letta il 2026-12-28, Graph v27.0)

- Per i propri profili basta lo «Standard Access»: nessuna revisione dell'app.
- Un video si carica **dal file** (`upload_type=resumable`, poi
  `rupload.facebook.com`), solo con una chiave «Unified Login» (`EAA…`). Una
  chiave «Instagram Login» (`IG…`) non può.
- Le foto vogliono un indirizzo pubblico: per questo non sono in questa tappa.
- Non esiste un parametro per programmare.
- Un contenuto preparato e non pubblicato scade da solo dopo 24 ore.
- `share_to_feed` vale solo per i reel, e Meta non dice cosa succede se manca:
  l'app lo manda sempre a `true`.
- `is_ai_generated` mette l'etichetta «Info AI» di Meta. Dirlo è un obbligo
  della persona per un video realistico fatto con l'AI, quindi la scelta sta
  accanto all'anteprima e si rilegge nel riepilogo, anche quando è no.
- Un reel può uscire **senza il suo testo** (`CAPTION_NOT_ATTACHED`): l'app lo
  legge e lo dice, invece di dire solo «pubblicato».

| | Reel | Storia |
|---|---|---|
| Durata | 3 s – 15 min | 3 – 60 s |
| Peso | 300 MB | 100 MB |
| Testo | 2.200 caratteri, 30 hashtag, 20 @ | non esiste |
| Collaboratori | 3 | non esistono |

Per tutti e due MP4 o MOV, H.264 o HEVC, 23–60 fotogrammi al secondo, largo al
più 1920, 9:16 consigliato, 25 Mbps, indice (`moov`) all'inizio.

## Come funziona

`lib/core/instagram/`, Dart puro, uguale su Linux, macOS e Windows.

1. **La chiave** si incolla dagli appunti con un pulsante, senza un campo: in un
   campo che la nasconde non si vede se è quella giusta. L'app riconosce una
   chiave sbagliata e dice cos'è, prova quella giusta con una lettura e la salva
   in `~/.brainiac/social`. Non la mostra mai.
2. **Il video** si legge dal file: durata, misure, codec, fotogrammi. Ciò che
   Instagram rifiuta di sicuro ferma; il resto avvisa.
3. **Il sì** vale per quel contenuto: profilo, tipo, testo, collaboratori,
   etichetta AI, copertina e impronta SHA-256 del file. Se lo stesso file è già
   uscito su quel profilo, il riepilogo lo dice con la data.
4. **L'invio** crea il contenitore, manda i byte, aspetta che Instagram li
   lavori, pubblica. Se la rete cade riprende dal byte a cui era arrivato. Se
   i byte mandati non hanno l'impronta approvata, non pubblica.
5. **Un esito incerto non si ripete da solo**: «non è uscito» lo dice solo un
   rifiuto di Meta. Dopo una risposta persa o illeggibile, o un guasto suo,
   l'app chiede a Instagram com'è finita, e se non si sa lo dice. Due post
   uguali sono peggio di un errore.

«Prova senza pubblicare» fa i passi 1–4 e si ferma prima di pubblicare: è il
modo di provare chiave, file e rete senza che esca niente.

## Dove si usa

- **Connessioni → Instagram** (`lib/features/connections/instagram/`):
  collegare, comporre con l'anteprima 9:16, provare, pubblicare, ritrovare ciò
  che è uscito. Mentre un post parte, i suoi passi prendono il posto dei campi.
- **Chat**, strumento `instagram`: `accounts`, `recent`, `check`, `publish`.
  `publish` controlla prima di chiedere (profilo, file, limiti), poi passa
  sempre da una card con il fotogramma, il contenuto esatto e «Pubblica
  adesso». Solo nella chat del computer: mai in coda o in un thread, mai dal
  telefono, mai a voce. «Ferma» vale fino all'ultimo passo; se arriva tardi e
  il post è uscito, la risposta lo dice.
- Nella card della run si vede la percentuale. Sotto la risposta c'è un box con
  il post uscito, o con gli ultimi post: su computer, Android e iPhone, che lo
  leggono soltanto.
- Chi chiude l'app mentre un post parte lo trova fra i lavori in corso.

La porta è una, `InstagramPublisher.go`, e tiene un post per volta: la pagina e
la chat non possono sovrapporsi. Testi e nomi che arrivano da Instagram vanno
al modello come dati.

## Scelte

- **La chiave** sta in `~/.brainiac/social/instagram.key`, 0600, e la nascondono
  il filtro dei valori noti e quello della forma (`EAA…`). Con `run` chiuso da
  bubblewrap quella cartella è vuota. Altrove (macOS, Windows, Linux senza
  bubblewrap) resta la guardia sui nomi, più debole: la pagina lo dice prima di
  prendere la chiave, e la persona deve dire «Ho capito». Con Docker acceso in
  un progetto l'agente legge ogni file anche su Linux, e la pagina lo dice.
- La stessa chiave può stare già sul computer, in `~/.config/instagram-mcp`,
  per il server MCP di Claude. La pagina la offre e non la prende da sola;
  dentro `run` è nascosta anche quella copia.
- **L'anteprima è nostra** e non imita l'interfaccia di Instagram. Il logo è
  quello del Brand Resource Center di Meta, senza ritocchi, e in fondo alla
  pagina una riga dice di chi è il marchio.
- **Il registro** (`instagram_log.json`) tiene 500 righe con l'impronta del
  file, mai la chiave. Scollegando resta: è della persona.
- **Motore cloud**: lo strumento c'è anche lì. Manda i post pubblici della
  persona e ciò che sta per pubblicare, mai la chiave.

## Prove

Tutto gira su un finto Meta (`test/support/fake_instagram.dart`): la linea che
cade, che si ferma, la risposta persa, il file cambiato, la chiave scaduta, il
limite del giorno, due richieste insieme. La lettura dei video è confrontata
con `ffprobe` su 14 file veri. I workflow `macos-build` e `windows-build` fanno
girare la stessa suite (`test/support/instagram_suite.dart`).

L'app vera, su Linux, è stata usata per intero con un finto Meta e un finto
motore locale: collegare, scegliere il video dalla finestra del sistema, prova
senza pubblicare, pubblicare, lo stesso video due volte, chiudere a metà; in
chat la card, l'avanzamento, il riquadro e «Ferma compito». Da lì vengono la
parola «prova in corso», la riga che spiega l'attesa e la risposta che, dopo
uno stop, dice se il post è uscito. Al vero Meta è arrivata solo una chiave
inventata, per leggere un suo errore.

**Mai provato**: una pubblicazione vera. Vuole la chiave della persona e il suo
sì; il primo passo è «Prova senza pubblicare».

## Non fatto

- Foto e caroselli (serve un indirizzo pubblico), copertina da un'immagine.
- Pubblicazioni all'ora: l'app dovrebbe restare accesa, e oggi c'è Buffer.
- Commenti, messaggi e statistiche.
- MCP di Meta: vuole un campo per il client nel modulo dei server MCP.
- Il piano del gateway Go (`2026-11-22-go-gateway-social.md`) non è iniziato:
  per reel e storie questo modulo lo sostituisce.
