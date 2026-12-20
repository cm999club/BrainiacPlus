# Le pagine della macchina — design

Data: 2026-10-22. Ambito: le quattro pagine di dettaglio (Processore, Memoria,
Scheda grafica, Disco) e il gruppo MACCHINA del menu.

## Il problema

Le quattro pagine erano liste di processi in card giganti, in inglese, con le
tinte iOS (`AppColors.systemBlue/Purple/Green/Orange`) invece dei token
`HudTheme`. La pagina «CPU» non diceva quanto è carico il processore: solo i
venti processi di `ps`, con il comando tagliato a 40 caratteri
(`/home/…/flutter/bin/cache/arti...` cinque volte di fila), barre piene a
qualunque valore sopra il 100 % (un processo su 1,6 core) e una X rossa sempre
accesa su ogni riga. Il menu portava alle pagine senza dire nulla della
macchina.

## Chi la usa, per cosa

L'utente su una workstation AI locale (Ryzen 9 9950X3D 32 thread, 124 GB,
Radeon AI PRO R9700 32 GB). Apre queste pagine per tre domande:

1. Com'è messa la macchina adesso, e da quanto?
2. Chi è il responsabile?
3. C'è posto per un modello (VRAM, RAM)?

## Principi

- **Prima il numero, poi il perché.** In alto il valore attuale con la sua
  traccia degli ultimi 3 minuti; sotto, chi lo causa.
- **Il colore è stato, mai decorazione.** Indaco sotto 50 %, ambra fino a 85,
  rosso sopra (`HudTheme.statusColor`). Lo stato si scrive anche a parole
  («tranquillo», «impegnato», «al limite»): non si legge col solo colore.
- **Si dice quello che si sa.** «—» quando il kernel non espone una misura,
  mai uno zero inventato. «dal vivo» solo quando la sorgente aggiorna davvero.
- **Nomi leggibili.** Un processo si chiama col suo eseguibile
  (`flutter_tester`), il comando intero sta sotto, in piccolo.
- **L'azione distruttiva è quieta finché non la cerchi.** «Termina» è
  un'icona smorzata che diventa rossa al passaggio, con conferma che nomina
  programma e PID. La lista si ferma mentre il puntatore ci sta sopra: le righe
  non scivolano sotto il dito.

## Token

| Ruolo | Token | Hex |
|---|---|---|
| Fondo | `HudTheme.background` | #1E1B4B |
| Pannello | `HudTheme.panel` | #2A2550 |
| Interazione, fuoco | `HudTheme.accent` | #F4634E |
| Carico quieto | `HudTheme.indigo` | #6366F1 |
| Carico alto | `HudTheme.amber` | #F59E0B |
| Critico | `HudTheme.danger` | #EF4444 |
| Seconda serie (cache, swap) | `HudTheme.violetSoft` | #A78BFA |

Carattere di sistema. Numeri con cifre tabellari; il numero grande a peso
leggero (w300, 56 px), come la scala di uno strumento, non un titolo.
Etichette in minuscolo di frase, niente maiuscolo spaziato nelle pagine.

## Disposizione

```
[≡ ← ◉]  Processore                                   ● dal vivo   [⏸]
         AMD Ryzen 9 9950X3D · 32 thread
┌────────────────────────────────────────────────────────────────────┐
│  23 %        ╭─╮      ╭╮                                      100   │
│  tranquillo  │ ╰──╮ ╭─╯╰──╮  ···················· 85        50    │
│              ╯    ╰─╯     ╰─────────────────────────           0    │
│              3 min fa                                   ora         │
└────────────────────────────────────────────────────────────────────┘
 Carico medio        Temperatura     Frequenza media
 2,10 · 1,85 · 1,60  69 °C           4,8 GHz

 Ogni thread   ▮▮▯▮▯▯▮▮ ▯▮▯▯▮▮▮▯ …  (barre verticali, altezza = carico)

 Chi lo usa                               per CPU · si ferma sotto il puntatore
 Programma            PID       Utente    CPU                     Memoria
 flutter_tester       2828947   c9tt9…    ██████████  1,6 thread  0,1 %   ⏹
   /home/…/flutter_tester --enable-…
```

Contenuto largo al massimo 1080 px, centrato: a 1920 le barre non attraversano
più lo schermo intero. Sotto 720 px le colonne PID e Utente scendono nella
riga del comando.

Per pagina:

- **Processore**: traccia del carico, carico medio 1/5/15, temperatura (Tctl
  di `k10temp` o `coretemp`), frequenza media, griglia dei thread, processi per
  CPU (in «thread»: 160 % di `ps` sono 1,6 thread, la barra è relativa al
  primo della lista).
- **Memoria**: traccia dell'occupazione, barra a tre segmenti (in uso dai
  programmi · cache che il sistema libera da sé · libera davvero), swap,
  processi per memoria con la RSS in GB.
- **Scheda grafica**: per la scheda principale traccia del carico, VRAM con
  «libera per un modello», temperature (bordo · giunzione · memoria), consumo
  sul tetto, ventola, frequenze core e memoria. Le altre schede in forma
  compatta.
- **Disco**: spazio libero in testa, una riga per dispositivo, le cartelle più
  grandi del dispositivo scelto come barre relative.

## Menu

Il gruppo MACCHINA mostra accanto a ogni voce il valore attuale e, per
Processore, Memoria e Scheda grafica, una mini-traccia degli ultimi 60 secondi.
Stessa altezza di riga di prima: il menu deve ancora entrare in 722 px a 1,15.

## Dati

