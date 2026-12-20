import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_git_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the author names BrainiacPlus, the engine and the model', () {
    expect(
      agentAuthorName(engine: 'llamacpp', model: 'qwen3.8-27b'),
      'BrainiacPlus (llamacpp · qwen3.8-27b)',
    );
    expect(
      agentAuthorName(engine: '', model: ''),
      'BrainiacPlus (motore non registrato)',
    );
    expect(agentAuthorName(engine: 'ds4', model: ''), 'BrainiacPlus (ds4)');
    expect(
      agentAuthorName(engine: 'custom', model: 'a<b>\nc'),
      'BrainiacPlus (custom · abc)',
    );
  });

  test('the engine follows the url that served last: a failover shows', () {
    expect(
      agentAuthorFor(
        lastUrl: '',
        lastModel: '',
        baseUrl: 'http://127.0.0.1:8081/v1',
        model: 'qwen3.8-27b',
      ),
      'BrainiacPlus (llamacpp · qwen3.8-27b)',
    );
    expect(
      agentAuthorFor(
        lastUrl: 'http://127.0.0.1:11434/v1',
        lastModel: 'qwen3:14b',
        baseUrl: 'http://127.0.0.1:8081/v1',
        model: 'qwen3.8-27b',
      ),
      'BrainiacPlus (ollama · qwen3:14b)',
    );
  });

  group('a real git commit', () {
    late Directory repo;

    setUp(() async {
      repo = Directory.systemTemp.createTempSync('agent_author');
      Future<void> git(List<String> args) async {
        final r = await Process.run('git', ['-C', repo.path, ...args]);
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }

      await git(['init', '-q']);
      await git(['config', 'user.name', 'Test User']);
      await git(['config', 'user.email', 'test@example.com']);
      await git(['config', 'commit.gpgsign', 'false']);
    });
    tearDown(() => repo.deleteSync(recursive: true));

    Future<String> commitWith(String command) async {
      final author = agentAuthorName(engine: 'llamacpp', model: 'qwen3.8-27b');
      final line = withAgentAuthor(
        "cd '${repo.path}' && echo x > f && git add f && $command",
        author,
      );
      final r = await Process.run('bash', ['-c', line]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final log = await Process.run('git', [
        '-C',
        repo.path,
        'log',
        '-1',
        '--format=%an <%ae>|%cn <%ce>',
      ]);
      return log.stdout.toString().trim();
    }

    test('author from the app, committer from git config', () async {
      expect(
        await commitWith("git commit -q -m 'x'"),
        'BrainiacPlus (llamacpp · qwen3.8-27b) <brainiacplus@local>'
        '|Test User <test@example.com>',
      );
    });

    test('-c user.* in the command does not change the author', () async {
      expect(
        await commitWith(
          "git -c user.name=Bot -c user.email=bot@x commit -q -m 'x'",
        ),
        startsWith(
          'BrainiacPlus (llamacpp · qwen3.8-27b) <brainiacplus@local>|',
        ),
      );
    });

    test('a name with quotes and dollars stays a name', () async {
      final line = withAgentAuthor(
        r'printf %s "$GIT_AUTHOR_NAME"',
        r"BrainiacPlus (custom · it's $(id))",
      );
      final r = await Process.run('bash', ['-c', line]);
      expect(r.stdout, r"BrainiacPlus (custom · it's $(id))");
    });
  });

  test(
    'every run of a built runner carries the author, committer untouched',
    () async {
      final project = Directory.systemTemp.createTempSync('agent_author_run');
      addTearDown(() => project.deleteSync(recursive: true));
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: OllamaService(
          baseUrl: 'http://127.0.0.1:8081/v1',
          model: 'qwen3.8-27b',
        ),
        projectPath: project.path,
        planMode: false,
        attended: true,
      );
      final result = await runner.executor.execute(
        const AgentToolCall(
          tool: ToolType.run,
          command:
              r'printf "%s|%s|%s" "$GIT_AUTHOR_NAME" "$GIT_AUTHOR_EMAIL" '
              r'"${GIT_COMMITTER_NAME-unset}"',
        ),
      );
      expect(
        result.output,
        contains(
          'BrainiacPlus (llamacpp · qwen3.8-27b)|brainiacplus@local|unset',
        ),
      );
    },
  );

  test('a cloud engine signs with its service id', () {
    expect(
      agentAuthorFor(
        lastUrl: 'https://api.anthropic.com',
        lastModel: 'claude-opus-5-5',
        baseUrl: 'https://api.anthropic.com',
        model: 'claude-opus-5-5',
      ),
      'BrainiacPlus (anthropic · claude-opus-5-5)',
    );
  });
}
