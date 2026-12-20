// Edit mode from the shell: Ctrl+Shift+P and the sidebar open it (closing the
// chat; from a pushed page the sidebar goes back to the board first), Esc
// leaves it before anything else, opening the chat, another tab or a pushed
// page leaves it and writes a drag still waiting for its debounce, and the
// shortcuts keep answering once it is gone.
//
// Linux, the platform the app runs on: there the chat takes the cursor when
// it opens, so closing it under edit mode (or «Fine» leaving the tree with
// the focus on it) must leave the focus where the shell's shortcuts still
// hear it.
import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/widgets/app_sidebar.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_workspace.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/dashboard/board/board_grid.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/controllers/chat_overlay_request_provider.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dashboard_fakes.dart';

/// The shell at 1440×900 with every outside reader faked.
Future<ProviderContainer> _pumpShell(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(
    overrides: [
      ...dashboardShellOverrides(),
      // The sidebar's footer asks the backend: not from a widget test.
      backendStatusProvider.overrideWith(
        (ref) async => (primary: true, fallback: null),
      ),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: DashboardScreen()),
    ),
  );
  await tester.pump();
  return container;
}

/// A frame, then long enough for the chat, the sidebar or a switch to land.
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
  for (final k in keys) {
    await tester.sendKeyDownEvent(k);
  }
  for (final k in keys.reversed) {
    await tester.sendKeyUpEvent(k);
  }
  await _settle(tester);
}

/// Takes the shell down inside the body: the binding checks for pending
/// timers before tearDown callbacks run.
Future<void> _drain(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(const SizedBox());
  container.dispose();
  await tester.pump(const Duration(minutes: 3));
}

const _ctrl = LogicalKeyboardKey.controlLeft;
const _shift = LogicalKeyboardKey.shiftLeft;

