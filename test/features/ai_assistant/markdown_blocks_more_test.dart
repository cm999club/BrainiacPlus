import 'package:brainiac_plus/features/ai_assistant/widgets/chat/markdown_blocks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('elenchi', () {
    test('le voci rientrate sono annidate, non piatte', () {
      final blocks = parseMarkdownBlocks(
        '- frutta\n  - mele\n    - renette\n- verdura\n1. primo\n   2. dentro',
      );
      expect(blocks.map((b) => b.depth).toList(), [0, 1, 2, 0, 0, 1]);
      expect(blocks[2].text, 'renette');
      expect(blocks.last.kind, MdBlockKind.numbered);
      expect(blocks.last.level, 2);
    });

    test('le caselle sono caselle, spuntate o no', () {
      final blocks = parseMarkdownBlocks('- [ ] da fare\n- [x] fatto\n- nota');
      expect(blocks.map((b) => b.checked).toList(), [false, true, null]);
      expect(blocks.first.text, 'da fare');
    });

    test('una riga rientrata sotto una voce ne è il seguito', () {
      final blocks = parseMarkdownBlocks(
        '- **Riverpod**\n  lo stato dell\'app\n- altro',
      );
      expect(blocks, hasLength(2));
      expect(blocks.first.text, '**Riverpod**\nlo stato dell\'app');
    });

    test('dopo una riga vuota il rientro non si attacca alla voce', () {
      final blocks = parseMarkdownBlocks('- voce\n\n  paragrafo');
      expect(blocks.map((b) => b.kind).toList(), [
        MdBlockKind.bullet,
        MdBlockKind.paragraph,
      ]);
    });
  });

  group('citazioni', () {
    test('le righe > di fila sono una citazione sola', () {
      final blocks = parseMarkdownBlocks('> uno\n> due\n\n> tre');
      expect(blocks, hasLength(2));
      expect(blocks.first.text, 'uno\ndue');
    });

    test('> [!WARNING] è un riquadro', () {
      final blocks = parseMarkdownBlocks('> [!WARNING]\n> Attento al disco');
      expect(blocks.single.callout, 'warning');
      expect(blocks.single.text, 'Attento al disco');
    });
  });

  group('in linea', () {
    test('barrato', () {
      final spans = parseInline('prezzo ~~10~~ 8');
      expect(spans[1].style, MdSpanStyle.strike);
      expect(spans[1].text, '10');
    });

    test('un indirizzo nudo è un link, senza il punto finale', () {
      final spans = parseInline('Fonte: https://example.com/a?b=1.');
      final link = spans.firstWhere((s) => s.style == MdSpanStyle.link);
      expect(link.url, 'https://example.com/a?b=1');
      expect(
        spans.map((s) => s.text).join(),
        'Fonte: https://example.com/a?b=1.',
      );
    });

    test('un link scritto per bene non si spezza', () {
      final spans = parseInline('[sito](https://x.it/p)');
      expect(spans.single.style, MdSpanStyle.link);
      expect(spans.single.url, 'https://x.it/p');
    });

    test('un indirizzo nel codice resta codice', () {
      final spans = parseInline('`curl https://x.it`');
      expect(spans.single.style, MdSpanStyle.code);
    });
  });
}
