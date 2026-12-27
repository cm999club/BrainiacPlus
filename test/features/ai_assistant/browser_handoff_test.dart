import 'package:brainiac_plus/core/browser/browser_backend.dart';
import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_handoff.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_browser.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/browser_script_nonce.dart';

class _Backend implements BrowserBackend {
  @override
  final String backend = kBrowserBackendPlaywright;
  @override
  bool canShowPointer = false;
  final calls = <String>[];
  String page = '- textbox "Password" [ref=e2]\n- button "Entra" [ref=e3]';

  @override
  Future<({String text, bool isError})> call(
    String tool,
    Map<String, dynamic> arguments,
  ) async {
    final code = '${arguments['code'] ?? arguments['function'] ?? ''}';
    calls.add(code.contains('bringToFront') ? 'front' : tool);
    if (code.contains('bringToFront')) {
      return (
        text: withScriptNonce(
          '### Result\n"https://negozio.example/login"',
          arguments,
        ),
        isError: false,
      );
    }
    return (text: page, isError: false);
  }

  @override
  Future<({String text, bool isError, Map<String, dynamic>? data})>
  callWithData(String tool, Map<String, dynamic> arguments) async {
    final r = await call(tool, arguments);
    return (text: r.text, isError: r.isError, data: null);
  }

  @override
  Future<void> dispose() async {}
}

AgentToolCall _call(String action, {String? text, String? url}) =>
    AgentToolCall(tool: ToolType.browser, action: action, text: text, url: url);

void main() {
  late InteractionBroker broker;
  late BrowserHandoffs handoffs;
  late _Backend backend;
  late BrowserSession session;
  final records = <InteractionRecord>[];

  setUp(() async {
    records.clear();
    broker = InteractionBroker()..addViewer();
    handoffs = BrowserHandoffs();
    backend = _Backend();
    session = BrowserSession(
      choose: () async => const BrainiacChrome(profileId: 'test'),
      forgetChoice: () {},
      connect: (_) async => backend,
      handOver: browserHandoffVia(
        broker,
        handoffs,
        sessionKey: () => '-::c',
        onRecord: records.add,
      ),
    );
  });

  Future<void> open() async => runBrowserTool(
    _call('open', url: 'https://negozio.example/login'),
    session,
    maxChars: 8000,
  );

  Future<InteractionRequest> card() async {
    for (var i = 0; i < 100 && broker.pending.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return broker.pending.single;
  }

  test('senza una pagina aperta non passa niente: lo dice', () async {
    final r = await runBrowserTool(
      _call('handoff', text: 'accedi'),
      session,
      maxChars: 8000,
    );
    expect(r.ok, isFalse);
    expect(r.output, contains('open'));
    expect(broker.pending, isEmpty);
  });

  test('senza motivo non passa niente', () async {
    await open();
    final r = await runBrowserTool(_call('handoff'), session, maxChars: 8000);
    expect(r.ok, isFalse);
    expect(broker.pending, isEmpty);
  });

  test('restituito: la run aspetta, poi rilegge la pagina da sola', () async {
    await open();
    backend.calls.clear();
    var ended = false;
    final run = runBrowserTool(
      _call('handoff', text: 'accedi al tuo account'),
      session,
      maxChars: 8000,
    ).whenComplete(() => ended = true);
    final request = await card();
    expect(
      request.title,
      'Tocca a te su negozio.example: accedi al tuo account',
    );
    expect(request.handoff!.site, 'negozio.example');
    expect(request.handoff!.remote, isFalse, reason: 'nessuna porta nostra');
    expect(backend.calls, ['front']);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(ended, isFalse);
    expect(backend.calls, ['front'], reason: 'intanto non tocca la pagina');

    await handoffs[request.id]!.bringForward();
    expect(backend.calls, ['front', 'front']);

    backend.page = '- heading "I tuoi ordini" [ref=e9]';
    broker.answer(
      request.id,
      InteractionAnswer(
        choices: {
          request.questions.single.question: [kHandoffReturn],
        },
      ),
    );
    final r = await run;
    expect(r.ok, isTrue);
    expect(r.output, contains('non rifare'));
    expect(r.output, contains('I tuoi ordini'));
    expect(handoffs[request.id], isNull, reason: 'finito il passaggio, finito');
    expect(records.single.request.id, request.id);
  });

  test(
    'scritto a mano invece del pulsante: è un ritorno con una nota',
    () async {
      await open();
      final run = runBrowserTool(
        _call('handoff', text: 'accedi'),
        session,
        maxChars: 8000,
      );
      final request = await card();
      broker.answer(
        request.id,
        InteractionAnswer(
          texts: {
            request.questions.single.question: 'fatto, uso il secondo conto',
          },
        ),
      );
      final r = await run;
      expect(r.ok, isTrue);
      expect(r.output, contains('fatto, uso il secondo conto'));
    },
  );

  test('«Non adesso»: non insiste e non rilegge', () async {
    await open();
    final run = runBrowserTool(
      _call('handoff', text: 'accedi'),
      session,
      maxChars: 8000,
    );
    final request = await card();
    backend.calls.clear();
    broker.answer(
      request.id,
      InteractionAnswer(
        choices: {
          request.questions.single.question: [kHandoffDecline],
        },
      ),
    );
    final r = await run;
    expect(r.ok, isFalse);
    expect(r.output, contains('Non richiederlo subito'));
    expect(backend.calls, isEmpty);
  });

  test('run fermata: il passaggio si chiude', () async {
    await open();
    final run = runBrowserTool(
      _call('handoff', text: 'accedi'),
      session,
      maxChars: 8000,
    );
    final request = await card();
    broker.cancel(request.id);
    expect((await run).ok, isFalse);
    expect(handoffs[request.id], isNull);
  });

  group('dal telefono', () {
    Future<PhoneApiError> refused(Map<String, Object?> params) async {
      try {
        await PhoneBrowserApi(handoffs).handle('browser.input', params);
      } on PhoneApiError catch (e) {
        return e;
      }
      fail('accettata');
    }

    test('senza un passaggio aperto è «gone»', () async {
      expect((await refused({'id': 'x', 'kind': 'back'})).code, 'gone');
    });

    test('una pagina che non si può usare da qui lo dice', () async {
      await open();
      final run = runBrowserTool(
        _call('handoff', text: 'accedi'),
        session,
        maxChars: 8000,
      );
      final request = await card();
      final e = await refused({'id': request.id, 'kind': 'back'});
      expect(e.code, 'unavailable');
      broker.cancel(request.id);
      await run;
    });
  });

  test('la card passa dal JSON e torna uguale', () {
    const request = InteractionRequest(
      id: 'ho-1',
      kind: InteractionKind.question,
      title: 't',
      handoff: InteractionHandoff(
        site: 'negozio.example',
        remote: true,
        windowless: true,
      ),
    );
    final back = InteractionRequest.fromJson(request.toJson())!;
    expect(back.handoff!.toJson(), request.handoff!.toJson());
  });
}
