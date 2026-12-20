import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/webview/agent_page_runtime.dart';
import 'package:brainiac_plus/core/webview/app_webview.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/webview_browser.dart';
import 'package:flutter_test/flutter_test.dart';

/// Una finestra finta: lo script della pagina risponde da [onScript].
class _FakePage implements WebviewPage {
  WebviewPageState current = const WebviewPageState(url: 'about:blank');
  final scripts = <String>[];
  final launched = <String>[];
  Object? Function(String script)? onScript;
  final _changes = StreamController<WebviewPageState>.broadcast();
  final _errors = StreamController<({String url, String reason})>.broadcast();

  /// Cosa succede a launch: una pagina nuova, o un errore.
  String? failWith;

  @override
  bool closed = false;

  @override
  int get nativeHandle => closed ? 0 : 42;

  /// Chiude la finestra come la persona: lo stream dei cambi finisce.
  Future<void> closeByPerson() async {
    closed = true;
    await _changes.close();
  }

  void navigate(WebviewPageState next) {
    current = next;
    _changes.add(next);
  }

  @override
  WebviewPageState get state => current;

  @override
  Stream<WebviewPageState> get changes => _changes.stream;

  @override
  Stream<({String url, String reason})> get loadErrors => _errors.stream;

  @override
  Future<void> launch(String url, {bool bypassDecision = false}) async {
    launched.add(url);
    if (failWith != null) {
      _errors.add((url: url, reason: failWith!));
      return;
    }
    current = WebviewPageState(url: url, title: 'Titolo di $url');
  }

  @override
  Future<void> back() async {
    current = const WebviewPageState(
      url: 'https://prima.test/',
      title: 'Prima',
    );
  }

  @override
  Future<Object?> evaluate(String script) async {
    scripts.add(script);
    return onScript?.call(script);
  }

  @override
  Future<void> close() async => closed = true;
}

String _page({
  List<Map<String, Object?>> elements = const [],
  String text = '# Ciao',
  String url = 'https://sito.test/',
}) => jsonEncode({
  'url': url,
  'title': 'Sito',
  'text': text,
  'elements': elements,
  'truncated': false,
});

