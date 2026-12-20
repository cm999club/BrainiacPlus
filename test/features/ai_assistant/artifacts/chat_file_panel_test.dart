import 'dart:io';

import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/artifact_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/artifact_view.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_artifact.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_file_row.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_file_view.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/doc_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _chat = Size(1400, 900);

/// La chat in piccolo, come `ChatWorkspace`: le righe a sinistra, il
/// pannello nello Stack, agganciato a destra o staccato.
class _Host extends StatelessWidget {
  final ArtifactController controller;
  final List<Widget> rows;
  final GlobalKey contentKey;

  const _Host(this.controller, this.rows, this.contentKey);

  static const dockRect = Rect.fromLTWH(900, 6, 484, 880);

  @override
  Widget build(BuildContext context) => ArtifactScope(
    controller: controller..dockable = true,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            width: 880,
            child: Column(children: rows),
          ),
          if (controller.hasPanel)
            ChatDocPanelLayer(
              controller: controller,
              size: _chat,
              dockRect: dockRect,
              contentKey: contentKey,
            ),
        ],
      ),
    ),
  );
}

void main() {
  late Directory dir;
  final original = appHomeDir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('chatfile_panel_');
    appHomeDir = () => '${dir.path}/home';
  });

  tearDown(() {
    appHomeDir = original;
    dir.deleteSync(recursive: true);
  });

  Future<ArtifactController> pumpHost(
    WidgetTester tester,
    List<Widget> rows,
  ) async {
    tester.view.physicalSize = _chat;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = ArtifactController();
    addTearDown(controller.dispose);
    final key = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [activeProjectProvider.overrideWith((ref) => dir.path)],
        child: MaterialApp(home: Scaffold(body: _Host(controller, rows, key))),
      ),
    );
    return controller;
  }

  testWidgets('un file è una riga; il clic lo apre nel pannello, colorato', (
    tester,
  ) async {
    File('${dir.path}/lib/main.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('void main() {}\n');
    final controller = await pumpHost(tester, const [
      DiskFileRow(path: 'lib/main.dart'),
    ]);
    expect(find.byType(ChatFileRow), findsOneWidget);
    expect(find.textContaining('main.dart'), findsOneWidget);

    await tester.tap(find.byType(ChatFileRow));
    await tester.pumpAndSettle();
    expect(controller.openFile, '${dir.path}/lib/main.dart');
    expect(find.byType(ChatFileView), findsOneWidget);
    expect(find.textContaining('void main() {}'), findsOneWidget);
  });

  testWidgets('«Modifica», scrivi, «Salva» riscrive il file sul disco', (
    tester,
  ) async {
    final f = File('${dir.path}/note.md')..writeAsStringSync('# Uno\n');
    final controller = await pumpHost(tester, [DiskFileRow(path: f.path)]);
    controller.showFile(f.path);
    await tester.pumpAndSettle();

    // Salva spento finché non cambia niente.
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('chatfile.save')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('chatfile.mode')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('code.editor')),
      '# Due\n',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('doc.unsaved')), findsOneWidget);
    // La bozza vive nel controller: la riga sa che il file è cambiato.
    expect(controller.draft(ArtifactController.fileKey(f.path)), '# Due\n');

    await tester.tap(find.byKey(const ValueKey('chatfile.save')));
    await tester.pumpAndSettle();
    expect(f.readAsStringSync(), '# Due\n');
    expect(find.byKey(const ValueKey('doc.unsaved')), findsNothing);
    expect(controller.draft(ArtifactController.fileKey(f.path)), isNull);
  });

  testWidgets('chiudere con modifiche non salvate chiede cosa fare', (
    tester,
  ) async {
    final f = File('${dir.path}/a.txt')..writeAsStringSync('uno');
    final controller = await pumpHost(tester, [DiskFileRow(path: f.path)]);
    controller.showFile(f.path);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chatfile.mode')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('code.editor')), 'due');
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('chatfile.close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chatfile.confirmClose')), findsOneWidget);
    expect(controller.hasPanel, isTrue);

    await tester.tap(find.byKey(const ValueKey('chatfile.closeDiscard')));
    await tester.pumpAndSettle();
    expect(controller.hasPanel, isFalse);
    expect(f.readAsStringSync(), 'uno');
  });

  testWidgets('non scrive sopra un file cambiato da altri senza conferma', (
    tester,
  ) async {
    final f = File('${dir.path}/a.txt')..writeAsStringSync('uno');
    final controller = await pumpHost(tester, [DiskFileRow(path: f.path)]);
    controller.showFile(f.path);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chatfile.mode')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('code.editor')), 'mio');
    await tester.pump();
    f.writeAsStringSync('dell\'agente');
    f.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));

    await tester.tap(find.byKey(const ValueKey('chatfile.save')));
    await tester.pumpAndSettle();
    expect(f.readAsStringSync(), 'dell\'agente');
    expect(find.byKey(const ValueKey('chatfile.overwrite')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('chatfile.overwrite')));
    await tester.pumpAndSettle();
    expect(f.readAsStringSync(), 'mio');
  });

  testWidgets('un file protetto non si apre', (tester) async {
    Directory('${dir.path}/home/.brainiac').createSync(recursive: true);
    final secret = File('${dir.path}/home/.brainiac/approvals.json')
      ..writeAsStringSync('{}');
    final controller = await pumpHost(tester, const []);
    controller.showFile(secret.path);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chatfile.unavailable')), findsOneWidget);
    expect(find.byKey(const ValueKey('chatfile.mode')), findsNothing);
  });

  testWidgets('la maniglia stacca il pannello e lo porta dove vuoi; '
      '«Rimetti a lato» lo riaggancia', (tester) async {
    final f = File('${dir.path}/a.txt')..writeAsStringSync('uno');
    final controller = await pumpHost(tester, [DiskFileRow(path: f.path)]);
    controller.showFile(f.path);
    await tester.pumpAndSettle();
    expect(controller.floating, isNull);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('artifact.panel'))),
      _Host.dockRect.topLeft,
    );

    await tester.drag(
      find.byKey(const ValueKey('chatpanel.grip')),
      const Offset(-500, 120),
    );
    await tester.pumpAndSettle();
    final moved = controller.floating!;
    expect(moved.left, lessThan(_Host.dockRect.left - 400));
    expect(moved.top, greaterThan(_Host.dockRect.top + 60));
    // Il file è ancora lì: staccarlo non lo ha riaperto da capo.
    expect(find.byType(ChatFileView), findsOneWidget);

    // Dall'angolo si allarga.
    final before = tester.getSize(find.byKey(const ValueKey('artifact.panel')));
    await tester.drag(
      find.byKey(const ValueKey('chatpanel.resize')),
      const Offset(-120, -200),
    );
    await tester.pumpAndSettle();
    final after = tester.getSize(find.byKey(const ValueKey('artifact.panel')));
    expect(after.width, lessThan(before.width));
    expect(after.height, lessThan(before.height));

    // Mai fuori dalla chat.
    await tester.drag(
      find.byKey(const ValueKey('chatpanel.grip')),
      const Offset(-3000, -3000),
    );
    await tester.pumpAndSettle();
    expect(controller.floating!.topLeft, Offset.zero);

    await tester.tap(find.byKey(const ValueKey('chatpanel.dock')));
    await tester.pumpAndSettle();
    expect(controller.floating, isNull);
  });

  testWidgets('un artefatto si modifica nel pannello; «Copia» usa la bozza', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    const a = ChatArtifact(
      title: 'Piano',
      type: ArtifactType.markdown,
      content: '# Piano',
    );
    final controller = await pumpHost(tester, const []);
    controller.show(a);
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactView), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('artifact.edit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('code.editor')),
      '# Piano rivisto',
    );
    await tester.pump();
    expect(
      controller.draft(ArtifactController.artifactKey(a)),
      '# Piano rivisto',
    );
    await tester.tap(find.byKey(const ValueKey('artifact.copy')));
    await tester.pump();
    expect(copied, '# Piano rivisto');

    await tester.tap(find.byKey(const ValueKey('artifact.revert')));
    await tester.pumpAndSettle();
    expect(controller.draft(ArtifactController.artifactKey(a)), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('un percorso relativo senza progetto non si apre', (
    tester,
  ) async {
    tester.view.physicalSize = _chat;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: DiskFileRow(path: 'lib/main.dart')),
        ),
      ),
    );
    final row = tester.widget<ChatFileRow>(find.byType(ChatFileRow));
    expect(row.onTap, isNull);
    expect(row.disabledReason, isNotNull);
  });

  test('il pannello staccato resta dentro la chat', () {
    const size = Size(1000, 700);
    expect(
      clampChatPanel(const Rect.fromLTWH(900, 650, 400, 300), size),
      const Rect.fromLTWH(600, 400, 400, 300),
    );
    expect(
      clampChatPanel(const Rect.fromLTWH(10, 10, 100, 100), size).size,
      const Size(ChatDocPanel.minWidth, ChatDocPanel.minHeight),
    );
    final d = defaultFloatingPanel(size);
    expect(d.right, lessThanOrEqualTo(size.width));
    expect(d.bottom, lessThanOrEqualTo(size.height));
  });
}
