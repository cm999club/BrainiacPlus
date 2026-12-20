import 'package:brainiac_plus/features/ai_assistant/widgets/chat/markdown_blocks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseMarkdownBlocks', () {
    test('headings, lists, quotes, rules and paragraphs', () {
      final blocks = parseMarkdownBlocks(
        '# Titolo\n'
        'Una riga\ncontinua qui.\n'
        '\n'
        '- uno\n'
        '* due\n'
        '1. primo\n'
        '2) secondo\n'
        '> citazione\n'
        '---\n'
        '#### profondo',
      );
      expect(blocks.map((b) => b.kind).toList(), [
        MdBlockKind.heading,
        MdBlockKind.paragraph,
        MdBlockKind.bullet,
        MdBlockKind.bullet,
        MdBlockKind.numbered,
        MdBlockKind.numbered,
        MdBlockKind.quote,
        MdBlockKind.rule,
        MdBlockKind.heading,
      ]);
      expect(blocks[1].text, 'Una riga\ncontinua qui.');
      expect(blocks[5].level, 2);
      expect(blocks.last.level, 3); // clamped
    });

    test('fenced code keeps its language and content verbatim', () {
      final blocks = parseMarkdownBlocks(
        'Prima\n```dart\nvoid main() {\n  print(1);\n}\n```\nDopo',
      );
      expect(blocks[1].kind, MdBlockKind.code);
      expect(blocks[1].language, 'dart');
      expect(blocks[1].text, 'void main() {\n  print(1);\n}');
      expect(blocks[2].text, 'Dopo');
    });

    test('an unclosed fence (still streaming) is code to the end', () {
      final blocks = parseMarkdownBlocks('```\nls -la\ncd /tmp');
      expect(blocks.single.kind, MdBlockKind.code);
      expect(blocks.single.text, 'ls -la\ncd /tmp');
    });
  });

  group('parseInline', () {
    test('bold, italic, code and links', () {
      final spans = parseInline(
        'Usa **Riverpod** e `ref.watch`, *sempre*; vedi [docs](https://x.y).',
      );
      expect(spans.map((s) => s.toString()).toList(), [
        'MdSpanStyle.plain:Usa ',
        'MdSpanStyle.bold:Riverpod',
        'MdSpanStyle.plain: e ',
        'MdSpanStyle.code:ref.watch',
        'MdSpanStyle.plain:, ',
        'MdSpanStyle.italic:sempre',
        'MdSpanStyle.plain:; vedi ',
        'MdSpanStyle.link:docs→https://x.y',
        'MdSpanStyle.plain:.',
      ]);
    });

    test('text without markup is one plain span, every character kept', () {
      const text = 'Prezzo 3 * 4 = 12, niente di speciale';
      final spans = parseInline(text);
      expect(spans.map((s) => s.text).join(), text);
    });
  });

  group('tabelle', () {
    const table =
        '| Progetto | Linguaggio |\n'
        '|---|---|\n'
        '| meteolab_app | Flutter |\n'
        '| bp | Flutter |';

    test('una tabella non finisce più in un paragrafo solo: è esattamente '
        'la forma con cui un modello risponde a «elencali con il '
        'linguaggio di ciascuno»', () {
      final blocks = parseMarkdownBlocks(table);

      expect(blocks, hasLength(1));
      expect(blocks.single.kind, MdBlockKind.table);
      expect(blocks.single.rows, hasLength(3));
      expect(blocks.single.rows.first, ['Progetto', 'Linguaggio']);
      expect(blocks.single.rows.last, ['bp', 'Flutter']);
    });

    test('|---|---| non viene scambiata per una linea orizzontale', () {
      expect(
        parseMarkdownBlocks(table).any((b) => b.kind == MdBlockKind.rule),
        isFalse,
      );
    });

    test('una riga a cui mancano celle non fa saltare la tabella: i modelli '
        'le sbagliano spesso', () {
      final blocks = parseMarkdownBlocks('| A | B |\n|---|---|\n| solo-una |');

      expect(blocks.single.kind, MdBlockKind.table);
      expect(blocks.single.rows.last, ['solo-una']);
    });

    test('non perde un carattere: il grezzo resta nel testo del blocco', () {
      final block = parseMarkdownBlocks(table).single;

      expect(block.text, contains('meteolab_app'));
      expect(block.text, contains('Flutter'));
    });

    test('una riga con pipe SENZA separatore resta prosa', () {
      expect(
        parseMarkdownBlocks('a | b | c').single.kind,
        MdBlockKind.paragraph,
      );
    });

    test('una vera linea orizzontale resta una linea', () {
      expect(parseMarkdownBlocks('---').single.kind, MdBlockKind.rule);
    });
  });
}
