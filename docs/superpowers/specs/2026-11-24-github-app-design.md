# GitHub App «BrainiacPlus» — design

Data: 2026-11-24. Richiesta dell'utente: creare una GitHub App «BrainiacPlus»
per l'app (non per il sito), «procediamo a creare l'app». Aggiorna la scelta
della spec `2026-11-05-github-link-design.md` §2: lì il device flow era «la
strada giusta dove `gh` non c'è», non in programma. Ora c'è, accanto a `gh`.

## Cosa cambia

- L'utente registra l'app sul suo account (github.com/settings/apps/new):
  Device Flow acceso, nessun webhook, permessi di repository Contents ·
  Pull requests · Issues in lettura e scrittura, Metadata in lettura,
  installabile solo sul suo account, **scadenza dei token spenta** (il
  rinnovo chiede il client secret, che un'app desktop non può custodire).
- Nell'app c'è solo il **Client ID** (`kGithubAppClientId`,
  `lib/core/services/github/github_app.dart`): è pubblico. Niente client
  secret, niente chiave privata. Registrata il 2026-11-29 su cm999club:
  Client ID `Iv23liPbminkUnLHRq43`, Homepage `https://cm999club.vercel.app`,
  installata solo su `cm999club/brainiac_plus`.
- Card GitHub in «Connessioni»: «Accedi con BrainiacPlus» apre il dialogo del
  device flow (`github_app_login.dart`): codice sullo schermo, «Copia e apri
  GitHub», attesa dell'approvazione (`github_device_flow.dart`: `slow_down`
  allunga l'intervallo, un errore di rete si riprova fino alla scadenza del
  codice), poi `GET /user` per il login. «Esci dall'app» cancella il token dal
  PC; revocarlo su GitHub lo fa la persona (serve il secret).
- Il token sta in `~/.brainiac/github/app_token.json` (cartella 0700, file
  0600, temp + rename; un symlink lì si legge come nessun token).
- `runGhProcess` aggiunge `GH_TOKEN` quando c'è un token vivo
  (`withGithubAppToken`): `gh` e il `git push` che passa da
  `gh auth git-credential` agiscono tramite l'app, limitati ai repository
  dove è installata. Senza token, o scaduto, resta il login di `gh`. Sotto
  `flutter test` nessun token si legge se il test non indica una home.
- Su GitHub le azioni compaiono come «utente via BrainiacPlus», non come
  `BrainiacPlus[bot]`: il bot vuole la chiave privata (installation token).

## Sicurezza

- `isGatewaySecretPath` rifiuta anche `.brainiac/github` agli strumenti dei
  file dell'agente.
- `scrubGatewaySecrets` oscura ogni token GitHub (`ghu_`, `ghr_`, `gho_`,
  `ghp_`, `ghs_`, `github_pat_`) in ogni uscita di strumento, e il valore del
  token dell'app per confronto diretto.
- L'URL di verifica deve essere `https://github.com/...`: un'altra pagina si
  rifiuta.
