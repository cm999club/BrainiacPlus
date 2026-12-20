import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/agent_sandbox_store.dart';
import 'package:brainiac_plus/core/services/bookkeeping_io.dart'
    show appHomeDir;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  late Directory project;
  late AgentSandboxStore store;

  setUp(() {
    home = Directory.systemTemp.createTempSync('bp-asb-home');
    project = Directory.systemTemp.createTempSync('bp-asb-proj');
    store = AgentSandboxStore(home: home.path);
  });
  tearDown(() {
    home.deleteSync(recursive: true);
    project.deleteSync(recursive: true);
  });

  test('Docker is off until the person turns it on', () {
    expect(store.dockerAllowed(project.path), isFalse);
    expect(store.file.existsSync(), isFalse);
  });

  test('the choice persists and reads back, for that project only', () async {
    final other = Directory.systemTemp.createTempSync('bp-asb-other');
    addTearDown(() => other.deleteSync(recursive: true));

    expect(await store.setDockerAllowed(project.path, true), isTrue);
    expect(
      const AgentSandboxStore().file.path,
      endsWith('/.brainiac/agent_sandbox.json'),
    );
    expect(
      AgentSandboxStore(home: home.path).dockerAllowed(project.path),
      isTrue,
    );
    expect(store.dockerAllowed(other.path), isFalse);
    // The same project spelled another way is the same project.
    expect(
      store.dockerAllowed(
        '${project.path}/../${project.uri.pathSegments.where((s) => s.isNotEmpty).last}/',
      ),
      isTrue,
    );

    expect(await store.setDockerAllowed(project.path, false), isTrue);
    expect(store.dockerAllowed(project.path), isFalse);
  });

  test(
    'the file is the owner\'s alone, no temp file is left, nothing is in the project',
    () async {
      expect(await store.setDockerAllowed(project.path, true), isTrue);
      expect(store.file.parent.listSync().map((f) => f.path.split('/').last), [
        'agent_sandbox.json',
      ]);
      expect(store.file.statSync().mode & 0x1ff, 0x180); // 0600
      expect(project.listSync(), isEmpty);
      expect(jsonDecode(store.file.readAsStringSync())['schema'], 1);
    },
  );

  test(
    'a file that does not read is read as off, a newer one is left alone',
    () async {
      store.file.parent.createSync(recursive: true);
      store.file.writeAsStringSync('not json');
      expect(store.dockerAllowed(project.path), isFalse);

      const newer = '{"schema": 99, "projects": {}}';
      store.file.writeAsStringSync(newer);
      expect(await store.setDockerAllowed(project.path, true), isFalse);
      expect(store.file.readAsStringSync(), newer);
    },
  );

  test('a home that cannot be written says so', () async {
    final blocker = File('${home.path}/blocker')..writeAsStringSync('x');
    expect(
      await AgentSandboxStore(
        home: blocker.path,
      ).setDockerAllowed(project.path, true),
      isFalse,
    );
  });

  test('a link planted at the old fixed temp name is not followed', () async {
    final victim = File('${home.path}/victim')..writeAsStringSync('keep');
    store.file.parent.createSync(recursive: true);
    Link('${store.file.path}.tmp').createSync(victim.path);
    expect(await store.setDockerAllowed(project.path, true), isTrue);
    expect(victim.readAsStringSync(), 'keep');
    expect(store.dockerAllowed(project.path), isTrue);
  });

  test('without a home it uses the app home, not \$HOME', () {
    final before = appHomeDir;
    addTearDown(() => appHomeDir = before);
    appHomeDir = () => home.path;
    expect(
      const AgentSandboxStore().file.path,
      '${home.path}/.brainiac/agent_sandbox.json',
    );
  });
}
