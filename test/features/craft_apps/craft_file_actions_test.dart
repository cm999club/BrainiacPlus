import 'dart:io';

import 'package:brainiac_plus/core/platform/file_transfer.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_file_actions.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _files = MethodChannel('brainiac/files');

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    ),
  );
}

void main() {
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_files, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('the menu offers copy path and reveal; copy file only on Linux', (
    tester,
  ) async {
    await _pump(tester, const CraftFileMenu(path: '/p/assets/logo.png'));
    await tester.tap(
      find.byKey(const ValueKey('craft.file.menu./p/assets/logo.png')),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('craft.file.copyPath')), findsOneWidget);
    expect(find.byKey(const ValueKey('craft.file.reveal')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('craft.file.copyFile')),
      FileTransfer.nativeHere ? findsOneWidget : findsNothing,
    );
  });

  testWidgets('«Copia percorso» puts the path on the clipboard', (
    tester,
  ) async {
    final clipboard = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text']);
          }
          return null;
        });
    await _pump(tester, const CraftFileMenu(path: '/p/assets/logo.png'));
    await tester.tap(
      find.byKey(const ValueKey('craft.file.menu./p/assets/logo.png')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('craft.file.copyPath')));
    await tester.pumpAndSettle();

    expect(clipboard, ['/p/assets/logo.png']);
    expect(find.text('Percorso copiato'), findsOneWidget);
  });

  testWidgets(
    'a drag past the slop starts the native drag once, with the path',
    (tester) async {
      final sent = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_files, (call) async {
            sent.add(call);
            return true;
          });
      await _pump(
        tester,
        const CraftFileDraggable(
          path: '/p/exports/hero.jpg',
          child: SizedBox(width: 200, height: 40, child: Text('hero.jpg')),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('hero.jpg')),
      );
      await gesture.moveBy(const Offset(2, 0));
      expect(sent, isEmpty, reason: 'below the slop nothing starts');
      await gesture.moveBy(const Offset(20, 0));
      await gesture.moveBy(const Offset(20, 0));
      await gesture.up();
      await tester.pump();

      expect(sent, hasLength(1), reason: 'one drag per press');
      expect(sent.single.method, 'startFileDrag');
      expect((sent.single.arguments as Map)['path'], '/p/exports/hero.jpg');
    },
    skip: !Platform.isLinux,
  );

  testWidgets('the drag listener exists only where the native runner does', (
    tester,
  ) async {
    await _pump(
      tester,
      const CraftFileDraggable(path: '/p/a.png', child: Text('a.png')),
    );
    expect(find.text('a.png'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(CraftFileDraggable),
        matching: find.byType(Listener),
      ),
      FileTransfer.nativeHere ? findsOneWidget : findsNothing,
    );
  });
}
