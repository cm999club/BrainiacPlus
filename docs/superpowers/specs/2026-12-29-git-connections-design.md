# Git, GitHub e GitLab in Connessioni

Data: 2026-12-29. Richiesta dell'utente: rivedere e migliorare la parte Git di
Connessioni. Conosceva solo GitHub; deve gestire tutti e tre: **Git**,
**GitHub** e **GitLab**.

## 1. Una sezione, tre schede

- Tre tessere in cima, ognuna col suo logo e il suo stato in una riga
  («Firma …», «@utente», «Token scaduto: …»): si vede che cosa manca senza
  aprire. L'app ricorda l'ultima scheda finché resta aperta.
- **Git** è la base: chi firma, le chiavi SSH, i server che questo computer
  riconosce, gli altri server (Gitea, Forgejo, Codeberg, Bitbucket o uno
  proprio).
- **GitHub** resta com'era: `gh` e l'app «BrainiacPlus» col device flow,
  senza segreti da nessuna parte (scelta dell'utente).
- **GitLab**: gitlab.com e quanti server propri si vuole, uno per volta.
- Pezzi di vetro condivisi (`core/widgets/glass/`), curva esterna 22.

## 2. Un account su un server (`core/git_hosts/`)

- `GitServer` è un indirizzo **https** ripulito, anche con una porta o dentro
  una cartella (`example.com/gitlab`). `http://` si rifiuta: il token
  viaggerebbe in chiaro.
- `GitHostKind` dice che cosa l'app sa fare lì: `gitlab` (API v4), `gitea`
  (API v1, comune a Gitea, Forgejo e Codeberg), `other` (solo git: manda e
  scarica, non crea). `probeGitServer` lo capisce dall'indirizzo incollato, anche
  da quello di un progetto.
- **Perché un token e non un accesso col browser**: l'accesso di GitLab chiede
  un'applicazione registrata su ogni server, anche su quelli della persona. Il
  token vale ovunque, e la pagina di GitLab si apre già compilata (nome,
  descrizione, permesso `api`).
- Un token GitLab scade sempre: la scheda dice quanti giorni restano, avvisa
  prima e lo **rinnova** con un clic. Il vecchio si spegne subito, quindi prima
  si prova a scrivere il file. «Scollega» può anche revocarlo sul server.
- Con un token fatto solo per il push l'app lo dice, e non promette altro.

## 3. Dove stanno i token

- `~/.brainiac/git_hosts/accounts.json`, scritto da `private_file.dart`:
  permessi 0700/0600 su Linux e macOS; su Windows lo copre la cartella del
  profilo, che altri utenti normali non leggono.
- È una cartella segreta come `github`: rifiutata agli strumenti dei file,
  vuota dentro `run`, valori fra quelli noti degli scrubber, `glpat-…` nascosto
  anche per forma, in Dart e nel gateway.
- Dentro `run` sono coperti anche gli accessi di `glab` e `tea`.
- A git il token arriva dal credential helper di SafeGit, **solo per l'host a
  cui appartiene**, mai negli argomenti né nell'indirizzo di `origin`.

## 4. Firma

Nome, email e primo ramo dei progetti nuovi, scritti nella configurazione
globale di git. L'email privata di GitHub o di GitLab si mette con un clic. Il
committer non si inventa mai: senza firma la pubblicazione si ferma e lo dice.

## 5. SSH

- L'app legge le `.pub` e `known_hosts`, **mai una chiave privata**. Scrive
  solo su un clic: una chiave nuova dove non c'è, una riga di `known_hosts`.
- La prima volta che si entra in un server va detto che è lui. Le chiavi dei
  servizi grandi sono scritte nell'app (`official_host_keys.dart`, con la
  pagina da cui vengono); per gli altri si confrontano le impronte. Una chiave
  **diversa** da quella nota non si accetta in silenzio.
- La chiave pubblica si aggiunge a GitLab e Gitea dall'API, a GitHub dalla sua
  pagina.

## 6. Dove va un progetto

