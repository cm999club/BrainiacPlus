import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Le impostazioni parlano con una sola famiglia di icone: Lucide, da
/// AppIcons. Prima i widget della scheda AI mescolavano glifi Material
/// (copia, radio, freccia del menu) alle icone Lucide delle intestazioni,
/// con tratti e pesi diversi sulla stessa riga.
///
/// La guardia copre tutto lib/features/settings: prima solo i widget
/// condivisi e la scheda Voce, mentre Generali (oggi Sistema) e la X della
/// testata restavano Material accanto ai pulsanti Lucide.
void main() {
  // «AppIcons.» non corrisponde: dentro la parola non c'è un confine.
  final material = RegExp(r'\bIcons\.');
  final files =
      Directory('lib/features/settings')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .map((f) => f.path)
          .toList()
        ..sort();

  test('the guard sees the AI widgets, every tab and the shell', () {
    expect(
      files,
      containsAll([
        'lib/features/settings/widgets/ai/engine_deck/engine_big_card.dart',
        'lib/features/settings/screens/tabs/voice_tab.dart',
        'lib/features/settings/screens/tabs/system_tab.dart',
        'lib/features/settings/screens/tabs/ai_services_tab.dart',
        // Le pagine e la riga del registro nate dalla scheda Motore.
        'lib/features/settings/screens/pages/model_params_page.dart',
        'lib/features/settings/screens/pages/engine_log_page.dart',
        'lib/features/settings/widgets/ai/engine_log_link_row.dart',
        'lib/features/settings/screens/tabs/agent_tab.dart',
        'lib/features/settings/screens/tabs/tools_tab.dart',
        'lib/features/settings/screens/tabs/devices_tab.dart',
        'lib/features/settings/widgets/voice/voice_commands_dialog.dart',
        'lib/features/settings/screens/pages/settings_subpage.dart',
        'lib/features/settings/screens/pages/mcp_servers_page.dart',
        'lib/features/settings/widgets/agent/autonomy_section.dart',
        'lib/features/settings/widgets/tools/project_roots_section.dart',
        'lib/features/settings/screens/modern_settings_screen.dart',
      ]),
    );
  });

  for (final path in files) {
    test('$path uses AppIcons (Lucide), not Material Icons', () {
      final hits = [
        for (final (i, line) in File(path).readAsLinesSync().indexed)
          if (material.hasMatch(line)) '${i + 1}: ${line.trim()}',
      ];
      expect(hits, isEmpty);
    });
  }
}
