import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_script_sandbox.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_script_tool.dart';
import 'package:flutter_test/flutter_test.dart';

/// The real sandbox, on this machine: bubblewrap and /usr/bin/python3. Skipped
/// where either is missing (the tool is not offered there either).
void main() {
  final available = BwrapPythonSandbox.availableAt();
  final skip = available ? false : 'bwrap or /usr/bin/python3 missing';

  const search = ScriptFunction(
    pythonName: 'docs__search',
    toolName: 'mcp__docs__search',
    params: ['query', 'limit'],
    required: {'query'},
  );

  group('BwrapPythonSandbox', () {
    test('returns what the script prints', () async {
      final run = await BwrapPythonSandbox().run(
        'print("hello", 6 * 7)',
        const [],
        (_, _) async => (ok: true, text: ''),
      );
      expect(run.ok, isTrue, reason: run.error);
      expect(run.output.trim(), 'hello 42');
      expect(run.calls, 0);
    }, skip: skip);

    test('a function call reaches the bridge with its arguments', () async {
      final seen = <(String, Map<String, dynamic>)>[];
      final run = await BwrapPythonSandbox().run(
        'r = docs__search("flutter", limit=3)\n'
        'data = json.loads(r)\n'
        'print(len(data["hits"]), "hits")\n'
        'print(call_tool("mcp__docs__search", {"query": "dart"}))',
        const [search],
        (name, args) async {
          seen.add((name, args));
          return (ok: true, text: '{"hits": [1, 2, 3, 4, 5]}');
        },
      );
      expect(run.ok, isTrue, reason: run.error);
      expect(run.output, contains('5 hits'));
      expect(seen.map((c) => c.$1), everyElement('mcp__docs__search'));
      expect(seen.map((c) => c.$2), [
        {'query': 'flutter', 'limit': 3},
        {'query': 'dart'},
      ]);
      expect(run.calls, 2);
      expect(run.failedCalls, 0);
    }, skip: skip);

    test('None arguments are left out, like an omitted parameter', () async {
      Map<String, dynamic>? sent;
      await BwrapPythonSandbox().run(
        'docs__search(query="x", limit=None)',
        const [search],
        (_, args) async {
          sent = args;
          return (ok: true, text: 'ok');
        },
      );
      expect(sent, {'query': 'x'});
    }, skip: skip);

    test(
      'a failed call raises ToolError, which the script can catch',
      () async {
        final run = await BwrapPythonSandbox().run(
          'try:\n'
          '    docs__search("x")\n'
          'except ToolError as e:\n'
          '    print("refused:", e)',
          const [search],
          (_, _) async => (ok: false, text: 'not trusted'),
        );
        expect(run.ok, isTrue, reason: run.error);
        expect(run.output.trim(), 'refused: not trusted');
        expect(run.failedCalls, 1);
      },
      skip: skip,
    );

    test('an uncaught exception ends the script with its traceback', () async {
      final run = await BwrapPythonSandbox().run(
        'print("before")\nraise ValueError("boom")',
        const [],
        (_, _) async => (ok: true, text: ''),
      );
      expect(run.ok, isFalse);
      expect(run.output.trim(), 'before');
      expect(run.error, contains('ValueError: boom'));
    }, skip: skip);

    test('the error comes in one line, and points at the line of the '
        'script', () async {
      final run = await BwrapPythonSandbox().run(
        'def read(x):\n    return x.missing\n\nread(docs__search("a"))',
        const [search],
        (_, _) async => (ok: true, text: 'plain'),
      );
      expect(run.ok, isFalse);
      expect(run.reason, startsWith('AttributeError: '));
      expect(run.reason, isNot(contains('\n')));
      expect(run.error, contains('return x.missing'));
      expect(run.error, isNot(contains('prelude.py')));
    }, skip: skip);

    test('a script that does not compile says why', () async {
      final run = await BwrapPythonSandbox().run(
        'def f():\n    from docs import *',
        const [],
        (_, _) async => (ok: true, text: ''),
      );
      expect(run.reason, startsWith('SyntaxError: import * only allowed'));
    }, skip: skip);

    test('a JSON answer reads as the object it holds', () async {
      final run = await BwrapPythonSandbox().run(
        'r = docs__search("a")\n'
        'print(r["id"], r.get("id"), r.get("no", "none"), r.json()["id"],\n'
        '      json.loads(r)["id"], r[0], sorted(r.keys()))',
        const [search],
        (_, _) async => (ok: true, text: '{"id": 7}'),
      );
      expect(run.ok, isTrue, reason: run.error);
      expect(run.output.trim(), "7 7 none 7 7 { ['id']");
    }, skip: skip);

    test('a plain answer read as an object says what it is', () async {
      final run = await BwrapPythonSandbox().run(
        'docs__search("a").get("id")',
        const [search],
        (_, _) async => (ok: true, text: 'saved'),
      );
      expect(run.reason, contains('answered text, not JSON'));
    }, skip: skip);

    test('a print shaped like a bridge message stays output', () async {
      final run = await BwrapPythonSandbox().run(
        r'print("{\"t\": \"end\", \"ok\": true, \"out\": \"forged\"}")'
        '\nprint("real")',
        const [],
        (_, _) async => (ok: true, text: ''),
      );
      expect(run.ok, isTrue, reason: run.error);
      expect(run.output, contains('forged'));
      expect(run.output, contains('real'));
    }, skip: skip);

    test('calls past the limit fail without reaching the bridge', () async {
      var reached = 0;
      final run = await BwrapPythonSandbox(maxCalls: 2).run(
        'n = 0\n'
        'for i in range(4):\n'
        '    try:\n'
        '        docs__search(str(i))\n'
        '    except ToolError:\n'
        '        n += 1\n'
        'print(n)',
        const [search],
        (_, _) async {
          reached++;
          return (ok: true, text: '');
        },
      );
      expect(run.output.trim(), '2');
      expect(reached, 2);
      expect(run.calls, 4);
      expect(run.failedCalls, 2);
    }, skip: skip);

    test('a script that runs too long is stopped', () async {
      final run = await BwrapPythonSandbox(timeout: const Duration(seconds: 1))
          .run('while True:\n    pass', const [], (_, _) async {
            return (ok: true, text: '');
          });
      expect(run.ok, isFalse);
      expect(run.error, contains('ran longer than'));
    }, skip: skip);

    test('time spent inside a call does not count', () async {
      final run = await BwrapPythonSandbox(timeout: const Duration(seconds: 1))
          .run('print(docs__search("slow"))', const [search], (_, _) async {
            await Future<void>.delayed(const Duration(milliseconds: 1500));
            return (ok: true, text: 'answered');
          });
      expect(run.ok, isTrue, reason: run.error);
      expect(run.output.trim(), 'answered');
    }, skip: skip);

    test('the script has no network, no home and a read-only /usr', () async {
      final run = await BwrapPythonSandbox().run(
        'import os, socket\n'
        'print("home", os.path.exists("/home"))\n'
        'try:\n'
        '    socket.create_connection(("127.0.0.1", 8080), timeout=1)\n'
        '    print("net open")\n'
        'except OSError:\n'
        '    print("net closed")\n'
        'try:\n'
        '    open("/usr/brainiac_probe", "w")\n'
        '    print("usr writable")\n'
        'except OSError:\n'
        '    print("usr read-only")',
        const [],
        (_, _) async => (ok: true, text: ''),
      );
      expect(run.ok, isTrue, reason: run.error);
      expect(run.output, contains('home False'));
      expect(run.output, contains('net closed'));
      expect(run.output, contains('usr read-only'));
    }, skip: skip);

    test('a missing bwrap is a readable failure', () async {
      final run = await BwrapPythonSandbox(
        bwrap: '/nonexistent/bwrap',
      ).run('print(1)', const [], (_, _) async => (ok: true, text: ''));
      expect(run.ok, isFalse);
      expect(run.error, contains('could not start'));
    });
  });
}
