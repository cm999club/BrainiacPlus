---
paths:
  - "lib/features/voice/**"
  - "lib/core/services/{voice,ambient,audio,brand_voice}*.dart"
---

# Voce ovunque

- `lib/features/voice/`, spec D11.
- Ctrl+M ascolta in ogni sezione (`voice_key.dart`, un handler della tastiera
  per tutta l'app, ospitato sopra la dashboard); Handy (`/usr/bin/handy -f
  <wav> --json`, ~0,5 s a frase) trascrive in `VoiceInputService`, whisper.cpp
  è la riserva.
- Il router (`voice_router.dart`): card con domanda in attesa → comandi della
  schermata in cima e della shell (`voice_actions.dart`, registrati da chi li
  possiede; frasi in `voice_action_sets.dart` e
  `craft_apps/craft_voice_commands.dart`) → chat di dove sei, come testo
  scritto (`allowAgent`: in Agente l'agente lavora).
- Le approvazioni mai a voce; i comandi distruttivi chiedono un clic.
- L'orecchio ambientale resta solo conversazione.
