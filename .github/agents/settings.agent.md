# ⚙️ Settings Agent

**Dominio**: `lib/features/settings/`

---

## 🎯 Responsabilità

- Le impostazioni dell'app: tre schede, **AI**, **Voce**, **Generali**
  (`settings_tabs.dart`). È la scheda 4 della shell (`DashboardScreen`),
  non una rotta: si torna alla plancia col marchio, la X o Esc
  (`core/navigation/go_home.dart`).
- Motore AI locale: preset ollama / ds4 / llamacpp (Qwen) / custom, avvio e
  arresto di DS4, Qwen e Rizzo Flow, log dei server, modello per agente,
  server MCP, osservabilità (Prometheus, OTLP).
- Voce: microfono, trascrizione (whisper), voce del Core (piper), telefono
  come microfono, orecchio sempre aperto.
- Generali: notifiche, avvio al login, tour iniziale.

I «Servizi collegati» (social) sono stati tolti il 2026-10-01: il test di
connessione era simulato e i token finivano in chiaro. Non esistono più
OAuth né token social nell'app.

---

## 📁 Files

```
lib/features/settings/
├── settings_tabs.dart                 # indici delle 3 schede
├── models/
│   ├── extended_settings.dart         # ExtendedAppSettings (tutto ciò che si salva)
│   └── autonomy_level.dart
├── services/
│   ├── extended_settings_storage.dart # SharedPreferences 'extended_app_settings' + scrub retiredKeys
│   ├── endpoint_validator.dart
│   └── model_catalog.dart
├── providers/                         # extended_settings, llm_client, ds4, local_server,
│                                      # engine_controller (avvio/arresto/riavvio dei motori),
│                                      # decision_engine, voice_status, ambient_ear_toggle
├── screens/
│   ├── modern_settings_screen.dart    # top bar col marchio + schede
│   └── tabs/{ai_services,voice,preferences}_tab.dart
└── widgets/ai/                        # engine_deck/ (card grande e piccole del motore),
                                       # engine_lifecycle_actions, local_server_controls,
                                       # decision_engine_card, ds4_log_panel,
                                       # mcp_servers_section, …
```

---

## 🛡️ Security Notes

- **Nessun token social.** `ExtendedSettingsStorage.load` cancella dal disco
  le credenziali dei servizi tolti (`retiredKeys`) la prima volta che le
  trova. Se un'integrazione tornerà, i segreti vanno in
  `flutter_secure_storage`, mai in `ExtendedAppSettings`.
- I comandi dei server locali (`ds4ctl`, `qwenctl`, `rizzoctl`) partono da
  un percorso fisso con verbi da un enum chiuso, senza shell.
- **Ollama come root**: è il servizio di sistema `ollama.service`, avviato,
  fermato e riavviato solo da `OllamaServiceControl`
  (`lib/core/services/ollama_service_control.dart`) con argomenti fissi,
  `/usr/bin/pkexec /usr/bin/systemctl start|stop|restart ollama.service`, mai
  `runInShell` (non `local_ai_installer.dart`, che resta solo per installare
  e aggiornare Ollama). Lo chiama soltanto `EngineController`
  (`providers/engine_controller.dart`); l'ultima parola è la finestra della
  password di sistema.
- Gli endpoint AI sono solo loopback (vedi `.claude/CLAUDE.md`).

---

## 📖 Esempio Uso

```dart
// Leggi
final settings = ref.watch(extendedSettingsProvider);

// Aggiorna (persiste da solo)
ref
    .read(extendedSettingsProvider.notifier)
    .setSettings(settings.copyWith(aiBackendPreset: 'llamacpp'));
```
