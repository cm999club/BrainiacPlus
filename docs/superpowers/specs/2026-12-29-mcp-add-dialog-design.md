# La finestra «Aggiungi server MCP»

Data: 2026-12-29 · Richiesta dell'utente: migliorare nettamente UX e UI della
finestra che aggiunge un server MCP.

## Cosa non andava

Tutto insieme: tipo, modelli, nota e campi tecnici in una colonna sola. La
cartella o il token si correggevano a mano dentro gli argomenti, un errore
solo compariva in fondo, un clic fuori buttava via quello che era scritto.

## Com'è adesso

- **Prima si sceglie, poi si configura.** Da 900 px di finestra l'elenco sta
  a sinistra e il modulo a destra; sotto sono due passi con «indietro».
  L'elenco ha la ricerca, i gruppi per uso e il segno su chi c'è già.
- **Un modello chiede solo ciò che manca** («Serve da te»): i segnaposto degli
  argomenti e delle intestazioni diventano campi (cartella con «Scegli…»,
  token nascosto, testo). La configurazione è già compilata e ripiegata, con
  il comando in una riga. Se non manca niente, lo dice.
- **«Il tuo server»** parte da un campo in cui si incolla quello che dice il
  README: un comando, `claude mcp add …`, un indirizzo https o il blocco
  `mcpServers`. Con più server si sceglie quale. A mano si può sempre.
- **Gli errori stanno sotto il loro campo**, tutti insieme, e il primo si
  porta in vista. Un nome già usato da un modello diventa `files-2`.
- Chiudere con qualcosa di scritto chiede conferma; Ctrl+Invio (⌘+Invio)
  aggiunge.
- Modifica e catalogo aprono una colonna sola, senza elenco.

## Cosa non cambia

Un server entra sempre **non fidato**; `http` in chiaro resta rifiutato fuori
dal loopback; i permessi, gli strumenti accesi e «su richiesta» arrivano dal
modello o dal server che si modifica. Il testo incollato si legge soltanto:
niente parte finché la persona non aggiunge il server.

## Dove

`mcp_server_dialog.dart` (finestra), `mcp_server_picker.dart` (elenco),
`mcp_form_slots.dart` (segnaposto e nomi liberi) in
`features/settings/widgets/ai/mcp/`; `ai_assistant/mcp/mcp_paste.dart` (il
testo incollato). Immagini:
`MCP_DIALOG_PNG=<cartella> flutter test test/features/settings/widgets/ai/mcp/mcp_server_dialog_test.dart`.
