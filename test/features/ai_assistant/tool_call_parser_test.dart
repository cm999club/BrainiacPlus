import 'package:brainiac_plus/core/services/ollama_service.dart'
    show NativeToolCall;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final parser = ToolCallParser();

  test('parses a write_file tool call', () {
    const text = '''
Sure, I'll create the file.
```tool
{"tool": "write_file", "path": "test_apps/rainbow/main.dart", "content": "void main() {}"}
```
''';
    final calls = parser.parse(text);
    expect(calls, hasLength(1));
    expect(calls.single.tool, ToolType.writeFile);
    expect(calls.single.path, 'test_apps/rainbow/main.dart');
    expect(calls.single.content, 'void main() {}');
  });

  test('parses a run tool call', () {
    const text = '''
```tool
{"tool": "run", "command": "dart --version"}
```
''';
    final calls = parser.parse(text);
    expect(calls.single.tool, ToolType.run);
    expect(calls.single.command, 'dart --version');
  });

  test('parses a done tool call with a summary', () {
    const text = '```tool\n{"tool": "done", "summary": "All set"}\n```';
    final calls = parser.parse(text);
    expect(calls.single.tool, ToolType.done);
    expect(calls.single.summary, 'All set');
  });

  test('parses multiple tool calls in order', () {
    const text = '''
```tool
{"tool": "write_file", "path": "a.txt", "content": "x"}
```
then
```tool
{"tool": "run", "command": "ls"}
```
''';
    final calls = parser.parse(text);
    expect(calls.map((c) => c.tool), [ToolType.writeFile, ToolType.run]);
  });

  test('returns empty when there are no tool blocks', () {
    expect(parser.parse('Just a plain chat reply.'), isEmpty);
  });

  test('skips malformed JSON and unknown tools without throwing', () {
    const text = '''
```tool
{not valid json}
```
```tool
{"tool": "explode", "path": "x"}
```
```tool
{"tool": "run", "command": "echo ok"}
```
''';
    final calls = parser.parse(text);
    expect(calls, hasLength(1));
    expect(calls.single.command, 'echo ok');
  });

  test('hasToolCalls reflects presence of a tool block', () {
    expect(parser.hasToolCalls('```tool\n{"tool":"done"}\n```'), isTrue);
    expect(parser.hasToolCalls('no tools here'), isFalse);
  });

  group('lenient recovery — malformed JSON from a local model', () {
    test('write_file with LITERAL newlines in content is recovered', () {
      // A local model emits real newlines inside the JSON string (invalid
      // JSON). Previously this was silently dropped and nothing was written.
      const text = '''
Here is the fix:
```tool
{"tool": "write_file", "path": "lib/main.dart", "content": "import 'x';

void main() {
  print('hi');
}"}
```
''';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.writeFile);
      expect(calls.single.path, 'lib/main.dart');
      expect(calls.single.content, contains('void main() {'));
      expect(calls.single.content, contains("print('hi');"));
    });

    test('write_file with escaped \\n in content yields real newlines', () {
      const text = r'''```tool
{"tool":"write_file","path":"a.dart","content":"line1\nline2\n"}
```''';
      final calls = parser.parse(text);
      expect(calls.single.content, 'line1\nline2\n');
    });

    test('content with embedded quotes and newlines is recovered', () {
      const text = '''
```tool
{"tool": "write_file", "path": "w.dart", "content": "final s = "hi";
final t = 2;"}
```
''';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.path, 'w.dart');
      expect(calls.single.content, contains('final s ='));
      expect(calls.single.content, contains('final t = 2;'));
    });

    test('truly unrecoverable noise is still skipped', () {
      final calls = parser.parse('```tool\ngarbage not a tool\n```');
      expect(calls, isEmpty);
    });
  });

  group('read_file line ranges', () {
    test('native: numbers or numeric strings', () {
      final calls = parser.parseNative(const [
        NativeToolCall(
          id: '1',
          name: 'read_file',
          arguments: '{"path":"lib/a.dart","start_line":"150","end_line":215}',
        ),
      ]);
      expect(calls.single.startLine, 150);
      expect(calls.single.endLine, 215);
    });

    test('fenced: strict and lenient', () {
      final strict = parser.parse(
        '```tool\n{"tool":"read_file","path":"a.dart","start_line":10}\n```',
      );
      expect(strict.single.startLine, 10);
      expect(strict.single.endLine, isNull);
      // JSON rotto altrove nel blocco: il recupero lenient tiene i numeri.
      final lenient = parser.parse(
        '```tool\n{"tool":"read_file","path":"a.dart","start_line": 7, '
        '"end_line":"9",}\n```',
      );
      expect(lenient.single.startLine, 7);
      expect(lenient.single.endLine, 9);
    });

    test('renderBlock keeps the range', () {
      const call = AgentToolCall(
        tool: ToolType.readFile,
        path: 'a.dart',
        startLine: 150,
        endLine: 215,
      );
      final back = parser.parse(ToolCallParser.renderBlock(call)).single;
      expect(back.startLine, 150);
      expect(back.endLine, 215);
    });
  });

  group('a ```tool block Qwen closes with its XML tags, or not at all', () {
    // rete7, 2026-10-20/21 (M1, M2, M4): Qwen opened ```tool, wrote valid
    // JSON, then closed with `</parameter></function></tool_call>` instead
    // of the fence. The block needed a closing fence, so the call was
    // dropped, the reply counted as the final answer, and M4 ended after 3
    // of its steps with verdict «noOp».
    test('the M4 reply: JSON then the XML tail, no fence', () {
      const text =
          'Leggo il resto di match.dart e i file UI e i test.\n'
          '```tool\n'
          '{"tool":"read_file", "path": "lib/game/match/match.dart", '
          '"start_line": 247}\n'
          '</parameter>\n'
          '</function>\n'
          '</tool_call>';
      expect(parser.hasToolCalls(text), isTrue);
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.readFile);
      expect(calls.single.path, 'lib/game/match/match.dart');
      expect(calls.single.startLine, 247);
    });

    test('an unterminated block at the end of the reply', () {
      const text =
          'Ora scrivo.\n```tool\n'
          '{"tool": "run", "command": "flutter test"}';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.run);
      expect(calls.single.command, 'flutter test');
    });

    test('a closed block, then one with the XML tail: both, in order', () {
      const text =
          '```tool\n{"tool": "read_file", "path": "a.dart"}\n```\n'
          'e poi\n'
          '```tool\n{"tool": "read_file", "path": "b.dart"}\n'
          '</parameter></function></tool_call>';
      expect(parser.parse(text).map((c) => c.path), ['a.dart', 'b.dart']);
    });

    test('a write_file with literal newlines and the XML tail keeps its '
        'content', () {
      const text =
          '```tool\n'
          '{"tool": "write_file", "path": "lib/a.dart", "content": "class A {\n'
          '  final int x = 1;\n'
          '}\n"}\n'
          '</parameter>\n</function>\n</tool_call>';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.writeFile);
      expect(calls.single.content, contains('final int x = 1;'));
    });

    test('a fenced edit_file whose new_text was cut parses with newText '
        'null', () {
      // The reply hit the length cap inside new_text: neither the closing
      // quote nor the fence arrived. The call still parses (the lenient
      // pass reads every field that closed), old_text is whole, and
      // new_text is null — not '' — so the executor can tell a cut call
      // from a deliberate deletion.
      const text =
          'Tolgo il contatore.\n```tool\n'
          '{"tool": "edit_file", "path": "lib/a.dart", '
          '"old_text": "class A {}", "new_text": "class A {\n'
          '  final int x = 1;';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.editFile);
      expect(calls.single.path, 'lib/a.dart');
      expect(calls.single.oldText, 'class A {}');
      expect(calls.single.newText, isNull);
    });
  });

  group('a ```tool block that opens in JSON and goes on in XML parameters', () {
    // rete7 M6, 2026-10-22: Qwen wrote `{"tool":"read_file>` and then the
    // parameters as `<parameter=…>` tags. Nothing matched, the reply counted
    // as an answer in prose, and M6 ended after 8 steps with verdict noOp.
    test('the M6 reply becomes the read_file it meant', () {
      const text =
          '```tool\n'
          '{"tool":"read_file>\n'
          '<parameter=path>\n'
          'lib/game/match_screen.dart\n'
          '</parameter>\n'
          '<parameter=start_line>\n'
          '420\n'
          '</parameter>\n'
          '<parameter=end_line>\n'
          '560\n'
          '</parameter>\n'
          '</function>\n'
          '</tool_call>';
      expect(parser.hasToolCalls(text), isTrue);
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.readFile);
      expect(calls.single.path, 'lib/game/match_screen.dart');
      expect(calls.single.startLine, 420);
      expect(calls.single.endLine, 560);
    });

    test('a hybrid edit_file keeps multi-line old and new text', () {
      const text =
          'Correggo.\n```tool\n'
          '{"tool": "edit_file",\n'
          '<parameter=path>\nlib/a.dart\n</parameter>\n'
          '<parameter=old_text>\nclass A {}\n</parameter>\n'
          '<parameter=new_text>\nclass A {\n  int x = 1;\n}\n</parameter>\n'
          '</function>\n</tool_call>';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.editFile);
      expect(calls.single.path, 'lib/a.dart');
      expect(calls.single.oldText, 'class A {}');
      expect(calls.single.newText, contains('int x = 1;'));
    });

    test('an unknown tool name in a hybrid block is still not executed', () {
      const text =
          '```tool\n{"tool":"Bash>\n<parameter=command>\nls\n</parameter>\n'
          '</function>\n</tool_call>';
      expect(parser.parse(text), isEmpty);
    });

    // The hybrid reader runs first: a block that is valid JSON on its own
    // is never its to take, even when `<parameter=` turns up later on.
    test('a valid JSON block whose content contains <parameter= stays a '
        'JSON call', () {
      // A write_file of a file that holds the text `<parameter=` — this
      // very test file, say. The hybrid reader spanned the JSON up to the
      // tag inside the string and read {x: y} as the arguments.
      const text =
          'Scrivo il test.\n```tool\n'
          '{"tool": "write_file", "path": "test/a_test.dart", '
          '"content": "const s = \'<parameter=x>y</parameter>\';"}\n'
          '```';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.writeFile);
      expect(calls.single.path, 'test/a_test.dart');
      expect(calls.single.content, "const s = '<parameter=x>y</parameter>';");
    });

    test('a valid JSON block, then a hybrid one: each keeps its own '
        'arguments, in order', () {
      const text =
          '```tool\n{"tool": "read_file", "path": "a.dart"}\n```\n'
          'e poi\n'
          '```tool\n{"tool":"read_file>\n<parameter=path>\nb.dart\n'
          '</parameter>\n</function>\n</tool_call>';
      expect(parser.parse(text).map((c) => c.path), ['a.dart', 'b.dart']);
    });

    test('a block only the lenient reader recovers, then a hybrid one: '
        'each keeps its own arguments', () {
      // Not valid JSON (a literal newline in content), so the JSON check
      // does not protect it: the hybrid must still stop at its fence.
      const text =
          '```tool\n{"tool": "write_file", "path": "a.dart", '
          '"content": "class A {\n}"}\n```\n'
          '```tool\n{"tool":"read_file>\n<parameter=path>\nb.dart\n'
          '</parameter>\n</function>\n</tool_call>';
      final calls = parser.parse(text);
      expect(calls.map((c) => c.tool), [ToolType.writeFile, ToolType.readFile]);
      expect(calls.map((c) => c.path), ['a.dart', 'b.dart']);
      expect(calls.first.content, 'class A {\n}');
    });

    test('a lenient JSON block whose content contains <parameter= is not '
        'read as a hybrid', () {
      // Invalid JSON only for the literal newline in content, the shape a
      // local model emits for write_file. The hybrid reader spanned the
      // members `", "path": …, "content": "` up to the tag inside the
      // string and took the file's text as the arguments: a write to
      // lib/other.dart. Now the block goes back to the lenient reader.
      const text =
          '```tool\n'
          '{"tool": "write_file", "path": "test/a_test.dart", '
          '"content": "const s = \'<parameter=path>lib/other.dart'
          '</parameter>\';\n'
          'const t = 1;"}\n'
          '```';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.writeFile);
      expect(calls.single.path, 'test/a_test.dart');
    });

    test('a valid JSON block Qwen closes with its XML tags stays a JSON '
        'call when a string holds <parameter=', () {
      // The M4 closing shape: no fence, the XML tags instead. They made the
      // body invalid JSON, so the JSON check let the hybrid reader take it
      // and read lib/other.dart out of the content as the path.
      const text =
          '```tool\n'
          '{"tool": "write_file", "path": "test/a_test.dart", '
          '"content": "const s = \'<parameter=path>lib/other.dart'
          '</parameter>\';"}\n'
          '</parameter>\n'
          '</function>\n'
          '</tool_call>';
      final calls = parser.parse(text);
      expect(calls, hasLength(1));
      expect(calls.single.tool, ToolType.writeFile);
      expect(calls.single.path, 'test/a_test.dart');
      expect(
        calls.single.content,
        "const s = '<parameter=path>lib/other.dart</parameter>';",
      );
    });
  });

  group('whether a ```tool block was closed, for a reply cut at the cap', () {
    List<bool> closed(String text) =>
        parser.parseBlocks(text).map((b) => b.closed).toList();

    test('a block whose closing fence arrived is closed', () {
      expect(closed('```tool\n{"tool":"run","command":"ls"}\n```'), [true]);
    });

    test('spaces and newlines after the fence do not change it', () {
      expect(closed('```tool\n{"tool":"run","command":"ls"}\n```  \n\n'), [
        true,
      ]);
    });

    test('text after the fence does not change it', () {
      expect(
        closed('```tool\n{"tool":"run","command":"ls"}\n```\nE poi altro e'),
        [true],
      );
    });

    test('a block that runs to the end of the text is open', () {
      expect(
        closed(
          '```tool\n{"tool":"write_file","path":"a.dart","content":"class A',
        ),
        [false],
      );
    });

    test('a whole JSON object without its fence is still open', () {
      // Il fence non è arrivato: senza, non si sa dove il modello si sia
      // fermato. Prudenza come prima.
      expect(closed('```tool\n{"tool":"run","command":"ls"}'), [false]);
    });

    test('with several blocks only the cut last one is open', () {
      expect(
        closed(
          '```tool\n{"tool":"write_file","path":"b.dart","content":"x"}\n```\n'
          'poi\n```tool\n{"tool":"run","command":"ls"}\n```\n'
          '```tool\n{"tool":"write_file","path":"c.dart","content":"class C',
        ),
        [true, true, false],
      );
    });

    test('a fence inside the content of a cut write_file does not close '
        'it', () {
      // Il primo ``` dopo l'apertura è quello di un blocco di codice dentro
      // il contenuto: il blocco finisce lì per il parser, ma non è chiuso.
      final blocks = parser.parseBlocks(
        '```tool\n{"tool":"write_file","path":"README.md","content":"# T\n\n'
        'Esegui:\n```dart\nvoid main() {}\n',
      );
      expect(blocks, hasLength(1));
      expect(blocks.single.closed, isFalse);
    });

    test('a ``` inside a JSON string after a `}` does not close the block', () {
      // Il controesempio della review: il corpo fino alla prima ``` finisce
      // con `}`, ma la ``` sta dentro la stringa del contenuto.
      final blocks = parser.parseBlocks(
        '```tool\n{"tool":"write_file","path":"x.md","content":"const x = '
        '{a: "b"}\n```js\nfoo',
      );
      expect(blocks, hasLength(1));
      expect(blocks.single.closed, isFalse);
    });

    test('a ```tool written inside a JSON string does not close the outer '
        'block', () {
      final blocks = parser.parseBlocks(
        '```tool\n{"tool":"write_file","path":"doc.md","content":"Esempio:\n'
        '```tool\n{\\"tool\\":\\"run\\"}\n```\nE ancora',
      );
      expect(blocks, hasLength(1));
      expect(blocks.single.closed, isFalse);
    });

    test('a block Qwen closes with its XML tags is closed', () {
      expect(
        closed(
          '```tool\n{"tool":"run","command":"ls"}\n'
          '</parameter>\n</function>\n</tool_call>',
        ),
        [true],
      );
    });

    test('a hybrid block is never closed: its closers can be literal '
        'content', () {
      expect(
        closed(
          '```tool\n{"tool":"read_file>\n<parameter=path>\nlib/a.dart\n'
          '</parameter>\n</function>\n</tool_call>',
        ),
        [false],
      );
      // Un `</parameter></function>` letterale nel contenuto chiude
      // l'ibrido a metà: il contenuto sarebbe troncato.
      final blocks = parser.parseBlocks(
        '```tool\n{"tool":"write_file>\n<parameter=path>\nlib/a.md\n'
        '</parameter>\n<parameter=content>\nEsempio: </parameter>'
        '</function> e poi il resto del file che',
      );
      expect(blocks, hasLength(1));
      expect(blocks.single.closed, isFalse);
    });

    test('the XML form is never closed: it can sit inside cut content', () {
      expect(
        closed(
          '<tool_call>\n<function=run>\n<parameter=command>\nls\n'
          '</parameter>\n</function>\n</tool_call>',
        ),
        [false],
      );
    });

    test('parse returns the same calls as parseBlocks', () {
      const text =
          '```tool\n{"tool":"run","command":"ls"}\n```\n'
          '```tool\n{"tool":"write_file","path":"c.dart","content":"class C';
      expect(
        parser.parse(text).map((c) => c.tool),
        parser.parseBlocks(text).map((b) => b.call.tool),
      );
    });
  });
}
