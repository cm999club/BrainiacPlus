import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/platform/tool_downloads.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/plan_recipe.dart';
import 'package:brainiac_plus/core/project_recipes/recipe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// The version of Blood BrainiacPlus fixes.
final bloodVersion = kToolDownloads['blood']!.version;

/// The projects of Blood, checked, tested and run with the real compiler at
/// [blood]: the command, the API on [port], the MCP server.
Future<void> checkBloodProjects(
  String blood, {
  Map<String, String>? environment,
  int port = 5199,
}) async {
  final cli = await _project('cli.blood', blood, environment);
  expect((await cli(['run', '--', 'greet', 'Ada'])).trim(), 'Ciao, Ada!');
  await cli(['build']);

  final api = await _project('api.blood', blood, environment);
  await api(['build']);
  await _askApi(api.root, port, environment);

  final mcp = await _project('cli.blood-mcp', blood, environment);
  await mcp(['build']);
  await _askMcp(mcp.root, environment);
}

/// The files of [id], checked, linted and tested.
Future<_Project> _project(
  String id,
  String blood,
  Map<String, String>? environment,
) async {
  final root = Directory.systemTemp.createTempSync('blood project ');
  addTearDown(() => root.deleteSync(recursive: true));
  final recipe = recipeById(id)!;
  final plan = planRecipe(recipe, slug: 'saluti', root: root.path, port: 5199);
  for (final MapEntry(:key, :value) in plan.files.entries) {
    File(p.join(root.path, key))
      ..createSync(recursive: true)
      ..writeAsStringSync(value.replaceAll(kToolVersionMark, bloodVersion));
  }
  final project = _Project(blood, root, environment);
  expect(await project(['--version']), contains(bloodVersion));
  for (final step in recipe.steps) {
    await project(step.argv.skip(1).toList());
  }
  await project(['check']);
  await project(['lint']);
  await project(['test']);
  return project;
}

class _Project {
  final String blood;
  final Directory root;
  final Map<String, String>? environment;
  _Project(this.blood, this.root, this.environment);

  Future<String> call(List<String> args) async {
    final r = await Process.run(
      blood,
      args,
      workingDirectory: root.path,
      environment: environment,
    );
    expect(r.exitCode, 0, reason: 'blood $args\n${r.stdout}\n${r.stderr}');
    return '${r.stdout}';
  }
}

Future<Process> _start(
  Directory root,
  List<String> args,
  Map<String, String>? environment,
) async {
  final process = await Process.start(
    p.join(root.path, Platform.isWindows ? 'saluti.exe' : 'saluti'),
    args,
    workingDirectory: root.path,
    environment: environment,
  );
  // Closed before the folder goes: Windows keeps a running program's file.
  addTearDown(() async {
    process.kill();
    await process.exitCode;
  });
  return process;
}

Future<void> _askApi(
  Directory root,
  int port,
  Map<String, String>? environment,
) async {
  final process = await _start(root, ['$port'], environment);
  process.stdout.drain<void>().ignore();
  process.stderr.drain<void>().ignore();
  final client = HttpClient();
  addTearDown(() => client.close(force: true));
  Future<(int, String)> ask(String method, String path, [Object? body]) async {
    final request = await client.open(method, '127.0.0.1', port, path);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final answer = await request.close();
    return (answer.statusCode, await utf8.decodeStream(answer));
  }

  for (var i = 0; ; i++) {
    try {
      expect((await ask('GET', '/health')).$1, 200);
      break;
    } on SocketException {
      if (i == 50) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
  expect((await ask('POST', '/notes', {'text': "l'idea"})).$1, 201);
  final (status, notes) = await ask('GET', '/notes');
  expect(status, 200);
  expect(notes, contains("l'idea"));
  expect((await ask('GET', '/notes/99')).$1, 404);
}

Future<void> _askMcp(Directory root, Map<String, String>? environment) async {
  final process = await _start(root, [], environment);
  process.stderr.drain<void>().ignore();
  final answers = process.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .asBroadcastStream();
  Future<String> ask(int id, String method, Map<String, Object?> params) {
    final answer = answers.firstWhere((a) => a['id'] == id);
    process.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return answer
        .timeout(const Duration(seconds: 20))
        .then((a) => jsonEncode(a['result']));
  }

  await ask(1, 'initialize', {
    'protocolVersion': '2025-06-18',
    'capabilities': <String, Object?>{},
    'clientInfo': {'name': 'test', 'version': '1'},
  });
  process.stdin.writeln(
    jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'}),
  );
  expect(await ask(2, 'tools/list', {}), contains('count_words'));
  expect(
    await ask(3, 'tools/call', {
      'name': 'count_words',
      'arguments': {'text': 'uno due tre'},
    }),
    contains('3'),
  );
}
