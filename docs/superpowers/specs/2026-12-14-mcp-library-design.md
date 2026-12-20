# Libreria MCP e Libreria skill (2026-12-14)

Richiesta dell'utente: «Dobbiamo migliorare la libreria di MCP disponibili,
aggiungiamone almeno 100 di categorie diverse e sparse ed utili, aggiungi i 100
mcp con più stars su github». Poi: «fai un altro controllo e aggiungi le 25 repo
mcp e le 25 skill con rating più alto … che abbiano licenza di utilizzo». Sulla
card di scelta ha preso «Punteggio Glama + installazioni»: gli MCP per voto di
Glama, le skill per installazioni su skills.sh, solo licenze aperte.

## Cosa c'è

- `lib/features/ai_assistant/mcp/mcp_library.dart` (Dart puro): `kMcpLibrary`,
  119 server (110 per stelle, 9 entrati col controllo di Glama), 15 categorie,
  stelle e data della classifica, licenza, comando esatto con la versione
  fissata, chiavi da compilare (solo i **nomi**), cosa installare prima.
  `kMcpGlamaGrades` (voto generale di Glama) e `kMcpGlamaTop` (i 25).
- `lib/features/settings/screens/pages/mcp_library_page.dart`: la pagina,
  aperta da «Libreria dei server · 119» nella card dei modelli pronti. Ricerca,
  chip per categoria con i conteggi, chip «I 25 migliori per Glama», card con
  stelle, categoria, tipo, licenza, «Ufficiale», «Chiede una chiave», voto di
  Glama (link alla sua pagina: la fonte), comando copiabile. «Aggiungi» apre il
  modulo già scritto: non fidato, versione fissata, chiavi vuote e obbligatorie.
  Le sei voci che sono già modelli pronti aprono il modello (le due non
  divergono).
