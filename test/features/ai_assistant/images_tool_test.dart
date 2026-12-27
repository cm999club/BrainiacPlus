import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/web_images/image_credits.dart';
import 'package:brainiac_plus/core/web_images/io/web_image_fetch.dart';
import 'package:brainiac_plus/core/web_images/web_image.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/images_tool.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

final _photo = img.encodeJpg(img.Image(width: 640, height: 480));

String _commons(int n) => jsonEncode({
  'query': {
    'pages': {
      for (var i = 1; i <= n; i++)
        '$i': {
          'index': i,
          'title': 'File:Pans $i.jpg',
          'imageinfo': [
            {
              'thumburl': 'https://upload.example/$i.jpg',
              'descriptionurl': 'https://commons.example/$i',
              'width': 2000,
              'height': 1500,
              'extmetadata': {
                'Artist': {'value': 'Ada'},
                'LicenseShortName': {'value': 'CC BY 4.0'},
              },
            },
          ],
        },
    },
  },
});

void main() {
  late Directory project;
  late Map<String, (int, List<int>)> web;
  late List<String> asked;
  setUp(() {
    project = Directory.systemTemp.createTempSync('images-tool-');
    asked = [];
    web = {
      'commons.wikimedia.org': (200, utf8.encode(_commons(5))),
      'upload.example': (200, _photo),
      'inn.example': (200, utf8.encode('<img src="/room.jpg">')),
      'inn.example/room.jpg': (200, _photo),
      'blocked.example': (202, utf8.encode('<script src="x.awswaf.com">')),
    };
  });
  tearDown(() => project.deleteSync(recursive: true));

  Future<WebReply> get(
    Uri url, {
    required int maxBytes,
    String accept = '',
    Duration timeout = Duration.zero,
  }) async {
    asked.add('$url');
    final hit = web['${url.host}${url.path}'] ?? web[url.host];
    if (hit == null) throw const SocketException('no network');
    return WebReply(
      status: hit.$1,
      url: url,
      bytes: Uint8List.fromList(hit.$2),
    );
  }

  AgentToolExecutor executor({
    bool on = true,
    bool readOnly = false,
    ConfirmRiskyCommand? confirm,
    List<String>? ran,
  }) => AgentToolExecutor(
    workspaceRoot: project.path,
    readOnly: readOnly,
    policy: ExecutionPolicy.forProject(project.path, attended: true),
    lockedFiles: const {},
    runCommand: (c) async {
      ran?.add(c);
      return const ProcessRunResult(exitCode: 0, stdout: 'ok', stderr: '');
    },
    confirmRiskyCommand: confirm,
    images: on ? ImagesDesk(get: get) : null,
  );

  AgentToolCall call(
    String action, {
    String? path,
    String? query,
    String? url,
    String? ref,
    String? source,
  }) => AgentToolCall(
    tool: ToolType.images,
    action: action,
    path: path,
    query: query,
    url: url,
    ref: ref,
    source: source,
  );

  File at(String rel) => File(p.joinAll([project.path, ...rel.split('/')]));

  test('search, save: files in the project, author and licence kept', () async {
    final ex = executor();
    final found = await ex.execute(call('search', query: 'salt pans'));
    expect(found.output, contains('#2 · Pans 2 · 2000×1500 · Ada, CC BY 4.0'));
    // Five are enough: the second library is not asked.
    expect(asked, hasLength(1));

    final r = await ex.execute(
      call('save', ref: '1, 3', path: 'public/img/room'),
    );
    expect(r.ok, isTrue, reason: r.output);
    expect(r.writtenPaths, ['public/img/room-1.jpg', 'public/img/room-2.jpg']);
    expect(at('public/img/room-2.jpg').existsSync(), isTrue);
    expect(r.output, contains('"/img/room-1.jpg"'));
    expect(r.output, contains('credit: Ada, CC BY 4.0'));
    final credit = readImageCredits(project.path).last;
    expect(credit.url, 'https://upload.example/3.jpg');
    expect(credit.rights, ImageRights.free);
    expect(draftImages(project.path), isEmpty);
    expect(AgenticRunner.changedDisk(r), isTrue);
  });

  test('a page the user names: saved as drafts, and it says so', () async {
    final ex = executor();
    expect(
      (await ex.execute(call('page', url: 'https://inn.example/'))).ok,
      isTrue,
    );
    final r = await ex.execute(call('save', ref: '1', path: 'public/'));
    expect(r.writtenPaths, [p.join('public/', 'image.jpg')]);
    expect(r.output, contains('DRAFT, from inn.example'));
    final draft = draftImages(project.path).single;
    expect(
      (draft.file, draft.page),
      ('public/image.jpg', 'https://inn.example/'),
    );
  });

  test('a site that asks for a person is not worked around', () async {
    final r = await executor().execute(
      call('page', url: 'https://blocked.example/hotel'),
    );
    expect(r.ok, isFalse);
    expect(r.output, contains('robot check'));
    expect(r.output, contains('open the page in their own browser'));
    expect(asked, hasLength(1));
  });

  test('pictures the user saved by hand: a folder, with its origin', () async {
    for (final n in ['b.jpg', 'a.jpg']) {
      at('photos/$n')
        ..createSync(recursive: true)
        ..writeAsBytesSync(_photo);
    }
    at('photos/note.txt').writeAsStringSync('hello');
    final ex = executor();
    final r = await ex.execute(
      call(
        'save',
        source: 'photos',
        path: 'public/room',
        url: 'https://inn.example/x',
      ),
    );
    expect(r.writtenPaths, ['public/room-1.jpg', 'public/room-2.jpg']);
    expect(r.output, contains('note.txt: it is not an image'));
    expect(draftImages(project.path), hasLength(2));
    // Without a page they are the user's own.
    await ex.execute(call('save', source: 'photos/a.jpg', path: 'public/me'));
    expect(readImageCredits(project.path).last.rights, ImageRights.own);
  });

  test('what is not a picture is never saved nor hidden', () async {
    web['upload.example'] = (401, utf8.encode('<html>'));
    final ex = executor();
    await ex.execute(call('search', query: 'x'));
    var r = await ex.execute(call('save', ref: '1', path: 'a'));
    expect(r.ok, isFalse);
    expect(r.writtenPaths, isEmpty);
    expect(r.output, contains('HTTP 401'));
    web['upload.example'] = (200, utf8.encode('<html>'));
    r = await ex.execute(call('save', ref: '1', path: 'a'));
    expect(r.output, contains('not an image'));
    expect(project.listSync(), isEmpty);
  });

  test('refused before any download', () async {
    final ex = executor();
    for (final bad in [
      call('save', path: 'a'),
      call('save', ref: '9', path: 'a'),
      call('save', ref: '1'),
      call('save', url: 'https://inn.example/room.jpg', path: '../out'),
      call('save', url: 'https://inn.example/room.jpg', path: 'dist/a'),
      call('save', source: '../secret', path: 'a'),
      call('page'),
      call('search'),
      call('dance'),
    ]) {
      final r = await ex.execute(bad);
      expect(r.ok, isFalse, reason: '${bad.action} ${bad.path}');
    }
    expect(asked, isEmpty);
    expect(
      (await executor(on: false).execute(call('search', query: 'x'))).ok,
      isFalse,
    );
  });

  test('plan mode searches but writes nothing', () async {
    final ex = executor(readOnly: true);
    expect((await ex.execute(call('search', query: 'x'))).ok, isTrue);
    final r = await ex.execute(call('save', ref: '1', path: 'a'));
    expect(r.output, startsWith('PLAN: would save 1'));
    expect(r.writtenPaths, isEmpty);
    expect(project.listSync(), isEmpty);
  });

  test('both libraries silent: said, with no picture made up', () async {
    web['commons.wikimedia.org'] = (429, const []);
    final r = await executor().execute(call('search', query: 'x'));
    expect(r.ok, isFalse);
    expect(r.output, contains('too many searches'));
    expect(r.output, contains('did not answer'));
    // Commons says «busy» with a good status: not «nothing found».
    web['commons.wikimedia.org'] = (
      200,
      utf8.encode('{"error":{"code":"cirrussearch-too-busy-error"}}'),
    );
    final busy = await executor().execute(call('search', query: 'x'));
    expect(busy.output, contains('busy'));
    expect(busy.output, contains('did not answer'));
  });

  test('a page with broken pictures is not finished in silence', () async {
    web['cdn.example'] = (401, utf8.encode('<html>'));
    final ex = executor();
    await ex.execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: 'index.html',
        content:
            '<img src="https://cdn.example/a.jpg"><img src="/img/none.png">'
            '<img src="https://offline.example/b.jpg">',
      ),
    );
    final first = await ex.pictureTrouble();
    expect(first.nudge, contains('HTTP 401'));
    expect(first.nudge, contains('/img/none.png (index.html:1)'));
    // No answer is not a broken picture.
    expect(first.nudge, isNot(contains('offline.example')));
    final then = await ex.pictureTrouble();
    expect(then.nudge, isNull);
    expect(then.note, contains('2 immagini non si vedono'));

    final check = await ex.execute(call('check'));
    expect(check.ok, isFalse);
    expect(check.output, contains('Not checked'));

    at('index.html').writeAsStringSync('<p>no pictures</p>');
    expect(await ex.pictureTrouble(), noPictureTrouble);
  });

  test('the runner sends the model back once, then tells the person', () async {
    web['cdn.example'] = (404, const []);
    final turns = <String>[];
    final replies = [
      '```tool\n{"tool":"write_file","path":"a.html",'
          '"content":"<img src=\\"https://cdn.example/a.jpg\\">"}\n```',
      '```tool\n{"tool":"done","summary":"Pronto"}\n```',
      '```tool\n{"tool":"done","summary":"Pronto"}\n```',
    ];
    final result = await AgenticRunner(
      chat: (messages, {signal, onToken}) async {
        turns.add(messages.last.content);
        return AgentChatReply(replies[turns.length - 1]);
      },
      executor: executor(),
    ).run('make a page');
    expect(result.completed, isTrue);
    expect(turns, hasLength(3));
    expect(turns.last, contains('do not show'));
    expect(result.summary, contains('1 immagine non si vede'));
  });

  test('drafts stop a deploy until the person says yes', () async {
    final ex0 = executor();
    await ex0.execute(call('page', url: 'https://inn.example/'));
    await ex0.execute(call('save', ref: '1', path: 'public/a'));
    const deploy = AgentToolCall(
      tool: ToolType.run,
      command: 'npx vercel --prod',
    );
    final ran = <String>[];
    expect((await executor(ran: ran).execute(deploy)).ok, isFalse);
    String? why;
    Future<bool> yes(String _, String reason) async {
      why = reason;
      return true;
    }

    expect((await executor(ran: ran, confirm: yes).execute(deploy)).ok, isTrue);
    expect(why, contains('public/a.jpg'));
    expect(ran, hasLength(1));

    // Authorised by the person's click only.
    expect(
      (await ex0.execute(call('clear', path: 'public/a.jpg'))).ok,
      isFalse,
    );
    expect(draftImages(project.path), hasLength(1));
    expect(
      (await executor(
        confirm: yes,
      ).execute(call('clear', path: 'public/a.jpg'))).ok,
      isTrue,
    );
    expect(draftImages(project.path), isEmpty);
    expect((await executor(ran: ran).execute(deploy)).ok, isTrue);
  });

  test('what puts a site online', () {
    for (final c in [
      'vercel',
      'npx vercel@latest --prod',
      'cd app && netlify deploy --prod',
      'npx wrangler pages deploy dist',
      'npm run deploy',
      'firebase deploy',
    ]) {
      expect(putsOnline(c), isTrue, reason: c);
    }
    for (final c in [
      'vercel dev',
      'npm run build',
      'grep vercel package.json',
      'netlify status',
      'npm install vercel',
    ]) {
      expect(putsOnline(c), isFalse, reason: c);
    }
  });

  test('the agent cannot rewrite where pictures come from', () async {
    final r = await executor().execute(
      const AgentToolCall(
        tool: ToolType.writeFile,
        path: kImageCreditsPath,
        content: '{}',
      ),
    );
    expect(r.ok, isFalse);
  });

  test('offered with its flag; reads change nothing', () {
    List<String> names({required bool images}) => [
      for (final t in AgentToolSchemas.forRun(
        const CodeMapFeatures(),
        sandbox: false,
        images: images,
      ))
        (t['function'] as Map)['name'] as String,
    ];
    expect(names(images: true), contains('images'));
    expect(names(images: false), isNot(contains('images')));
    expect(isChangingCall(call('search')), isFalse);
    expect(isChangingCall(call('save')), isTrue);
    expect(capabilityOfCall(call('page')), CapabilityClass.network);
    expect(capabilityOfCall(call('save')), CapabilityClass.fileMutation);
  });
}
