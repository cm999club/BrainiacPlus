# Consumi e risparmio, pagina nuova — design

Richiesta dell'utente (2026-12-23): migliorare nettamente UX e UI di tutta la
gestione di consumi e risparmio.

## Cosa non andava

- Le risposte date dal motore cloud di un progetto contavano come risparmio.
- Dove i watt della GPU non si leggono (Mac, Windows, schede senza sensore) la
  corrente valeva zero e il risparmio appariva più alto del vero.
- I giorni del grafico erano multipli di 24 ore: sbagliati al cambio dell'ora.
- Tre totali fissi, un grafico che non si leggeva, tetti cloud visibili ma da
  cambiare altrove, campi dei prezzi che perdevano il cursore mentre si scrive,
  testi solo in italiano.

## Scelte

- **Un periodo per tutta la pagina** (Oggi · 7 giorni · 30 giorni · Quest'anno ·
  Sempre). La cifra grande, il confronto col periodo prima (fermo alla stessa
  ora), il grafico e «Chi ha lavorato» seguono lui.
- **Il conto si vede**: quanto sarebbe costato sul cloud e quanto è costato qui
  stanno uno sopra l'altro, sulla stessa scala.
- **Il grafico si tocca**: una barra scelta (col clic o con le frecce) filtra
  «Chi ha lavorato»; misura a scelta fra risparmio, token e corrente.
- **«Cosa puoi fare»**: tetti vicini, watt non letti, un modello che consuma
  molto più di un altro a parità di token (almeno dieci risposte misurate
  ciascuno, da 1,5 volte in su), tariffa ancora di partenza. Ognuno porta al
  suo comando.
- **La spesa cloud si governa qui**: tetto, previsione di fine mese (dal giorno
  5), «in locale questo mese» e ritorno. Scrive la stessa scelta della chat.
- **Watt a mano** (`fallbackWatts`): stimano solo le risposte senza lettura, e
  la cifra prende il «~».
- Chip della plancia: ambra quando un progetto è vicino al tetto. Widget
  «Risparmio» solo nel catalogo: la plancia della persona non cambia da sola.

## Limiti

- L'esclusione del cloud si ricava incrociando i due registri per progetto,
  modello e momento: i registri già scritti si correggono senza migrazioni, ma
  una riga di spesa persa lascia la sua risposta fra quelle locali.
- Il compito di un agente nel registro è una riga sola, col modello
  dell'ultima risposta.
- I prezzi di riferimento sono quelli della pagina dei prezzi di Anthropic
  letta il 23/12/2026; si cambiano a mano nella pagina.
