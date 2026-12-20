import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/artifacts/artifact_card.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/artifact_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/artifact_view.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_artifact.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_file_row.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/markdown_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _reply =
    'Ecco la descrizione.\n\n'
    '<artifact title="Descrizione del progetto" type="markdown">\n'
    '# BrainiacPlus\n\nUn assistente **locale**.\n- uno\n- due\n'
    '</artifact>\n\nDimmi se va bene.';

/// La chat in piccolo: le card a sinistra, il pannello a destra quando
/// un artefatto è aperto (come `ChatWorkspace`).
class _Host extends StatelessWidget {
  final ArtifactController controller;
  const _Host(this.controller);

  @override
  Widget build(BuildContext context) => ArtifactScope(
    controller: controller..dockable = true,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Expanded(
            child: SingleChildScrollView(child: MarkdownText(_reply)),
          ),
          if (controller.open case final a?)
            SizedBox(
              width: 420,
              height: 600,
              child: ArtifactView(artifact: a, onClose: controller.close),
            ),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets('l\'artefatto è una riga sola, non una colata di testo', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: MarkdownText(_reply)),
        ),
      ),
    );
    expect(find.byType(ArtifactCard), findsOneWidget);
    expect(find.textContaining('Descrizione del progetto'), findsOneWidget);
    expect(find.textContaining('Documento · 5 righe'), findsOneWidget);
    // Una riga: titolo e genere sulla stessa linea, alta come una riga.
    expect(
      tester.getSize(find.byType(ChatFileRow)).height,
      lessThanOrEqualTo(ChatFileRow.height + 4),
    );
    // Il contenuto non è nella conversazione…
    expect(find.text('Un assistente locale.'), findsNothing);
    expect(find.textContaining('<artifact'), findsNothing);
    // …il testo intorno sì.
    expect(find.text('Ecco la descrizione.'), findsOneWidget);
    expect(find.text('Dimmi se va bene.'), findsOneWidget);
  });

  testWidgets('la card apre il pannello accanto; ✕ lo chiude', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = ArtifactController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: _Host(controller))),
    );

    await tester.tap(find.byType(ArtifactCard));
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactView), findsOneWidget);
    expect(controller.open?.title, 'Descrizione del progetto');
    // Anteprima: il documento disegnato come Markdown.
    expect(find.text('Un assistente locale.'), findsOneWidget);

    await tester.tap(find.text('Sorgente'));
    await tester.pumpAndSettle();
    expect(find.textContaining('**locale**'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('artifact.close')));
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactView), findsNothing);
  });

  testWidgets('«Copia» copia il contenuto intero', (tester) async {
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
    final a = artifactsIn(_reply).single;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ArtifactView(artifact: a)),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('artifact.copy')));
    await tester.pump();
    expect(copied, a.content);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('una pagina HTML si apre nella finestra di BrainiacPlus su '
      'Linux, e sempre nel browser', (tester) async {
    const page = ChatArtifact(
      title: 'Pagina',
      type: ArtifactType.html,
      content: '<h1>Ciao</h1>',
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ArtifactView(artifact: page)),
      ),
    );
    expect(
      find.byKey(const ValueKey('artifact.window')),
      Platform.isLinux ? findsOneWidget : findsNothing,
    );
    expect(find.byKey(const ValueKey('artifact.browser')), findsOneWidget);
  });

  testWidgets('senza pannello (fuori dalla chat) si apre a pagina intera', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: MarkdownText(_reply)),
        ),
      ),
    );
    await tester.tap(find.byType(ArtifactCard));
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactView), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('artifact.close')));
    await tester.pumpAndSettle();
    expect(find.byType(ArtifactView), findsNothing);
  });

  testWidgets('mentre arriva, il pannello aperto segue la risposta', (
    tester,
  ) async {
    final controller = ArtifactController()..dockable = true;
    addTearDown(controller.dispose);
    Widget host(String reply) => MaterialApp(
      home: Scaffold(
        body: ArtifactScope(
          controller: controller,
          child: SingleChildScrollView(child: MarkdownText(reply)),
        ),
      ),
    );
    await tester.pumpWidget(host('<artifact title="T" type="markdown">uno'));
    controller.show(
      artifactsIn('<artifact title="T" type="markdown">uno').single,
    );
    await tester.pumpWidget(
      host('<artifact title="T" type="markdown">uno\ndue</artifact>'),
    );
    await tester.pump();
    expect(controller.open?.content, 'uno\ndue');
    expect(controller.open?.complete, isTrue);
  });
}
