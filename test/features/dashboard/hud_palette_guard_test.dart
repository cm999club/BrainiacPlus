import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The chat and the HUD are one surface: coral is the voice, indigo rest,
/// violet the mind at work, amber and red attention. Raw Material hues in
/// these files are how the chat drifted to purple/blue while the dashboard
/// was coral/indigo.
///
/// I widget della scheda AI sono entrati tardi: la guardia non li vedeva, e
/// lì erano rimasti il riquadro blu iOS degli installati, un altro verde per
/// i consigliati, tre ambre diverse e i fondi dei menu scritti a mano. La
/// scansione è ricorsiva: i widget dei parametri del modello vivono nella
/// sottocartella `model_params/` e la prima versione non li vedeva.
void main() {
  final files = [
    'lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart',
    'lib/features/ai_assistant/widgets/chat/chat_input_bar.dart',
    'lib/features/ai_assistant/widgets/chat/message_bubble.dart',
    'lib/features/ai_assistant/widgets/chat/chat_workspace.dart',
    'lib/features/ai_assistant/widgets/chat/chat_sessions_sidebar.dart',
    // La barra unica: Isola e Binario.
    ...(Directory('lib/core/widgets/bar')
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .where((p) => p.endsWith('.dart'))
        .toList()
      ..sort()),
    'lib/features/settings/screens/tabs/voice_tab.dart',
    'lib/features/settings/screens/tabs/system_tab.dart',
    'lib/features/settings/screens/modern_settings_screen.dart',
    'lib/features/settings/screens/tabs/ai_services_tab.dart',
    // Le pagine dedicate della scheda Motore (la riga del registro sta in
    // widgets/ai, già scandita tutta qui sotto).
    'lib/features/settings/screens/pages/model_params_page.dart',
    'lib/features/settings/screens/pages/engine_log_page.dart',
    // Le schede nate dalla nuova architettura delle impostazioni.
    'lib/features/settings/screens/tabs/agent_tab.dart',
    'lib/features/settings/screens/tabs/tools_tab.dart',
    // Le sezioni e la pagina nuove di Agente e Strumenti.
    'lib/features/settings/widgets/agent/autonomy_section.dart',
    'lib/features/settings/widgets/tools/project_roots_section.dart',
    'lib/features/settings/screens/pages/mcp_servers_page.dart',
    'lib/features/settings/screens/tabs/devices_tab.dart',
    // Il dialogo «Come si parla al Core» della Voce.
    'lib/features/settings/widgets/voice/voice_commands_dialog.dart',
    'lib/features/onboarding/widgets/brain_step.dart',
    'lib/features/onboarding/widgets/voice_step.dart',
    'lib/features/onboarding/widgets/station_step.dart',
    'lib/features/activity/recent_activity_screen.dart',
    // Le pagine della macchina erano il blu, il viola, il verde e
    // l'arancio di iOS, uno per pagina: decorazione, non stato.
    'lib/features/dashboard/screens/cpu_detail_screen.dart',
    'lib/features/dashboard/screens/ram_detail_screen.dart',
    'lib/features/dashboard/screens/gpu_detail_screen.dart',
    'lib/features/dashboard/screens/disk_detail_screen.dart',
    'lib/features/dashboard/widgets/metrics/mount_point_card.dart',
    ...(Directory('lib/features/dashboard/widgets/machine')
        .listSync()
        .whereType<File>()
        .map((f) => f.path)
        .where((p) => p.endsWith('.dart'))
        .toList()
      ..sort()),
    ...(Directory('lib/features/settings/widgets/ai')
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path)
        .where((p) => p.endsWith('.dart'))
        .toList()
      ..sort()),
    // La plancia a widget: la griglia, la cornice e ogni widget, anche
    // quelli che arriveranno nelle sottocartelle.
    ...(Directory('lib/features/dashboard/board')
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path)
        .where((p) => p.endsWith('.dart'))
        .toList()
      ..sort()),
    // Workspace V.3D: la stanza, il suo pittore e ciò che verrà.
    ...(Directory('lib/features/workspace3d')
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path)
        .where((p) => p.endsWith('.dart'))
        .toList()
      ..sort()),
    // Le automazioni rifatte: ogni widget della cartella, anche quelli che
    // arriveranno, e la pagina. Il vecchio `available_templates_widget.dart`
    // no: è codice morto, coi suoi colori di prima, che resta finché l'utente
    // non decide di toglierlo (lo stesso elenco della guardia delle
    // automazioni, `_legacy` in automation_guards_test.dart).
    ...(Directory('lib/features/automation/widgets')
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path)
        .where(
          (p) =>
              p.endsWith('.dart') &&
              !p.endsWith('/available_templates_widget.dart'),
        )
        .toList()
      ..sort()),
    'lib/features/automation/screens/automation_main_screen.dart',
  ];
  final offBrand = RegExp(
    r'Colors\.(purple|purpleAccent|blue|blueAccent|cyan|cyanAccent|orange|'
    r'orangeAccent|redAccent|greenAccent|deepPurple|teal|tealAccent|'
    r'amberAccent)\b|Color\(0xFF4ADE80\)',
  );
  // Le tinte di sistema iOS, l'ambra Material e i fondi scritti a mano: per
  // ora solo nelle impostazioni, dove sono stati trovati e tolti.
  final systemHues = RegExp(
    r'AppColors\.system(Blue|Green|Orange)\b|Colors\.amber\b|'
    r'Color\(0xFF(1a1a2e|141428|4CAF50)\)',
  );

  test('the guard sees the board', () {
    expect(files, contains('lib/features/dashboard/board/board_grid.dart'));
  });

  test('the guard sees the automations', () {
    expect(
      files,
      containsAll([
        'lib/features/automation/widgets/automation_row.dart',
        'lib/features/automation/widgets/automation_editor.dart',
        'lib/features/automation/screens/automation_main_screen.dart',
      ]),
    );
    expect(
      files,
      isNot(
        contains(
          'lib/features/automation/widgets/available_templates_widget.dart',
        ),
      ),
    );
  });

  test('the guard sees the AI widgets', () {
    expect(
      files,
      contains(
        'lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart',
      ),
    );
    // Nelle sottocartelle, non solo nel primo livello.
    expect(
      files,
      contains(
        'lib/features/settings/widgets/ai/model_params/param_controls.dart',
      ),
    );
  });

  for (final path in files) {
    test('$path uses HudTheme tokens, not raw Material hues', () {
      final hits = [
        for (final (i, line) in File(path).readAsLinesSync().indexed)
          if (offBrand.hasMatch(line) ||
              ((path.startsWith('lib/features/settings/') ||
                      _machinePage(path) ||
                      _automations(path)) &&
                  systemHues.hasMatch(line)))
            '${i + 1}: ${line.trim()}',
      ];
      expect(hits, isEmpty);
    });
  }
}

bool _machinePage(String path) =>
    path.contains('_detail_screen.dart') ||
    path.contains('/widgets/machine/') ||
    path.endsWith('mount_point_card.dart');

/// Le automazioni rifatte non hanno le tinte di sistema: «Solo HudTheme
/// (niente iOS system*)», spec 2026-11-03.
bool _automations(String path) => path.startsWith('lib/features/automation/');
