import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/research/notebooklm_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fake_notebook.dart';

/// What the «Fonti» panel does with NotebookLM, on this system's own sockets
/// and files: a notebook, a page, a file of [folder], a question. Google is a
/// made-up account behind a port of this computer.
Future<void> checkNotebook(Directory folder) async {
  final google = FakeNotebook()
    ..notebooks['nb-1'] = 'Cantiere'
    ..answer = {'answer': 'Apre a marzo.'};
  // `flutter test` puts a fake in front of the network.
  await HttpOverrides.runWithHttpOverrides(() async {
    final server = await google.listen();
    try {
      final notebook = NotebookLmClient(
        open: () => RedirectedClient(server.port),
        token: () async => FakeNotebook.token,
      );
      expect((await notebook.listNotebooks()).single.title, 'Cantiere');
      final made = await notebook.createNotebook('Città');
      expect(google.notebooks[made.id], 'Città');

      final sent = await notebook.addUrls(made.id, [
        'https://example.org/avviso',
        'http://localhost:3000/',
      ]);
      expect(sent.added, 1);

      // A name with a space and an accent, longer than one piece of a file.
      final file = File(p.join(folder.path, 'Più appunti.pdf'))
        ..writeAsBytesSync(List.filled(200000, 65));
      await notebook.addFile(made.id, file.path);
      expect(google.bodies.last, contains('A' * 200000));
      expect(
        [for (final s in await notebook.sources(made.id)) s.title],
        ['Pagina 1', 'Più appunti.pdf'],
      );
      expect(
        (await notebook.query(made.id, 'Quando?')).answer,
        'Apre a marzo.',
      );
    } finally {
      await server.close(force: true);
    }
  }, _RealHttp());
}

class _RealHttp extends HttpOverrides {}
