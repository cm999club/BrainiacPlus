import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The project's subagents as the office reads them: `list` and
/// `ignoredFiles` of the service, plus whether the project is there.
void main() {
  late Directory project;
  late ProviderContainer container;
  setUp(() {
    project = Directory.systemTemp.createTempSync('agents_provider');
    container = ProviderContainer();
  });
  tearDown(() {
    container.dispose();
    if (project.existsSync()) project.deleteSync(recursive: true);
  });

  void seed(String name, String text) =>
      File('${project.path}/.brainiac/agents/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);

  test(
    'reads the agents, unreadable ones included, and the ignored files',
    () async {
      seed('gameplay.md', '---\nname: "Gameplay"\n---\nGioca.\n');
      seed('rotto.md', '---\nname: [\n');
      seed('Grafica.md', '---\nname: "Grafica"\n---\n');
      final listing = await container.read(
        projectAgentsProvider(project.path).future,
      );
      expect(listing.projectExists, isTrue);
      expect(listing.agents.map((a) => a.id), ['gameplay', 'rotto']);
      expect(listing.agents.last.readable, isFalse);
      expect(listing.ignoredFiles, ['Grafica.md']);
      expect(listing.byId('gameplay')?.name, 'Gameplay');
      expect(listing.byId('grafica'), isNull);
    },
  );

  test('a project with no team exists and lists nobody', () async {
    final listing = await container.read(
      projectAgentsProvider(project.path).future,
    );
    expect(listing.projectExists, isTrue);
    expect(listing.agents, isEmpty);
    expect(listing.ignoredFiles, isEmpty);
  });

  test('a project that is gone says so', () async {
    project.deleteSync(recursive: true);
    final listing = await container.read(
      projectAgentsProvider(project.path).future,
    );
    expect(listing.projectExists, isFalse);
    expect(listing.agents, isEmpty);
  });

  test('keeps what it read until it is invalidated', () async {
    final provider = projectAgentsProvider(project.path);
    expect((await container.read(provider.future)).agents, isEmpty);
    seed('gameplay.md', '---\nname: "Gameplay"\n---\n');
    expect((await container.read(provider.future)).agents, isEmpty);
    container.invalidate(provider);
    expect(
      (await container.read(provider.future)).agents.single.id,
      'gameplay',
    );
  });
}
