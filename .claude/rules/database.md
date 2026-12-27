---
paths:
  - "lib/core/supabase/**"
  - "lib/features/dashboard/database/**"
---

# Database del progetto

Il Supabase di un progetto, sul computer della persona e nel cloud. La scheda
«Database» della pagina del progetto è solo un riassunto: il lavoro sta in
`ProjectDatabaseScreen` (`lib/features/dashboard/database/`), pagina coi
colori e il logo di Supabase (`supabase_look.dart`), il pannello vero di
Supabase dentro e l'interruttore «Locale» · «Cloud» nella barra (scelta
dell'utente, 2026-12-26). Logica in `lib/core/supabase/`: il computer in
`supabase_local.dart` e `io/supabase_machine.dart`, il cloud in
`supabase_cloud.dart` e `io/supabase_cloud_machine.dart`. Il programma è
quello ufficiale via `npx`, a versione fissata (`kSupabasePackage`), coi suoi
container in Docker.

## Da non rompere

- **Chiuso alla rete.** Di suo Supabase risponde a tutta la rete con la
  password «postgres» (provato il 2026-12-26): parte solo sulla rete Docker
  `brainiac-supabase`, che pubblica su `127.0.0.1`, e dopo l'avvio si
  guardano le porte vere; se sono aperte si spegne.
- La modalità sperimentale «stack» con Docker non sa restare su `127.0.0.1`:
  rifiutata prima dell'avvio, e `kSupabaseEnv` la tiene spenta.
- **Il cloud è una strada a parte**: `--remote` lo portano solo i comandi di
  `supabase_cloud.dart`, mai quelli del locale. La pagina non passa mai da
  sola da «Locale» a «Cloud».
- **In produzione solo con anteprima e conferma**: partono esattamente i file
  letti dalla persona, da una copia privata, dopo aver riletto l'anteprima; se
  intanto è cambiato qualcosa ci si ferma. Una modifica che cancella dati lo
  dice (`sqlLosesData`). L'assistente non pubblica mai.
- **L'accesso all'account** passa a `supabase login` solo nell'ambiente, mai
  negli argomenti; lo conserva il programma (`~/.supabase` o il portachiavi),
  l'app no. `run` non vede `~/.supabase`, e `sbp_…`/`sb_secret_…` si
  nascondono per forma.
- Ogni comando porta `--agent no`: senza, il formato di `db query` cambia a
  seconda di chi lancia il programma (`supabaseJson` legge comunque i due).
- Nella pagina del cloud l'app non esegue niente di suo; al pannello locale
  chiede soltanto il tema scuro. Gli indirizzi ammessi: `supabasePageAllows`.
- Mai `--no-backup`: spegnere tiene i dati.
- **Un database per progetto**: nome e dieci porte (15000-18999) vengono dal
  percorso della cartella. Se `supabase init` scrive una configurazione
  diversa da quella nota non parte niente: alzando la versione si rifà la
  fixture in `test/core/supabase/fixtures/`.
- Le schermate dell'app leggono soltanto (`db query --read-only`); si scrive con le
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
- Il cloud è provato con un servizio finto e, per l'invio, su un secondo
  database; mai con un account Supabase vero (2026-12-26).
- Immagini: `DATABASE_PNG=<cartella> flutter test
  test/features/dashboard/database/project_database_screen_test.dart`.

Design: `docs/superpowers/specs/2026-12-26-project-database-design.md`.
