import 'dart:async';

import 'package:brainiac_plus/features/dashboard/widgets/hud/dashboard_shortcuts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('every listed shortcut reaches its action', (tester) async {
    final hits = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: CallbackShortcuts(
          bindings: dashboardShortcuts(
            focusComposer: () => hits.add('composer'),
            openChats: () => hits.add('chats'),
            openSidebar: () => hits.add('sidebar'),
            closeChat: () => hits.add('close'),
            openAgents: () => hits.add('agents'),
            openSettings: () => hits.add('settings'),
            customize: () => hits.add('customize'),
            showHelp: () => hits.add('help'),
            newProject: () => hits.add('new'),
          ),
          child: const Focus(autofocus: true, child: SizedBox()),
        ),
      ),
    );
    await tester.pump();

    Future<void> press(List<LogicalKeyboardKey> keys) async {
      for (final k in keys) {
        await tester.sendKeyDownEvent(k);
      }
      for (final k in keys.reversed) {
        await tester.sendKeyUpEvent(k);
      }
    }

    const ctrl = LogicalKeyboardKey.controlLeft;
    const shift = LogicalKeyboardKey.shiftLeft;
    await press([ctrl, LogicalKeyboardKey.keyK]);
    await press([ctrl, LogicalKeyboardKey.keyL]);
    await press([ctrl, LogicalKeyboardKey.keyB]);
    await press([ctrl, shift, LogicalKeyboardKey.keyA]);
    await press([ctrl, LogicalKeyboardKey.comma]);
    await press([ctrl, shift, LogicalKeyboardKey.keyP]);
    await press([ctrl, LogicalKeyboardKey.slash]);
    await press([LogicalKeyboardKey.escape]);
    await press([ctrl, LogicalKeyboardKey.keyN]);

    expect(hits, [
      'composer',
      'chats',
      'sidebar',
      'agents',
      'settings',
      'customize',
      'help',
      'close',
      'new',
    ]);
  });

  testWidgets('Ctrl+J apre le automazioni quando la shell lo lega, e non '
      'esiste quando non lo lega (area spenta)', (tester) async {
    Future<List<String>> pressCtrlJ({required bool bound}) async {
      final hits = <String>[];
      void hit() => hits.add('other');
      await tester.pumpWidget(
        MaterialApp(
          home: CallbackShortcuts(
            bindings: dashboardShortcuts(
              focusComposer: hit,
              openChats: hit,
              openSidebar: hit,
              closeChat: hit,
              openAgents: hit,
              openSettings: hit,
              customize: hit,
              showHelp: hit,
              newProject: hit,
              openAutomations: bound ? () => hits.add('automations') : null,
            ),
            child: const Focus(autofocus: true, child: SizedBox()),
          ),
        ),
      );
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      return hits;
    }

    expect(await pressCtrlJ(bound: true), ['automations']);
    expect(await pressCtrlJ(bound: false), isEmpty);
  });

  test('il foglio promette Ctrl+J «Automazioni» solo con l\'area accesa', () {
    final on = dashboardShortcutEntries(automations: true);
    final off = dashboardShortcutEntries(automations: false);

    expect(on, contains(automationsShortcut));
    expect(automationsShortcut, (keys: 'Ctrl+J', action: 'Automazioni'));
    expect(off, isNot(contains(automationsShortcut)));
    expect(off.any((e) => e.keys == 'Ctrl+J'), isFalse);
    // Il resto non cambia: l'area aggiunge una riga, non ne toglie.
    expect([
      for (final e in on)
        if (e != automationsShortcut) e,
    ], off);
    // Nessun tasto è promesso due volte.
    expect(on.map((e) => e.keys).toSet(), hasLength(on.length));
  });

  testWidgets('the help dialog lists every shortcut', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showShortcutsHelp(context),
            child: const Text('aiuto'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('aiuto'));
    await tester.pumpAndSettle();
    for (final entry in dashboardShortcutList) {
      // Ctrl+Z is there twice: on the board and in the chat.
      expect(find.text(entry.keys), findsWidgets);
    }
    await tester.tap(find.text('Chiudi'));
    await tester.pumpAndSettle();
    expect(find.text('Scorciatoie da tastiera'), findsNothing);
  });

  testWidgets('the help sheet writes ⌘ on a Mac', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );
    unawaited(showShortcutsHelp(page));
    await tester.pumpAndSettle();
    expect(find.text('⌘N'), findsOneWidget);
    expect(find.text('⇧⌘P'), findsOneWidget);
    expect(find.textContaining('Ctrl'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
