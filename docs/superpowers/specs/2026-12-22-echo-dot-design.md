# Vecchi Echo Dot nell'app (2026-12-22)

Richiesta: gestire dei vecchi Echo Dot con BrainiacPlus, partendo dal progetto
`Gamer92000/echo-dot-assist`.

## Cosa fa quel progetto

`echo-dot-assist` (MIT, © 2026 Julian Imhof) sblocca alcuni Echo, toglie
Alexa e installa un programma, `hassmic`, che ascolta una parola di
attivazione sull'Echo stesso e parla l'API nativa di ESPHome: quella che Home
Assistant usa per i satelliti vocali. TCP 26053, cifrata con
`Noise_NNpsk0_25519_ChaChaPoly_SHA256`, annuncio mDNS
`_esphomelib._tcp.local` con `platform=hassmic`.

## Scelta

BrainiacPlus prende il posto di Home Assistant: parla quel protocollo da sé,
senza Home Assistant in mezzo. Nessun file del progetto entra nell'app.

- Scartato «installa Home Assistant e collega quello»: un servizio pesante in
  più, solo per fare da ponte.
- Scartato avviare lo sblocco dall'app: richiede un computer Linux vero, mani
  sull'Echo e può renderlo inutilizzabile. L'app spiega e rimanda alla guida.

### Crittografia in Dart

X25519, ChaCha20-Poly1305 e HKDF stanno in `echo_crypto.dart`, provati con i
vettori delle RFC 7748 e 8439 e con valori calcolati da OpenSSL. Il motivo: i
pacchetti che li offrono non rientrano fra quelli che si aggiungono senza
chiedere. L'aritmetica è su `BigInt`, **non a tempo costante**: accettabile
per un collegamento in casa con chiavi effimere, non per altro. Se un giorno
la persona approva una dipendenza, si cambia solo quel file.

## Il giro di una domanda

1. L'Echo sente la sua parola e apre una richiesta: audio 16 kHz mono.
2. `EndOfSpeech` decide quando la frase è finita (la soglia segue il rumore di
   fondo): l'Echo non lo fa da sé.
3. Trascrizione locale (`VoiceInputService`), poi `answerFromRoom`: la stessa
   strada dell'orecchio ambientale, **solo conversazione**. Un'approvazione a
   voce non esiste.
4. `synthesizeWav` crea la risposta; l'Echo la scarica da `EchoReplyServer`.
5. Se la risposta finisce con «?», il microfono resta aperto.

L'Echo rinuncia dopo 30 s: a 20 s l'app gli fa dire che ci sta pensando e la
risposta arriva poi come annuncio.

## Rete e segreti

È il primo collegamento dell'app verso un apparecchio della rete di casa che
non sia un telefono, quindi:

- esce solo verso IPv4 privati o nomi `.local`;
- senza Echo collegati non si apre niente;
- la porta **9468** esiste solo mentre una risposta aspetta, solo
  sull'indirizzo di rete del collegamento, solo per quell'Echo, con un
  indirizzo casuale che scade in 2 minuti; occupata, se ne usa un'altra;
- la risposta viaggia in HTTP: chi sta nella stessa rete e la intercetta può
  sentirla. È l'Echo a non accettare altro;
- ogni Echo ha la sua chiave in `~/.brainiac/echo/devices.json` (0600, cartella
  segreta).

## Limiti

- Un Echo serve un assistente per volta.
- Funziona finché l'app è aperta.
- Su Windows manca il riconoscimento vocale: restano volume, microfono e
  annunci. La card lo dice.
- Provato col programma `hassmic` vero fatto girare su Linux, **non su un Echo
  vero**.

## Pagina e guida (2026-12-29)

Richiesta: integrazione e guida migliori, con illustrazioni stilizzate degli
Echo in una griglia moderna.

- **Griglia**: ogni modello è un riquadro col suo disegno, il codice e quanto è
  difficile. Tre gruppi: senza aprirlo, da aprire, simili ma impossibili.
- **Codice**: quello scritto sotto l'Echo risponde subito: si può, non si può
  ancora, sconosciuto. È l'unico modo per distinguere un Echo Dot 3 da due
  gemelli che non si sbloccano.
- **Guida per modello**: si apre nella stessa pagina, un passo per volta, coi
  passi fatti ricordati (`echo_guide_v1`). Per i modelli da aprire dice quale
  filo va su quale piazzola; il rosso su nessuna. L'app mostra i comandi da
  copiare, non ne lancia nessuno.
- **Tre strade**: discussione XDA a mano (`EchoUnlock.thread`), installazione che
  fa anche lo sblocco (`setup`, Dot 4 e Dot 5), tutto a mano dalla pagina
  (`page`, Echo 4).
- **Echo collegati**: il disegno del modello, con la luce del colore che ha
  l'anello vero; l'annuncio va a tutti o a uno solo.
- **Disegni**: `echo_art.dart`, a mano su Canvas. Niente foto né logo di Amazon.
- **Per sistema**: il passo del computer dice cosa può fare quello in uso. Lo
  sblocco vuole Linux; da Windows si può finire un Echo già sbloccato.
- **Corretto**: l'Echo Dot 3 era segnato «senza saldare». I fili si saldano; il
  supporto stampato in 3D è un'alternativa della comunità, meno stabile.

## Modelli

La tabella è in `echo_models.dart` e viene dalle pagine del progetto (README,
`devices/MODELS.md` e quella di ogni modello), rilette il 2026-12-29.
