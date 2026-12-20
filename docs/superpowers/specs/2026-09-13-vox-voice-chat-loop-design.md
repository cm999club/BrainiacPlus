# VOX — il loop voce→chat→risposta diventa visibile e vero

Data: 2026-09-13 · Filone: VOX (4 incrementi) · Stato: approvato in chat
(scope «tutto insieme, allegati compresi», sequenza A→B→C→D in automode).

## Contesto scoperto (ricognizione a 5 mappe, wf_0808db4d-a45)

Il condotto esiste già: wake word «brainiac» (fuzzy ≤2, anche spezzata),
`AmbientListeningController._onHeard` → comandi deterministici
(`matchCommand`) o `aiChatControllerProvider.notifier.sendMessageStream`
→ `_speakLastReply()` via piper, `ConversationWindow` 12 s, suspend
anti-eco. I difetti reali sono altri:

- `lastHeard` è un campo non reattivo: NESSUNA UI desktop mostra cosa il
  Core ha sentito (solo il telefono riceve `heard`).
- Le frasi non indirizzate muoiono in `_onHeard` (return secco).
- La risposta atterra nella sessione (progetto, chat) ATTIVA qualunque
  sia; nessuna sessione dedicata; `maybeAutoTitle` è solo UI, quindi gli
  invii programmatici lasciano «Chat N».
- L'overlay chat si apre solo da un metodo privato della dashboard:
  nessun hook programmatico.
- La sfera ignora `AmbientState`: mentre risponde a voce resta idle.
- Chat globale senza progetto: solo template statico. I fatti salvati da
  `remember` in `agent_workspace/.brainiac/memory.md` sono scritti e MAI
  riletti. Niente data, niente day-recap.
- Nessun allegato nel modello messaggi; ds4/deepseek è solo testo.

## VOX-A — Il sentito è visibile e inviabile

- `ambientHeardLogProvider` (nome indicativo): il controller pubblica
  reattivamente OGNI frase sentita `{transcript, addressed, at}`.
- Refactor: il ramo «indirizzato» di `_onHeard` diventa
  `_handleRequest(request)` riusabile; nuovo
  `Future<void> sendHeard()` sul controller = invia l'ultima frase
  sentita nello stesso condotto (comandi inclusi, TTS incluso, engage
  incluso).
- HUD: striscia «Ho sentito: “…”» sotto il Core con bottone Invia
  (disabilitato senza sentito o mentre risponde); a riposo il
  suggerimento: «Di' “Brainiac…” o premi invia».
- La sfera riflette la voce: `derivePresence` accetta lo stato ambient
  (answering → mood «sto rispondendo», engaged → attento); il provider
  watcha `ambientListeningProvider`.

## VOX-B — Ogni conversazione vocale è una sessione vera e visibile

- A finestra fredda (nessun engage attivo), il primo scambio vocale crea
  e seleziona una sessione GLOBALE nuova (`chatSessionsProvider(null)
  .newSession()` + attesa `ready`/rebuild); i turni dentro la finestra
  restano lì.
- L'auto-titolo si sposta nel controller (scatta anche per invii
  programmatici).
- Hook per aprire l'overlay chat via codice (provider/bus ascoltato
  dalla dashboard); pannello compatto «Conversazione» vicino al Core
  (ultimo scambio, streaming) con «Apri in chat».
- Le sessioni voce sono sessioni normali: riprendibili per iscritto dal
  menu multi-chat, 🔊 per messaggio già esistente.

## VOX-C — Knowledge nella chat globale

- `globalAssistantContext()` gemello di `projectAssistantContext`:
  memoria globale = `agent_workspace/.brainiac/memory.md` (dove
  `remember` già scrive), + data odierna + headline/reasonLine del
  `dayRecapProvider`. Cap dimensione come il gemello (4000 char).
- `rulesBlock()` della chat globale lo usa quando `activeProject`
  è null (oggi ritorna '').

## VOX-D — Allegati e immagini

- Modello messaggi/`ChatComposition` esteso con allegati (path + tipo);
  bottone 📎 nel composer; anteprima negli message bubble.
- File di testo: inline nel prompt (cap dimensione, qualunque modello).
- Immagini: content-parts OpenAI (`image_url` data URI base64) verso un
  modello vision su ollama scelto dall'utente (setting dedicato);
  con modello attivo senza vision la chat lo DICE (messaggio onesto,
  niente finzione).
- Tocca `pubspec.yaml` (LOCKED: ok esplicito già chiesto nel design,
  da riconfermare al momento) per `file_selector`; download modello
  vision proposto all'utente con dimensioni vere.

## Fuori scope (segnalati, non toccati)

Watchdog 5-min che lascia `VoiceCaptureState.recording` incoerente;
Ctrl+M che ignora `VoiceToggleResult`; TTS incrementale durante lo
streaming; `remember` nella chat semplice; fatti `remember` come nodi
del knowledge graph.

## Test e collaudo

Per incremento: unit sui rami nuovi del controller (listener e chat
finti via i seam esistenti), widget test per striscia/pannello/bottoni
nei due stati, funzioni pure (`derivePresence` esteso, composizione
contesto globale, encoding content-parts) testate a parte. Collaudo
vivo a ogni incremento: app avviata, «Brainiac…» + bottone Invia veri,
log pulito. La camminata vocale completa resta all'utente.
