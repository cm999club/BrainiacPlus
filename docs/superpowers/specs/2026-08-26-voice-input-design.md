# Input vocale v1 — design (shipped)

Data: 2026-08-26 · Stato: shipped (richiesta utente: "controlli vocali per
parlare direttamente con il modello") · Branch: `feat/voice-input`

## Tesi

I modelli locali (DeepSeek/GLM via API OpenAI) sono solo-testo: "parlare col
modello" = **voce → testo (STT) → chat**. Su Linux i plugin STT Flutter non
esistono e il pubspec è locked → pipeline **CLI-first e local-first**:
PipeWire registra, whisper.cpp trascrive, tutto sulla macchina — nessun
audio lascia mai il computer.

## Pipeline

`🎙 tap` → `pw-record --rate 16000 --channels 1 out.wav` (fallback
parecord/arecord) → `tap di stop` → SIGINT (header WAV finalizzato) →
`whisper-cli -m ggml-small.bin -f out.wav -l auto -nt --no-prints` →
transcript **nel campo del composer** (append se c'era già testo, focus,
cursore in coda). **Mai auto-send**: l'utente resta l'ultimo gate prima del
modello. WAV temporaneo sempre ripulito.

- `lib/core/services/voice_input_service.dart` — detection (candidati per
  recorder/binario/modello), argomenti puri (testati), start/stop/transcribe
  con `ProcessSpawner` iniettabile: i test non toccano mai un microfono.
- Mic button nel composer con tre stati onesti: idle (grigio) → recording
  (rosso, "Sto ascoltando — tocca per fermare") → transcribing (violet).
- Degradazione onesta: tooling assente → snackbar con `missingHint` che dice
  ESATTAMENTE cosa manca e come installarlo. Mai un bottone che finge.

## Setup macchina (fatto in automode, 2026-08-26)

`~/ai/whisper.cpp` clonato (repo ufficiale ggml-org), build Release CPU,
modello `ggml-small` (466 MB, multilingua: l'italiano del proprietario +
i termini inglesi del codice). Smoke reale: `samples/jfk.wav` trascritto
correttamente con gli stessi argomenti dell'app. GPU non toccata: whisper
small su CPU è realtime e non contende VRAM a DS4.

## Testing

Servizio: argomenti per recorder/whisper, flusso completo con processi
finti (transcript consegnato, SIGINT al recorder, wav ripulito), rifiuto
senza recorder. UI: mic→stop→testo NEL campo con `sent == 0` (il contratto
mai-auto-send è un'asserzione), trascrizione vuota → snackbar onesta.

## Fuori scope (v2 possibili)

TTS delle risposte (piper), push-to-talk con hotkey globale, streaming
whisper (trascrizione mentre parli), wake word ("Ehi Brainiac"), lingua
forzata da settings.