- `SystemMetricsService`: carico per thread (righe `cpuN` di `/proc/stat`),
  temperatura e frequenza media della CPU, `MemFree` per separare la cache dalla
  memoria libera davvero.
- `GpuMetricsService`: sensori hwmon per etichetta (`junction`, `mem`, `sclk`,
  `mclk`), ventola, tetto di consumo; `power1_input` quando manca
  `power1_average` (l'iGPU).
- `machineHistoryProvider`: 90 campioni (3 minuti a 2 s) di CPU, RAM, carico e
  VRAM della GPU principale; vive dal primo avvio della plancia.
- Processi: un provider per ordinamento, così la pagina sotto nello stack non
  riordina quella sopra; il ricaricamento tiene i dati vecchi (niente spinner
  ogni 3 s); la riga del `ps` stesso esce dalla lista.

## Fuori ambito, segnalato

- `%CPU` di `ps` è la media da quando il processo è partito, non il carico
  attuale: un campionamento per delta da `/proc/<pid>/stat` darebbe il valore
  istantaneo.
- `GpuDetectionService.detect()` (che può lanciare `rocm-smi`) gira a ogni
  lettura delle metriche, ogni 2 s.

---

# Fase 2 (2026-10-26) — azioni, esperti, anteprime, finestra

Richiesta dell'utente, in automode: migliorare ancora le quattro pagine,
**azioni rapide**, **analisi con AI esperte di sicurezza** per ogni componente,
un'architettura che regga le funzioni, la **finestra separata**,
un'**anteprima** dei valori nella riga alta, visualizzazioni migliori.
Domande saltate su sua richiesta: le scelte sotto sono mie, segnate così.

## Architettura (mia scelta)

Una cartella `lib/features/dashboard/machine/`, Dart senza widget:

- `machine_part.dart` — `MachinePart {cpu, memory, gpu, disk}`: titolo,
  rotta, la persona dell'esperto. Ogni funzione nuova (azione, sonda,
  esperto, anteprima) si appende a una parte, non a una pagina.
- **Sonde** in sola lettura, parser puri e radici iniettabili come
  `GpuMetricsService`: memoria video per processo (`/proc/*/fdinfo`,
  `drm-memory-vram` per `drm-client-id`, scheda da `drm-pdev`); swap per
  processo (`VmSwap` di `/proc/*/status`); I/O dei dischi
  (`/proc/diskstats`, delta); segnali di rischio dei processi (eseguibile
  cancellato o in `/tmp`, `/dev/shm`, `/var/tmp`; nomi da miner noti);
  sicurezza dei dischi (`lsblk -J` per LUKS, opzioni di mount di `/tmp`,
  `/dev/shm`, `/home`).
- `machine_snapshot.dart` — l'**istantanea** di una parte: sezioni di righe
  leggibili, la stessa per l'esperto, l'agente e «Copia istantanea». Quello
  che il modello legge è quello che l'utente può leggere.

## Esperti (mia scelta)

- Un uso nuovo del modello, `ModelUse.machineExpert`, nel profilo
  «Strumenti rapidi» (0,2; 2 048 di risposta + 2 048 per ragionare; 90 s):
  una riga della tabella, come gli altri.
- Una chiamata sola, in streaming, dal client condiviso: entra
  nell'`InferenceGate` come la chat (gli agenti in background aspettano).
- Quattro persone: esperto di sicurezza e affidabilità del processore,
  della memoria, della GPU, dei dischi. Rispondono in italiano con
  **Verdetto** (una riga: tutto a posto · da guardare · urgente), **Cosa
  vedo**, **Cosa farei** (comandi da copiare, mai eseguiti) e **Cosa non
  posso sapere da qui** (niente SMART senza root, niente processi di altri
  utenti).
- «Fai indagare un agente»: la stessa istantanea alla coda in background in
  **plan mode** — indaga e propone, non esegue.
- Il pannello mostra cosa è stato mandato al modello («Cosa gli ho
  mostrato»), ferma lo streaming, rifà l'analisi.

## Azioni rapide

Una barra sotto la testa di ogni pagina. Comuni: Analizza con l'esperto ·
Fai indagare un agente · Copia istantanea · Stacca in una finestra.
Per parte: GPU «Libera la GPU» (ferma Qwen/DS4 o scarica il modello di
Ollama, la stessa `EngineControl.free` delle impostazioni, con conferma);
Disco «Rileggi» e «Apri» nel file manager. Niente che cancelli dati.

## Visualizzazioni

- Processore: ogni thread negli ultimi 3 minuti come mappa di calore; la
  temperatura con la sua traccia.
- Memoria: chi sta nello swap.
- Scheda grafica: chi usa la memoria video (processi e motori AI);
  temperatura e consumo con le loro tracce.
- Disco: lettura e scrittura dal vivo per dispositivo, traccia a doppia
  serie con scala automatica.

## Anteprima nella riga alta

Passando sopra CPU/RAM/GPU/SSD della riga alta compare una scheda: valore,
stato a parole, l'ultimo minuto, due fatti. Il clic resta «apri il
dettaglio».

## Finestra separata

Quattro strumenti in colonna (valore, parola, traccia, due fatti), storia
raccolta nella finestra stessa; «Apri nella plancia» chiede alla finestra
principale di aprire il dettaglio (`WindowActions.openRoute`, solo rotte
della macchina).

## Coordinamento

Una sessione parallela rifà la plancia a widget (`app_sidebar.dart`,
`app_icons.dart`, `jarvis_dashboard.dart`, `dashboard_screen.dart`): qui
non si toccano. Icone Lucide usate direttamente.
