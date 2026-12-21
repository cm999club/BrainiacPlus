# Guide del codice: una per cartella, non una per file

Una **guida del codice** è il `README.md` di una cartella di dominio che
comincia con `# Guida:`. Spiega com'è fatta quella parte dell'app: l'idea in
poche righe, da dove entrare secondo cosa devi fare, e **una riga per ogni
file** della cartella. Le regole che il codice non dice restano in
`.claude/CLAUDE.md` (ovunque) e `.claude/rules/` (per area); il perché delle scelte resta nelle spec di
`docs/superpowers/specs/`.

Guide scritte finora:

| Cartella | Guida | File coperti |
|---|---|---|
| `gateway/` (Go) | [`gateway/README.md`](../gateway/README.md) | 28 sorgenti Go + 8 fixture del contratto |
| `lib/features/workspace3d/` | [`lib/features/workspace3d/README.md`](../lib/features/workspace3d/README.md) | 74 |
| `lib/features/automation/` | [`lib/features/automation/README.md`](../lib/features/automation/README.md) | 32 |
| `lib/features/devices/` | [`lib/features/devices/README.md`](../lib/features/devices/README.md) | 27 |

L'elenco completo dei documenti del repository è in [MAPPA.md](MAPPA.md).

## Perché non un `.md` accanto a ogni file `.dart` e `.go`

La domanda era: «per ogni file Dart e Go, un file `.md` con una guida
dettagliata?». Abbiamo guardato il codice prima di rispondere.

1. **La guida del singolo file c'è già, ed è nel posto giusto.** 1 093 file
   Dart su 1 296 (84 %) cominciano con un commento `///` che dice cosa fanno
   e perché; i pacchetti Go hanno il loro `// Package …`. Quel commento sta
   *accanto* al codice: chi cambia il file lo vede e lo aggiorna nella stessa
   modifica, e `dart doc` / `go doc` lo mostrano già. Un `.md` per file lo
   ricopierebbe altrove.
2. **Un `.md` per file invecchia da solo.** Sarebbero circa 1 300 file in più
   (le righe di codice sono 573 000). Ogni modifica a un sorgente
   chiederebbe di ricordarsi del suo gemello `.md`; quando non succede, la
   guida dice il falso con sicurezza, ed è peggio di nessuna guida. Lo si
   vede già nel repository: dei documenti che descrivono il codice da
   lontano, diversi nominano file che non esistono più (lo dice
   `dart run tool/docs_map.dart --report`).
3. **Si scontrerebbe con la regola delle micro-modifiche.** Una modifica
   piccola a un file toccherebbe due file, e una rinomina quattro.
4. **Quello che manca davvero è la vista d'insieme.** Il commento in cima a
   un file non dice quali file lavorano insieme, da dove si entra, quale è
   l'unico scrittore di un dato, dove sono i test. È questo che una guida per
   cartella aggiunge, con in più la riga di ogni file per trovarlo.

Se dopo aver visto le guide preferisci comunque il file per file, si può
fare: il modo meno fragile è **generarli** dai commenti `///` (uno script li
rifà ogni volta), non scriverli a mano.

## Come resta aggiornata

`dart run tool/docs_map.dart` (dalla radice) controlla quattro cose ed esce con
1 se una non torna:

- ogni guida nomina, fra apici inversi, **ogni file sorgente** della sua
  cartella: chi aggiunge un file senza la sua riga lo scopre subito;
- ogni percorso fra apici inversi nelle guide esiste;
- il catalogo di [MAPPA.md](MAPPA.md) elenca ogni `.md` del repository
  (`--write` lo rigenera);
- `.claude/CLAUDE.md` resta sotto le 200 righe e ogni regola di
  `.claude/rules/` è nella sua «Mappa», con glob che trovano ancora un file.

Va lanciato quando si tocca un `.md`, una regola o una cartella con guida
(`.claude/CLAUDE.md`, «Gate di qualità»).

## Com'è fatta una guida

```markdown
# Guida: `lib/features/<dominio>/` — Nome che vede la persona

Cosa fa la cartella in un paragrafo, dove si accende, dove stanno le regole
(`.claude/CLAUDE.md`, «Mappa» → **<sezione>**).

## L'idea in quattro righe
I tre o quattro principi che spiegano il resto (chi è l'unico scrittore,
cosa è derivato e cosa si salva, dov'è il confine di sicurezza).

## Il percorso di … (facoltativo)
Uno schema del flusso principale, con i nomi veri dei file.

## Da dove entrare
| Vuoi… | Comincia da |

## Mappa dei file
### `sottocartella/`
- `file.dart` — una riga: cosa fa, non come.

## Test
Dove sono, guardie, PNG o banchi.

## Per approfondire
Le spec e i piani.
```

Regole: italiano, come i commenti del codice; una riga per file, che dice
*cosa fa*; i numeri e le scelte dell'utente non si ripetono (stanno in
`.claude/rules/`), si rimanda; il codice morto si dice che è morto.

## Prossime candidate

In ordine di utilità, perché sono le aree più grandi e più toccate:
`lib/features/ai_assistant/` (316 file: conviene una guida per
sottocartella, `services/`, `mcp/`, `threads/`, `research/`…),
`lib/features/dashboard/` (168), `lib/features/settings/` (165),
`lib/core/services/` (135), `lib/features/phone/` (44, il gemello di
`devices/`), `relay/` (TypeScript).
