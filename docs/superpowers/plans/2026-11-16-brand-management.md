# Piano: gestione del brand di un progetto (hub)

Data: 2026-11-16. Richiesta: sessione madre (DEV B+), parole dell'utente del
2026-11-16. Ramo: `claude/project-tabs-brand-hub-2fe571`, base `main` 1ec4d82f.
Regola: test prima del codice, un compito per commit, gate verdi prima del
rapporto. Niente push su `main`, niente merge su `main` senza le parole
dell'utente su quel punto. Niente dipendenze nuove.

## Chi scrive cosa (decisione 1)

- Identità (`.brainiac/identity.json`, `.brainiac/identity/`): la scrive
  solo la persona, dal pannello Identità o dall'hub. L'agente propone
  (`propose_update field=identity`), non scrive.
- Font per ruolo (`identity/fonts.json`): l'hub, su richiesta della persona.
- Asset (`identity/logos|graphics|fonts/`, `logo.png|svg`): l'hub.
- Sito locale (`site/`): l'hub, solo file con il marchio di generazione.
- Il nome, la tagline, i colori: un solo scrittore (`ProjectIdentityStore`),
  l'hub e il pannello Identità leggono lo stesso `ProjectIdentity`.

## Compiti

1. **Stati vuoti ed errori dell'hub.** Senza `identity/`, con `identity.json`
   rotto (`ProjectIdentityStore.corruptReason`), con la cartella `identity/` o
   un file come link simbolico (non seguiti: `BrandAssetsScanner`,
   `BrandAssetsEditor`), con un font caricato che non si legge: ogni caso una
   riga che dice cosa succede e cosa fare. Nessun errore senza testo. A
   1000×700 niente esce dal pannello.
2. **Nome e tagline dall'hub.** Modifica con bozza, «Scartare le modifiche?»
   (`panel_chrome.dart`), salvataggio con `ProjectIdentityStore.save`.
3. **Colori del kit dall'hub.** Anteprima e controllo di leggibilità: il testo
   bianco non scende sotto 0,55 di alpha. Scrittura come il punto 2.
4. **Sostituire un file tenendo il ruolo.** Un logo o un font nuovo prende il
   posto del vecchio nel suo ruolo (principale o font di Titoli/Testo/Codice).
5. **«Applica» dall'hub.** Da una modifica di colori, font o logo, un clic
   porta al piano di applicazione (`brand_apply/`) con la revisione riga per
   riga già esistente. Compito successivo, non in questa tornata se il tempo
   non basta.
6. **NullMotion.** Solo ciò che non clona né installa. Clone e `npm install`
   aspettano l'ok dell'utente.

## Fuori da questa tornata

- Striscia delle schede aperte in sidebar (decisione dell'utente: serve
  un'alternativa al layout del Kit).
- Migrazione dei dialog restanti al guscio condiviso (27 siti).
- Vista di sola lettura sul telefono: la sessione mobile legge
  `project_identity_store.dart`; il modello resta retrocompatibile.
