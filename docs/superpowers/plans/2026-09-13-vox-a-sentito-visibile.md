# VOX-A — Il sentito è visibile e inviabile

> Spec: ../specs/2026-09-13-vox-voice-chat-loop-design.md (sezione VOX-A).
> Esecuzione inline in automode, TDD, convenzione piani del repo.

Interfacce prodotte (per B/C/D):
- `class HeardEntry { String transcript; bool addressed; DateTime at; }`
- `final ambientHeardProvider = StateProvider<HeardEntry?>`
- `AmbientListeningController.handleHeard(AmbientHeard)` (ex _onHeard,
  visibile per i test) · `Future<bool> sendHeard()` ·
  `sendAndSpeak` iniettabile (default: sendMessageStream + speak)
- `derivePresence(..., {bool voiceAnswering, bool voiceEngaged})`
- widget `HeardStrip` (hud/) montato in _CoreHero

- [x] 1. Test controller: handleHeard pubblica HeardEntry (anche non
      indirizzato); sendHeard no-op onesto senza sentito/vuoto;
      sendHeard invia via sendAndSpeak iniettato → rosso
- [x] 2. Implementa: HeardEntry+provider, refactor _handleRequest,
      sendHeard, sendAndSpeak seam → verde
- [x] 3. Test derivePresence: voiceAnswering→thinking «Sto rispondendo a
      voce», voiceEngaged→linea d'attenzione, priorità sotto gli alert
      → rosso; implementa in jarvis_state.dart → verde
- [x] 4. jarvisPresenceProvider watcha ambientListeningProvider
- [x] 5. Widget test HeardStrip: orecchio off→nulla; ascolto senza
      sentito→suggerimento wake word; sentito→«…»+Invia che chiama
      sendHeard; answering→Invia disabilitato → rosso; implementa → verde
- [x] 6. Monta HeardStrip in _CoreHero (jarvis_dashboard)
- [x] 7. Gate: format+analyze+test completi
- [x] 8. Collaudo vivo: rebuild, riavvio app, log pulito; camminata
      vocale all'utente
- [x] 9. Commit+push+memoria