void main() {
  late _FakePage page;
  late BrowserSession session;
  final clicks = <BrowserElement>[];
  final types = <(BrowserElement, String, bool)>[];
  var answer = true;

  BrowserSession sessionWith({bool confirm = true}) => BrowserSession(
    choose: () async => const AppWebviewChoice(),
    forgetChoice: () {},
    connect: (_) async => WebviewBrowserBackend(
      windows: AppWebviewWindows(
        create: (_) async => page,
        arrange: (_) async => true,
      ),
      scriptTimeout: const Duration(milliseconds: 200),
      loadCap: const Duration(milliseconds: 300),
      navigationGrace: const Duration(milliseconds: 50),
    ),
    confirmClick: confirm
        ? (el) async {
            clicks.add(el);
            return answer;
          }
        : null,
    confirmType: confirm
        ? (el, text, {required submit}) async {
            types.add((el, text, submit));
            return answer;
          }
        : null,
  );

  Future<ToolResult> run(
    String action, {
    String? url,
    String? ref,
    String? text,
    bool? submit,
  }) => runBrowserTool(
    AgentToolCall(
      tool: ToolType.browser,
      action: action,
      url: url,
      ref: ref,
      text: text,
      submit: submit,
    ),
    session,
  );

  setUp(() {
    page = _FakePage();
    session = sessionWith();
    clicks.clear();
    types.clear();
    answer = true;
  });

  test(
    'open apre l\'indirizzo nella finestra e dice titolo e indirizzo',
    () async {
      final r = await run('open', url: 'https://sito.test/');
      expect(r.ok, isTrue);
      expect(page.launched, ['https://sito.test/']);
      expect(r.output, startsWith(kBrowserFrame));
      expect(r.output, contains('Indirizzo: https://sito.test/'));
      expect(session.engine, kBrowserBackendWebview);
    },
  );

  test('open di un indirizzo non web non parte', () async {
    final r = await run('open', url: 'file:///etc/passwd');
    expect(r.ok, isFalse);
    expect(page.launched, isEmpty);
  });

  test('una pagina che non si carica lo dice', () async {
    page.failWith = 'indirizzo sconosciuto';
    final r = await run('open', url: 'https://nessuno.test/');
    expect(r.ok, isFalse);
    expect(r.output, contains('indirizzo sconosciuto'));
  });

  test('read mostra le righe con la cornice e ricorda i ref', () async {
    page.current = const WebviewPageState(url: 'https://sito.test/');
    page.onScript = (_) => _page(
      text: '# Ciao\nlink "Avanti" [ref=e1] -> https://sito.test/2',
      elements: [
        {
          'ref': 'e1',
          'role': 'link',
          'label': 'Avanti',
          'inForm': false,
          'url': 'https://sito.test/2',
        },
      ],
    );
    final r = await run('read');
    expect(r.ok, isTrue);
    expect(r.output, startsWith(kBrowserFrame));
    expect(r.output, contains('[ref=e1]'));
    expect(page.scripts.single, contains(kAgentRuntimeName));
    expect(session.elements!['e1']!.role, 'link');
    expect(session.site, 'sito.test');
  });

  test('read di una finestra vuota chiede di aprire una pagina', () async {
    final r = await run('read');
    expect(r.ok, isFalse);
    expect(r.output, contains('open'));
  });

  test('read tiene il testo nel suo spazio', () async {
    page.current = const WebviewPageState(url: 'https://sito.test/');
    page.onScript = (_) => _page(text: 'x' * 50000);
    final r = await runBrowserTool(
      const AgentToolCall(tool: ToolType.browser, action: 'read'),
      session,
      maxChars: 3000,
    );
    expect(r.output.length, lessThanOrEqualTo(3000));
    expect(r.output, endsWith('[pagina troncata]'));
  });

  group('clic e scrittura', () {
    setUp(() async {
      page.current = const WebviewPageState(url: 'https://sito.test/');
      page.onScript = (s) {
        if (s.contains('.read(')) {
          return _page(
            elements: [
              {
                'ref': 'e1',
                'role': 'link',
                'label': 'Avanti',
                'inForm': false,
                'url': 'https://sito.test/2',
              },
              {'ref': 'e2', 'role': 'button', 'label': 'Invia', 'inForm': true},
              {
                'ref': 'e3',
                'role': 'textbox',
                'label': 'Email',
                'inForm': true,
              },
              {
                'ref': 'e4',
                'role': 'password',
                'label': 'Password',
                'inForm': true,
              },
              {
                'ref': 'e5',
                'role': 'combobox',
                'label': 'Paese',
                'inForm': true,
              },
            ],
          );
        }
        if (s.contains('.type(')) {
          return jsonEncode({
            'status': s.contains('true)') ? 'submitted' : 'ok',
          });
        }
        return jsonEncode({'status': 'ok'});
      };
      expect((await run('read')).ok, isTrue);
    });

    test('un link fuori da un modulo si clicca senza chiedere', () async {
      final r = await run('click', ref: 'e1');
      expect(r.ok, isTrue, reason: r.output);
      expect(clicks, isEmpty);
      expect(page.scripts.last, contains('click("e1")'));
      // Dopo un clic i ref non valgono più.
      expect(session.elements, isNull);
    });

    test('un pulsante chiede alla persona, e un no non clicca', () async {
      answer = false;
      final r = await run('click', ref: 'e2');
      expect(r.ok, isFalse);
      expect(clicks.single.label, 'Invia');
      expect(clicks.single.site, 'sito.test');
      expect(page.scripts.where((s) => s.contains('click(')), isEmpty);
    });

    test('senza nessuno che conferma il pulsante non si clicca', () async {
      session = sessionWith(confirm: false);
      expect((await run('read')).ok, isTrue);
      final r = await run('click', ref: 'e2');
      expect(r.ok, isFalse);
      expect(page.scripts.where((s) => s.contains('click(')), isEmpty);
    });

    test('scrivere in un campo non chiede; inviare sì', () async {
      final r = await run('type', ref: 'e3', text: 'a@b.c');
      expect(r.ok, isTrue, reason: r.output);
      expect(types, isEmpty);
      expect(page.scripts.last, contains('type("e3", "a@b.c", false)'));

      final s = await run('type', ref: 'e3', text: 'a@b.c', submit: true);
      expect(s.ok, isTrue, reason: s.output);
      expect(types.single.$3, isTrue);
      expect(s.output, contains('modulo inviato'));
    });

    test('in un campo password non si scrive mai', () async {
      final r = await run('type', ref: 'e4', text: 'segreta');
      expect(r.ok, isFalse);
      expect(r.output, contains('password'));
      expect(page.scripts.where((s) => s.contains('segreta')), isEmpty);
    });

    test('una scelta da un menu chiede come un clic', () async {
      final r = await run('type', ref: 'e5', text: 'Francia');
      expect(r.ok, isTrue, reason: r.output);
      expect(types.single.$1.label, 'Paese');
    });

    test(
      'il testo arriva allo script come stringa JSON, mai come codice',
      () async {
        await run('type', ref: 'e3', text: 'x"); alert(1); ("');
        expect(page.scripts.last, contains(jsonEncode('x"); alert(1); ("')));
      },
    );

    test('un ref che non c\'è nella lettura non si usa', () async {
      final r = await run('click', ref: 'e99');
      expect(r.ok, isFalse);
      expect(r.output, contains('rileggi'));
    });
  });

  test('una pagina che non risponde (un alert aperto) lo dice', () async {
    page.current = const WebviewPageState(url: 'https://sito.test/');
    page.onScript = (_) => Completer<String>().future;
    final r = await runBrowserTool(
      const AgentToolCall(tool: ToolType.browser, action: 'read'),
      session,
    );
    expect(r.ok, isFalse);
    expect(r.output, contains('finestra di dialogo'));
  });

  test('back senza pagina precedente lo dice', () async {
    final r = await run('back');
    expect(r.ok, isFalse);
  });

  test('tabs dice l\'unica scheda', () async {
    page.current = const WebviewPageState(
      url: 'https://sito.test/',
      title: 'T',
    );
    final r = await run('tabs');
    expect(r.ok, isTrue);
    expect(r.output, contains('https://sito.test/'));
  });

  group('regola delle navigazioni della finestra', () {
    test('solo pagine web', () {
      expect(webviewAllowsNavigation('https://a.test/x'), isTrue);
      expect(webviewAllowsNavigation('http://a.test'), isTrue);
      expect(webviewAllowsNavigation('about:blank'), isTrue);
      for (final url in [
        'file:///etc/passwd',
        'data:text/html,<b>x</b>',
        'javascript:alert(1)',
        'mailto:a@b.c',
        'steam://run/1',
        'about:config',
        'https://',
      ]) {
        expect(webviewAllowsNavigation(url), isFalse, reason: url);
      }
    });
  });

  test(
    'le finestre si riusano, e se la persona chiude se ne apre una nuova',
    () async {
      var made = 0;
      final windows = AppWebviewWindows(
        create: (_) async {
          made++;
          return _FakePage();
        },
        arrange: (_) async => true,
      );
      final a = await windows.page(AppWebviewPurpose.agent);
      expect(await windows.page(AppWebviewPurpose.agent), same(a));
      (a as _FakePage).closed = true;
      expect(windows.current(AppWebviewPurpose.agent), isNull);
      final b = await windows.page(AppWebviewPurpose.agent);
      expect(b, isNot(same(a)));
      await windows.page(AppWebviewPurpose.artifact);
      expect(made, 3);
    },
  );

  group('accanto alla chat', () {
    test('una finestra nuova si affianca all\'app, una sola volta', () async {
      final arranged = <int>[];
      final windows = AppWebviewWindows(
        create: (_) async => _FakePage(),
        arrange: (p) async {
          arranged.add(p.nativeHandle);
          return true;
        },
      );
      await windows.page(AppWebviewPurpose.agent);
      await windows.page(AppWebviewPurpose.agent);
      expect(arranged, [42]);
    });

    test(
      'se il runner non può affiancarla, la finestra si apre lo stesso',
      () async {
        final windows = AppWebviewWindows(
          create: (_) async => _FakePage(),
          arrange: (_) async => throw StateError('nessun runner'),
        );
        final p = await windows.page(AppWebviewPurpose.agent);
        expect(p.closed, isFalse);
      },
    );

    test('il pulsante apre la pagina iniziale in una finestra vuota, e '
        'rimette accanto quella già aperta senza cambiarle pagina', () async {
      var arranged = 0;
      final fake = _FakePage();
      final windows = AppWebviewWindows(
        create: (_) async => fake,
        arrange: (_) async {
          arranged++;
          return true;
        },
      );
      await windows.openBeside();
      expect(fake.launched, [kWebviewStartPage]);
      expect(arranged, 1);

      fake.navigate(const WebviewPageState(url: 'https://sito.test/'));
      await windows.openBeside();
      expect(fake.launched, [kWebviewStartPage]);
      expect(arranged, 2);
    });

    test(
      'chi ascolta sa quando la finestra si apre, cambia e si chiude',
      () async {
        final fake = _FakePage();
        final windows = AppWebviewWindows(
          create: (_) async => fake,
          arrange: (_) async => true,
        );
        var told = 0;
        windows.addListener(() => told++);
        await windows.page(AppWebviewPurpose.agent);
        expect(told, 1);
        fake.navigate(const WebviewPageState(url: 'https://sito.test/'));
        await Future<void>.delayed(Duration.zero);
        expect(told, 2);
        await fake.closeByPerson();
        await Future<void>.delayed(Duration.zero);
        expect(told, 3);
        expect(windows.current(AppWebviewPurpose.agent), isNull);
      },
    );
  });
}
