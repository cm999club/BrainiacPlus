import 'dart:io';

import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/widgets/bar/core_elsewhere.dart';
import 'package:brainiac_plus/core/widgets/bar/rail_frame.dart';
import 'package:brainiac_plus/features/companion/core_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/bar_bench.dart';

/// One Core only (the user's rule of 2026-12-29): on the desktop, or else in
/// the Binario; a page draws it only when neither is there.
void main() {
  Future<bool> elsewhere(
    WidgetTester tester, {
    required bool outside,
    required bool bar,
  }) async {
    final shell = ShellHandle(
      selectTab: (_, {settingsTab}) {},
      goHome: () {},
      openChat: () {},
      route: () => null,
    );
    if (bar) NavigationService().attachShell(shell);
    addTearDown(() => NavigationService().detachShell(shell));
    late bool said;
    final app = MaterialApp(
      home: Builder(
        builder: (context) => RailFrame(
          route: ModalRoute.of(context)! as PageRoute<dynamic>,
          child: Consumer(
            builder: (context, ref, _) {
              said = coreElsewhere(context, ref);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...barOverrides(),
          coreOutsideProvider.overrideWithValue(outside),
        ],
        child: bar ? BarHost(child: app) : app,
      ),
    );
    await tester.pump();
    return said;
  }

  testWidgets('on the desktop: no page draws one', (tester) async {
    expect(await elsewhere(tester, outside: true, bar: false), isTrue);
  });

  testWidgets('in the Binario: no page draws one', (tester) async {
    expect(await elsewhere(tester, outside: false, bar: true), isTrue);
  });

  testWidgets('nowhere else: the page draws it', (tester) async {
    expect(await elsewhere(tester, outside: false, bar: false), isFalse);
  });

  test('every page that can draw the Core asks first', () {
    for (final page in [
      'lib/features/dashboard/dashboard_screen.dart',
      'lib/features/dashboard/screens/project_detail_screen.dart',
      'lib/features/dashboard/board/board_grid.dart',
      'lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart',
      'lib/features/workspace3d/screens/workspace3d_screen.dart',
    ]) {
      expect(
        File(page).readAsStringSync(),
        contains('coreElsewhere(context, ref)'),
        reason: page,
      );
    }
  });
}
