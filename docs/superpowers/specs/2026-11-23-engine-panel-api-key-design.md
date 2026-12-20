# La chiave API nel pannello «Motore AI» — design breve

Data: 2026-11-23. Approvato dall'utente il 2026-11-23 («Sì, procedi»).
Segue `2026-11-20-cloud-engine-keys-design.md`.

## Intento

La persona vuole incollare la chiave del servizio cloud (Anthropic, OpenAI,
Gemini, OpenRouter) direttamente nel pannello «Motore AI» del progetto,
dove sceglie servizio e modello, senza passare da «Variabili d'ambiente».

## Obiettivi

- Un campo «Chiave API (`NOME_VARIABILE`)» sotto il servizio scelto.
- «Salva» del pannello scrive la chiave nel `.env` del progetto, insieme
  alla scelta del motore di sempre.
- Le protezioni di «Variabili d'ambiente» valgono anche qui.

## Non obiettivi e anti-obiettivi

- La chiave non va in nessun altro posto: niente impostazioni, niente
  portachiavi, niente log, niente `~/.brainiac`.
- La chiave salvata non si mostra mai, neanche in parte.
- Non si toglie una chiave da qui (resta «Variabili d'ambiente»).

## Vincoli

- La chiave sta nel `.env` del progetto: decisione dell'utente del
  2026-11-20 (le app del progetto e gli agenti lo leggono; le quattro
  chiavi arrivano al modello oscurate).
- `.env` privato (0600 se nuovo), nel `.gitignore` al primo salvataggio in
  un repository. Se git traccia il `.env`, la chiave non si salva: il
  pannello lo dice e offre «Smetti di tracciarlo».
- Una chiave con caratteri che lo strato HTTP rifiuta (spazio invisibile,
  lettera accentata, a capo) non si salva; gli spazi ai bordi si tolgono.
- Campo mascherato con l'occhio, senza suggerimenti né correzione
  automatica (la tastiera non deve imparare la chiave).

## Approcci

1. **Campo nel pannello che scrive il `.env`** (scelto): una cosa sola da
   capire, coerente con la decisione del `.env`.
2. Portachiavi di sistema: scartato, contraddice il `.env` e le app del
   progetto non lo leggerebbero.
3. Aprire l'editor del `.env` in un dialogo dal pannello: scartato, la
   persona chiede di scrivere la chiave lì, non un passaggio in più.

## Come si comporta

- Chiave assente: suggerimento «Incolla la chiave di <servizio>»; link
  «Crea una chiave» alla pagina delle chiavi del servizio.
- Chiave presente: campo vuoto, «Salvata nel .env: scrivine una nuova per
  sostituirla».
- «Verifica» prova la chiave scritta (prima di salvarla) o quella salvata:
  è la lista dei modelli, gratis.
- Cambiare servizio, o tornare al motore locale, svuota il campo.
- Una chiave scritta e non salvata è una modifica non salvata (uscendo, il
  pannello chiede).

## Lasciato a chi costruisce

Aspetto del campo e testi brevi, purché nel design system del pannello.
