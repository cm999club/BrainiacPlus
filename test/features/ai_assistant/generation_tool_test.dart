import 'dart:io';

import 'package:brainiac_plus/core/image_engine/generation_plan.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/cancellation_signal.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/generation_tool.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

final _png = [0x89, 0x50, 0x4E, 0x47, ...List.filled(20, 0)];

void main() {
  late Directory project;
  GenerationAsk? asked;
  CancellationSignal? heard;
  GenerationReply Function(GenerationAsk)? answer;
  setUp(() {
    project = Directory.systemTemp.createTempSync('generate-tool-');
    asked = null;
    heard = null;
    answer = null;
  });
  tearDown(() => project.deleteSync(recursive: true));

  AgentToolExecutor executor({bool on = true, bool readOnly = false}) =>
      AgentToolExecutor(
        workspaceRoot: project.path,
        readOnly: readOnly,
        runCommand: (_, {workingDirectory}) async =>
            throw StateError('no command here'),
        generateMedia: !on
            ? null
            : (ask, {signal}) async {
                asked = ask;
                heard = signal;
                return answer?.call(ask) ??
                    GenerationReply(
                      files: [
                        for (final (i, _) in ask.prompts.indexed)
                          (
                            bytes: [i],
                            extension: ask.kind == GenerationKind.video
                                ? '.mp4'
                                : '.png',
                          ),
                      ],
                      note: 'Z-Image',
                    );
              },
      );

  AgentToolCall call({
    String action = 'image',
    String? path = 'assets/hero.png',
    String? text = 'a lighthouse',
    String? source,
    String? recipe,
    int? seconds,
  }) => AgentToolCall(
    tool: ToolType.generate,
    action: action,
    path: path,
    text: text,
    source: source,
    recipe: recipe,
    seconds: seconds,
  );

  File at(String rel) => File(p.join(project.path, rel));

  test('several prompts are one call, and one file each', () async {
    final signal = CancellationSignal();
    final ex = executor()..runSignal = signal;
    final r = await ex.execute(call(text: 'one\n---\ntwo\n ---\nthree'));
    expect(r.ok, isTrue, reason: r.output);
    expect(asked!.prompts, ['one', 'two', 'three']);
    expect(heard, same(signal));
    expect(r.writtenPaths, [
      'assets/hero-1.png',
      'assets/hero-2.png',
      'assets/hero-3.png',
    ]);
    expect(at('assets/hero-2.png').readAsBytesSync(), [1]);
    expect(r.output, contains('Z-Image'));
  });

  test('an existing file is never replaced', () async {
    at('assets/hero.png')
      ..createSync(recursive: true)
      ..writeAsStringSync('mine');
    final r = await executor().execute(call());
    expect(r.writtenPaths, ['assets/hero_2.png']);
    expect(at('assets/hero.png').readAsStringSync(), 'mine');
  });

  test('a video starts from an image of the project', () async {
    at('start.png').writeAsBytesSync(_png);
    final r = await executor().execute(
      call(action: 'video', path: 'clip.mp4', source: 'start.png', seconds: 4),
    );
    expect(r.writtenPaths, ['clip.mp4']);
    expect(asked!.startImage, _png);
    expect(asked!.seconds, 4);
    expect(asked!.shape, FrameShape.landscape);
  });

  test('an image starts from one of the project, and keeps its shape unless '
      'another is asked', () async {
    at('inbox/foto.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(_png);
    final r = await executor().execute(call(source: 'inbox/foto.png'));
    expect(r.ok, isTrue, reason: r.output);
    expect(asked!.kind, GenerationKind.image);
    expect(asked!.startImage, _png);
    expect(asked!.shapeAsked, isFalse);
    expect(at('inbox/foto.png').readAsBytesSync(), _png);
    final asIs = GenerationAsk.parse(
      const AgentToolCall(
        tool: ToolType.generate,
        action: 'image',
        text: 'x',
        path: 'a.png',
        shape: 'portrait',
      ),
    ).ask!;
    expect((asIs.shape, asIs.shapeAsked), (FrameShape.portrait, true));
  });

  test('refused before any work', () async {
    at('notes.txt').writeAsStringSync('not a picture at all');
    for (final bad in [
      call(action: 'song'),
      call(text: ' '),
      call(path: null),
      call(path: '../out.png'),
      call(text: List.filled(13, 'x').join('\n---\n')),
      call(source: 'missing.png'),
      call(action: 'video', source: '../x.png'),
      call(action: 'video', source: 'missing.png'),
      call(action: 'video', source: 'notes.txt'),
    ]) {
      final r = await executor().execute(bad);
      expect(r.ok, isFalse, reason: '${bad.action} ${bad.path}');
    }
    expect(asked, isNull);
    expect((await executor(on: false).execute(call())).ok, isFalse);
  });

  test('plan mode says it, and makes nothing', () async {
    final r = await executor(readOnly: true).execute(call());
    expect(r.output, startsWith('PLAN:'));
    expect(asked, isNull);
    expect(r.writtenPaths, isEmpty);
  });

  test('stopped halfway: what is made stays, and the model knows', () async {
    answer = (_) => GenerationReply(
      files: [
        (bytes: [7], extension: '.png'),
      ],
      error: 'OOM',
    );
    final r = await executor().execute(call(text: 'a\n---\nb'));
    expect(r.ok, isTrue);
    expect(r.output, contains('Only 1 of 2: OOM'));
    answer = (_) => const GenerationReply(error: 'OOM');
    final none = await executor().execute(call());
    expect((none.ok, none.output), (false, 'OOM'));
  });

  test('best, fast, or the recipe the person named', () {
    GenerationAsk of(String? recipe) =>
        GenerationAsk.parse(call(recipe: recipe)).ask!;
    expect((of(null).recipe, of(null).quality), (null, GenerationQuality.best));
    expect(
      (of('fast').recipe, of('fast').quality),
      (null, GenerationQuality.fast),
    );
    expect(of('sdxl').recipe, 'sdxl');
  });

  test('offered only with ComfyUI on; a write for policy and queue', () {
    Set<String> names({required bool generate}) => {
      for (final t in AgentToolSchemas.forRun(
        const CodeMapFeatures(),
        sandbox: false,
        generate: generate,
      ))
        (t['function'] as Map)['name'] as String,
    };
    expect(names(generate: true), contains('generate'));
    expect(names(generate: false), isNot(contains('generate')));
    expect(capabilityOf(ToolType.generate), CapabilityClass.fileMutation);
    expect(isChangingTool(ToolType.generate), isTrue);
    expect(AgentToolCall.typeFromName('generate'), ToolType.generate);
  });
}
