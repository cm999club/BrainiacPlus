# Telefono — il motore del progetto nella sua lista chat (2026-11-21)

Base: `main` 4ca78f2d. Ramo: `claude/phone-project-engine`.

## Cosa chiede

Il motore cloud che un progetto usa (fornitore, modello, tetto e spesa del
mese) è visibile sul PC nella scheda del progetto. Il telefono lo mostra in
sola lettura nella lista delle chat del progetto.

## Confini

- Mai la chiave API, mai l'endpoint, mai il contenuto delle impostazioni.
- Sola lettura: il telefono non cambia motore, tetto né «continua in locale».
- Chat libera (senza progetto): nessuna riga.
- Un progetto senza scelta cloud è «Motore locale».

## Parti

1. PC, puro: `phoneProjectEngineJson` (fornitore come nome del tipo, modello,
   tetto, spesa del mese, modalità `cloud` o `local`).
2. PC, metodo `project.engine {project}` su sessione autenticata, con
   `knownProject` come gli altri metodi di progetto.
3. Telefono: `PhoneProjectEngine`, provider per progetto, riga in cima alla
   lista chat (chiave `phone.chats.engine`), nascosta se non si legge.

## Gate

format, analyze, test mirati, suite completa a basso carico, `swift test`
solo se tocco Swift (qui no).
