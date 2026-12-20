import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// On Linux the runner hides GTK's bar (spec
/// 2026-11-06-app-title-bar-design.md): a page whose header is not an
/// `AppTitleBar` has no − □ ×, and no stretch to drag the window by. Every
/// page header starts with the hamburger — `SidebarButton` on the tab bars,
/// `PageNavCluster` on the pushed pages — so a file that builds one of them
/// builds an `AppTitleBar` too.
void main() {
  /// Where the hamburger is defined or composed, not a page header.
  const notPages = {
    'lib/core/widgets/sidebar_button.dart',
    'lib/core/widgets/page_nav.dart',
  };

  /// Pages whose header has no hamburger, and still is the title bar.
  const alsoPages = [
    'lib/features/onboarding/screens/setup_wizard_screen.dart',
  ];

  String code(File file) =>
      file.readAsStringSync().replaceAll(RegExp(r'//[^\n]*'), '');

  test('every page header with the hamburger is the window title bar', () {
    final missing = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (notPages.contains(path)) continue;
      final source = code(entity);
      final hasHamburger =
          source.contains('SidebarButton(') ||
          source.contains('PageNavCluster(');
      if (hasHamburger && !source.contains('AppTitleBar(')) missing.add(path);
    }
    expect(missing, isEmpty, reason: 'headers with no − □ ×: $missing');
  });

  test('the first-run wizard has the title bar too', () {
    for (final path in alsoPages) {
      expect(code(File(path)).contains('AppTitleBar('), isTrue, reason: path);
    }
  });
}
