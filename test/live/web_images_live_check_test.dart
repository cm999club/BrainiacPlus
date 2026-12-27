import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/web_images/image_credits.dart';
import 'package:brainiac_plus/core/web_images/web_image.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/images_tool.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The `images` tool against the real libraries, not in the gate:
///
///     WEB_IMAGES_LIVE=1 [WEB_IMAGES_OUT=<folder>]
///       flutter test test/live/web_images_live_check_test.dart
///
/// With WEB_IMAGES_PAGE=<address> it reads that page instead of searching.
void main() {
  final env = Platform.environment;
  final on = env['WEB_IMAGES_LIVE'] == '1';

  test('searches, saves and shows real pictures', () async {
    // flutter_test answers every request with 400: the real network here.
    HttpOverrides.global = null;
    final out = env['WEB_IMAGES_OUT'];
    final project = out == null
        ? Directory.systemTemp.createTempSync('images-live-')
        : (Directory(out)..createSync(recursive: true));
    if (out == null) addTearDown(() => project.deleteSync(recursive: true));
    final ex = AgentToolExecutor(
      workspaceRoot: project.path,
      lockedFiles: const {},
      runCommand: (_) async =>
          const ProcessRunResult(exitCode: 1, stdout: '', stderr: ''),
      images: ImagesDesk(),
    );
    Future<ToolResult> images(
      String action, {
      String? query,
      String? ref,
      String? path,
      String? url,
    }) async {
      final r = await ex.execute(
        AgentToolCall(
          tool: ToolType.images,
          action: action,
          query: query,
          ref: ref,
          path: path,
          url: url,
        ),
      );
      stdout.writeln('--- $action ${query ?? ref ?? url ?? ''}\n${r.output}\n');
      return r;
    }

    if (env['WEB_IMAGES_PAGE'] case final page?) {
      if ((await images('page', url: page)).ok) {
        final r = await images('save', ref: '1', path: 'public/img/page');
        expect(r.ok, isTrue);
        expect(draftImages(project.path), hasLength(1));
      }
      return;
    }
    expect((await images('search', query: 'salt pans sunset')).ok, isTrue);
    final saved = await images('save', ref: '1,2', path: 'public/img/view');
    expect(saved.ok, isTrue);
    await ex.execute(
      AgentToolCall(
        tool: ToolType.writeFile,
        path: 'index.html',
        content: [
          for (final f in saved.writtenPaths)
            '<img src="/${p.split(f).skip(1).join('/')}">',
        ].join('\n'),
      ),
    );
    expect((await images('check')).ok, isTrue);
    expect(
      readImageCredits(project.path).every((c) => c.rights == ImageRights.free),
      isTrue,
    );
  }, skip: on ? false : 'WEB_IMAGES_LIVE=1 to run it');
}