- `GitRemote` legge `origin` senza i suoi segreti; `placeOfRemote` dice su
  quale servizio sta; `readHostDestination` legge **prima** di pubblicare
  account, repository, chi lo vede, ramo e richiesta aperta, o l'unica cosa che
  manca.
- «Salva versione» offre GitHub, GitLab e ogni server collegato. Un progetto
  già online va dove sta. Uno nuovo sceglie servizio, gruppo, nome e chi lo
  vede: privato di serie, «interno» solo sul GitLab di un'azienda.
- Le parole sono quelle del servizio: *merge request* su GitLab, *pull request*
  altrove. Un rifiuto è spiegato a parole; le frasi vengono da rifiuti veri di
  GitLab 19.7 e Gitea 29.
- Se il repository nasce e le versioni non arrivano, il secondo tentativo manda
  a quello: non ne crea un altro.
- GitLab crea da sé un progetto a cui si fa push e che non esiste. L'app non ci
  conta: chiede prima all'API, così la persona vede dove va.

## 7. L'agente

- Lo strumento resta `github`, nome che i modelli e le conversazioni salvate
  conoscono già; pubblica anche altrove (`publish_tool.dart`). `server` sceglie
  un nuovo servizio fra quelli collegati, `name` può essere `gruppo/nome`,
  `visibility` conosce `internal`.
- Senza `server`: GitHub se c'è l'accesso, altrimenti l'unico account; con più
  account chiede quale, non indovina.
- La persona conferma su una card sua (`publish_ask_view.dart`): servizio col
  suo logo, account, repository, chi lo vede, ramo e numero di versioni, e sotto
  il comando. Rossa solo se nasce un repository che leggono tutti. Quello che manca si dice **prima** di chiederle qualcosa. Dopo il
  sì si rilegge tutto: un commit, un ramo o un `origin` cambiato ferma l'invio.
- Il contesto ha un blocco `GIT` solo se c'è un account oltre a GitHub, o se il
  progetto sta altrove: servizio, account e percorso, mai un token o un
  indirizzo. Un percorso che non è fatto come un percorso non si ripete: il
  testo di `origin` lo porta il progetto, non la persona.
- `publishesOutward` conosce anche `glab`, `tea`, `fj` e `berg`.

## 8. Resto dell'app

- Aggiornare, cronologia e rami dicono il servizio vero.
- «Variabili d'ambiente»: su un altro servizio la sezione non chiede `gh`, e
  apre la pagina delle variabili di quel repository. Mandarle da qui resta solo
  per GitHub.
- Guasti trovati e corretti: su Windows i file privati (token di GitHub, motori
  cloud, impronte del `.env`) non si salvavano mai, e SafeGit lasciava percorsi
  senza virgolette; la card di GitHub offriva `apt` su ogni sistema; un
  progetto senza modifiche e senza `origin` non si poteva pubblicare.

## 9. Sistemi

Stesso codice su Linux, macOS e Windows; cambiano permessi dei file, percorso
di ssh e installazione. I telefoni non hanno questa sezione: ricevono il
riquadro di ciò che l'agente ha pubblicato, col servizio giusto.

## 10. Prove

- `test/core/git_hosts/`, `test/features/connections/git/`,
  `test/features/ai_assistant/github/`.
- Su Mac e Windows veri, gli stessi: `test/macos/git_hosts_on_mac_test.dart`,
  `test/windows/git_hosts_on_windows_test.dart`. `on_this_machine_test.dart` usa
  il git, la shell e lo `ssh-keygen` che la macchina ha davvero.
- Dal vivo su un server vero: `GIT_HOSTS_LIVE=1 flutter test
  test/live/git_hosts_live_check_test.dart` (server e file del token in
  `GIT_HOSTS_LIVE_SERVER` e `GIT_HOSTS_LIVE_TOKEN_FILE`). Crea due repository
  privati di prova, uno dall'agente: si cancellano poi a mano dal sito.

## 11. Resta aperto

- Mandare le variabili del `.env` alle variabili CI/CD di GitLab.
- Accesso a gitlab.com col browser, se un giorno l'app ha una sua applicazione
  registrata lì.
- L'agente non apre pull request né merge request: lo fa la persona da «Salva
  versione».
