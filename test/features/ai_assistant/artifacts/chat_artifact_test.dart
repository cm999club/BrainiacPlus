import 'package:brainiac_plus/features/ai_assistant/artifacts/chat_artifact.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('senza artefatti la risposta resta un testo solo', () {
    final s = splitArtifacts('Ciao, **tutto** bene.');
    expect(s.single, isA<TextSegment>());
    expect((s.single as TextSegment).text, 'Ciao, **tutto** bene.');
  });

  test('testo, artefatto, testo: nell\'ordine in cui sono scritti', () {
    final s = splitArtifacts(
      'Ecco il piano.\n\n<artifact title="Piano di lancio" type="markdown">\n'
      '# Piano\n- uno\n```bash\nls\n```\n</artifact>\n\nDimmi se va.',
    );
    expect(s, hasLength(3));
    final a = (s[1] as ArtifactSegment).artifact;
    expect(a.title, 'Piano di lancio');
    expect(a.type, ArtifactType.markdown);
    expect(a.complete, isTrue);
    expect(a.content, '# Piano\n- uno\n```bash\nls\n```');
    expect((s[2] as TextSegment).text.trim(), 'Dimmi se va.');
  });

  test('un tag non chiuso è un artefatto che si sta scrivendo', () {
    final s = splitArtifacts("<artifact title='Pagina' type=html>\n<html>");
    final a = (s.single as ArtifactSegment).artifact;
    expect(a.complete, isFalse);
    expect(a.type, ArtifactType.html);
    expect(a.content, '<html>');
  });

  test('un tag dentro un blocco di codice è un esempio, non un artefatto', () {
    final reply =
        'Scrivi così:\n```xml\n<artifact title="x">y</artifact>\n```\nFine.';
    expect(splitArtifacts(reply).single, isA<TextSegment>());
  });

  test('il codice: tipo dal linguaggio, estensione giusta', () {
    final a = artifactsIn(
      '<artifact title="Pulizia dei log" language="python">print(1)</artifact>',
    ).single;
    expect(a.type, ArtifactType.code);
    expect(a.fileName, 'pulizia-dei-log.py');
  });

  test('un recinto che avvolge tutto il contenuto si toglie', () {
    final a = artifactsIn(
      '<artifact title="S" type="code" language="bash">\n```bash\nls -la\n```\n</artifact>',
    ).single;
    expect(a.content, 'ls -la');
  });

  test('il nome del file non porta mai una barra né punti', () {
    final a = artifactsIn(
      '<artifact title="../../etc/passwd è città" type="markdown">x</artifact>',
    ).single;
    expect(a.fileName, 'etc-passwd-e-citta.md');
    expect(
      artifactsIn('<artifact type="svg"><svg/></artifact>').single.fileName,
      'senza-titolo.svg',
    );
  });

  test('la stessa riscrittura ha lo stesso id', () {
    final both = artifactsIn(
      '<artifact title="Note" type="markdown">v1</artifact> e '
      '<artifact title="note" type="markdown">v2</artifact>',
    );
    expect(both[0].id, both[1].id);
  });
}
