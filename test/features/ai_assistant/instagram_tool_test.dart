import 'dart:io';

import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart'
    show NativeToolCall;
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/attached_roots.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/instagram_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Host implements InstagramToolHost {
  final asked =
      <({InstagramAsk ask, String? video, CancellationSignal? stop})>[];
  String says = 'fatto';

  @override
  Future<({bool ok, String text})> run(
    InstagramAsk ask, {
    String? video,
    CancellationSignal? stop,
  }) async {
    asked.add((ask: ask, video: video, stop: stop));
    return (ok: true, text: says);
  }
}

void main() {
  final parser = ToolCallParser();

  AgentToolCall native(String arguments) => parser.parseNative([
    NativeToolCall(id: 'c1', name: 'instagram', arguments: arguments),
  ]).single;
  AgentToolCall fenced(String json) =>
      parser.parse('```tool\n$json\n```').single;

  InstagramAsk ask(String arguments) {
    final (:ask, :error) = InstagramAsk.parse(native(arguments));
    expect(error, isNull, reason: arguments);
    return ask!;
  }

  String wrong(String arguments) {
    final (:ask, :error) = InstagramAsk.parse(native(arguments));
    expect(ask, isNull, reason: arguments);
    return error!;
  }

  test('the tool is in the catalogue only when a profile is connected', () {
    List<String> names({required bool instagram}) => [
      for (final t in AgentToolSchemas.forRun(
        const CodeMapFeatures(),
        sandbox: false,
        instagram: instagram,
      ))
        (t['function'] as Map)['name'] as String,
    ];
    expect(names(instagram: false), isNot(contains('instagram')));
    expect(names(instagram: true), contains('instagram'));
    expect(AgentToolCall.typeFromName('instagram'), ToolType.instagram);
    expect(AgentToolCall.nameOf(ToolType.instagram), 'instagram');
  });

  test('the next request knows what is already out, and only that', () {
    ToolResult said(String action, String output, {bool ok = true}) =>
        ToolResult(
          call: AgentToolCall(tool: ToolType.instagram, action: action),
          ok: ok,
          output: output,
        );
    final digest = AiChatController.historyDigestOf(
      AgentRunResult(
        steps: [
          AgentStep(
            assistantText: '',
            results: [
              said('recent', 'Ultimi post di @casa.di.prova'),
              said('check', 'Come reel può uscire.'),
              said('publish', 'Pubblicato su @casa.di.prova: reel «a.mp4».'),
            ],
          ),
        ],
        completed: true,
        iterations: 1,
      ),
    );
    expect(digest, contains('Pubblicato su @casa.di.prova: reel «a.mp4».'));
    expect(digest, isNot(contains('Ultimi post')));
    expect(digest, isNot(contains('può uscire')));
  });

  test('only the readings are not a publication', () {
    CapabilityClass of(String? action) => capabilityOfCall(
      AgentToolCall(tool: ToolType.instagram, action: action),
    );
    expect(of('accounts'), CapabilityClass.retrieval);
    expect(of('recent'), CapabilityClass.retrieval);
    expect(of(' Check '), CapabilityClass.retrieval);
    expect(of('publish'), CapabilityClass.publication);
    expect(of('delete'), CapabilityClass.publication);
    expect(of(null), CapabilityClass.publication);
  });

  group('what the model asks', () {
    test('a whole post', () {
      final a = ask(
        '{"action":"publish","account":"@casa.di.prova","path":"a.mp4",'
        '"kind":"reel","collaborators":"@bottega_di_prova, altro",'
        '"cover_seconds":2.5,"made_with_ai":true,"content":" Guarda "}',
      );
      expect(a.publishes, isTrue);
      expect(a.account, 'casa.di.prova');
      expect(a.path, 'a.mp4');
      expect(a.kind, InstagramPostKind.reel);
      expect(a.collaborators, ['bottega_di_prova', 'altro']);
      expect(a.cover, const Duration(milliseconds: 2500));
      expect(a.madeWithAi, isTrue);
      expect(a.caption, 'Guarda');
    });

    test('what it leaves out is a reel from its first frame, without the '
        'label', () {
      final a = ask('{"action":"publish","path":"a.mp4"}');
      expect(a.kind, InstagramPostKind.reel);
      expect(a.cover, Duration.zero);
      expect(a.madeWithAi, isFalse);
      expect(a.account, isEmpty);
      expect(a.collaborators, isEmpty);
      expect(a.caption, isEmpty);
    });

    test('text where a number, a yes or a list was meant', () {
      final a = ask(
        '{"action":"check","path":"a.mp4","kind":"Reels","cover_seconds":"3",'
        '"made_with_ai":"True","collaborators":["@uno","due"]}',
      );
      expect(a.cover, const Duration(seconds: 3));
      expect(a.madeWithAi, isTrue);
      expect(a.collaborators, ['uno', 'due']);
    });

    test('the profiles and their posts need no video', () {
      expect(ask('{"action":"accounts"}').path, isEmpty);
      expect(
        ask('{"action":"recent","account":"@casa.di.prova"}').account,
        'casa.di.prova',
      );
    });

    test('what it cannot do is said before the person is asked', () {
      expect(wrong('{"action":"delete"}'), contains('accounts, recent'));
      expect(wrong('{"action":"publish"}'), contains('"path"'));
      expect(
        wrong('{"action":"publish","path":"a.jpg","kind":"photo"}'),
        contains('Photos'),
      );
      expect(
        wrong(
          '{"action":"publish","path":"a.mp4","kind":"story","content":"x"}',
        ),
        contains('no text'),
      );
      expect(
        wrong(
          '{"action":"publish","path":"a.mp4","kind":"story",'
          '"collaborators":"@uno"}',
        ),
        contains('no collaborators'),
      );
      for (final bad in ['"presto"', '-1']) {
        expect(
          wrong('{"action":"publish","path":"a.mp4","cover_seconds":$bad}'),
          contains('cover_seconds'),
        );
      }
      expect(
        wrong('{"action":"publish","path":"a.mp4","made_with_ai":"forse"}'),
        contains('made_with_ai'),
      );
    });
  });

  group('a call the model wrote badly', () {
    const head =
        '"action": "publish", "path": "a.mp4", "kind": "reel", '
        '"made_with_ai": true, "cover_seconds": 4';

    void whole(AgentToolCall call, String caption) {
      final a = InstagramAsk.parse(call).ask!;
      expect(a.caption, caption);
      expect(a.madeWithAi, isTrue);
      expect(a.cover, const Duration(seconds: 4));
      expect(a.path, 'a.mp4');
    }

    test('newlines inside the text, wherever the text is', () {
      whole(native('{$head, "content": "Uno.\n\nDue."}'), 'Uno.\n\nDue.');
      whole(
        fenced('{"tool": "instagram", $head, "content": "Uno.\n\nDue."}'),
        'Uno.\n\nDue.',
      );
      whole(
        fenced('{"tool": "instagram", "content": "Uno.\nDue.", $head}'),
        'Uno.\nDue.',
      );
    });

    test('quotes inside the text: nothing written before it is lost', () {
      whole(
        fenced('{"tool": "instagram", $head, "content": "Lei dice "no"."}'),
        'Lei dice "no".',
      );
    });

    test('a text with no sure end: refused, instead of publishing without '
        'the label or with half a call in the text', () {
      for (final tail in [
        '"content": "Lei dice "no".", "made_with_ai": true}',
        '"content": "Lei dice "no".", "kind": "story"}',
      ]) {
        final (:ask, :error) = InstagramAsk.parse(
          native('{"action": "publish", "path": "a.mp4", $tail'),
        );
        expect(ask, isNull);
        expect(error, contains('quotes'));
      }
    });

    test('the parameters as tags', () {
      final call = parser
          .parse(
            '<tool_call>\n<function=instagram>\n'
            '<parameter=action>\npublish\n</parameter>\n'
            '<parameter=path>\na.mp4\n</parameter>\n'
            '<parameter=made_with_ai>\ntrue\n</parameter>\n'
            '<parameter=cover_seconds>\n4\n</parameter>\n'
            '<parameter=content>\nUno.\nDue.\n</parameter>\n'
            '</function>\n</tool_call>',
          )
          .single;
      whole(call, 'Uno.\nDue.');
    });

    test('written again as a block it is the same call', () {
      final first = native(
        '{$head, "account": "casa.di.prova", "content": "Lei: \\"no\\".\\nE '
        'poi."}',
      );
      final again = fenced(
        ToolCallParser.renderBlock(
          first,
        ).replaceAll('```tool\n', '').replaceAll('\n```', ''),
      );
      expect(again.postJson, first.postJson);
      expect(again.content, first.content);
      expect(again.path, first.path);
      expect(again.action, first.action);
    });
  });

  group('in a run', () {
    late Directory home;
    late Directory project;
    late _Host host;

    setUp(() {
      home = Directory(
        Directory.systemTemp
            .createTempSync('bp-ig-tool')
            .resolveSymbolicLinksSync(),
      );
      project = Directory(p.join(home.path, 'sito'))..createSync();
      host = _Host();
    });
    tearDown(() => home.deleteSync(recursive: true));

    AgentToolExecutor executor({
      InstagramToolHost? to,
      bool plan = false,
      List<AttachedRoot> attached = const [],
    }) => AgentToolExecutor(
      workspaceRoot: project.path,
      runCommand: (_, {String? cwd}) async => fail('no command here'),
      homeDir: () => home.path,
      instagram: to,
      readOnly: plan,
      attachedRoots: () => attached,
    );

    const publish = AgentToolCall(
      tool: ToolType.instagram,
      action: 'publish',
      path: 'exports/a.mp4',
      content: 'Guarda',
    );

    test('without a chat in front of someone it does nothing', () async {
      final r = await executor().execute(publish);
      expect(r.ok, isFalse);
      expect(r.output, startsWith('Refused: Instagram'));
      expect(r.output, contains('Connessioni → Instagram'));
    });

    test('the video is found in the project, at home and in a folder '
        'attached to the chat', () async {
      final films = Directory(p.join(home.path, 'film'))..createSync();
      File(p.join(films.path, 'b.mp4')).writeAsStringSync('b');
      final e = executor(
        to: host,
        attached: [AttachedRoot(path: films.path, alias: 'film')],
      );
      for (final path in ['exports/a.mp4', '~/Video/c.mp4', '@film/b.mp4']) {
        final r = await e.execute(
          AgentToolCall(tool: ToolType.instagram, action: 'check', path: path),
        );
        expect(r.ok, isTrue, reason: r.output);
      }
      expect(host.asked.map((a) => a.video), [
        p.join(project.path, 'exports', 'a.mp4'),
        p.join(home.path, 'Video', 'c.mp4'),
        p.join(films.path, 'b.mp4'),
      ]);
      expect(host.asked.map((a) => a.ask.path), [
        'exports/a.mp4',
        '~/Video/c.mp4',
        '@film/b.mp4',
      ]);
    });

    test('never out of the folders where the app keeps its secrets', () async {
      final r = await executor(to: host).execute(
        const AgentToolCall(
          tool: ToolType.instagram,
          action: 'publish',
          path: '~/.brainiac/social/instagram.key',
        ),
      );
      expect(r.ok, isFalse);
      expect(host.asked, isEmpty);
    });

    test('a wrong call never reaches Instagram', () async {
      final r = await executor(to: host).execute(
        const AgentToolCall(tool: ToolType.instagram, action: 'publish'),
      );
      expect(r.ok, isFalse);
      expect(r.output, contains('"path"'));
      expect(host.asked, isEmpty);
    });

    test(
      'while planning it reads, and only says what it would publish',
      () async {
        final e = executor(to: host, plan: true);
        final r = await e.execute(publish);
        expect(
          r.output,
          '[plan mode] would publish exports/a.mp4 as a reel: Guarda',
        );
        expect(host.asked, isEmpty);
        await e.execute(
          const AgentToolCall(tool: ToolType.instagram, action: 'accounts'),
        );
        expect(host.asked.single.ask.action, 'accounts');
        expect(host.asked.single.video, isNull);
      },
    );

    test('«Ferma» reaches the post on its way out', () async {
      final signal = CancellationSignal();
      final e = executor(to: host)..runSignal = signal;
      await e.execute(publish);
      expect(host.asked.single.stop, same(signal));
    });

    test('a key in what comes back does not reach the model', () async {
      final key = 'EAA${'k1Z9' * 40}';
      host.says = 'Ultimi post: «$key»';
      final r = await executor(to: host).execute(
        const AgentToolCall(tool: ToolType.instagram, action: 'recent'),
      );
      expect(r.output, isNot(contains(key)));
      expect(r.output, contains('Ultimi post'));
    });
  });
}
