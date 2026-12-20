/// I percorsi delle impostazioni che l'app scrive alle persone («avvialo da
/// Impostazioni → Motore»), in un posto solo: una scheda che cambia nome si
/// corregge qui, non in venti frasi sparse fra chat, autopilota, primo
/// avvio, plancia e telefono.
///
/// Il nome dopo «Impostazioni →» è l'etichetta di una delle sei schede: deve
/// restare quella della striscia delle schede (`SettingsTab`,
/// settings_tabs.dart) e della spec
/// `docs/superpowers/specs/2026-11-19-settings-ia-design.md`. Un percorso
/// profondo aggiunge la sezione o il pulsante come li scrive lo schermo.
/// `test/features/settings/settings_paths_guard_test.dart` fissa questi
/// valori e ferma in `lib/` ogni «Impostazioni →» seguito da un nome che non
/// è una scheda (i vecchi «AI» e «Generali», o una sezione senza la sua
/// scheda). Nei commenti il percorso si scrive per esteso, senza costanti.
library;

/// Con cosa ragiona: il motore, i modelli, le immagini, come risponde.
const String kSettingsEngine = 'Impostazioni → Motore';

/// Quanto fa da solo e cosa chiede prima di agire.
const String kSettingsAgent = 'Impostazioni → Agente';

/// Cosa può usare: il web, i server MCP, i progetti, la memoria.
const String kSettingsTools = 'Impostazioni → Strumenti';

/// Come ascolta e come parla.
const String kSettingsVoice = 'Impostazioni → Voce';

/// Quali telefoni sono collegati e cosa fanno.
const String kSettingsDevices = 'Impostazioni → Telefoni';

/// Aspetto, notifiche, avvio, diagnostica, versione.
const String kSettingsSystem = 'Impostazioni → Sistema';

/// I tetti dell'autopilota.
const String kSettingsAutopilot = '$kSettingsAgent → Autopilota';

/// Lunghezza, tempo massimo e ragionamento di ogni uso del modello.
const String kSettingsModelParams = '$kSettingsEngine → Parametri del modello';

/// Prometheus, Grafana e i nomi dei progetti nelle metriche.
const String kSettingsObservability = '$kSettingsSystem → Osservabilità';

/// Il browser dello strumento `browser`.
const String kSettingsBrowser = '$kSettingsTools → Browser';

/// I server MCP collegati e la fiducia di ognuno.
const String kSettingsMcpServers = '$kSettingsTools → Server MCP';

/// Le cartelle in cui l'app cerca i progetti.
const String kSettingsProjectFolders =
    '$kSettingsTools → Cartelle dei progetti';

/// Il pulsante che mostra il QR con cui si collega un telefono.
const String kSettingsLinkPhone = '$kSettingsDevices → «Collega un telefono»';

/// Il modello di ogni agente dei compiti in sfondo (pianificatore, persone).
const String kSettingsAgentModels = '$kSettingsAgent → Modelli per agente';

/// La card del motore, dove si sceglie il modello con cui risponde.
const String kSettingsModels = '$kSettingsEngine → card del motore';

/// Dove si trovano e si scaricano i modelli di Ollama.
const String kSettingsOllamaModels = '$kSettingsEngine → Modelli di Ollama';

/// Chi legge le immagini allegate: il modello di chat quando dichiara di
/// leggerle, o il lettore in Ollama.
const String kSettingsImageReader = '$kSettingsEngine → Leggere le immagini';

/// Il secondo parere sui comandi dell'agente (Rizzo Flow) e la sua
/// prudenza. Sta in Agente, non nella scheda Motore: quella è il motore che
/// risponde.
const String kSettingsDecisionEngine = '$kSettingsAgent → Motore decisioni';