- `lib/features/ai_assistant/services/skill_library.dart` (Dart puro):
  `kSkillLibrary`, le 25 skill; `installLibrarySkill` scarica il `SKILL.md` al
  commit fissato da raw.githubusercontent.com, controlla lo SHA-256 e lo scrive
  come `.brainiac/skills/<id>.md` con `ProjectSkillsService.save` (quindi
  `writeBookkeepingFile`). Frontmatter riscritto (solo `description`, il parser
  dell'app non legge YAML), corpo intatto, nota finale con fonte, commit,
  licenza e, se la skill ha altri file, il link alla cartella: le skill di
  BrainiacPlus sono un file solo.
- «Dalla libreria» nel pannello Skill del progetto
  (`widgets/project/skill_library_dialog.dart`, `RoomDialog`).
- Il modulo del server rifiuta ora un `<…>` anche nel comando (MATLAB:
  `<percorso di matlab-mcp-server>`), non solo negli argomenti e negli header.

## Metodo, server per stelle

Ricerca GitHub del 14/12/2026: `topic:mcp-server`, `topic:mcp`,
`topic:model-context-protocol`, `mcp in:name`, `mcp-server in:name`, «model
context protocol server», per stelle: 1 183 repository letti. Tenuti solo i
repository il cui prodotto **è** un server MCP. Per ognuno il README ufficiale
per comando, argomenti e variabili; la versione dall'ultima pubblicata su npm o
PyPI quel giorno, o un commit per chi gira da git.

### Scartati e perché

- Senza licenza: excalidraw/excalidraw-mcp, jjsantos01/qgis_mcp.
- Licenza non aperta: jgravelle/jcodemunch-mcp (proprietaria), pipeboard-co/meta-ads-mcp (BUSL-1.1).
- Archiviati: browserbase, PleasePrompto/notebooklm-mcp, GongRzhe (office),
  elevenlabs, apple-mcp, Klavis, metamcp e altri.
- Fermi da più di 12 mesi: lharries/whatsapp-mcp, financial-datasets,
  coleam00 crawl4ai-rag, chongdashu/unreal-mcp, cjo4m06/mcp-shrimp-task-manager.
- Solo Windows o macOS: Windows-MCP, x64dbg, windbg, solidworks, Peekaboo,
  MobileBuildMCP, ios-simulator, iMCP, photoshop-mcp, IvanMurzak/Unity-MCP
  (percorso solo Windows).
- Comando non fissato dal README o non verificabile: CoplayDev/unity-mcp,
  hi-godot/godot-ai (il comando lo dà il pannello di Godot), mrexodia/ida-pro-mcp
  (resta quello ufficiale di Hex-Rays), zinja-coder/jadx-ai-mcp,
  homeassistant-ai/ha-mcp (stdio deprecato, percorso HTTP non scritto),
  Gentleman-Programming/engram, supermemoryai/supermemory-mcp (v1 dismessa),
  fastcrw/crw (configurazione solo nei documenti esterni), terravision (nessun
  MCP nel README).
- Attacco, elusione o contro i termini dei siti: hexstrike-ai, emp3r0r,
  stealth-browser-mcp, js-reverse-mcp, jshookmcp, xiaohongshu-mcp, douyin,
  linkedin-mcp-server, annas-mcp, cheatengine, bb-browser, damn-vulnerable.
  Sospetto: irinabuht12-oss (google-ads + meta-ads). alpaca: piazza ordini veri.
- Non sono server: liste awesome, SDK, fastmcp, inspector, gateway e proxy
  (sparfenyuk/mcp-proxy, mcphub), app con un MCP dentro (worldmonitor,
  nightingale, TrendRadar…), Pixelle-MCP (framework).
- Utili solo in una lingua o un mercato: korean-law-mcp (leggi coreane),
  CNEquity (borsa cinese A-share).

## Metodo, i 25 per Glama

Glama dà un voto pubblico per server nel suo badge
(`glama.ai/mcp/servers/<owner>/<repo>/badges/score.svg`): voto generale, voto
delle definizioni degli strumenti, voto della manutenzione. La sua API vuole una
chiave, quindi letti i badge dei 110 e di altri 312 della stessa ricerca.
Ordine: voto generale, poi definizioni, poi manutenzione, poi stelle; stessi
filtri dei 100. Esclusi i badge dei repository con molti server dentro
(awslabs/mcp, modelcontextprotocol/servers, supabase/mcp): il voto è di uno
solo di loro. 16 dei 25 erano già nella libreria; entrati 9: bethington
ghidra-mcp, Radar, SocratiCode, Concord, deja-vu, MeiGen, Figwright, AKTools,
Awwwards MCP. Il dato è di Glama: ogni voto rimanda alla sua pagina.

## Metodo, le 25 skill

La pagina principale di skills.sh porta la classifica dei primi 600 con le
installazioni. Tenute, in ordine, le skill su GitHub con licenza MIT o
Apache-2.0 e il `SKILL.md` presente al commit. Escluse: le fonti fuori da GitHub
(open.feishu.cn, uizze.sh), le skill di Remotion (licenza propria, a pagamento
per le aziende), reddit-automation (pubblicazione in massa), le copie dello
stesso set «superpowers» sotto nomi diversi (101-skills, magentosh, qu-skills,
skills-shell), setup-matt-pocock-skills (configura solo la sua raccolta),
hyperframes-animation (non più nel repository).

Le installazioni di skills.sh contano le installazioni via `npx skills`, anche
in blocco: molte skill dello stesso autore hanno numeri vicini.

## Non verificato nel cloud

- L'avvio vero dei server (npx/uvx/docker) e i login OAuth: si provano sul PC.
- Il download di una skill dall'app (i test usano un fetch finto; gli SHA-256
  sono stati calcolati sui file scaricati il 14/12 da raw.githubusercontent.com).

## Per funzione (2026-12-16)

Richiesta dell'utente: «non ha senso che ci siano 10 MCP per la stessa
cosa, deve esserci uno, il migliore per quella cosa». La libreria si apre
ora su `kMcpJobs` (`lib/features/ai_assistant/mcp/mcp_library_jobs.dart`):
una card per funzione col server consigliato e il motivo, e fino a tre
alternative dietro un pulsante, con stelle, voto Glama e licenza per
confrontarle. Gli altri server della stessa funzione non compaiono più
nella pagina: li trova la ricerca. Ogni server della libreria sta in una
funzione sola (lo vuole `mcp_library_jobs_test.dart`).

Regola della scelta, in quest'ordine: adatto a questo PC (locale, loopback,
senza chiave quando c'è una scelta locale, Linux); ufficiale o di
riferimento; voto Glama; stelle su GitHub. Esempio: per la ricerca web il
consigliato è SearXNG, che gira già su 127.0.0.1:8888, non il più stellato.

In fondo, «Non trovi quello che cerchi?»: cerca su GitHub (per stelle) e su
Glama con le parole scritte nella ricerca (escono solo quelle, e solo al
clic), poi «Incolla configurazione» o «Aggiungi a mano», gli stessi moduli
della pagina dei server.
