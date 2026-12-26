import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/models/agent_task_record.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/ai_message.dart';
import 'package:brainiac_plus/features/ai_assistant/models/tool_outcome.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_turn.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:flutter_test/flutter_test.dart';

const _done =
    "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.";
const _task = AgentTaskRecord(request: 'x', digest: '');

AiMessage _step(String content, {String? reasoning}) => assistantMessage(
  content,
  agentId: 'action',
  intent: 'action',
  reasoning: reasoning,
);

AiMessage _line(String content, {AgentTaskRecord? task}) => assistantMessage(
  content,
  agentId: 'coordinator',
  intent: 'action',
  task: task,
);

ToolResult _result(
  ToolType tool,
  String output, {
  bool ok = true,
  String? command,
  String? path,
  String? mcpTool,
  String? args,
  String? summary,
}) => ToolResult(
  call: AgentToolCall(
    tool: tool,
    command: command,
    path: path,
    mcpTool: mcpTool,
    mcpArguments: args,
    summary: summary,
  ),
  ok: ok,
  output: output,
);

void main() {
  group('splitToolResults rilegge ciò che toolResultMarkdown scrive', () {
    test('prosa, comando su più righe, strumento MCP, file con recinti', () {
      final results = [
        _result(ToolType.run, 'sabato 2 maggio', command: 'date\necho "`x`"'),
        _result(
          ToolType.mcp,
          'riga uno\n**✓ esegue** `finto` · dentro la risposta\nriga tre',
          mcpTool: 'mcp__google__get_events',
        ),
        _result(
          ToolType.readFile,
          'Contents of a.md:\n# Titolo\n```\ncodice\n```\nfine',
          path: 'a.md',
          ok: false,
        ),
      ];
      final md = [
        'Guardo **subito** il calendario.',
        for (final r in results) '\n${toolResultMarkdown(r)}',
      ].join('\n');

      final (prose, out) = splitToolResults(md);

      expect(prose, 'Guardo **subito** il calendario.');
      expect(out.map((o) => o.tool), [
        ToolType.run,
        ToolType.mcp,
        ToolType.readFile,
      ]);
      expect(out[0].target, 'date\necho "\'x\'"');
      expect(out[0].output, 'sabato 2 maggio');
      expect((out[1].server, out[1].name), ('google', 'get_events'));
      expect(out[1].target, isNull);
      expect(out[1].output, results[1].output);
      expect(out[2].ok, isFalse);
      expect(out[2].output, '# Titolo\n```\ncodice\n```\nfine');
    });

    test('ogni strumento torna sé stesso', () {
      for (final t in ToolType.values) {
        final (_, out) = splitToolResults(toolResultMarkdown(_result(t, 'ok')));
        expect(out.single.tool, t, reason: t.name);
        expect(out.single.output, 'ok', reason: t.name);
      }
    });

    test('un passo MCP salvato prima (senza nome) resta leggibile', () {
      final (_, out) = splitToolResults('**✓ mcp** · 2 righe\n```\na\nb\n```');
      expect(out.single.tool, ToolType.mcp);
      expect(out.single.server, isNull);
      expect(out.single.output, 'a\nb');
    });

    test('il QA Gate è una verifica, col suo esito', () {
      final (prose, out) = splitToolResults(
        'Provo.\n\n🛡️ **QA Gate passed**\nAll tests passed\n\n'
        '⛔ **QA Gate** — manca la verifica',
      );
      expect(prose, 'Provo.');
      expect(out.map((o) => (o.tool, o.ok, o.output)), [
        (ToolType.verify, true, 'All tests passed'),
        (ToolType.verify, false, 'manca la verifica'),
      ]);
    });

    test('un grassetto del modello non è uno strumento', () {
      const text = '**✓ colazione** fatta\n**✗ pranzo** no';
      final (prose, out) = splitToolResults(text);
      expect(prose, text);
      expect(out, isEmpty);
    });

    test('una risposta tagliata lo dice', () {
      const o = ToolOutcome(
        tool: ToolType.mcp,
        ok: true,
        output: 'a\n…[truncated]',
      );
      expect(o.truncated, isTrue);
      expect(o.withArgs({'q': 1}).truncated, isTrue);
    });
  });

  group('groupChat', () {
    test('una run fra due domande è una voce sola, la chat resta com\'è', () {
      final m = [
        userMessage('ciao'),
        assistantMessage('Ciao!', agentId: 'ai_assistant'),
        userMessage('che impegni ho?'),
        _step('**✓ esegue** `date` · oggi'),
        _step('Hai un impegno.'),
        _line(_done, task: _task),
        userMessage('grazie'),
      ];
      final e = groupChat(m);
      expect(e.map((x) => (x.start, x.end, x.turn != null)), [
        (0, 1, false),
        (1, 2, false),
        (2, 3, false),
        (3, 6, true),
        (6, 7, false),
      ]);
      expect(e[3].id, m[3].id);
    });

    test('la risposta è la prosa di chiusura, lo stato va in piccolo', () {
      final t = groupChat([
        _step('Controllo.\n\n**✓ esegue** `date` · oggi'),
        _step('Domani hai **un** impegno.'),
        _line(_done, task: _task),
      ]).single.turn!;
      expect(t.answer, 'Domani hai **un** impegno.');
      // Cosa ha usato lo dice già la riga dei passaggi.
      expect(t.footnote, isNull);
      expect(t.answerStep, same(t.steps.last));
      expect(t.outcomes.single.tool, ToolType.run);
    });

    test('vince il testo più ricco fra prosa e riassunto', () {
      final t = groupChat([
        _step('Fatto.\n\n**✓ done** · chiuso'),
        _line('$_done\n\nHo spostato la riunione alle 15.', task: _task),
      ]).single.turn!;
      expect(t.answer, 'Ho spostato la riunione alle 15.');
      expect(t.answerStep, isNull);
      expect(t.footnote, _done);
    });

    test('i file scritti restano detti sotto la risposta', () {
      final t = groupChat([
        _step('**✓ scrive** `a.txt` · ok'),
        _step('La nota è pronta.'),
        _line('✅ **Fatto:** modificato a.txt', task: _task),
      ]).single.turn!;
      expect(t.answer, 'La nota è pronta.');
      expect(t.footnote, '✅ **Fatto:** modificato a.txt');
    });

    test('un annuncio prima di uno strumento non è mai la risposta', () {
      final t = groupChat([
        _step('Ora scrivo il file.\n\n**✓ scrive** `a.txt` · ok'),
        _line('✅ **Fatto:** modificato a.txt', task: _task),
      ]).single.turn!;
      expect(t.answer, '✅ **Fatto:** modificato a.txt');
      expect(t.footnote, isNull);
    });

    test('una run ferma mostra il resoconto intero, non una prosa', () {
      const stop = '⚠️ **Fermo al limite di 12 passi.**\n\n**Continua** …';
      final t = groupChat([
        _step('Quasi finito.'),
        _line(stop, task: _task),
      ]).single.turn!;
      expect(t.answer, stop);
      expect(t.footnote, isNull);
      expect(t.answerStep, isNull);
    });

    test('un errore chiude la run e resta la cosa da leggere', () {
      final e = groupChat([
        _step('**✓ esegue** `date` · oggi'),
        errorMessage('⚠️ fallito', task: _task),
      ]);
      expect(e.single.turn!.report!.isError, isTrue);
      expect(e.single.turn!.answer, '⚠️ fallito');
    });

    test('mentre lavora non c\'è ancora una risposta', () {
      final t = groupChat([_step('Penso di sì.')], running: true).single.turn!;
      expect(t.running, isTrue);
      expect(t.answer, isEmpty);
    });

    test('le note dell\'autopilota stanno fra i passaggi, anche in coda', () {
      final note = _line('Autopilota: riparto dal passo 12.');
      final live = groupChat([_step('a'), note], running: true).single.turn!;
      expect(live.steps, hasLength(2));
      expect(live.report, isNull);

      final done = groupChat([
        _step('a'),
        note,
        _step('Ecco la risposta.'),
        _line(
          '$_done\n\n_Autopilota: 2 segmenti, 3 min; ripreso da solo 1 volta._',
          task: _task,
        ),
      ]).single.turn!;
      expect(done.steps, hasLength(3));
      expect(done.answer, 'Ecco la risposta.');
      expect(done.footnote, contains('2 segmenti'));
    });

    test('stessa chiamata due volte: un box solo, con l\'ultima risposta', () {
      AiMessage call(String out, String day) {
        final r = _result(
          ToolType.mcp,
          out,
          mcpTool: 'mcp__google__get_events',
          args: jsonEncode({'day': day}),
        );
        return assistantMessage(
          toolResultMarkdown(r),
          agentId: 'action',
          intent: 'action',
          toolArgs: toolArgsOf([r]),
        );
      }

      final t = groupChat([
        call('vecchia', 'lun'),
        call('altra', 'mar'),
        call('nuova', 'lun'),
      ]).single.turn!;
      expect(t.cardOutcomes.map((o) => o.output), ['altra', 'nuova']);
      expect(t.cardOutcomes.last.args, {'day': 'lun'});
    });
  });

  test('gli argomenti MCP sopravvivono al salvataggio, tagliati se lunghi', () {
    final r = _result(
      ToolType.mcp,
      'ok',
      mcpTool: 'mcp__google__send',
      args: jsonEncode({'to': 'a@example.com', 'body': 'x' * 5000}),
    );
    final m = assistantMessage('x', toolArgs: toolArgsOf([r]));
    final back = AiMessage.fromJson(
      jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>,
    );
    expect(back.toolArgs!.single['to'], 'a@example.com');
    expect(
      (back.toolArgs!.single['body']! as String).length,
      kMaxToolArgChars + 1,
    );
    expect(toolArgsOf([_result(ToolType.run, 'ok', command: 'ls')]), isNull);
    expect(
      AiMessage.fromJson({...m.toJson(), 'toolArgs': 'rotto'}).toolArgs,
      isNull,
    );
  });

  test('a voce si legge la risposta, non lo stato della run', () {
    expect(
      spokenAnswerOf([_step('Hai un impegno.'), _line(_done, task: _task)]),
      'Hai un impegno.',
    );
    expect(spokenAnswerOf([assistantMessage('Ciao')]), 'Ciao');
  });
}
