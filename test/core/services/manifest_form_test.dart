import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:brainiac_plus/core/services/manifest_form.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a command as the form shows it', () {
    test(
      'the project\'s port is written {port}, only where it stands alone',
      () {
        expect(
          commandToTemplate('go run . -addr 127.0.0.1:5123', 5123),
          'go run . -addr 127.0.0.1:{port}',
        );
        expect(
          commandToTemplate('docker run -p 5123:5123 img', 5123),
          'docker run -p {port}:{port} img',
        );
        // A longer number, a dotted one, a different port: left alone.
        expect(
          commandToTemplate('run --timeout 51230 --v 10.5123 --alt 5124', 5123),
          'run --timeout 51230 --v 10.5123 --alt 5124',
        );
      },
    );

    test('without a port, or without a command, nothing changes', () {
      expect(commandToTemplate('cargo run', null), 'cargo run');
      expect(commandToTemplate(null, 5123), isNull);
    });

    test('{port} is filled back, blank is «none», edges are trimmed', () {
      expect(
        commandFromTemplate('  go run . -addr :{port}  ', 5123),
        'go run . -addr :5123',
      );
      expect(commandFromTemplate('   ', 5123), isNull);
      expect(commandFromTemplate('', null), isNull);
    });

    test('what the form shows round-trips to what the manifest holds', () {
      for (final stored in [
        'go run . -addr 127.0.0.1:5123',
        'env PORT=5123 cargo run --quiet',
        'cd web && npm run dev -- --port 5123 --strictPort',
        'http://127.0.0.1:5123/docs',
        'cargo test',
      ]) {
        expect(
          commandFromTemplate(commandToTemplate(stored, 5123) ?? '', 5123),
          stored,
        );
      }
    });

    test('changing the port changes every place the command used it', () {
      final shown = commandToTemplate('serve -p 5123 --origin :5123', 5123)!;
      expect(commandFromTemplate(shown, 5200), 'serve -p 5200 --origin :5200');
    });

    test('{port} with no port to fill is told', () {
      expect(usesPortPlaceholder('serve {port}'), isTrue);
      expect(usesPortPlaceholder('serve 5123'), isFalse);
      expect(commandFromTemplate('serve {port}', null), 'serve {port}');
    });
  });

  group('the port field', () {
    test('empty is «no port»', () {
      expect(parsePortField(''), (port: null, error: null));
      expect(parsePortField('  '), (port: null, error: null));
    });

    test('1024 to 65535', () {
      expect(parsePortField('5123'), (port: 5123, error: null));
      expect(parsePortField(' 1024 ').port, 1024);
      expect(parsePortField('65535').port, 65535);
      for (final bad in ['80', '1023', '65536', '-5', 'abc', '51.2', '5e3']) {
        final r = parsePortField(bad);
        expect(r.port, isNull, reason: bad);
        expect(r.error, 'Un numero da 1024 a 65535', reason: bad);
      }
    });
  });

  group('a server that never returns', () {
    const server = RunShape.server;

    test('a server before an && is told', () {
      for (final run in [
        'go run . -addr 127.0.0.1:5123 && echo ready',
        'uv run fastapi dev main.py --port 5123 && xdg-open http://127.0.0.1',
        'python3 -m http.server 8000 && echo hi',
        'npm run dev && npm test',
        'go run . -addr :{port} && echo',
      ]) {
        expect(
          serverChainWarning(run, shape: server, port: 5123),
          'Un server in catena && non ritorna: ciò che segue non parte mai. '
          'Mettilo per ultimo.',
          reason: run,
        );
      }
    });

    test('a server last, or none at all, is fine', () {
      for (final run in [
        'go run . -addr 127.0.0.1:5123',
        'npm install && npm run dev',
        'uv sync && uv run fastapi dev main.py --port 5123',
        'cd web && go run . -addr 127.0.0.1:5123',
        'go build ./... && go vet ./...',
        '',
      ]) {
        expect(
          serverChainWarning(run, shape: server, port: 5123),
          isNull,
          reason: run,
        );
      }
      expect(serverChainWarning(null, shape: server), isNull);
    });

    test('only a server-shaped project is asked', () {
      for (final shape in [
        RunShape.oneShot,
        RunShape.device,
        RunShape.window,
        RunShape.none,
      ]) {
        expect(serverChainWarning('npm run dev && echo', shape: shape), isNull);
      }
    });
  });

  test('every shape has an Italian label', () {
    expect({for (final s in RunShape.values) s.label}.length, 5);
    expect(RunShape.server.label, 'Server su una porta');
  });
}
