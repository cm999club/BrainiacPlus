# VOX-B — Ogni conversazione vocale è una sessione vera e visibile

> Spec: ../specs/2026-09-13-vox-voice-chat-loop-design.md (sezione VOX-B).

Interfacce prodotte:
- `startVoiceConversation` iniettabile su AmbientListeningController
  (default: activeProject→null, newSession globale, maybeAutoTitle)
- `chatOverlayRequestProvider = StateProvider<int>` + listener in
  DashboardScreen che apre l'overlay chat
- HeardStrip: bottone «Apri la conversazione»

- [x] 1. Test: finestra fredda → startVoiceConversation prima di
      sendAndSpeak; finestra calda → nessuna sessione nuova
- [x] 2. Implementa startVoiceConversation + chiamata in _handleRequest
- [x] 3. chatOverlayRequestProvider + listener DashboardScreen
- [x] 4. HeardStrip: bottone apri conversazione (test: bump provider)
- [x] 5. Gate + collaudo vivo + push
