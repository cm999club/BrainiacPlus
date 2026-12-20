# Telefono: chat, skill, domande, identità di progetto — piano (2026-11-16)

Ramo: `claude/mobile-app-dev-134fbb` (già unito con `main` 1ec4d82f).
Richiesta: sessione madre, parole dell'utente del 2026-11-16.

## Cosa c'è già

- Chat: `chats.list`, `chat.read` (sola lettura), `chat.new`, `chat.send`
  (con `ChatScopeGate`, `canRunAgent`, `busy`), `focus.get`.
  Ordine per ultima attività: il PC lo fa già (`sortedByRecent`).
- Domande: il PC ha `InteractionBroker` (`pending`, `answer`, `changes`)
  e card `InteractionRequest` con `kind` question/approval. Il telefono
  non le vede.
- Skill: `ProjectSkillsService.list` legge `.brainiac/skills/*.md`; il
  PC «Usa» riempie il composer. Il telefono non le vede.
- Identità: `ProjectIdentityStore.load` (sola lettura). Il telefono non
  la vede.
- Test: fixture JSON condivise in
  `mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/`.
  Il parser Swift per i metodi di sessione non è ancora scritto (voce
  aperta da prima).

## Cosa aggiungo (protocollo v1, letto e scritto sopra gli stessi servizi)

| Metodo | Verso | Note |
|---|---|---|
| `chat.rename` | telefono → PC | solo titolo; `ChatSessionsController.rename`; titolo max 80 |
| `skills.list` | sola lettura | `{project}` → nome + prima riga non vuota (max 200 caratteri). Nessun corpo. |
| `skills.get` | sola lettura | `{project, name}` → corpo intero, max 8000 caratteri. Solo quando l'utente preme «Usa». Il telefono riempie il campo, non invia. |
| `interactions.list` | sola lettura | tutte le card in attesa. Domande: opzioni, `allowText`. Approvazioni: solo titolo e `waiting: "computer"`, nessuna opzione. |
| `interaction.answer` | telefono → PC | solo `kind == question`. Validazione: id in attesa, domande della card, etichette in opzione o testo se `allowText`. Approvazione → `refused`. |
| `project.identity` | sola lettura | nome, tagline, colori (hex), font, presenza logo. Niente byte del logo in v1. |

Regola sulle approvazioni: il PC le decide. Il telefono non riceve mai
un'opzione per un'approvazione: la risposta è validata dal PC, non dalla UI.

## Cosa lascio fuori (e perché)

- Ultima riga per chat: richiede la lettura dell'ultimo messaggio di ogni
  chat (costo I/O sul PC). Da fare con un campo `preview` nello store.
- Cerca: solo sul titolo, lato telefono (nessun metodo nuovo).
- Archivia / elimina / sposta chat: distruttivo. Non costruito. Da
  proporre all'utente (vedi decisioni).
- Ferma risposta (`chat.stop`): da fare dopo, serve `select` + `stopReply`
  sotto `ChatScopeGate`.
- Logo come immagine sul telefono: serve un canale binario.
- Modifica dell'identità dal telefono: solo lettura (regola della sessione
  brand).
- Notifica «domanda in attesa» in tempo reale: v1 aggiorna all'apertura e
  a `chat.done`; l'evento `interaction.changed` viene dopo.

## Compiti (un commit per compito, test prima)

1. Piano (questo file).
2. `chat.rename`: API PC + fixture + test Dart; UI nella chat.
3. `skills.list` / `skills.get`: API + fixture + test; UI «Skill» nella
   chat, «Usa» riempie il campo.
4. `interactions.list` / `interaction.answer`: API + fixture + test;
   UI card domanda (opzioni, «Altro…», più domande) e sola lettura per
   le approvazioni; contatore nella Voce/Progetti per le chat diverse.
5. `project.identity`: API + fixture + test; scheda di sola lettura in
   Progetti.
6. Gate: `dart format lib test`, `flutter analyze`, suite a carico basso
   (solo i file toccati + `test/features/phone`, `test/features/devices`).
   `swift test` non tocca il lavoro: il parser Swift non è stato scritto.

## Decisioni per l'utente

- Approvazioni dal telefono: oggi no (sola lettura). Cambiarlo è scelta
  sua: rischio di approvare comandi da un telefono.
- Archiviare / eliminare chat dal telefono: serve conferma sul telefono,
  e preferire l'archivio se il PC lo ha.
- Origine e permesso dei compiti creati dal telefono (`canRunAgent`):
  ancora aperto.
