import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart'
    show isChangingCall;
import 'package:brainiac_plus/features/ai_assistant/services/finished_status.dart';
import 'package:flutter_test/flutter_test.dart';

ToolResult _r(
  ToolType tool, {
  bool ok = true,
  String output = 'ok',
  String? action,
}) => ToolResult(
  call: AgentToolCall(tool: tool, action: action),
  ok: ok,
  output: output,
);

List<AgentStep> _steps(List<ToolResult> results) => [
  AgentStep(assistantText: '', results: results),
];

void main() {
  group('finishedWithoutFilesStatus', () {
    test('solo comandi run: la frase di sempre', () {
      expect(
        finishedWithoutFilesStatus(_steps([_r(ToolType.run)])),
        "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.",
      );
      expect(
        finishedWithoutFilesStatus(
          _steps([_r(ToolType.run), _r(ToolType.run), _r(ToolType.run)]),
        ),
        "✅ **Fatto:** eseguiti 3 comandi, nessun file scritto dall'agente.",
      );
    });

    test('strumenti che cambiano qualcosa senza scrivere file: Fatto, non '
        '«ha descritto invece di fare»', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.package),
            _r(ToolType.schedule),
            _r(ToolType.mcp),
          ]),
        ),
        '✅ **Fatto:** 3 azioni completate (`package`, `schedule`, `mcp`), '
        "nessun file scritto dall'agente.",
      );
    });

    test('apps link da solo: 1 azione completata', () {
      expect(
        finishedWithoutFilesStatus(_steps([_r(ToolType.apps)])),
        "✅ **Fatto:** 1 azione completata (`apps`), nessun file scritto "
        "dall'agente.",
      );
    });

    test('run insieme ad altri: contati tutti, nomi in ordine di prima '
        'apparizione e senza doppioni', () {
      expect(
        finishedWithoutFilesStatus([
          AgentStep(
            assistantText: '',
            results: [_r(ToolType.schedule), _r(ToolType.run)],
          ),
          AgentStep(
            assistantText: '',
            results: [_r(ToolType.schedule), _r(ToolType.proposeUpdate)],
          ),
        ]),
        '✅ **Fatto:** 4 azioni completate (`schedule`, `run`, '
        "`propose_update`), nessun file scritto dall'agente.",
      );
    });

    test('non contano: falliti, PLAN:, letture, done, verify, scritture', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.package, ok: false),
            _r(ToolType.run, ok: false),
            _r(ToolType.run, output: 'PLAN: would run `ls`'),
            _r(ToolType.schedule, output: 'PLAN: would schedule "x"'),
            _r(ToolType.readFile),
            _r(ToolType.grep),
            _r(ToolType.search),
            _r(ToolType.done),
            _r(ToolType.verify),
            _r(ToolType.writeFile),
            _r(ToolType.editFile),
          ]),
        ),
        isNull,
      );
    });

    test('un risultato «Unchanged:» non è un\'azione (fuori da run)', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([_r(ToolType.remember, output: 'Unchanged: già saputo')]),
        ),
        isNull,
      );
    });

    test('azioni di sola lettura di projects, apps e phone: non contano', () {
      expect(
        finishedWithoutFilesStatus(_steps([_r(ToolType.apps, action: 'list')])),
        isNull,
      );
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.projects, action: 'list'),
            _r(ToolType.apps, action: ' List '),
            _r(ToolType.apps, action: 'tools'),
            _r(ToolType.phone, action: 'info'),
            _r(ToolType.phone, action: 'list'),
            _r(ToolType.phone, action: 'read'),
          ]),
        ),
        isNull,
      );
    });

    test('azioni che cambiano di projects, apps e phone: contano', () {
      expect(
        finishedWithoutFilesStatus(_steps([_r(ToolType.apps, action: 'link')])),
        "✅ **Fatto:** 1 azione completata (`apps`), nessun file scritto "
        "dall'agente.",
      );
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.apps, action: 'list'),
            _r(ToolType.apps, action: 'unlink'),
            _r(ToolType.apps, action: 'open'),
            _r(ToolType.projects, action: 'create'),
            _r(ToolType.phone, action: 'write'),
          ]),
        ),
        '✅ **Fatto:** 4 azioni completate (`apps`, `projects`, `phone`), '
        "nessun file scritto dall'agente.",
      );
    });

    test(
      'mcp resta contato: non si sa se lo strumento remoto legge soltanto',
      () {
        expect(
          finishedWithoutFilesStatus(
            _steps([_r(ToolType.mcp, action: 'list')]),
          ),
          "✅ **Fatto:** 1 azione completata (`mcp`), nessun file scritto "
          "dall'agente.",
        );
      },
    );

    test('run che stampa «Unchanged:» resta un comando eseguito', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([_r(ToolType.run, output: 'Unchanged: niente da fare')]),
        ),
        "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.",
      );
    });

    test('run + verify + remember «Unchanged:»: la frase di sempre', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.run),
            _r(ToolType.verify),
            _r(ToolType.remember, output: 'Unchanged: già saputo'),
          ]),
        ),
        "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.",
      );
    });

    test('github status guarda soltanto: non conta', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.github, action: 'status'),
            _r(ToolType.github, action: ' Status '),
          ]),
        ),
        isNull,
      );
    });

    test('github publish e push: comandi eseguiti, come su main', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([_r(ToolType.github, action: 'publish')]),
        ),
        "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.",
      );
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.run),
            _r(ToolType.github, action: 'status'),
            _r(ToolType.github, action: 'push'),
          ]),
        ),
        "✅ **Fatto:** eseguiti 2 comandi, nessun file scritto dall'agente.",
      );
      expect(
        finishedWithoutFilesStatus(
          _steps([_r(ToolType.github, action: 'push'), _r(ToolType.package)]),
        ),
        '✅ **Fatto:** 2 azioni completate (`github`, `package`), '
        "nessun file scritto dall'agente.",
      );
    });

    test('github senza azione e push «Unchanged:»: comandi, come su main', () {
      expect(
        finishedWithoutFilesStatus(_steps([_r(ToolType.github)])),
        "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.",
      );
      expect(
        finishedWithoutFilesStatus(
          _steps([_r(ToolType.github, action: 'push', output: 'Unchanged: x')]),
        ),
        "✅ **Fatto:** eseguito 1 comando, nessun file scritto dall'agente.",
      );
    });

    test('github publish simulato dal piano: non conta', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.github, action: 'publish', output: 'PLAN: would x'),
          ]),
        ),
        isNull,
      );
    });

    test('nessun passo: null', () {
      expect(finishedWithoutFilesStatus(const []), isNull);
    });

    test('il browser che clicca o scrive ha fatto qualcosa', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([
            _r(ToolType.browser, action: 'read'),
            _r(ToolType.browser, action: ' Click '),
            _r(ToolType.browser, action: 'type'),
          ]),
        ),
        "✅ **Fatto:** 2 azioni completate (`browser`), nessun file scritto "
        "dall'agente.",
      );
    });

    test('il browser che legge soltanto non conta', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([
            for (final a in ['open', 'read', 'back', 'tabs', 'switch'])
              _r(ToolType.browser, action: a),
          ]),
        ),
        isNull,
      );
    });

    test('un clic rifiutato o fallito non conta', () {
      expect(
        finishedWithoutFilesStatus(
          _steps([_r(ToolType.browser, action: 'click', ok: false)]),
        ),
        isNull,
      );
    });
  });

  group('unsentPostStatus', () {
    ToolResult post(String output, {bool ok = false, String? action}) =>
        ToolResult(
          call: AgentToolCall(
            tool: ToolType.instagram,
            action: action ?? 'publish',
            path: 'reel.mp4',
          ),
          ok: ok,
          output: output,
        );
    final stopped = post('Su @x non è uscito niente: fermato.\nNon riprovare.');

    test('fermata mentre mandava un post: la riga per la persona', () {
      const said = 'Su @x non è uscito niente: fermato.';
      expect(unsentPostStatus(_steps([stopped])), said);
      // Il passo aveva altro dopo: non toglie la risposta.
      expect(
        unsentPostStatus(_steps([stopped, _r(ToolType.run, ok: false)])),
        said,
      );
    });

    test('uscito lo stesso: lo dice il suo riquadro', () {
      expect(unsentPostStatus(_steps([post('Uscito', ok: true)])), isNull);
    });

    test('una lettura, un altro strumento, un post di prima: niente', () {
      expect(
        unsentPostStatus(_steps([post('No', action: 'accounts')])),
        isNull,
      );
      expect(
        unsentPostStatus(
          _steps([_r(ToolType.github, ok: false, action: 'publish')]),
        ),
        isNull,
      );
      expect(
        unsentPostStatus([
          ..._steps([stopped]),
          ..._steps([_r(ToolType.run)]),
        ]),
        isNull,
      );
      expect(unsentPostStatus([]), isNull);
    });
  });

  group('onlyReadTools', () {
    test('una run che ha solo letto pagine: sola lettura', () {
      expect(
        onlyReadTools(
          _steps([
            _r(ToolType.browser, action: 'open'),
            _r(ToolType.browser, action: 'read'),
          ]),
        ),
        isTrue,
      );
    });

    test('un modulo inviato dal browser non è sola lettura', () {
      expect(
        onlyReadTools(
          _steps([
            _r(ToolType.browser, action: 'read'),
            _r(ToolType.browser, action: 'type'),
          ]),
        ),
        isFalse,
      );
    });
  });

  group('isChangingCall', () {
    AgentToolCall browser(String? a) =>
        AgentToolCall(tool: ToolType.browser, action: a);

    test('del browser contano solo click e type', () {
      expect(isChangingCall(browser('click')), isTrue);
      expect(isChangingCall(browser('TYPE')), isTrue);
      for (final a in ['open', 'read', 'back', 'tabs', 'switch', '', null]) {
        expect(isChangingCall(browser(a)), isFalse, reason: '$a');
      }
    });

    test('gli altri strumenti come isChangingTool', () {
      expect(
        isChangingCall(const AgentToolCall(tool: ToolType.writeFile)),
        isTrue,
      );
      expect(
        isChangingCall(const AgentToolCall(tool: ToolType.readFile)),
        isFalse,
      );
    });
  });
}