void main() {
  testWidgets(
    'Ctrl+Shift+P closes the chat and opens edit mode; Esc leaves edit mode '
    'before anything else',
    (tester) async {
      final container = await _pumpShell(tester);

      await _press(tester, [_ctrl, LogicalKeyboardKey.keyL]);
      expect(find.byType(ChatWorkspace), findsOneWidget);

      await _press(tester, [_ctrl, _shift, LogicalKeyboardKey.keyP]);
      expect(find.text('Fine'), findsOneWidget);
      expect(find.byType(ChatWorkspace), findsNothing);

      await _press(tester, [LogicalKeyboardKey.escape]);
      expect(find.text('Fine'), findsNothing);
      expect(container.read(boardEditModeProvider), isFalse);
      expect(find.byType(BoardGrid), findsOneWidget);
      expect(find.byType(ChatWorkspace), findsNothing);

      await _drain(tester, container);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('after «Fine» from the keyboard the shortcuts still answer', (
    tester,
  ) async {
    final container = await _pumpShell(tester);

    await _press(tester, [_ctrl, _shift, LogicalKeyboardKey.keyP]);
    Focus.of(tester.element(find.text('Fine'))).requestFocus();
    await tester.pump();
    await _press(tester, [LogicalKeyboardKey.enter]);
    expect(container.read(boardEditModeProvider), isFalse);

    // «Fine» left the tree with the focus on it.
    await _press(tester, [_ctrl, LogicalKeyboardKey.keyL]);
    expect(find.byType(ChatWorkspace), findsOneWidget);

    await _drain(tester, container);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('opening the chat leaves edit mode', (tester) async {
    final container = await _pumpShell(tester);
    container.read(boardEditModeProvider.notifier).state = true;
    await _settle(tester);
    expect(find.text('Fine'), findsOneWidget);

    container.read(chatOverlayRequestProvider.notifier).state++;
    await _settle(tester);

    expect(container.read(boardEditModeProvider), isFalse);
    expect(find.byType(ChatWorkspace), findsOneWidget);

    await _drain(tester, container);
  });

  testWidgets('the sidebar «Personalizza plancia» enters edit mode', (
    tester,
  ) async {
    final container = await _pumpShell(tester);

    await _press(tester, [_ctrl, LogicalKeyboardKey.keyB]);
    // The row of the sidebar: «Azioni rapide» on the board has a button of
    // the same name.
    await tester.tap(
      find.descendant(
        of: find.byType(AppSidebar),
        matching: find.text('Personalizza plancia'),
      ),
    );
    await _settle(tester);

    expect(find.text('Fine'), findsOneWidget);
    expect(container.read(boardEditModeProvider), isTrue);

    await _drain(tester, container);
  });

  testWidgets('from a pushed page «Personalizza plancia» goes back to the '
      'board, then enters edit mode', (tester) async {
    final container = await _pumpShell(tester);
    await _pushPage(tester);

    await tester.tap(find.text('Apri il menu'));
    await _settle(tester);
    await tester.tap(find.text('Personalizza plancia'));
    await _settle(tester);
    // A popped page leaves the tree on the frame after its exit ends.
    await tester.pump();

    expect(find.text('Pagina spinta'), findsNothing);
    expect(find.text('Fine'), findsOneWidget);
    expect(container.read(boardEditModeProvider), isTrue);

    await _drain(tester, container);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'another tab right after a drag leaves edit mode and writes the drag',
    (tester) async {
      final container = await _pumpShell(tester);
      final span = await _editAndDrag(tester, container);

      // Ctrl+, at once: no time passes, the 400 ms debounce has not run.
      await tester.sendKeyDownEvent(_ctrl);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(_ctrl);
      await tester.pump();

      expect(container.read(boardEditModeProvider), isFalse);
      expect(await _saved(), contains('projects $span'));

      await _drain(tester, container);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets(
    'a page pushed over the board leaves edit mode and writes the drag',
    (tester) async {
      final container = await _pumpShell(tester);
      final span = await _editAndDrag(tester, container);

      _startPush(tester);
      await tester.pump();
      // The page covers the shell after its 100 ms entrance, well inside the
      // 400 ms debounce: the write below is the one leaving edit mode makes.
      await tester.pump(_pageTransition);
      await tester.pump(_pageTransition);

      expect(find.text('Pagina spinta'), findsOneWidget);
      expect(container.read(boardEditModeProvider), isFalse);
      expect(await _saved(), contains('projects $span'));

      await _drain(tester, container);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('a dialog over the board keeps edit mode', (tester) async {
    final container = await _pumpShell(tester);
    await _press(tester, [_ctrl, _shift, LogicalKeyboardKey.keyP]);

    await tester.tap(find.byKey(const ValueKey('board.menu.projects')));
    await _settle(tester);
    await tester.tap(find.text('Dimensione…'));
    await _settle(tester);
    expect(find.text('Applica'), findsOneWidget);

    expect(container.read(boardEditModeProvider), isTrue);

    await _drain(tester, container);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('a page that wants to stay keeps it and edit mode stays off', (
    tester,
  ) async {
    final container = await _pumpShell(tester);
    await _pushPage(tester);
    var asked = 0;
    final remove = container.read(leaveGuardsProvider).register(() async {
      asked++;
      return false;
    });
    addTearDown(remove);

    await tester.tap(find.text('Apri il menu'));
    await _settle(tester);
    await tester.tap(find.text('Personalizza plancia'));
    await _settle(tester);

    expect(asked, 1);
    expect(find.text('Pagina spinta'), findsOneWidget);
    expect(container.read(boardEditModeProvider), isFalse);

    await _drain(tester, container);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
}

/// How long [_startPush]'s page takes to come in or go away.
const _pageTransition = Duration(milliseconds: 100);

/// Pushes an opaque page over the shell, with a button that opens the
/// sidebar the way its hamburger would; pumps nothing. Its own short
/// transition, not the platform's, so a test knows when it covers the shell.
void _startPush(WidgetTester tester) {
  final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
  unawaited(
    navigator.push(
      PageRouteBuilder<void>(
        transitionDuration: _pageTransition,
        reverseTransitionDuration: _pageTransition,
        pageBuilder: (context, _, _) => Scaffold(
          body: Column(
            children: [
              const Text('Pagina spinta'),
              TextButton(
                onPressed: () => showAppSidebar(context),
                child: const Text('Apri il menu'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// [_startPush], then long enough for the page to cover the shell.
Future<void> _pushPage(WidgetTester tester) async {
  _startPush(tester);
  await _settle(tester);
  expect(find.text('Pagina spinta'), findsOneWidget);
}

/// Edit mode on, then a corner drag on Projects that the debounce has not
/// written yet; returns the new span.
Future<TileSpan> _editAndDrag(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await _press(tester, [_ctrl, _shift, LogicalKeyboardKey.keyP]);
  expect(find.text('Fine'), findsOneWidget);
  TileSpan span() =>
      container.read(boardControllerProvider).byId('projects')!.span;
  final before = span();

  final corner = find.byKey(const ValueKey('board.resize.projects'));
  await tester.ensureVisible(corner);
  await tester.pump();
  await tester.drag(corner, const Offset(-708, 0));
  await tester.pump();

  expect(span(), isNot(before));
  expect(await _saved(), isEmpty);
  return span();
}

/// What the v2 key holds now, as `id w×h`.
Future<List<String>> _saved() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(BoardController.storageKey);
  if (raw == null) return const [];
  final layout = BoardLayout.tryFromJson(jsonDecode(raw))!;
  return [for (final t in layout.tiles) '${t.id} ${t.span}'];
}
