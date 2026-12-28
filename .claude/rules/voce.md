---
paths:
  - "lib/features/voice/**"
  - "lib/core/services/{voice,ambient,audio,brand_voice}*.dart"
---

# Voce ovunque

Ctrl+M ascolta in ogni sezione, trascrive e instrada la frase; il Core può
rispondere a voce. Codice in `lib/features/voice/`, servizi in
`lib/core/services/`.

## Da non rompere

- Mai un'approvazione a voce; un comando distruttivo chiede un clic.
- L'orecchio ambientale resta solo conversazione.
- Una frase detta a un Echo entra da `answerFromRoom`, la stessa strada
  dell'orecchio ambientale (`connessioni.md`).
- La trascrizione è locale: nessun audio va a un servizio esterno.
- Un rumore non è una richiesta: `spokenWords` (`spoken_words.dart`) toglie
  «[Musica]», «[Applausi]» e simili per tutte le strade della voce, dentro
  `transcribeFile` (27/12/2026: da «[Musica]» l'agente creò un progetto).
- Lo stato dell'ascolto segue il microfono: se si chiude da solo (cinque
  minuti, o il registratore che muore) lo dice `onCaptureEnded`, la schermata
  smette di dire «Sto ascoltando» e le parole vanno nel campo della chat, mai
  inviate.

## Come si instrada una frase (`voice_router.dart`)

1. La card con una domanda in attesa.
2. I comandi della schermata in cima e della shell (`voice_actions.dart`,
   registrati da chi li possiede).
3. La chat di dove sei, come testo scritto (`allowAgent`: in Agente l'agente
   lavora).

- Un comando nuovo: la frase in `voice_action_sets.dart` (o
  `craft_apps/craft_voice_commands.dart`), l'azione registrata dalla schermata
  che la possiede. Le frasi sono solo in italiano (`lingue.md`).
- Il tasto è un handler per tutta l'app, sopra la dashboard
  (`voice_key.dart`): vede Ctrl+M prima del widget col fuoco, terminale
  compreso.

## Sistemi

| | Ascolto (`voice_input_service.dart`) | Risposta a voce (`voice_output_service.dart`) |
|---|---|---|
| Linux | `pw-record`; Handy (`/usr/bin/handy -f <wav> --json`, ~0,5 s a frase) in `VoiceInputService`, riserva whisper.cpp, poi il kit `~/ai/voice` | piper |
| macOS | ffmpeg + whisper.cpp di Homebrew + un modello ggml, oppure il kit | `say` + `afplay` |
| Windows | il kit `~/ai/voice` | voce di sistema via PowerShell |

- Il kit (`~/ai/voice`, registra e trascrive) lo installa l'app dalla
  configurazione iniziale o da Impostazioni → Voce (`motori-ai.md`).
- Tasto su macOS, da allineare: `voice_key.dart` ascolta ⌘M, ma
  `primary_shortcut.dart` lascia M su Ctrl, perché ⌘M lì riduce la finestra.
- La risposta a voce è provata sui runner di macOS e Windows
  (`services_on_mac_test.dart`, `services_on_windows_test.dart`), la
  trascrizione del kit in `setup_on_{mac,windows}_test.dart`; il microfono su
  un Mac o un PC Windows veri no.

## Prove

- `test/features/voice/`, `voice_*_test.dart` in
  `test/features/ai_assistant/`.

## Perché

- `docs/superpowers/specs/2026-08-26-voice-input-design.md` e
  `2026-12-04-brand-voice-design.md`; «voce ovunque» è la decisione D11.
