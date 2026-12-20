# Dashboard Jarvis — direzione di design e v1

Data: 2026-08-25 · Stato: v1 in build (automode; direzione dall'utente:
"deve essere qualcosa simile a Jarvis, Vision e Ultron; ecco chi è
BrainiacPlus") · Branch: `feat/jarvis-dashboard`

## Tesi

BrainiacPlus non è un cruscotto: è un'AI che abita la macchina. La dashboard
deve aprirsi come la sala di Tony Stark — la prima cosa che vedi è la
**presenza** dell'AI, non una griglia di card. Tutto ciò che pulsa sullo
schermo è stato reale (CPU, GPU, coda agenti, backend), mai decorazione.

## Token system

**Palette semantica** (tre accenti = tre significati, mai intercambiabili):
- `#050B14` void — profondità dietro il core
- `#5EEAD4` vitals teal — il corpo della macchina (archi CPU/RAM/GPU, respiro idle)
- `#8B5CF6` cognition violet — la mente (agenti in esecuzione, cognizione attiva; è il viola già dell'app)
- `#F59E0B` anomaly amber — SOLO anomalie (backend giù, failover, coda bloccata)
- `#9FB3C8` mist — etichette secondarie

**Tipo**: famiglia esistente; eyebrow uppercase con letterspacing +3;
**monospace tabulare per ogni numero** (un HUD è credibile quando i dati
sembrano strumentazione). Niente font nuovi: pubspec non si tocca per questo.

**Firma — il Core**: strumento CustomPainter al centro dell'hero:
- anello esterno: scala sottile che ruota lentissima (60s/giro);
- anello vitals (teal): tre archi segmentati = CPU / RAM / GPU reali;
- anello cognition (violet): un punto orbitante per ogni agente in coda,
  orbita veloce quando un agente è in esecuzione;
- nucleo: glow che respira (4s) — teal idle, violet mentre pensa/lavora,
  amber flicker se backend giù o failover attivo.
- Boot: sweep di 600ms al mount, poi il respiro. `disableAnimations` → tutto
  statico, stato comunque leggibile.

**Presence line**: una sola frase sotto il core, in mono, generata da una
funzione pura dallo stato reale — "In ascolto · DS4 online · 2 agenti in
coda" / "Sto lavorando: 1 agente attivo" / "Backend giù — failover su
Ollama". Voce onesta, sentence case, zero marketing.

## Autocritica (vs default AI)

Dark+accento unico è un default noto: qui il brief Jarvis impone il dark, la
differenza sta nel sistema a TRE accenti semantici, nei dati mono e nella
firma che è uno strumento vivo cablato ai provider veri — non un orb con
gradiente. Niente marcatori numerati, motion = un solo momento orchestrato
(boot) + respiro ambientale. Il rischio speso: un CustomPainter strumentale
come hero di una dashboard utility.

## v1 (questo branch)

- `widgets/jarvis/jarvis_state.dart` — modello puro + `derive(...)` dai
  valori grezzi + `presenceLine(state)`: TUTTO testabile senza widget.
- `widgets/jarvis/jarvis_core.dart` — painter + animazioni +
  `JarvisCoreHero` (Consumer che guarda systemMetrics/gpuMetrics/queue/
  backendStatus/activeBackendUrl e deriva lo stato).
- Montato in testa alla home della dashboard, sopra le card esistenti (che
  restano: v2 le ristilizza).
- Test: derive + presenceLine (casi: idle, running, backend giù, failover);
  smoke widget con provider overridati; percorso disableAnimations.

## v2+ (fuori da questo branch)

Ristilizzazione delle card metriche sul token system, scanline/grid ambient
di fondo, voce del core nella chat (stessa presence line), transizioni HUD
tra le tab.
