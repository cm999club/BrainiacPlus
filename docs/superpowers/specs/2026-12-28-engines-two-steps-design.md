# I motori in due passi: prima il motore, poi il modello

Data: 2026-12-28. Richiesta dell'utente: «Deve esserci Ollama, e poi da lì si
configura il modello che tu vuoi. Se poi tra i modelli disponibili è anche
disponibile Qwen, viene gestito». La pagina Motore metteva alla pari Ollama,
DwarfStar, Qwen e Personalizzato: tre programmi e un modello.

Questa spec sostituisce la disposizione di `2026-11-21-engine-deck-design.md`
(una card grande e tre piccole che si scambiano il posto) e il menu dei GGUF
di `2026-11-20-qwen-gguf-choice-design.md`.

## 1. La pagina

1. **Chi risponde adesso**: modello, motore, stato, in una riga.
2. **Scegli il motore**: Ollama · DwarfStar (DS4) · Personalizzato, sempre
   nello stesso posto. Un clic lo mostra sotto, non cambia chi risponde.
3. **Scegli il modello**: per Ollama due gruppi, «Qwen» e «Scaricati in
   Ollama», una riga per modello. Un clic su una riga la mette in uso e salva
   insieme modello e motore. La «i» di un Qwen apre tutte le sue specifiche.
4. Avvio, prova, riserva; «Come funziona …» chiuso, coi fatti di prima.

Il gruppo Qwen c'è solo dove Qwen c'è (`qwenOfferedProvider`): lo script
`qwenctl`, oppure Qwen in uso o acceso a mano. Altrove la lista è solo Ollama.

## 2. Cosa resta vero sotto

- Qwen **non** gira nel servizio di Ollama: lo fa girare llama.cpp, con
  `qwenctl` sulla porta 8081. La pagina lo dice in una riga. Portare i GGUF
  dentro Ollama vorrebbe dire una seconda copia sul disco e una velocità da
  rimisurare: non è stato fatto.
- I valori salvati non cambiano: `aiBackendPreset` resta `ollama`, `ds4`,
  `llamacpp`, `custom`. `EngineFamily` (`engine_family.dart`) dice solo in
  quale famiglia si vede ognuno; una scelta di prima resta com'è.
- Un Qwen acceso con un altro file si riavvia col file scelto; uno spento non
  parte da solo. Si chiede conferma solo se c'è lavoro in corso.

## 3. I nomi altrove

- «Ollama · Qwen» dove si sceglie o si legge un motore (instradamento, menu dei
  modelli per agente, telefoni); «Ollama · <modello>» dove il modello c'è già
  (chat, profili, chi risponde).
- «Qwen» da solo dove si accende o si spegne lui: pulsanti, errori, riserva.
- Telefoni: solo il nome e l'ordine mandati dal computer (Qwen, Ollama, DS4,
  Personalizzato); le app non cambiano.

## 4. Sistemi

- **Linux**: tutto quanto sopra.
- **macOS e Windows**: stessa pagina; al posto di avvio e log c'è come si
  installa ogni motore. DwarfStar non c'è su Windows, dove non esiste.
- **Android, iPhone, iPad**: nessun motore locale da scegliere qui.

## 5. Prove

`engine_deck/ollama_family_models_test.dart` (scelta, riavvio, conferme),
`engine_deck_test.dart`, `engine_family_test.dart`; le stesse su Mac e Windows
veri con `test/macos/engines_on_mac_test.dart` e
`test/windows/engines_on_windows_test.dart`. Immagini:
`ENGINES_PNG=<cartella> flutter test
test/features/settings/widgets/ai/engine_deck/engines_png_test.dart`.
