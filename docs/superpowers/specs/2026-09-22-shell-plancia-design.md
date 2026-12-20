# Il guscio della plancia — design

Data: 2026-09-22 · Filone: SHELL · Stato: approvato in chat

## Scopo

La plancia è nata come strumento da guardare. Oggi l'app si usa
parlando e scrivendo, e la conversazione è sepolta dietro un FAB. Il
guscio cambia per mettere in primo piano ciò che si fa davvero.

Solo il guscio. Sistema a widget, collegamento file↔grafo e lettura di
graphify hanno spec proprie, successive.

## Decisioni prese in chat

- Il fondo è della chat. La barra di navigazione sparisce: da quando
  Terminale, Automazioni e File sono scaffalati ha due sole voci, e non
  vale la striscia più preziosa dello schermo.
- Impostazioni diventa un'icona in alto a destra; il badge agenti sale
  in alto tra gli indicatori di stato.
- La modalità focus viene rimossa: cambia la struttura che la
  giustificava. Il tap sul Core — oggi il suo unico ingresso — diventa
  «apri la conversazione».

## Layout

```
┌──────────────────────────────────────────────────────────┐
│ ☰  CPU 12% · RAM 41% · GPU 3% · SSD 78%   [agenti] ● ⚙  │
├──────────────────────────────────────────────────────────┤
│                      ( Core )                            │
│                  «In ascolto…»                           │
│                  Ho sentito: «…»  [invia] [apri]         │
│  ▸ Progetti (3)                                          │
├──────────────────────────────────────────────────────────┤
│ [ Scrivi al Core…                          🎤  📎  ↵ ]   │
└──────────────────────────────────────────────────────────┘
```

### Alto
- `☰` apre l'elenco delle sessioni chat (multi-chat già esistente).
- Stats compatte su una riga: CPU, RAM, GPU, disco. Sostituiscono al
  centro gli anelli grandi (`_GaugeCluster`) e la striscia telemetria
  (`_TelemetryStrip`), che restano raggiungibili dai dettagli.
- A destra: badge agenti, pallino di presenza, ingranaggio impostazioni.

### Centro
- Il Core resta il protagonista, con la riga di presenza e la striscia
  del sentito (VOX-A) invariate.
- Progetti chiusi di default: una riga «Progetti (N)» che si apre al
  tocco. Espansi quando un progetto è attivo.

### Fondo
- Composer fisso. All'invio manda il messaggio e apre la conversazione
  riusando `chatOverlayRequestProvider` (VOX-B), senza una seconda
  strada verso la chat.

## Fuori scope

Widget componibili, collegamento dei file al grafo della conoscenza,
lettura di `graphify-out/` dentro l'app. Il grafo dell'app oggi registra
run di agenti, non file: collegarveli è lavoro vero, non un ritocco.

## Test

- `homeFaceFor` invariato.
- Widget test: ☰ chiede l'elenco sessioni; il composer in fondo invia e
  chiede l'overlay; progetti chiusi senza selezione e aperti con un
  progetto attivo; nessuna `FloatingBottomBar` sulla plancia.
- La rimozione della modalità focus non lascia riferimenti pendenti.
- Collaudo vivo: app ricompilata, log pulito; la camminata visiva resta
  all'utente (Wayland, nessuna automazione GUI).
