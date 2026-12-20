import 'dart:io';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show buildAgenticRunner;
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart'
    show isChangingTool;
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lo strumento `phone`: l'agente del PC lavora sul telefono scelto come
/// bersaglio, dentro la cartella dell'app. Se il telefono non è il
/// bersaglio, o non risponde, lo strumento lo dice e non finge.
void main() {
  late Directory dir;
  late List<(String, Map<String, Object?>)> asked;
  late Future<Map<String, Object?>> Function(String, Map<String, Object?>)
  answer;
  PhoneTarget? target;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('phone_tool_');
    asked = [];
    answer = (m, p) async => {};
    target = PhoneTarget(
      name: 'Pixel',
      call: (method, params) {
        asked.add((method, params));
        return answer(method, params);
      },
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  void expectAsked(String method, Map<String, Object?> params) {
    expect(asked, hasLength(1));
    expect(asked.single.$1, method);
    expect(asked.single.$2, params);
  }

  AgentToolExecutor executor({PhoneTarget? Function()? phone}) =>
      AgentToolExecutor(
        workspaceRoot: dir.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
        phoneTarget: phone ?? () => target,
      );

  Future<ToolResult> run(
    String action, {
    String? path,
    String? content,
    AgentToolExecutor? with_,
  }) => (with_ ?? executor()).execute(
    AgentToolCall(
      tool: ToolType.phone,
      action: action,
      path: path,
      content: content,
    ),
  );

  group('quando il telefono non è il bersaglio', () {
    test('rifiuta, dice perché e non chiama niente', () async {
      final r = await run('info', with_: executor(phone: () => null));
      expect(r.ok, isFalse);
      expect(r.output, contains('selettore'));
      expect(asked, isEmpty);
    });

    test(
      'senza il gancio (nessun telefono collegato) rifiuta lo stesso',
      () async {
        final r = await AgentToolExecutor(
          workspaceRoot: dir.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
        ).execute(const AgentToolCall(tool: ToolType.phone, action: 'info'));
        expect(r.ok, isFalse);
        expect(r.output, contains('selettore'));
      },
    );
  });

  group('con il telefono bersaglio', () {
    test('info', () async {
      answer = (_, _) async => {
        'name': 'Pixel',
        'platform': 'android',
        'osVersion': 'Android 14',
        'workspace': 'cartella privata dell\'app',
        'files': 3,
      };
      final r = await run('info');
      expect(r.ok, isTrue);
      expect(asked.single.$1, 'phone.info');
      expect(r.output, contains('Pixel'));
      expect(r.output, contains('android'));
      expect(r.output, contains('3 file'));
    });

    test('list: una riga per voce, e se è troncato lo dice', () async {
      answer = (_, _) async => {
        'entries': [
          {'name': 'note', 'type': 'dir'},
          {'name': 'a.txt', 'type': 'file', 'size': 12},
        ],
        'truncated': true,
      };
      final r = await run('list', path: 'note');
      expectAsked('phone.list', {'path': 'note'});
      expect(r.output, contains('note/'));
      expect(r.output, contains('a.txt (12 B)'));
      expect(r.output, contains('altri'));
    });

    test('list senza percorso è la radice', () async {
      answer = (_, _) async => {'entries': <Object?>[]};
      final r = await run('list');
      expectAsked('phone.list', {'path': ''});
      expect(r.ok, isTrue);
      expect(r.output, contains('vuota'));
    });

    test('read: il contenuto, e se è troncato lo dice', () async {
      answer = (_, _) async => {
        'path': 'a.txt',
        'content': 'ciao',
        'truncated': true,
      };
      final r = await run('read', path: 'a.txt');
      expectAsked('phone.read', {'path': 'a.txt'});
      expect(r.output, contains('ciao'));
      expect(r.output, contains('troncato'));
    });

    test('write: manda il contenuto e conferma sul telefono', () async {
      answer = (_, _) async => {'path': 'n/oggi.txt', 'bytes': 5};
      final r = await run('write', path: 'n/oggi.txt', content: 'ciao!');
      expectAsked('phone.write', {'path': 'n/oggi.txt', 'content': 'ciao!'});
      expect(r.ok, isTrue);
      expect(r.output, contains('sul telefono'));
      expect(r.output, contains('5'));
    });

    test(
      'un rifiuto del telefono diventa un passo fallito con la sua ragione',
      () async {
        answer = (_, _) async =>
            throw const SessionRequestError('notFound', 'File non trovato.');
        final r = await run('read', path: 'no.txt');
        expect(r.ok, isFalse);
        expect(r.output, contains('File non trovato.'));
      },
    );

    test('telefono offline o muto: lo dice, non inventa', () async {
      answer = (_, _) async => throw const SessionRequestError(
        'offline',
        'Il telefono non è raggiungibile: apri BrainiacPlus sul telefono.',
      );
      final r = await run('info');
      expect(r.ok, isFalse);
      expect(r.output, contains('non è raggiungibile'));
    });

    test(
      'azione ignota o parametri mancanti: passo fallito, nessuna chiamata',
      () async {
        for (final bad in [
          await run('shell', path: 'ls'),
          await run('read'),
          await run('write', path: 'a.txt'),
          await run('write', content: 'x'),
          await run(''),
        ]) {
          expect(bad.ok, isFalse, reason: bad.output);
        }
        expect(asked, isEmpty);
      },
    );

    test('un percorso assoluto o con .. non parte nemmeno', () async {
      for (final path in ['/etc/passwd', '../x', 'a/../../x']) {
        final r = await run('read', path: path);
        expect(r.ok, isFalse, reason: path);
      }
      expect(asked, isEmpty, reason: 'il filtro è anche sul PC');
    });

    test('un tetto al contenuto che parte dal PC', () async {
      final r = await run('write', path: 'a.txt', content: 'x' * 300000);
      expect(r.ok, isFalse);
      expect(asked, isEmpty);
    });
  });

  test('catalogo, nome e capacità restano allineati', () {
    expect(AgentToolSchemas.names, contains('phone'));
    expect(AgentToolSchemas.names.last, 'done');
    expect(AgentToolCall.typeFromName('phone'), ToolType.phone);
    expect(AgentToolCall.nameOf(ToolType.phone), 'phone');
    final schema = AgentToolSchemas.all.firstWhere(
      (t) => (t['function'] as Map)['name'] == 'phone',
    );
    final params = (schema['function'] as Map)['parameters'] as Map;
    expect(params['required'], ['action']);
    expect(
      (params['properties'] as Map).keys,
      containsAll(['action', 'path', 'content']),
    );
    expect((((params['properties'] as Map)['action']) as Map)['enum'], [
      'info',
      'list',
      'read',
      'write',
    ]);
  });

  test('phone si offre solo a chi può usarlo (la chat), anche nella chat '
      'libera; le altre run hanno il catalogo di sempre', () {
    for (final sandbox in [true, false]) {
      bool has(bool phone) => AgentToolSchemas.forRun(
        const CodeMapFeatures(),
        sandbox: sandbox,
        phone: phone,
      ).any((t) => (t['function'] as Map)['name'] == 'phone');
      expect(has(true), isTrue, reason: 'sandbox=$sandbox');
      expect(has(false), isFalse, reason: 'sandbox=$sandbox');
    }
    final only = AgentToolSchemas.only(AgentToolSchemas.all, {ToolType.phone});
    expect(
      [for (final t in only) (t['function'] as Map)['name']],
      ['phone', 'done'],
    );
  });

  test('capacità: leggere il telefono è una lettura, scriverci una modifica '
      'di file', () {
    for (final action in ['info', 'list', 'read', ' Read ']) {
      expect(
        capabilityOfCall(AgentToolCall(tool: ToolType.phone, action: action)),
        CapabilityClass.retrieval,
        reason: action,
      );
    }
    expect(
      capabilityOfCall(
        const AgentToolCall(tool: ToolType.phone, action: 'write'),
      ),
      CapabilityClass.fileMutation,
    );
    expect(capabilityOf(ToolType.phone), CapabilityClass.fileMutation);
    expect(isChangingTool(ToolType.phone), isTrue);
  });

  test('il parser legge i campi del tool', () {
    final calls = ToolCallParser().parseNative(const [
      NativeToolCall(
        id: 'c1',
        name: 'phone',
        arguments: '{"action":"write","path":"n/a.txt","content":"ciao"}',
      ),
    ]);
    expect(calls.single.tool, ToolType.phone);
    expect(calls.single.action, 'write');
    expect(calls.single.path, 'n/a.txt');
    expect(calls.single.content, 'ciao');
  });

  test('in chat il passo si legge «telefono»', () {
    final md = toolResultMarkdown(
      const ToolResult(
        call: AgentToolCall(
          tool: ToolType.phone,
          action: 'read',
          path: 'a.txt',
        ),
        ok: true,
        output: 'ciao',
      ),
    );
    expect(md, startsWith('**✓ telefono** `a.txt`'));
  });

  group('buildAgenticRunner', () {
    test('la chat passa il telefono bersaglio e lo strumento lavora; la '
        'coda no, e lo strumento rifiuta', () async {
      final phone = PhoneTarget(
        name: 'Pixel',
        call: (method, params) async => {'content': 'ciao dal telefono'},
      );
      final chat = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(),
        projectPath: dir.path,
        planMode: false,
        attended: true,
        phoneTarget: () => phone,
      );
      final read = await chat.executor.execute(
        const AgentToolCall(
          tool: ToolType.phone,
          action: 'read',
          path: 'a.txt',
        ),
      );
      expect(read.ok, isTrue, reason: read.output);
      expect(read.output, contains('ciao dal telefono'));

      final background = buildAgenticRunner(
        use: ModelUse.backgroundStep,
        ollama: OllamaService(),
        projectPath: dir.path,
        planMode: false,
        attended: false,
      );
      final refused = await background.executor.execute(
        const AgentToolCall(tool: ToolType.phone, action: 'info'),
      );
      expect(refused.ok, isFalse);
      expect(refused.output, contains('selettore'));
    });
  });
}
