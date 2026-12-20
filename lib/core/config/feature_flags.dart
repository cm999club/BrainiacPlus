/// Aree dell'app messe DA PARTE, non cancellate.
///
/// Terminale e File manager esistono e compilano, ma non sono finiti al
/// punto da poterci lavorare davvero: tenerli nella barra significava
/// offrire schermate che promettono più di quanto mantengano. Qui vivono
/// spenti finché non tornano ad essere veri. Le Automazioni sono tornate
/// ad esserlo: la loro costante resta qui, accesa.
///
/// **Per riaccenderne una: cambia `false` in `true` qui, e basta.** Tutti
/// gli agganci (barra, rotte, comandi vocali, scheduler, finestre
/// staccate) leggono queste costanti — nessun codice commentato da
/// ritrovare, nessun punto da ricordare.
library;

import '../navigation/navigation_service.dart';

/// Terminale embedded (`lib/features/terminal/`), anche nella finestra
/// staccata.
const bool kTerminalEnabled = false;

/// Automazioni (`lib/features/automation/`): la pagina, l'editor, lo
/// storico E lo scheduler cron. Accese dal 2026-11-03, dopo il redesign
/// (`docs/superpowers/specs/2026-11-03-automations-redesign-design.md`):
/// ora la pagina dice quando ognuna parte, cosa la ferma e com'è andata.
/// Da spento nessuna automazione parte — ed è deliberato: un cron che
/// scatta senza un posto dove vederlo è peggio di un cron che non scatta.
const bool kAutomationsEnabled = true;

/// File manager (`lib/features/file_manager/`), incluso l'ingresso dal
/// dettaglio del disco.
const bool kFileManagerEnabled = false;

/// Workspace V.3D (`lib/features/workspace3d/`): la plancia alternativa
/// in 3D, una stanza col Core al centro che ogni utente costruisce nel
/// tempo. Vive accanto alla plancia, non al suo posto: è una rotta spinta
/// dal menu, e spenta qui sparisce la riga e la rotta. Design:
/// `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`.
const bool kWorkspace3dEnabled = true;

/// Se la scheda [tabIndex] (indici di [NavigationService]) è raggiungibile.
/// Gli indici NON vengono rinumerati quando una scheda sparisce: le
/// costanti di NavigationService restano valide e la barra si limita a
/// non disegnare le voci spente.
bool isTabEnabled(int tabIndex) => switch (tabIndex) {
  NavigationService.tabTerminal => kTerminalEnabled,
  NavigationService.tabAutomation => kAutomationsEnabled,
  NavigationService.tabFiles => kFileManagerEnabled,
  _ => true,
};

/// Come si chiama la scheda, per dirlo a voce quando è messa da parte.
String? shelvedTabName(int tabIndex) => switch (tabIndex) {
  NavigationService.tabTerminal when !kTerminalEnabled => 'Il terminale',
  NavigationService.tabAutomation when !kAutomationsEnabled => 'Le automazioni',
  NavigationService.tabFiles when !kFileManagerEnabled => 'Il file manager',
  _ => null,
};
