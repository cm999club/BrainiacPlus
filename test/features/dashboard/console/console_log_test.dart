import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/console/console_log.dart';
import 'package:brainiac_plus/features/dashboard/console/console_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const esc = '\u001b';
  List<String> texts(ConsoleLogBuffer b) => [
    for (final l in b.snapshot()) l.text,
  ];

  group('the log', () {
    test('chunks cut anywhere become the same lines', () {
      const whole =
          '$esc[32mVITE v7.1.2$esc[0m  ready in 412 ms\r\n'
          '  Local: http://localhost:5173/\r\n'
          'progress 10%\rprogress 90%\rdone\n'
          'last';
      final once = ConsoleLogBuffer()..append(whole);
      for (var size = 1; size < 9; size++) {
        final b = ConsoleLogBuffer();
        for (var i = 0; i < whole.length; i += size) {
          b.append(whole.substring(i, (i + size).clamp(0, whole.length)));
        }
        expect(texts(b), texts(once), reason: 'pieces of $size');
      }
      expect(texts(once), [
        'VITE v7.1.2  ready in 412 ms',
        '  Local: http://localhost:5173/',
        'done',
        'last',
      ]);
    });

    test('it forgets the oldest lines, and says how many', () {
      final b = ConsoleLogBuffer(maxLines: 100);
      for (var i = 0; i < 1000; i++) {
        b.append('line $i\n');
      }
      expect(b.snapshot().length, lessThanOrEqualTo(356));
      expect(b.snapshot().last.text, 'line 999');
      expect(b.dropped + b.snapshot().length, 1000);
    });

    test('lines of two commands go back in the order they came', () {
      final a = ConsoleLogBuffer(), b = ConsoleLogBuffer();
      a.append('a1\n');
      b.append('b1\n');
      a.append('a2\n');
      final merged = mergeLines([a.snapshot(), b.snapshot()]);
      expect([for (final (_, l) in merged) l.text], ['a1', 'b1', 'a2']);
      expect([for (final (i, _) in merged) i], [0, 1, 0]);
    });
  });

  test('how a line reads', () {
    final cases = {
      'Error: Cannot find module': LineTone.error,
      'found 0 errors': LineTone.plain,
      'found 0 vulnerabilities': LineTone.plain,
      '3 failed': LineTone.error,
      ' ✕ counts the beds': LineTone.error,
      'npm warn deprecated glob@7': LineTone.warning,
      r'$ npm install': LineTone.command,
      '    at Object.<anonymous> (a.js:1:2)': LineTone.dim,
      '  VITE v7  ready in 120 ms': LineTone.good,
      'GET /terror/errorless 200': LineTone.plain,
      'TypeError: x is undefined': LineTone.error,
    };
    cases.forEach((text, tone) => expect(toneOf(text), tone, reason: text));
    expect(toneOf('boom', raw: '$esc[31mboom$esc[0m'), LineTone.error);
  });

  group('the service', () {
    ServiceFacts read(String out) => (ConsoleLogBuffer()..append(out)).facts;

    test('Vite says its version, address and time', () {
      final f = read(
        '\n  $esc[32m$esc[1mVITE$esc[22m v7.1.2$esc[39m  '
        'ready in $esc[1m412$esc[22m ms\n'
        '  ➜  Local:   http://localhost:$esc[1m5104$esc[22m/\n'
        '  ➜  Network: use --host to expose\n',
      );
      expect(f.version, '7.1.2');
      expect(f.url, 'http://localhost:5104/');
      expect(f.readyIn, const Duration(milliseconds: 412));
      expect(f.ready, isTrue);
      expect(f.trouble, isNull);
    });

    test('uvicorn on every address is opened on this computer', () {
      final f = read(
        'INFO:     Uvicorn running on http://0.0.0.0:8000 '
        '(Press CTRL+C to quit)\n',
      );
      expect(f.url, 'http://127.0.0.1:8000');
      expect(f.ready, isTrue);
    });

    test('Flutter\'s DevTools are not the app\'s address', () {
      final f = read(
        'Flutter run key commands.\n'
        'A Dart VM Service on Linux is available at: http://127.0.0.1:4242/x=/\n'
        'The Flutter DevTools debugger and profiler on Linux is available at: '
        'http://127.0.0.1:9100?uri=http://127.0.0.1:4242/x=/\n',
      );
      expect(f.url, isNull);
      expect(f.devToolsUrl, startsWith('http://127.0.0.1:9100'));
      expect(f.ready, isTrue);
    });

    test('the troubles it knows', () {
      expect(
        read("Error: Cannot find module 'express'\n").trouble,
        ConsoleTrouble.packagesMissing,
      );
      expect(
        read("Error: Cannot find module './mine.js'\n").trouble,
        isNull,
        reason: 'a file of the project is not a package',
      );
      expect(
        read('/usr/bin/python3: No module named flask\n').trouble,
        ConsoleTrouble.packagesMissing,
      );
      expect(
        read('C:\\Python314\\python.exe: No module named flask\n').trouble,
        ConsoleTrouble.packagesMissing,
      );
      expect(read('python3: No module named pip\n').trouble, isNull);
      expect(
        read('ModuleNotFoundError: No module named "fastapi"\n').trouble,
        ConsoleTrouble.packagesMissing,
      );
      expect(
        read(
          'Error: listen EADDRINUSE: address already in use :::3000\n',
        ).trouble,
        ConsoleTrouble.portBusy,
      );
      final f = read('bash: line 1: pnpm: command not found\n');
      expect(f.trouble, ConsoleTrouble.toolMissing);
      expect(f.missingTool, 'pnpm');
    });

    test('its kind comes from the stack, else from the language', () {
      expect(ServiceKind.of('node.vite', ProjectKind.node), ServiceKind.vite);
      expect(ServiceKind.of(null, ProjectKind.flutter), ServiceKind.flutter);
      expect(ServiceKind.of(null, ProjectKind.unknown), ServiceKind.other);
    });

    test('times', () {
      expect(runningFor(const Duration(seconds: 9)), '9 s');
      expect(runningFor(const Duration(minutes: 3, seconds: 4)), '3 min 04 s');
      expect(runningFor(const Duration(hours: 1, minutes: 4)), '1 h 04 min');
      expect(tookLabel(const Duration(milliseconds: 1420)), '1.4 s');
    });
  });
}
