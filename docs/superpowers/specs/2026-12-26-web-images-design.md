# Immagini dal web nei progetti (2026-12-26)

Richiesta dell'utente: l'assistente deve scaricare immagini da internet e
importarle nel progetto. Il sito di prova non ne mostrava nessuna.

## Cos'era successo

L'agente non aveva uno strumento per le foto. `fetch` legge solo testo, un
archivio gli aveva risposto 401, e lui aveva scritto nelle pagine quattro
indirizzi di un servizio di immagini casuali, che rispondeva 401 anche quello.
Nessuno lo aveva controllato: la run era finita con «fatto».

## Lo strumento `images`

| azione | cosa fa |
|---|---|
| `search` | foto libere: Wikimedia Commons, poi Openverse se sono poche |
| `page` | le foto della pagina che la persona indica |
| `save` | scarica, controlla, riduce e scrive; anche da file già nel progetto |
| `check` | quali immagini nominate nelle pagine non si vedono |
| `clear` | la persona dice che una bozza è autorizzata |

Vale nella chat e in background. In Piano cerca, ma non scrive.

## Diritti

L'utente vuole vedere le foto vere del posto in una demo sul suo computer.
Quindi una foto presa da una pagina si può usare come segnaposto, col suo
indirizzo d'origine e il segno di bozza, e chi sta per pubblicare viene
avvisato. Prima vengono comunque le fonti libere, con autore e licenza.

I blocchi non si aggirano. I siti di prenotazione rispondono ai programmi con
un controllo anti-robot: l'app lo dice, e la persona può salvare le foto dal
suo browser in una cartella del progetto, che `save` importa.

## Scelte

- `image` 4.13.1 (MIT, publisher verificato, Dart puro): decodifica, orienta,
  riduce e riscrive senza programmi di sistema, uguale su ogni sistema. Aprire
  davvero il file è anche il controllo che sia un'immagine.
- Lato lungo 1920 px, JPEG 84; PNG solo se ci sono parti trasparenti.
- Un'immagine che non risponde (rete assente, troppe richieste) è «non
  controllata», non «rotta»: un computer fuori linea finisce lo stesso.
- Niente chiavi API: Unsplash e Pexels ne chiedono una, si possono aggiungere.

## Non fatto

- Anteprime delle foto nella chat prima di salvarle.
- Avviso per un deploy lanciato fuori da BrainiacPlus.
- AVIF e SVG.
