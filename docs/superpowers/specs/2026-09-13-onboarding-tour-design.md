# Onboarding «tour + controlli reali» — design

Data: 2026-09-13 · Filone: ONBOARD · Stato: approvato in chat (automode)

## Problema

Il wizard di primo avvio è un relitto dell'origine social dell'app:
Welcome → Facebook → Instagram → Complete, con youtube/twitter previsti
nel modello e mai realizzati. Non presenta nulla del BrainiacPlus di
oggi (AI locale, voce, progetti, automazioni) e non verifica niente: la
prima esperienza è una richiesta di credenziali social che vivono già
comunque nelle Impostazioni.

## Decisioni (dalla conversazione)

- **Direzione**: tour d'identità + controlli reali (non conversazionale,
  non minimale).
- **Rimedi**: diagnosi + azioni vere dove il seam esiste già; dove non è
  automatizzabile (scaricare modelli whisper/piper), istruzioni precise
  copiabili. Linea HON: riesce o dice perché no, mai un verde ottimista.
- I social escono dal wizard; il collegamento resta nelle Impostazioni.

## Percorso e gate (invariati)

`homeFaceFor` non cambia: primo avvio desktop → wizard, telefono mai,
`setup_completed` resta il flag. Novità: voce «Rivedi la configurazione
iniziale» in Impostazioni → Preferenze che apre `/setup-wizard` on
demand (push normale: alla fine si torna alle Impostazioni, non si
resetta nulla).

## I 4 step

Sfondo `HudBackground` + `HudTheme` (crepuscolo): il wizard È il primo
contatto con l'identità del Core, stessa estetica della dashboard.

1. **Identità** — marchio + riga di presenza e tre righe vere su cosa
   fa (parla ed esegue, progetti, automazioni). Nessun controllo.
   CTA «Inizia». «Salta per ora» sempre visibile.
2. **Il cervello** — probe reale del preset attivo
   (`llmAvailabilityProvider`, self-healing 8s; dettaglio endpoint e
   modello da `LocalAiPresets.resolve`). Verde: modello + endpoint.
   Rosso: perché, e azioni — «Avvia ds4» (`Ds4ControlService.start`,
   visibile solo se `isAvailable`), «Ricontrolla» (invalida il probe).
3. **La voce** — `voiceStatusProvider`: whisper (input), piper
   (output), microfono, ciascuno con stato onesto e percorso atteso se
   assente (istruzione copiabile). Toggle «Il Core parla»
   (`voiceRepliesEnabled`, default OFF).
4. **La postazione** — autostart al login (toggle
   `linuxAutostartEnabled` + esito verificato dal controller WAKE-A) e
   cartelle progetti (riusa `project_roots_sheet.dart`). «Fine» →
   `markSetupCompleted` → dashboard (o pop, se aperto dalle
   Impostazioni).

Skip e Fine convergono: marcano completato e, se `Navigator.canPop`
(aperto da Impostazioni) fanno pop, altrimenti `pushReplacementNamed`
verso la dashboard.

## Cosa sparisce

- `facebook_setup_step.dart`, `instagram_setup_step.dart`,
  `welcome_step.dart`, `completion_step.dart` (sostituiti).
- Dal controller: mappa `services`, `updateServiceStatus`,
  `hasAnyServiceConnected` — verificato che nessun consumatore esiste
  fuori dall'onboarding. Da `setup_models.dart`:
  `ServiceConnectionStatus` e `SetupStep` se restano orfani.

## Test

- Controller snellito: unit (step avanti/indietro, complete/skip/reset,
  persistenza flag).
- Ogni step: widget test con provider finti nei due stati (verde/rosso;
  per la voce: pronta/mancante).
- Wizard: navigazione tra i 4 step, skip dal primo.
- Impostazioni: la voce «Rivedi la configurazione iniziale» esiste e
  naviga.
- Collaudo vivo: `setup_completed=false` da script, avvio app, wizard
  reale con probe reali; la camminata visiva completa resta all'utente
  (Wayland, niente automazione GUI).
