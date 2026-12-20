import 'package:brainiac_plus/features/ai_assistant/widgets/chat/code_highlight.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const samples = {
    'dart':
        "// saluto\nfinal name = 'mondo';\nvoid main() => print(\"ciao \$name\" + 42.toString());",
    'python': '# commento\ndef f(x):\n    return x * 3.5  # fine',
    'json': '{"a": 1, "b": [true, null, "x"]}',
    'html': '<!-- c --><div class="x">ciao</div>',
    'bash': 'echo "ok" && ls -la # elenco',
    'sconosciuto': 'qualunque cosa',
  };

  test('nessun carattere si perde, per ogni linguaggio', () {
    samples.forEach((lang, code) {
      expect(
        highlightCode(code, lang).map((t) => t.text).join(),
        code,
        reason: lang,
      );
    });
  });

  test('dart: commenti, stringhe, parole chiave, numeri e tipi', () {
    final kinds = {
      for (final t in highlightCode(samples['dart']!, 'dart')) t.text: t.kind,
    };
    expect(kinds['// saluto'], CodeTokenKind.comment);
    expect(kinds["'mondo'"], CodeTokenKind.string);
    expect(kinds['final'], CodeTokenKind.keyword);
    expect(kinds['42'], CodeTokenKind.number);
    final types = highlightCode(
      'List<String> x;',
      'dart',
    ).where((t) => t.kind == CodeTokenKind.type).map((t) => t.text);
    expect(types, ['List', 'String']);
  });

  test('python: il # è un commento', () {
    final t = highlightCode(samples['python']!, 'python');
    expect(t.where((t) => t.kind == CodeTokenKind.comment).map((t) => t.text), [
      '# commento',
      '# fine',
    ]);
    expect(t.firstWhere((t) => t.text == 'def').kind, CodeTokenKind.keyword);
  });

  test('senza linguaggio resta un pezzo solo', () {
    expect(highlightCode('a = 1', null), hasLength(1));
  });

  group('prettyJson', () {
    test('un JSON su una riga diventa indentato', () {
      expect(
        prettyJson('{"a":1,"b":[2]}'),
        '{\n  "a": 1,\n  "b": [\n    2\n  ]\n}',
      );
    });

    test('testo, JSON già su più righe e scalari restano come sono', () {
      expect(prettyJson('ciao'), isNull);
      expect(prettyJson('{\n "a": 1\n}'), isNull);
      expect(prettyJson('42'), isNull);
      expect(prettyJson('{rotto'), isNull);
    });
  });
}
