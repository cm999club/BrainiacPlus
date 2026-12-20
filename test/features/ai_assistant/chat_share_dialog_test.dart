import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_share_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  String? clipboard;

  setUp(() {
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  Future<void> open(
    WidgetTester tester,
    Future<String> Function() write, {
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showChatShareDialog(
                  context,
                  title: 'Refactor del login',
                  identifier: 'brainiac-chat://x/s1abc',
                  write: write,
                ),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  testWidgets('shows the identifier and copies it', (tester) async {
    await open(tester, () async => '/home/u/.brainiac/shares/chat/s1abc.md');
    expect(find.textContaining('brainiac-chat://x/s1abc'), findsOneWidget);

    await tester.tap(find.text('Copia identificativo'));
    await tester.pump();
    expect(clipboard, 'brainiac-chat://x/s1abc');
  });

  testWidgets('the file is written, its path shown, and the prompt copied with '
      'it', (tester) async {
    await open(tester, () async => '/home/u/.brainiac/shares/chat/s1abc.md');
    expect(
      find.textContaining('/home/u/.brainiac/shares/chat/s1abc.md'),
      findsOneWidget,
    );

    await tester.tap(find.text('Copia prompt per Claude o Codex'));
    await tester.pump();
    expect(clipboard, contains('/home/u/.brainiac/shares/chat/s1abc.md'));
    expect(clipboard, contains('brainiac-chat://x/s1abc'));
  });

  testWidgets('while the file is written, the path and the prompt wait', (
    tester,
  ) async {
    await open(
      tester,
      () =>
          Future<String>.delayed(const Duration(seconds: 2), () => '/tmp/x.md'),
      settle: false,
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Copia prompt per Claude o Codex'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Copia prompt per Claude o Codex'), findsOneWidget);
  });

  testWidgets('a write that fails says so, and copies nothing', (tester) async {
    await open(tester, () async => throw StateError('disco pieno'));
    expect(
      find.textContaining('Non riesco a scrivere il file'),
      findsOneWidget,
    );
    expect(clipboard, isNull);
  });
}
