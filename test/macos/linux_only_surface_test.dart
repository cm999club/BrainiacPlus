// The Linux-only surface of lib/: for each marker, the files that use it
// today. A port to macOS removes a file from its set; a new file that needs
// a marker is added here on purpose, never by accident.
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_script_sandbox.dart';
import 'package:flutter_test/flutter_test.dart';

const linuxOnlySurface = <String, Set<String>>{
  '/usr/bin/': {
    // Le dipendenze (28/12/2026): apt e systemctl, e df e tar per gli archivi
    // scaricati, solo sul ramo Linux; su macOS passa Homebrew, su Windows
    // winget. Il probe riconosce i finti git e python3 di macOS.
    'lib/core/platform/system_installer.dart',
    'lib/core/platform/tool_download_installer.dart',
    'lib/core/platform/dependency_probe.dart',
    // I servizi del primo avvio: ogni sistema ha il suo ramo (Mac: open e
    // ditto; Windows: winget), quello Linux passa da pkexec, make e docker.
    'lib/core/setup/io/setup_machine.dart',
    // Gli script del ramo Linux: PATH fisso di root, e l'entrypoint che gira
    // nel contenitore di ComfyUI.
    'lib/core/setup/setup_scripts.dart',
    // Ha già i rami macOS e Windows: il percorso Linux è uno dei candidati.
    'lib/core/browser/dedicated_chrome.dart',
    'lib/core/platform/docker_locator.dart',
    'lib/core/services/ollama_install.dart',
    'lib/core/platform/package_app_index.dart',
    'lib/core/platform/package_service.dart',
    // Il cestino: /usr/bin/trash e osascript sono il ramo macOS; Linux ha
    // gio e Windows il Cestino da PowerShell.
    'lib/core/platform/system_trash.dart',
    // ComfyUI in Docker (spec 2026-11-23-image-engine-deck, §8.1): /usr/bin/docker o /usr/local/bin/docker; senza nessuno dei due la card dà i comandi da copiare.
    'lib/core/image_engine/io/comfy_container.dart',
    // Docker of the system for the personal OpenWA (spec 2026-12-10).
    'lib/core/whatsapp/io/openwa_container.dart',
    'lib/core/services/audio_source.dart',
    // Aggiornamento dall'app (2026-12-21): pkexec, apt-get, bash e sh per
    // .deb e .tar.gz di Linux. Su macOS e Windows il controllo non parte
    // (installKindOf dà manual) e non c'è il dialogo di chiusura.
    'lib/core/app_update/io/app_updater.dart',
    // Il ramo macOS stesso: /usr/bin/perl fa da setsid, che lì non c'è.
    'lib/core/services/scaffold_runner.dart',
    'lib/core/services/device_link/link_identity.dart',
    'lib/core/services/nullmotion/nullmotion_setup.dart',
    // Ollama come servizio di sistema (spec 2026-11-21-engine-deck, §5.4):
    // systemctl, pkexec e journalctl. Fuori da Linux l'unità risulta
    // mancante e la pagina non offre Avvia, Ferma e Riavvia.
    'lib/core/services/ollama_service_control.dart',
    // nvidia-smi cercato nelle cartelle di sistema di Linux (PR #37): il
    // lettore lo crea solo su Linux, su macOS legge AppleGpuReader.
    'lib/core/services/nvidia_gpu_metrics.dart',
    // I programmi a cui l'app dà un segreto devono essere di root (revisione
    // di 7a8aa9c6, vault-6): lo legge /usr/bin/stat con la sintassi GNU o
    // uutils (`-c '%u %a'`). La stat di macOS vuole `-f`: lì il controllo
    // risponde no, e age, dd, gh e chmod risultano mancanti.
    'lib/core/services/trusted_tools.dart',
    'lib/core/services/voice_input_service.dart',
    'lib/core/services/voice_output_service.dart',
    'lib/features/ai_assistant/mcp/mcp_launch_path.dart',
    'lib/features/ai_assistant/mcp/mcp_script_sandbox.dart',
    // bubblewrap dei comandi `run` (Task B1c): fuori da Linux il provider
    // dà null e `run` va senza sandbox, con la sola guardia lessicale.
    'lib/features/ai_assistant/services/run_sandbox.dart',
    // Lo strumento `computer` (spec 2026-12-16-core-companion): python3 per
    // l'aiuto AT-SPI e bash per `shell`. Le mani sono nell'estensione GNOME:
    // fuori da Linux l'interruttore non accende niente.
    'lib/features/ai_assistant/services/computer_tool.dart',
    'lib/features/ai_assistant/vault/vault_privacy.dart',
    'lib/features/craft_apps/craft_mcp.dart',
    'lib/features/craft_apps/craft_suite_service.dart',
    'lib/features/terminal/services/command_guard.dart',
    // Le traduzioni generate da gen-l10n: il messaggio «Manca Python 3
    // (/usr/bin/python3)» di Heretic. Solo testo.
    'lib/l10n/app_localizations.dart',
    'lib/l10n/app_localizations_en.dart',
    'lib/l10n/app_localizations_es.dart',
    'lib/l10n/app_localizations_it.dart',
    'lib/l10n/app_localizations_pt.dart',
    'lib/l10n/app_localizations_zh.dart',
    // gsettings e gnome-extensions (spec 2026-12-07): la sezione ESTENSIONI
    // si mostra solo con GNOME Shell sul sistema.
    'lib/core/services/desktop/gnome_extension.dart',
    // Heretic (spec 2026-12-05): python3 di sistema per il suo venv.
    'lib/core/heretic/heretic_install.dart',
    // Lophius (spec 2026-12-22): python3 di sistema; Mac e Windows hanno le
    // loro cartelle in lophiusPythonCandidates.
    'lib/core/lophius/lophius.dart',
    // Strumenti SEO (spec 2026-12-14): docker, python3, tar e lychee nelle
    // cartelle di sistema; senza, la card li dà come mancanti.
    'lib/core/seo/io/seo_machine.dart',
    // «Importa gli accessi da Chrome» (spec 2026-12-06): chmod della copia
    // privata; la decifratura sta nel runner Linux (libsecret).
    'lib/core/webview/chrome_logins.dart',
    // Il Chrome di tutti i giorni aperto dal globo della chat: i nomi dei
    // binari di Linux; su un Mac nessuno risponde e la card lo dice.
    'lib/core/browser/browser_opener.dart',
    // Non solo Linux: i lettori della macchina su macOS (sysctl, vm_stat,
    // ps, df del sistema base, per percorso assoluto).
    'lib/core/services/macos_metrics.dart',
    // Only for a tool that apt installed; brew and winget have their own way.
    'lib/features/dashboard/console/project_sdks.dart',
  },
  '/proc/': {
    // bubblewrap dei comandi `run`: `--proc /proc` nel suo namespace dei
    // processi, e i test che lo provano. Fuori da Linux non c'è sandbox.
    'lib/features/ai_assistant/services/run_sandbox.dart',
    // Descrittori POSIX via libc (open O_EXCL, fchmod, readlink di
    // /proc/self/fd): il writer dei file di .brainiac e il kit del marchio.
    // Fuori da Linux e Android si torna al nome casuale di prima, senza
    // cartella privata né controllo del descrittore.
    'lib/core/services/posix_fd.dart',
    // closeOrphanGateway: trova il gateway orfano da /proc/net/tcp. Fuori da
    // Linux il file manca e la funzione dice solo se la porta è libera.
    'lib/core/gateway/gateway_process.dart',
    'lib/core/platform/linux_platform.dart',
    // La finestra aperta di un'app ArtCraft (2026-12-28): /proc/net/tcp dice
    // se l'agente ci è collegato. Le app sono solo Linux; altrove il file
    // manca e la card non dice dove sta lavorando.
    'lib/features/craft_apps/craft_window_link.dart',
    'lib/core/services/ambient_listening.dart',
    'lib/core/services/ds4_binary_info.dart',
    'lib/core/services/system_metrics_service.dart',
    'lib/features/ai_assistant/vault/vault_lock.dart',
    'lib/features/dashboard/controllers/machine_history_provider.dart',
    'lib/features/dashboard/controllers/machine_probes_provider.dart',
    'lib/features/dashboard/machine/disk_io_probe.dart',
    'lib/features/dashboard/machine/disk_security.dart',
    'lib/features/dashboard/machine/gpu_process_probe.dart',
    'lib/features/dashboard/machine/process_risk.dart',
    'lib/features/dashboard/machine/swap_probe.dart',
    // Le schede delle immagini (spec 2026-11-20-images-settings): la RAM
    // della macchina e la porta di ComfyUI. Fuori da Linux il file manca:
    // la RAM resta «non letta», la porta non è esposta.
    'lib/core/model_catalog/io/machine_probe.dart',
    'lib/core/model_catalog/io/port_exposure_reader.dart',
    // Pressione e kernel della pagina della macchina (/proc/pressure,
    // /sys/kernel): fuori da Linux la sonda risponde «non letto».
    'lib/features/dashboard/machine/kernel_probe.dart',
    // Heretic: riconosce il suo processo da /proc/<pid>/cmdline.
    'lib/core/heretic/io/heretic_process.dart',
    // The /proc of Git Bash, on Windows.
    'lib/core/platform/process_tree.dart',
  },
  '/sys/': {
    // Le traduzioni generate da gen-l10n: solo testo delle pagine che
    // spiegano la macchina, nessun accesso.
    'lib/l10n/app_localizations.dart',
    'lib/l10n/app_localizations_en.dart',
    'lib/l10n/app_localizations_es.dart',
    'lib/l10n/app_localizations_it.dart',
    'lib/l10n/app_localizations_pt.dart',
    'lib/l10n/app_localizations_zh.dart',
    // bubblewrap dei comandi `run`: legge /proc/sys/user/max_user_namespaces
    // per sapere se i namespace utente sono spenti. Fuori da Linux non c'è
    // sandbox.
    'lib/features/ai_assistant/services/run_sandbox.dart',
    'lib/core/services/gpu_detection_service.dart',
    'lib/core/services/gpu_metrics_service.dart',
    'lib/core/services/system_metrics_service.dart',
    'lib/features/dashboard/machine/gpu_process_probe.dart',
    'lib/features/dashboard/screens/gpu_detail_screen.dart',
    // Vedi la voce in «/proc/».
    'lib/features/dashboard/machine/kernel_probe.dart',
  },
  'pkexec': {
    // Solo nel ramo Linux dei servizi del primo avvio.
    'lib/core/setup/io/setup_machine.dart',
    // Aggiornamento del .deb (vedi la voce in «/usr/bin/»); app_update.dart
    // lo nomina solo nei commenti.
    'lib/core/app_update/app_update.dart',
    'lib/core/app_update/io/app_updater.dart',
    // La card dei comandi colora di rosso parole come «pkexec»: solo testo.
    'lib/features/ai_assistant/widgets/chat/approval_look_view.dart',
    'lib/core/platform/package_service.dart',
    'lib/core/services/local_ai_installer.dart',
    // Avvia, Ferma e Riavvia di ollama.service: vedi la voce in «/usr/bin/».
    'lib/core/services/ollama_service_control.dart',
    'lib/features/ai_assistant/controllers/ai_chat_controller.dart',
    'lib/features/ai_assistant/models/execution_policy.dart',
    'lib/features/ai_assistant/services/agent_tool_executor.dart',
    'lib/features/settings/screens/tabs/ai_services_tab.dart',
    'lib/features/terminal/services/command_guard.dart',
    'lib/features/terminal/services/legacy_command_guard.dart',
  },
  'flatpak': {
    // Dove un'app ArtCraft in Flatpak scrive la sua porta per gli agenti.
    'lib/features/craft_apps/craft_window_link.dart',
    // Dove ogni app ArtCraft tiene il permesso per gli agenti: le app si
    // avviano da qui solo su Linux, altrove il server resta com'è.
    'lib/features/craft_apps/craft_window_doors.dart',
    // Il comando del progetto 3D cerca Blender: ha i rami dei tre sistemi.
    'lib/core/project_recipes/sculta3d_files.dart',
    // Le traduzioni generate da gen-l10n: solo testo.
    'lib/l10n/app_localizations.dart',
    'lib/l10n/app_localizations_en.dart',
    'lib/l10n/app_localizations_es.dart',
    'lib/l10n/app_localizations_it.dart',
    'lib/l10n/app_localizations_pt.dart',
    'lib/l10n/app_localizations_zh.dart',
    // Il suggerimento per i programmi col loro sandbox dentro `run`: flatpak
    // non parte lì. Solo testo.
    'lib/features/ai_assistant/services/run_sandbox.dart',
    'lib/features/craft_apps/widgets/craft_launcher_panel.dart',
    'lib/core/platform/app_icon_lookup.dart',
    'lib/core/platform/package_app_index.dart',
    'lib/features/packages/controllers/package_controller.dart',
    'lib/features/packages/packages_screen.dart',
    'lib/core/platform/package_service.dart',
    'lib/features/ai_assistant/controllers/ai_chat_controller.dart',
    'lib/features/ai_assistant/services/agent_registry.dart',
    'lib/features/ai_assistant/services/agent_tool_executor.dart',
    'lib/features/ai_assistant/vault/obsidian_app.dart',
    'lib/features/ai_assistant/vault/vault_exporter.dart',
    'lib/features/ai_assistant/vault/vault_sync.dart',
    'lib/features/ai_assistant/vault/widgets/vault_settings_card.dart',
    'lib/features/craft_apps/craft_apps_screen.dart',
    'lib/features/craft_apps/craft_context_block.dart',
    'lib/features/craft_apps/craft_context_sync.dart',
    'lib/features/craft_apps/craft_launcher_discovery.dart',
    'lib/features/craft_apps/craft_launcher_files.dart',
    'lib/features/craft_apps/craft_mcp.dart',
    'lib/features/craft_apps/craft_mcp_controller.dart',
    // Solo il nome della finestra di un'app ArtCraft, per l'estensione GNOME.
    'lib/features/ai_assistant/tool_activity/window_pointer.dart',
    'lib/features/craft_apps/craft_suite.dart',
    'lib/features/craft_apps/craft_suite_provider.dart',
    'lib/features/craft_apps/craft_suite_service.dart',
    'lib/features/craft_apps/widgets/craft_app_card.dart',
    'lib/features/craft_apps/widgets/project_craft_card.dart',
    'lib/features/craft_apps/widgets/project_craft_panel.dart',
    'lib/features/dashboard/widgets/new_project/craft_apps_picker.dart',
    'lib/features/dashboard/widgets/new_project/step_plan.dart',
  },
  'xdg-open': {
    'lib/core/platform/system_open.dart',
    'lib/features/ai_assistant/vault/obsidian_app.dart',
  },
  'pw-record': {
    // La mappa delle dipendenze: la riga compare solo su Linux.
    'lib/core/platform/dependencies.dart',
    // Solo nel ramo Linux dei servizi del primo avvio.
    'lib/core/setup/io/setup_machine.dart',
    'lib/core/services/ambient_listening.dart',
    'lib/core/services/audio_source.dart',
    'lib/core/services/voice_input_service.dart',
    'lib/features/settings/screens/tabs/voice_tab.dart',
  },
  'rocm-smi': {
    'lib/core/services/gpu_detection_service.dart',
    'lib/core/services/gpu_metrics_service.dart',
  },
};

Iterable<File> _dartFilesUnder(String root) => Directory(root)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));

void main() {
  test('no new Linux-only code without saying so', () {
    final files = _dartFilesUnder('lib').toList();
    for (final MapEntry(key: marker, value: allowed)
        in linuxOnlySurface.entries) {
      final found = files
          .where((f) => f.readAsStringSync().contains(marker))
          .map((f) => f.path)
          .toSet();
      expect(
        found.difference(allowed),
        isEmpty,
        reason:
            '«$marker» in un file nuovo: aggiungi il ramo macOS o la voce qui',
      );
    }
  });

  test('the MCP script sandbox is not offered without bwrap', () {
    expect(
      BwrapPythonSandbox.availableAt(bwrap: '/nonexistent/bwrap'),
      isFalse,
    );
  });
}
