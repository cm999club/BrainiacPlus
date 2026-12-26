---
paths:
  - "lib/core/supabase/**"
  - "lib/features/dashboard/database/**"
---

# Database del progetto

Il Supabase di un progetto sul computer della persona: scheda «Database»
della pagina del progetto (`lib/features/dashboard/database/`), logica in
`lib/core/supabase/` (Dart puro, l'IO in `io/supabase_machine.dart`). Il
programma è quello ufficiale via `npx`, a versione fissata
(`kSupabasePackage`), coi suoi container in Docker.

## Da non rompere

- **Chiuso alla rete.** Di suo Supabase risponde a tutta la rete con la
  password «postgres» (provato il 2026-12-26): parte solo sulla rete Docker
  `brainiac-supabase`, che pubblica su `127.0.0.1`, e dopo l'avvio si
  guardano le porte vere; se sono aperte si spegne.
- La modalità sperimentale «stack» con Docker non sa restare su `127.0.0.1`:
  rifiutata prima dell'avvio, e `kSupabaseEnv` la tiene spenta.
- **Mai il cloud da qui**: nessun comando porta `--remote`. Il cloud sarà una
  strada a parte, con anteprima e conferma (scelta di progetto, 2026-12-26).
- Mai `--no-backup`: spegnere tiene i dati.
- **Un database per progetto**: nome e dieci porte (15000-18999) vengono dal
  percorso della cartella. Se `supabase init` scrive una configurazione
  diversa da quella nota non parte niente: alzando la versione si rifà la
  fixture in `test/core/supabase/fixtures/`.
- Dall'app si legge soltanto (`db query --read-only`); si scrive con le
  modifiche di `supabase/migrations/`, quando la persona preme «Applica».
- L'agente non lancia `supabase` né `docker` (la sandbox di `run` non vede
  Docker): scrive il file e lo dice. Le istruzioni che riceve stanno in
  `supabase_context.dart`.
- La chiave segreta non si legge né si tiene. «Collega l'app» scrive nel
  `.env` solo indirizzo e chiave pubblicabile, mai sopra un indirizzo che
  non è di questo computer.
- La configurazione la può scrivere anche l'agente e il programma gira fuori
  dalla sandbox: la fiducia è la stessa di «Avvia».
- Resta acceso anche ad app chiusa: è di Docker, non un processo figlio.

## Prove

- Dal vivo con Docker (circa 2 GB la prima volta): `SUPABASE_LIVE=1 flutter
  test test/live/supabase_live_check_test.dart`.
- Mac e Windows: `test/support/supabase_check.dart`, tutto vero tranne
  Docker, che sulle macchine di GitHub non c'è.
- Immagini: `DATABASE_PNG=<cartella> flutter test
  test/features/dashboard/database/project_database_panel_test.dart`.

Design: `docs/superpowers/specs/2026-12-26-project-database-design.md`.