- Logo sul telefono: serve un canale binario; decidere se vale.

## Rilievi della revisione ancora aperti

Il file `findings-phone-api.json` della sessione madre non è accessibile
da questa sessione. Chiudo solo i rilievi che mi arrivano in chiaro:
la lista di quelli già sistemati va in coda a questo file a fine lavoro.

## Stato (fine giro)

Fatto, con test (Dart) e fixture condivise dove è un messaggio nuovo:

- `chat.rename` (API + UI dal titolo in testata, dialogo con controller proprio).
  Test: `test/features/devices/phone_chat_actions_test.dart`,
  `test/features/phone/projects/phone_chat_skills_test.dart`.
- `skills.list` / `skills.get` (solo nome e prima riga in lista; corpo su «Usa»,
  tagliato a 8000 con `truncated`). UI: pulsante Skill nella chat, «Usa» mette il
  testo nel campo in coda, non invia. Test: `test/features/devices/phone_skills_api_test.dart`.
  Fixture: `session_skills_list.json`, `session_skills_get.json`.
- `interactions.list` / `interaction.answer`: domande con opzioni, «Altro…»,
  più domande per card; approvazioni in sola lettura («Aspetta una risposta sul
  computer»). Validazione lato PC in `phone_interactions.dart`; approvazione →
  `refused`; telefono senza `canRunAgent` → `refused`. UI: card nella chat seguita.
  Test: `test/features/devices/phone_interactions_api_test.dart`,
  `test/features/phone/projects/phone_question_card_test.dart`,
  il gate in `test/features/devices/device_link_providers_test.dart`.
  Fixture: `session_interactions_list.json`.
- `project.identity` (sola lettura, senza byte del logo): scheda «Identità» dalla
  lista chat di un progetto. Test: `test/features/devices/phone_identity_api_test.dart`,
  `test/features/phone/projects/phone_identity_screen_test.dart`.
  Fixture: `session_project_identity.json`.
- Fixture letta in Dart: `test/features/phone/phone_protocol_fixtures_test.dart`.

Non fatto (lasciato apposta, con motivo):

- Ultima riga per chat e conteggio domande in attesa di altre chat: serve un campo
  `preview` nello store e un evento `interaction.changed` sul ponte; oggi le domande
  si rileggono all'apertura della chat e a `chat.done`.
- Cerca nelle chat: solo sul titolo, lato telefono, da fare.
- Archivia / elimina / sposta chat: distruttivo, non costruito; da proporre
  all'utente (decisione sotto).
- Ferma risposta dal telefono (`chat.stop`): da fare con `select` + `stopReply`
  sotto `ChatScopeGate`.
- Logo come immagine sul telefono: serve un canale binario.
- Parser Swift per `session_skills_*`, `session_interactions_list`,
  `session_project_identity`: non scritto. Le fixture ci sono, il test Swift non le legge.
- `swift test`: non toccato Swift, non eseguito.

Decisioni per l'utente:

- Approvazioni dal telefono: oggi solo lettura. Cambiarlo è scelta sua.
- Rispondere a una domanda richiede `canRunAgent` (il permesso già esistente). Se
  preferisce altrimenti, lo dice lui.
- Archiviare / eliminare chat dal telefono: serve conferma sul telefono, e preferire
  l'archivio se il PC lo ha.
- Origine e permesso dei compiti creati dal telefono (`canRunAgent`): ancora aperto.
- Logo sul telefono: serve un canale binario; decidere se vale.
- Accesso a `.brainiac/skills/` e a `identity.json` dal telefono: oggi sì, in
  sola lettura, solo per progetti che il PC elenca.

Rilievi della revisione (`findings-phone-api.json`): il file non è leggibile da
questa sessione. Chiusi in questo giro: nessuno tra quelli ricevuti in chiaro.

## Revisione 2 (rilievi della sessione madre)

Corretto, un commit per voce (con due accorpamenti dichiarati):

1. `swift test` rosso: fixture registrate in `Fixtures.names`, test di forma. Swift 82 test verdi.
2. Dettaglio delle approvazioni tolto dal telefono: nessun `detail`, né in API né in fixture né in card.
3. Rinomina in «Segui il PC»: bersaglio fissato prima del dialogo, titolo vero, nessuna rinomina se la chat cambia.
4. Card: stati `gone` / timeout (si rilegge), `interactions.list` fallito non cancella le card, risposta accettata la toglie subito, domanda senza domande in sola lettura, opzioni a riga piena con descrizione, scelte ripetute contate una volta.
5. Evento `interaction.changed` dal PC alla chat seguita: la domanda arriva senza riaprire la chat.
6. Versione più vecchia del PC: messaggio di azione sulle schermate nuove, titoli con `HeadingSemantics`.
7. Skill: solo file regolari, cartella link rifiutata, lettura a tetto (4 KiB elenco, 32 KiB corpo), nome esatto del file su elenco e «Usa».
8. Minori: caratteri di controllo nel titolo, lunghezze in caratteri, card sopra la tastiera, permesso assente = sola lettura con `canAnswer` dal PC, schemi dell'identità.

