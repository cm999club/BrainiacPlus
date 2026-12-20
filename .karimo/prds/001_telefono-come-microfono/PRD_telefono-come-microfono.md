# PRD — Il telefono come microfono di BrainiacPlus

- **Slug:** `telefono-come-microfono`
- **Creato:** 2026-08-28
- **Stato:** ready
- **Ricerca:** inclusa (`research/findings.md`)

## Sintesi

Parlare a BrainiacPlus dal telefono, prima come semplice microfono remoto e
poi come client completo che risponde a voce e mostra lo stato del Core.

Il telefono non replica la pipeline vocale: diventa **un'altra sorgente di
frame PCM** per quella che già esiste. VAD, wake word, finestra di
conversazione, trascrizione e sintesi restano dove sono, sul desktop, dove
c'è la GPU.

## Perché

L'assistente oggi ti sente solo se sei alla scrivania. La visione è un
assistente che gestisci a voce ovunque; il telefono è il microfono che hai
già in tasca, e più avanti lo schermo su cui vedere cosa sta facendo.

## Successo

Si considera riuscito quando:

1. dico «Brainiac» **dal telefono in un'altra stanza** e il desktop risponde;
2. l'indicatore dice **da quale** microfono sta ascoltando;
3. nessun flusso audio viene accettato senza appaiamento esplicito;
4. spegnere l'orecchio chiude anche il flusso di rete;
5. i gate restano verdi e nessuna funzione esistente regredisce.

## Non in scopo

- Trascrizione sul telefono (whisper resta sul desktop: è lì la GPU).
- Funzionamento fuori dalla rete locale. Niente relay, niente cloud.
- Sostituire il microfono locale: si affianca, non lo rimpiazza.

## Rischi

| Rischio | Perché conta | Mitigazione |
|---|---|---|
| **Un microfono aperto sulla rete** | Oggi per ascoltare la stanza bisogna essere nella stanza. Un endpoint di rete toglie quella garanzia fisica. | Spento per difetto, appaiamento con codice, bind dichiarato, sorgente visibile in HUD. È parte della definizione di «fatto», non una rifinitura. |
| **Build Android mai verificata** | L'app dichiara Android ma in questa sessione non è mai stata compilata. | Prima task della wave 3 è compilare e basta: se non compila, si scopre prima di aver scritto la feature. |
| **Latenza e perdita di pacchetti** | Il VAD lavora su frame da 20 ms: buchi nel flusso spezzano le frasi. | Buffer con riordino e un test che inietta frame fuori ordine e mancanti. |
| **Formato sbagliato** | 16 kHz mono s16: se il telefono manda 44,1 kHz stereo, il VAD legge rumore e whisper silenzio. | Formato negoziato all'handshake e rifiutato se diverso, invece di degradare in silenzio. |
| **`pubspec.yaml` è bloccato** | Nessuna dipendenza nuova senza approvazione. | Verificato: `dart:io` basta (`HttpServer`, `WebSocketTransformer`). Nessuna dipendenza richiesta. |

## Architettura

```
  TELEFONO                          DESKTOP
  ┌──────────────┐                  ┌────────────────────────────────┐
  │ cattura mic  │   PCM 16k mono   │ AudioSource ──┐                │
  │ 16k mono s16 │ ───WebSocket───▶ │  (rete)       ├─▶ VAD          │
  └──────────────┘   token richiesto│ AudioSource ──┘   wake word    │
         ▲                          │  (pw-record)      whisper      │
         │                          │                   piper        │
         └────── risposta audio ────┤                   Core reattivo│
              (wave 4, opzione 3)   └────────────────────────────────┘
```

Il pezzo nuovo sul desktop è **un'astrazione di sorgente**: oggi
`AmbientListener` lancia `pw-record` e legge il suo stdout; domani legge uno
`Stream<List<int>>` che può venire da un processo o da una socket. Tutto il
resto della catena non sa la differenza, e non deve saperla.

## Ricerca

Vedi `research/findings.md`. In sintesi: la pipeline a valle della cattura è
già scritta e testata (47 test fra VAD, wake word, livello, comandi), il
punto d'innesto è uno solo, e non serve nessuna dipendenza nuova.

## Task

Vedi `tasks.yaml`. Quattro ondate:

1. **Fondamenta** — astrazione della sorgente e appaiamento, tutto sul
   desktop, nessun telefono necessario per verificarle.
2. **Trasporto** — il desktop accetta audio da un telefono appaiato, e lo
   dichiara in interfaccia.
3. **Opzione 2** — il telefono cattura e trasmette.
4. **Opzione 3** — il telefono riceve la risposta, la pronuncia, mostra lo
   stato e la conversazione.

La wave 1 ha valore anche da sola: l'astrazione della sorgente rende il
sistema testabile senza microfono, cosa che oggi vale già.
