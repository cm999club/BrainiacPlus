import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_file_row.dart';
import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_file_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Nella pagina del progetto le righe dei file della chat aprono la
/// colonna del codice a destra: chi offre un editor lo dice con
/// [ChatFileOpener], e se rifiuta il file si apre come sempre.
void main() {
  late Directory dir;
  late File file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('opener');
    file = File('${dir.path}/a.dart')..writeAsStringSync('void main() {}\n');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<List<String>> pump(WidgetTester tester, {required bool accept}) async {
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatFileOpener(
            open: (path) {
              opened.add(path);
              return accept;
            },
            child: DiskFileRow(path: file.path),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(ChatFileRow));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('the host editor takes the file', (tester) async {
    final opened = await pump(tester, accept: true);
    expect(opened, [file.path]);
    expect(find.byType(ChatFileView), findsNothing);
  });

  testWidgets('a refused file opens on its own page', (tester) async {
    final opened = await pump(tester, accept: false);
    expect(opened, [file.path]);
    expect(find.byType(ChatFileView), findsOneWidget);
  });
}
