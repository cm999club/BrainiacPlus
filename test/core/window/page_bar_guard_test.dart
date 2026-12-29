import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// No runner draws a title bar any more (spec
/// 2026-12-29-barra-unica-design.md): the first row of every page of the
/// computer is the Isola, which carries − ◾ × and the stretch to drag the
/// window by. A page with a header of its own would leave the person with no
/// way to move or close the window, and with a second look for the same row.
void main() {
  /// The Isola, or a widget that is one.
  const bars = ['IslandBar(', 'DashboardIsland(', 'WhatsappPageBar('];

  /// Where a `Scaffold` is not a page of the app's window, and why.
  const notPages = {
    // The app itself: what is shown when no page can be.
    'lib/main.dart',
    // The first-run wizard: `AppTitleBar`, checked below.
    'lib/features/onboarding/screens/setup_wizard_screen.dart',
    // Dialogs that take the whole window when it is small: they have their
    // own way out, and the page is under them.
    'lib/features/automation/widgets/automation_editor.dart',
    'lib/features/dashboard/widgets/new_project/new_project_wizard.dart',
    // Windows of their own, with the system's bar.
    'lib/features/dashboard/screens/agent_runs_window.dart',
    'lib/features/dashboard/screens/system_monitor_window.dart',
    'lib/features/dashboard/screens/document_window.dart',
    'lib/features/dashboard/screens/panel_window.dart',
    'lib/features/dashboard/screens/projects_window.dart',
    // Off (`kTerminalEnabled`, `kFileManagerEnabled`), and dead code.
    'lib/features/terminal/terminal_screen.dart',
    'lib/features/file_manager/file_manager_screen.dart',
    'lib/features/automation/automation_screen.dart',
  };

  /// The phone's face of the app: no window, and Material's own bars.
  bool phone(String path) => path.startsWith('lib/features/phone/');

  String code(String path) =>
      File(path).readAsStringSync().replaceAll(RegExp(r'//[^\n]*'), '');

  final files = [
    for (final entity in Directory('lib').listSync(recursive: true))
      if (entity is File && entity.path.endsWith('.dart'))
        entity.path.replaceAll('\\', '/'),
  ];

  test('every page of the computer has the Isola', () {
    final pages = [
      for (final path in files)
        if (!phone(path) && code(path).contains(RegExp(r'\bScaffold\('))) path,
    ];
    // The scan sees the pages: an empty list would pass in vain.
    expect(pages.length, greaterThan(30));
    final missing = [
      for (final path in pages)
        if (!notPages.contains(path) && !bars.any(code(path).contains)) path,
    ];
    expect(missing, isEmpty, reason: 'pages with no − ◾ ×: $missing');
  });

  test('Material\'s bar is the phone\'s', () {
    // A page that is both puts the Isola on the computer.
    final wrong = [
      for (final path in files)
        if (!phone(path) &&
            code(path).contains(RegExp(r'\bAppBar\(')) &&
            !code(path).contains('IslandBar('))
          path,
    ];
    expect(wrong, isEmpty);
  });

  test('the exceptions are still there', () {
    for (final path in notPages) {
      expect(File(path).existsSync(), isTrue, reason: path);
    }
  });

  test('the first-run wizard has a title bar', () {
    expect(
      code(
        'lib/features/onboarding/screens/setup_wizard_screen.dart',
      ).contains('AppTitleBar('),
      isTrue,
    );
  });
}
