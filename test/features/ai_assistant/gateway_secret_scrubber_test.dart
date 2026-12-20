import 'dart:io';

import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/gateway_secret_scrubber.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart'
    show gatewayKnownSecrets;
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

final _token = 'bpgw_${'A1b_-' * 8}xyz'; // 5*8+3 = 43 characters
const _meta = 'EAAGm0PX4ZCpsBOtestmetatoken1234567890';
const _hidden = '[valore nascosto: token]';

void main() {
  test('the test token has the real shape', () {
    expect(_token.length, 'bpgw_'.length + 43);
  });

  group('scrubGatewaySecrets', () {
    test('scrubs a bpgw_ token inside a command output', () {
      final out = scrubGatewaySecrets('Authorization: Bearer $_token\nok');
      expect(out, 'Authorization: Bearer $_hidden\nok');
    });

    test('scrubs a known Meta token', () {
      final out = scrubGatewaySecrets(
        'token=$_meta;',
        known: const [_meta, ''],
      );
      expect(out, 'token=$_hidden;');
    });

    test('empty known values do not corrupt the text', () {
      expect(scrubGatewaySecrets('abc', known: const ['']), 'abc');
    });

    test('scrubs GitHub tokens of every kind', () {
      final user = 'ghu_${'a1B2' * 9}';
      final refresh = 'ghr_${'Z9' * 38}';
      final pat = 'github_pat_${'x_Y1' * 20}';
      final out = scrubGatewaySecrets(
        'GH_TOKEN=$user r=$refresh p=$pat gho_${'q' * 36}.',
      );
      expect(out, 'GH_TOKEN=$_hidden r=$_hidden p=$_hidden $_hidden.');
    });

    test('a short gh*_ word is not a token', () {
      const text = 'ghu_short ghp_ github_pat_x\n';
      expect(scrubGatewaySecrets(text), text);
    });

    test('leaves text without tokens untouched', () {
      const text = 'bpgw_short and nothing else\n';
      expect(scrubGatewaySecrets(text), text);
    });
  });

  test('gatewayClaudeDesktopTokenPath', () {
    expect(
      gatewayClaudeDesktopTokenPath('/home/u'),
      '/home/u/.brainiac/gateway/claude-desktop.token',
    );
  });

  test('gatewayKnownSecrets reads claude-desktop.token and the old file', () {
    final h = Directory.systemTemp.createTempSync('gw_known');
    addTearDown(() => h.deleteSync(recursive: true));
    for (final (name, v) in [
      ('claude-desktop.token', 'bpgw_new_desktop_1'),
      ('desktop.token', 'bpgw_old_desktop_2'),
      ('claude-code.token', 'bpgw_code_3_xxxx'),
    ]) {
      File('${h.path}/.brainiac/gateway/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync('$v\n');
    }
    expect(
      gatewayKnownSecrets(h.path),
      containsAll([
        'bpgw_new_desktop_1',
        'bpgw_old_desktop_2',
        'bpgw_code_3_xxxx',
      ]),
    );
  });

  test('gatewayKnownSecrets reads the GitHub App token too', () {
    final h = Directory.systemTemp.createTempSync('gw_known_gh');
    addTearDown(() => h.deleteSync(recursive: true));
    final value = 'app-token-without-a-known-shape-42';
    File('${h.path}/.brainiac/github/app_token.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '{"token":"$value","login":"x","createdAt":"2026-11-29T00:00:00Z"}',
      );
    expect(gatewayKnownSecrets(h.path), contains(value));
  });

  test('gatewayDesktopTokenPath', () {
    expect(
      gatewayDesktopTokenPath('/home/u'),
      '/home/u/.brainiac/gateway/desktop.token',
    );
  });

  group('executor', () {
    late Directory project;
    setUp(() {
      project = Directory.systemTemp.createTempSync('gw_secrets');
      File('${project.path}/.brainiac/gateway/desktop.token')
        ..createSync(recursive: true)
        ..writeAsStringSync('$_token\n');
      File('${project.path}/.brainiac/social/ig_token')
        ..createSync(recursive: true)
        ..writeAsStringSync(_meta);
      File('${project.path}/lib/a.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('hello bpgw_ and EAAG\n');
    });
    tearDown(() => project.deleteSync(recursive: true));

    AgentToolExecutor exec({String? home, CommandRunner? run}) =>
        AgentToolExecutor(
          workspaceRoot: project.path,
          lockedFiles: const {},
          policy: ExecutionPolicy.forProject(project.path, attended: true),
          homeDir: () => home,
          runCommand: run ?? (c) async => ProcessRunResult.ok('out $_token'),
        );

    const refusal =
        "I token del gateway e di GitHub li legge e li scrive solo l'app.";

    test('read_file of a secret path is denied', () async {
      final r = await exec().execute(
        const AgentToolCall(
          tool: ToolType.readFile,
          path: '.brainiac/social/ig_token',
        ),
      );
      expect(r.ok, isFalse);
      expect(r.output, refusal);
    });

    test('list_dir and grep of a secret folder are denied', () async {
      for (final call in [
        const AgentToolCall(tool: ToolType.listDir, path: '.brainiac/gateway'),
        const AgentToolCall(
          tool: ToolType.grep,
          path: '.brainiac/gateway',
          query: 'bpgw',
        ),
        const AgentToolCall(
          tool: ToolType.grep,
          path: '.brainiac/social/ig_token',
          query: 'EAAG',
        ),
      ]) {
        final r = await exec().execute(call);
        expect(r.ok, isFalse);
        expect(r.output, refusal);
      }
    });

    test('grep over the parent skips secret files without failing', () async {
      final r = await exec().execute(
        const AgentToolCall(tool: ToolType.grep, query: 'bpgw_|EAAG'),
      );
      expect(r.ok, isTrue);
      expect(r.output, isNot(contains('.brainiac/')));
      expect(r.output, contains('lib/a.txt'));
    });

    test('list_dir of the parent still works', () async {
      final r = await exec().execute(
        const AgentToolCall(tool: ToolType.listDir, path: '.brainiac'),
      );
      expect(r.ok, isTrue);
      expect(r.output, contains('gateway/'));
    });

    test('a bpgw_ token in a command output never reaches the model', () async {
      final r = await exec().execute(
        const AgentToolCall(tool: ToolType.run, command: 'echo hi'),
      );
      // The older generic redaction may get there first: either way it is gone.
      expect(r.output, isNot(contains(_token)));
    });

    group('desktop.token value that does not look like bpgw_', () {
      const secret = 'plainwordsecret';
      late Directory home;
      setUp(() {
        home = Directory.systemTemp.createTempSync('gw_home');
        File(gatewayDesktopTokenPath(home.path))
          ..createSync(recursive: true)
          ..writeAsStringSync('$secret\n');
      });
      tearDown(() => home.deleteSync(recursive: true));

      test('hidden on the normal path', () async {
        final r = await exec(
          home: home.path,
          run: (c) async => ProcessRunResult.ok('token is $secret ok'),
        ).execute(const AgentToolCall(tool: ToolType.run, command: 'echo'));
        expect(r.output, 'token is $_hidden ok');
      });

      test('hidden on the crash path', () async {
        final r = await exec(
          home: home.path,
          run: (c) async => throw StateError('boom $secret'),
        ).execute(const AgentToolCall(tool: ToolType.run, command: 'echo'));
        expect(r.ok, isFalse);
        expect(r.output, contains(_hidden));
        expect(r.output, isNot(contains(secret)));
      });

      test(
        'without a token file nothing is hidden and nothing breaks',
        () async {
          final r = await exec(
            home: '${home.path}/missing',
            run: (c) async => ProcessRunResult.ok('x $secret'),
          ).execute(const AgentToolCall(tool: ToolType.run, command: 'echo'));
          expect(r.output, 'x $secret');
        },
      );
    });
  });
}
