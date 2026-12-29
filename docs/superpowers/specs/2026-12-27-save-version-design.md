# «Salva versione»: file, messaggio, GitHub

> Dal 2026-12-29 si pubblica anche su GitLab e su ogni server collegato:
> `2026-12-29-git-connections-design.md`, §6.

Data: 2026-12-27. Richiesta dell'utente: migliorare molto la finestra e il
collegamento con l'app di GitHub; i file di `.gitignore` vanno ignorati;
un clic su un file ne apre l'anteprima, con la ricerca; gestire meglio i
file.

## 1. La finestra

- Due colonne (una sotto gli 820 px): a sinistra **che cosa entra**, a destra
  **come si chiama** e **dove va**. Un pulsante solo, in fondo a destra; se è
  spento dice perché.
- Nome e dettagli sono due campi: la prima riga e il resto del messaggio di
  commit. Li propone il modello locale; appena la persona scrive, il modello
  si ferma. Una riscrittura si annulla con «Rimetti il testo di prima». Se il
  modello non risponde la finestra lo dice, e si salva lo stesso.
- Gli errori stanno dentro la finestra, non in un avviso che ci resta dietro.

## 2. I file

- Ricerca per percorso, filtri (tutti, modificati, nuovi, eliminati), cartelle
  che si chiudono e si spuntano intere, righe aggiunte e tolte.
- **Restano fuori**, in fondo e col motivo: i segreti (mai spuntabili) e i file
  che `.gitignore` copre ma git segue da prima. Questi ultimi escono da git
  solo se la persona accende l'interruttore: spento di serie, perché chi
  aggiorna il progetto altrove si vede cancellare il file.
- Dal menu ⋯: anteprima, salva solo questo, copia il percorso, ignora (scrive
  `.gitignore`, mai attraverso un link). Un file con un conflitto non si
  salva.
- Anteprima (`file_preview_dialog.dart`): documento, impaginato per il
  Markdown, modifiche; ricerca in tutti e due; file precedente e successivo;
  la stessa spunta dell'elenco. Un file eliminato mostra l'ultima versione
  salvata. Un segreto non si mostra. Un link dice dove punta.

## 3. Dove va

- `readGithubDestination` legge prima di pubblicare: account, repository, chi
  lo vede, ramo, pull request aperta; o l'unica cosa che manca, col pulsante
  che la sistema (accedi, dai l'accesso all'app, aggiorna, cambia account).
- Se GitHub non dice la visibilità si scrive «sconosciuta», mai «privato».
- Repository nuovo: privato di serie. Lo crea `gh` col suo accesso, o l'API
  con l'accesso dell'app se questa ha il permesso di creare repository. Oggi
  non l'ha: la finestra apre github.com/new già compilato e, al ritorno,
  controlla da sola. Il permesso è una scelta dell'utente; quando c'è, la
  strada breve si accende senza cambiare codice.

## 4. Pubblicare

- La versione si salva **sempre prima sul computer**. Poi un passo a parte
  mostra che cosa parte (tutte le versioni, coi nomi), dove, chi lo vede, e
  chiede: «Pubblica» o «Non ora». Ctrl+Invio lì non vale.
- La pull request si apre solo con la sua spunta, spenta di serie.
- Un rifiuto è spiegato a parole; «Riprova» torna alla domanda.
- Senza modifiche e con versioni mai partite, la card GIT offre «Pubblica…».

## 5. Sistemi

Stesso codice su Linux, macOS e Windows. Le prove sui sistemi veri sono
`test/macos/save_version_on_mac_test.dart` e
`test/windows/save_version_on_windows_test.dart`. I telefoni non hanno questa
finestra. Render: `HISTORY_PNG=<cartella> flutter test
test/features/dashboard/history/save_version_png_test.dart`.