Accorpati: 4 e 5 (stesso file di chat e card); 6 e 8 sui titoli (stesse schermate).

Non fatto e da decidere:
- Domanda con nessun pannello chat visibile sul PC: oggi `unseen` subito, il telefono non la vede. Farlo contare cambia chi può sbloccare l'agente: decisione dell'utente.
- Parser Swift per i metodi nuovi: non scritto.

## Giro successivo (ordine chiesto dalla sessione madre)

1. `interaction.changed`: già in `ddb0ef4e` (evento dal broker alla chat seguita, rilettura delle card). Test: «una domanda nuova arriva con l'evento».
2. Elenco chat: `4155cba6`. `chats.list` ha `preview` (ultima riga, 120 caratteri, per le 50 chat più recenti: una lettura di storia per chat) e `running` (vero solo per la chat che il PC mostra mentre risponde; le altre false). Telefono: ricerca su titolo e ultima riga, più recenti prima, «Sta rispondendo…».
3. `chat.stop`: `05c7dd26`. Ferma la risposta della chat che il PC mostra. Testo: si ferma, resta ciò che è arrivato. Compito agente: si ferma dopo il passo in corso; il PC scrive che una parte del lavoro potrebbe essere già applicata. Nulla si annulla da solo. Un'altra chat: `notActive`.
4. Swift: `0202609e`. Parser per skill, domande, identità, logo, rinomina. `swift test`: 92 test, 0 failure.
5. Logo: `d8faa40e`. `project.logo` manda il PNG in base64 con larghezza e altezza. Decisione: solo PNG (l'SVG resta sul PC), tetto 128 KiB; oltre, `tooLarge`. Il file è quello fisso dello store, mai un link, firma PNG controllata.

Decisioni per l'utente (non costruite):
- Archiviare o eliminare chat dal telefono: cambia cosa si può perdere dal telefono. Proposta: solo archivio, con conferma sul telefono.
- Far contare il telefono come spettatore per le domande quando il PC non mostra alcun pannello chat: cambia chi può sbloccare l'agente.
- `chat.stop` lo può fare qualunque telefono collegato, anche senza `canRunAgent`: fermare toglie potere, non ne dà. Confermare.
- Il costo di `chats.list`: una lettura di storia per chat, fino a 50. Se pesa, serve un campo `preview` salvato nell'indice.

## Giro 4 (rilievi della sessione madre, round 3)

- Logo: `7c8c8f87`. Il PC controlla l'intestazione (firma, IHDR, zero, pixel dichiarati oltre `LogoRaster.defaultMaxPixels`), poi ricodifica una miniatura di 256 px con `LogoRaster`. File oltre 4 MiB o miniatura oltre 128 KiB: `tooLarge`. Il telefono: `cacheHeight`, `errorBuilder`, proporzione non positiva e base64 rotto come nota.
- Lista chat: `4dd895c9`. Ricarica su `busy` e `chat.done` del progetto (fixture `session_event_busy`). Ricerca con controller, senza accenti, su titolo e anteprima. Etichetta TalkBack con l'anteprima.
- Cache anteprime: `2bc262a9`. Per file, con data di modifica e dimensione; cambiato il file, si rilegge.
- Stop: `ed65008b`. `phoneStopPlan` pura (reply, task, nothing), testata nei tre rami; «Ferma» disabilitato mentre la richiesta è in volo.
- Swift: fixture `session_chat_stop`, `session_chats_list_preview` (campi nuovi `preview` e `running` in `PhoneChatItem`), letture `stopped`.

Non chiuso, da proporre:
- `chat.stop` non chiede `canRunAgent`: un telefono abbinato può fermare un compito avviato dal PC, che poi non si riprende e perde le sue card in attesa. Decisione dell'utente: chiedere il permesso per fermare, o lasciarlo a tutti.
- `running` è vero solo per la chat che il PC mostra: il PC non sa delle altre. Per scelta, documentato.
