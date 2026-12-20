# Memory e Skills per progetto — design

Data: 2026-08-25 · Stato: approvato (delega autonoma) · Branch: `feat/project-memory-skills`

## Obiettivo

Completare il "contesto di progetto" (regole ✓, multi-chat ✓) con le due voci
⋯ rimaste "coming soon": **Memory** (note persistenti che l'assistente porta
con sé in ogni chat e run del progetto) e **Skills** (playbook riusabili con
nome, richiamabili nel composer). Modello mentale = Claude projects: rules
dicono *come* lavorare, memory *cosa sappiamo già*, skills *procedure pronte*.

## Decisioni

1. **Stesso pattern di ProjectRulesService**, che è già rodato: file canonici
   sotto `.brainiac/` del progetto, IO sincrono difensivo, blocco di
   iniezione cappato. Niente candidati da adottare per memory/skills: sono
   concetti nostri, nessun formato esterno da rispettare.
2. **Memory** = `.brainiac/memory.md`, un solo documento markdown. Oltre a
   editor libero, `append(fact)` aggiunge `- [YYYY-MM-DD] fact` — il formato
   che l'agente stesso può usare via `write_file` (il file è dentro il
   workspace confinato: nessun tool nuovo necessario, lo dice il blocco).
3. **Skills** = `.brainiac/skills/<slug>.md`, una per file. Il nome visibile è
   lo slug; il contenuto è il playbook. «Usa» inserisce il contenuto nel
   composer (editabile prima dell'invio) via `composerPrefillProvider` — la
   `ChatInputBar` possiede il proprio TextEditingController, quindi il
   passaggio avviene con un provider che la barra ascolta e azzera.
4. **Iniezione in ENTRAMBI i percorsi** (chat e agent, come le regole):
   memory come blocco pieno (cap 4000 char), skills come **indice** (nome +
   prima riga, cap 1500) — il testo completo di una skill entra solo quando
   l'utente la usa. Ordine: rules → memory → skills index (→ brief agent).
5. Slug delle skill: lowercase, spazi→`-`, solo `[a-z0-9._-]` — il nome file
   deriva SOLO dallo slug, mai testo libero nei path.

## Componenti

- `services/project_memory_service.dart`: `read/save/append/projectMemoryBlock`.
- `services/project_skills_service.dart`: `ProjectSkill{name,path,content}`,
  `list` (ordinata per nome), `save(name,content)`, `delete(name)`,
  `skillsIndexBlock`.
- `widgets/project/project_memory_panel.dart`: editor (specchio del rules
  panel: textarea, badge percorso, Salva).
- `widgets/project/project_skills_panel.dart`: lista skill con Usa/Modifica/
  Elimina + «Nuova skill»; editor inline (campo nome + textarea) nello stesso
  pannello, vista lista ⇄ vista edit.
- `composerPrefillProvider` (`StateProvider<String?>`) + listen nella
  `ChatInputBar`: testo → controller, focus, provider azzerato.
- `project_detail_screen.dart`: voci ⋯ Memory/Skills abilitate → FloatingPanel
  (`_pMemory`, `_pSkills`), come rules.
- Iniezione: `_projectContextFor` (agent) e il callback `rulesBlock` del
  chat provider compongono rules + memory + skills index.

## Error handling

Letture difensive (file/dir assenti → vuoto), salvataggi best-effort, blocchi
vuoti quando non c'è contenuto (zero rumore nel prompt per chi non usa la
feature). Slug vuoto dopo la sanitizzazione → salvataggio rifiutato in UI.

## Testing

Servizi: roundtrip, append col formato datato, cap dei blocchi, blocchi vuoti,
slugify (spazi, maiuscole, caratteri sporchi), list ordinata, delete. UI:
memory panel salva su file; skills panel crea file e «Usa» valorizza
`composerPrefillProvider`; input bar consuma il prefill e azzera il provider.
Iniezione: `_projectContextFor` contiene memory e indice skills quando
esistono. Gate soliti.

## Fuori scope

Tool `remember` dedicato per l'agente (il write_file confinato basta per v1),
skill globali cross-progetto, marketplace/import di skill, ricerca nella
memory, embedding/RAG.
