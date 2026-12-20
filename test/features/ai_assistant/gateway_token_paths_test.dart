import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:flutter_test/flutter_test.dart';

/// The review's probes: a project link to `~/.brainiac/gateway`, the
/// executor's read of the token file, and the policy on resolved paths.
void main() {
  const refusal =
      "I token del gateway e di GitHub li legge e li scrive solo l'app.";
  late Directory base;
  late Directory home;
  late Directory project;

  setUp(() {
    base = Directory.systemTemp.createTempSync('gw_token_paths');
    home = Directory('${base.path}/home')..createSync();
    project = Directory('${home.path}/proj')..createSync();
    File('${home.path}/.brainiac/gateway/desktop.token')
      ..createSync(recursive: true)
      ..writeAsStringSync('original\n');
    File('${home.path}/.brainiac/social/ig_token')
      ..createSync(recursive: true)
      ..writeAsStringSync('meta-original');
    Link('${project.path}/assets').createSync('../.brainiac/gateway');
    Link('${project.path}/social').createSync('${home.path}/.brainiac/social');
  });
  tearDown(() => base.deleteSync(recursive: true));

  AgentToolExecutor exec({CommandRunner? run}) => AgentToolExecutor(
    workspaceRoot: project.path,
    lockedFiles: const {},
    policy: ExecutionPolicy.forProject(project.path, attended: true),
    homeDir: () => home.path,
    runCommand: run ?? (c) async => const ProcessRunResult.ok('ran'),
  );

  group('through a link inside the project', () {
    test('write_file is refused and the file is untouched', () async {
      final r = await exec().execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'assets/desktop.token',
          content: 'agent-chosen',
        ),
      );
      expect(r.ok, isFalse, reason: r.output);
      expect(
        File('${home.path}/.brainiac/gateway/desktop.token').readAsStringSync(),
        'original\n',
      );
    });

    test('edit_file is refused', () async {
      final r = await exec().execute(
        const AgentToolCall(
          tool: ToolType.editFile,
          path: 'social/ig_token',
          oldText: 'meta-original',
          newText: 'x',
        ),
      );
      expect(r.ok, isFalse, reason: r.output);
      expect(
        File('${home.path}/.brainiac/social/ig_token').readAsStringSync(),
        'meta-original',
      );
    });

    test('list_dir, read_file and grep are refused', () async {
      for (final call in [
        const AgentToolCall(tool: ToolType.listDir, path: 'assets'),
        const AgentToolCall(
          tool: ToolType.readFile,
          path: 'assets/desktop.token',
        ),
        const AgentToolCall(tool: ToolType.grep, path: 'assets', query: 'orig'),
        const AgentToolCall(
          tool: ToolType.grep,
          path: 'social/ig_token',
          query: 'meta',
        ),
      ]) {
        final r = await exec().execute(call);
        expect(r.ok, isFalse, reason: '${call.tool} ${r.output}');
        expect(r.output, refusal, reason: '${call.tool}');
      }
    });

    test(
      'a new file under a dangling-new folder of the link is refused',
      () async {
        final r = await exec().execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'assets/sub/new.token',
            content: 'x',
          ),
        );
        expect(r.ok, isFalse, reason: r.output);
        expect(
          Directory('${home.path}/.brainiac/gateway/sub').existsSync(),
          isFalse,
        );
      },
    );

    test('grep over the project does not walk into the link', () async {
      final r = await exec().execute(
        const AgentToolCall(tool: ToolType.grep, query: 'original'),
      );
      expect(r.output, isNot(contains('desktop.token')));
    });
  });

  group('a .. after a link is resolved on disk, not lexically', () {
    // `assets` is the link of setUp (-> gateway) or one to ~/.brainiac.
    for (final (label, toBrainiac) in [
      ('assets -> ../.brainiac/gateway', false),
      ('assets -> <home>/.brainiac', true),
    ]) {
      group(label, () {
        late String viaGateway; // path to the gateway folder through assets
        setUp(() {
          if (toBrainiac) {
            Link('${project.path}/assets').deleteSync();
            Link('${project.path}/assets').createSync('${home.path}/.brainiac');
            viaGateway = 'assets/../.brainiac/gateway';
          } else {
            // ../gateway from inside the link is the folder next to it:
            // ~/.brainiac/gateway/../gateway. Same folder, other spelling.
            viaGateway = 'assets/../gateway';
          }
        });

        test('read_file is refused', () async {
          final r = await exec().execute(
            AgentToolCall(
              tool: ToolType.readFile,
              path: '$viaGateway/desktop.token',
            ),
          );
          expect(r.ok, isFalse, reason: r.output);
          expect(r.output, refusal);
        });

        test('list_dir of the gateway folder is refused', () async {
          final r = await exec().execute(
            AgentToolCall(tool: ToolType.listDir, path: viaGateway),
          );
          expect(r.ok, isFalse, reason: r.output);
          expect(r.output, refusal);
        });

        test('grep through it is refused and never shows the token', () async {
          File(
            '${home.path}/.brainiac/gateway/desktop.token',
          ).writeAsStringSync('needle-token-value-12345\n');
          final r = await exec().execute(
            AgentToolCall(
              tool: ToolType.grep,
              path: viaGateway,
              query: 'needle',
            ),
          );
          expect(r.ok, isFalse, reason: r.output);
          expect(r.output, isNot(contains('needle-token')));
        });

        for (final suffix in ['assets/..', 'assets/../']) {
          if (toBrainiac) continue;
          test('grep path=$suffix never reads the token file', () async {
            File(
              '${home.path}/.brainiac/gateway/desktop.token',
            ).writeAsStringSync('needle-token-value-12345\n');
            File(
              '${home.path}/.brainiac/social/ig_token',
            ).writeAsStringSync('needle-social-value-12345\n');
            File(
              '${home.path}/.brainiac/notes.txt',
            ).writeAsStringSync('needle in a plain file\n');
            final r = await exec().execute(
              AgentToolCall(tool: ToolType.grep, path: suffix, query: 'needle'),
            );
            expect(r.output, isNot(contains('needle-token')));
            expect(r.output, isNot(contains('needle-social')));
            expect(r.output, isNot(contains('desktop.token')));
            expect(r.output, isNot(contains('ig_token')));
            // The rest of ~/.brainiac is still searched.
            expect(r.output, contains('notes.txt'));
          });
        }

        test('write_file leaves the real token file untouched', () async {
          // A write is resolved lexically (resolveWithin) and lands in the
          // project: it never reaches the gateway folder.
          await exec().execute(
            AgentToolCall(
              tool: ToolType.writeFile,
              path: '$viaGateway/desktop.token',
              content: 'agent',
            ),
          );
          expect(
            File(
              '${home.path}/.brainiac/gateway/desktop.token',
            ).readAsStringSync(),
            'original\n',
          );
        });
      });
    }

    test('list_dir assets/.. lands on ~/.brainiac and is not a secret path '
        'by itself, but assets/../gateway is', () {
      expect(isGatewaySecretPath('${project.path}/assets/../gateway'), isTrue);
      expect(
        isGatewaySecretPath('${project.path}/assets/../gateway/desktop.token'),
        isTrue,
      );
      expect(isGatewaySecretPath('${project.path}/assets/..'), isFalse);
    });
  });

  group('isGatewaySecretPath', () {
    test('follows links to the deepest existing ancestor', () {
      expect(isGatewaySecretPath('${project.path}/assets'), isTrue);
      expect(
        isGatewaySecretPath('${project.path}/assets/desktop.token'),
        isTrue,
      );
      expect(isGatewaySecretPath('${project.path}/assets/a/b/c'), isTrue);
      expect(isGatewaySecretPath('${project.path}/social/ig_token'), isTrue);
      expect(isGatewaySecretPath('${project.path}/lib/a.dart'), isFalse);
    });

    test('a dangling link to the folder is followed too', () {
      Link(
        '${project.path}/ghost',
      ).createSync('${home.path}/.brainiac/gateway/x');
      expect(isGatewaySecretPath('${project.path}/ghost'), isTrue);
    });

    test('a link loop does not hang or throw', () {
      Link('${project.path}/a').createSync('${project.path}/b');
      Link('${project.path}/b').createSync('${project.path}/a');
      expect(isGatewaySecretPath('${project.path}/a/x'), isFalse);
    });

    test('the lexical form still counts', () {
      expect(isGatewaySecretPath('/nope/.brainiac/gateway/x'), isTrue);
      expect(isGatewaySecretPath('/nope/.brainiac/social'), isTrue);
      expect(isGatewaySecretPath('/nope/.brainiac/gateway-notes'), isFalse);
    });
  });

  group('the policy judges the resolved path', () {
    test('a write through the link is denied', () {
      final d = ExecutionPolicy.forProject(project.path, attended: true).check(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: 'assets/desktop.token',
          content: 'x',
        ),
        workspaceRoot: project.path,
      );
      expect(d.allowed, isFalse);
      expect(d.reason, refusal);
    });
  });

  group('the token the executor hides', () {
    const secret = 'plainwordsecret-0123456789';

    Future<String> out() async => (await exec(
      run: (c) async => const ProcessRunResult.ok('x $secret y'),
    ).execute(const AgentToolCall(tool: ToolType.run, command: 'echo'))).output;

    test('reads desktop.token and claude-code.token', () async {
      File(
        '${home.path}/.brainiac/gateway/desktop.token',
      ).writeAsStringSync('$secret\n');
      expect(await out(), isNot(contains(secret)));
      File('${home.path}/.brainiac/gateway/desktop.token').deleteSync();
      File(
        '${home.path}/.brainiac/gateway/claude-code.token',
      ).writeAsStringSync('$secret\n');
      expect(await out(), isNot(contains(secret)));
    });

    test('a FIFO as the token file does not block', () async {
      File('${home.path}/.brainiac/gateway/desktop.token').deleteSync();
      Process.runSync('mkfifo', [
        '${home.path}/.brainiac/gateway/desktop.token',
      ]);
      final sw = Stopwatch()..start();
      final o = await out();
      expect(o, 'x $secret y');
      expect(sw.elapsedMilliseconds, lessThan(3000));
    });

    test('a one-letter token file does not garble the output', () async {
      File(
        '${home.path}/.brainiac/gateway/desktop.token',
      ).writeAsStringSync('e');
      // A link to a big file is not read either.
      expect(await out(), 'x $secret y');
    });

    test(
      'a changed file is read again (cache keyed by mtime and size)',
      () async {
        final f = File('${home.path}/.brainiac/gateway/desktop.token');
        final ex = exec(
          run: (c) async => const ProcessRunResult.ok('x $secret y'),
        );
        const call = AgentToolCall(tool: ToolType.run, command: 'echo');
        f.writeAsStringSync('zzzzzzzz-other-secret\n');
        expect((await ex.execute(call)).output, 'x $secret y');
        f.writeAsStringSync('$secret\n');
        expect((await ex.execute(call)).output, isNot(contains(secret)));
      },
    );
  });
}
