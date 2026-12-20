# Chat «neon vetro» e pannello dei file flottante

Data: 2026-12-05. Richiesta dell'utente: «migliorare la UX e la UI della chat
di gran lunga, più floating, neon vetro space; i file di default come una
riga che, cliccata, apre il file in un pannello di lato che posso muovere
dove voglio; modificare testo».

## Aspetto

- `ChatWorkspace` sta dentro `CosmicBackdrop` (il mondo «Neon cosmico»
  scelto il 30/11): nebulosa, bagliori e stelle.
- La colonna della conversazione è una lastra di vetro sola che galleggia
  (margini, angoli 26, una sfocatura per tutta la chat, mai una per
  messaggio, alone viola).
- La domanda della persona è vetro viola → magenta con l'angolo in basso a
  destra a coda; la risposta resta testo a tutta larghezza (si legge).
- Il composer è una capsula staccata dai bordi; il bordo si accende di
  magenta quando ha il fuoco o ci trascini un file; «Invia» è la barra di
  neon (`Neon.buttonGradient`).

## I file come riga

`ChatFileRow` (`artifacts/chat_file_row.dart`): icona · nome · cosa è, una
riga (44 px). La usano:

- gli Artefatti (`ArtifactCard`, prima una card alta);
- i file del messaggio (`AiMessage.filesPaths`, immagini escluse: hanno
  l'anteprima), con `DiskFileRow`;
- i file scritti da una run (`AgentTaskRecord.changed`, sotto «File scritti»).

Un percorso relativo si legge dal progetto della chat
(`activeProjectProvider`), mai fuori da lui (`resolveChatPath`); senza
progetto la riga è spenta e dice perché.

## Il pannello

`ArtifactController` tiene cosa è aperto (un artefatto o un file), la
posizione staccata (`floating`, null = agganciato) e le bozze
(`draft(key)`), che sopravvivono al pannello chiuso finché la chat è
aperta.

`ChatDocPanelLayer` (`artifacts/doc_panel.dart`) sta sempre nello stesso
punto dello `Stack` della chat: agganciato a destra (la chat gli fa posto)
oppure staccato sopra la chat. La maniglia in cima lo trascina (il primo
trascinamento lo stacca), l'angolo in basso a destra lo ridimensiona, il
pulsante accanto alla maniglia o un doppio clic lo riaggancia. Resta sempre
dentro la chat (`clampChatPanel`).

- File (`ChatFileView`): lettura colorata (Markdown disegnato), «Modifica»
  → campo di testo (Tab = due spazi, Ctrl+S salva), «Salva» scrive sul
  disco solo al clic. Se il file è cambiato sul disco dopo la lettura non
  scrive e offre «Sovrascrivi». Chiudere con modifiche chiede
  Salva · Scarta · Annulla.
- Artefatto (`ArtifactView`): «Modifica» e «Ripristina»; «Copia» e
  «Salva…» usano la bozza. La risposta del modello non si riscrive.

## Sicurezza

`chat_file_io.dart` (Dart puro) legge e scrive solo fuori da `~/.brainiac`
e dalle cartelle dei token (`isOffLimitsToReaders`, che segue i link),
niente oltre 2 MiB, niente binari. Il testo resta sullo schermo: non va a
nessun modello.

## Fuori

La chat dentro la pagina di un progetto (`project_detail_screen.dart`) non
ha `ChatWorkspace`: lì righe e artefatti si aprono a pagina intera come
prima. PNG: `CHAT_PNG=<cartella> flutter test
test/features/ai_assistant/artifacts/chat_png_test.dart`.
