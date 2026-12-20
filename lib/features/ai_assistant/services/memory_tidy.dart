/// The task an agent in the queue gets to tidy a project's memory
/// (`.brainiac/memory.md`): read-only (plan mode), and the result is a
/// proposal the person reviews as a diff, never a rewrite behind their back.
///
/// Anthropic's «The components of agent memory» (2026-11-06): a memory note
/// is a prediction that a fact will be needed again, and an offline pass
/// that checks the notes against what is true now («dreaming») corrects the
/// wrong ones; the layer injected every time must stay small. `remember`
/// only appends, so without this the memory grows, repeats itself and keeps
/// facts the code has left behind.
const String memoryTidyPrompt = '''
Riordina la memoria di questo progetto, il file .brainiac/memory.md: una lista di fatti datati ("- [AAAA-MM-GG] fatto") che entra in ogni chat e run. Lavori in sola lettura.

1. Leggi .brainiac/memory.md per intero.
2. Per ogni fatto che parla del codice, controlla se è ancora vero oggi (read_file, grep, code_map). Un fatto smentito dal codice va corretto o tolto.
3. Unisci i doppioni e togli i fatti superati da uno più recente. Tieni la data più recente di ogni fatto e le parole esatte di nomi, comandi e percorsi.
4. Il risultato deve stare sotto i 3000 caratteri: prima i fatti che servono più spesso.
5. Proponi il testo nuovo intero con propose_update, field "memory". Nel motivo elenca cosa hai tolto o cambiato e perché, un punto per fatto.

Se la memoria è vuota o già in ordine, non proporre niente e dillo con done.''';
