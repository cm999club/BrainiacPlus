import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/system_trash.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_brief.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_words.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// «Nuovo progetto» on the machine under test, with its real paths and its
/// real trash: a reel with a file of the user's in it, made from the request the
/// wizard sends; then the folder goes to the trash.
Future<void> checkNewProject({bool trash = true}) async {
  final root = Directory.systemTemp.createTempSync('new project ');
  addTearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });
  final photo = File(p.join(root.path, 'Il forno.jpg'))
    ..writeAsBytesSync([1, 2, 3]);
  final reel = outcomeById('reel')!;
  final controller = ProjectCreationController(probe: ToolchainProbe());
  await controller.start(
    CreationRequest(
      recipe: reel.recipe,
      name: 'Il caffè è pronto',
      root: root.path,
      description: 'Come faccio il caffè',
      features: reel.pointsIn(italianL10n),
      outcome: reel.id,
      choices: reel.defaults,
      made: reel.label,
      brief: composeOutcomeBrief(
        italianL10n,
        reel,
        description: 'Come faccio il caffè',
        picked: reel.defaults,
        materials: const ['Il forno.jpg'],
      ),
      materials: [photo.path],
    ),
  );
  final state = controller.state;
  expect(state.phase, CreationPhase.done, reason: state.message);
  expect(state.materialsMissed, isEmpty);

  final project = p.join(root.path, 'il_caffe_e_pronto');
  expect(state.projectPath, project);
  final listed = await WorkspaceScanner(root.path).scan();
  expect(
    [for (final one in listed) one.path],
    [state.projectPath],
    reason: 'the list opens the project, and its chats, by the same path',
  );
  final manifest = jsonDecode(
    File(p.join(project, '.brainiac', 'project.json')).readAsStringSync(),
  );
  expect(manifest['outcome'], 'reel');
  expect(
    File(p.join(project, 'brief.md')).readAsStringSync(),
    contains('9:16'),
  );
  expect(
    [for (final a in const ProjectAgentsService().teamFor(project)) a.id],
    ['controllo-finale', 'grafica', 'montaggio', 'sceneggiatura'],
    reason: 'a reel is born with its team',
  );
  final copied = File(p.join(project, 'inbox', 'Il forno.jpg'));
  expect(copied.readAsBytesSync(), [1, 2, 3]);
  expect(photo.existsSync(), isTrue, reason: 'copied, not moved');

  if (!trash) return;
  expect(await moveToSystemTrash(project), isTrue);
  expect(Directory(project).existsSync(), isFalse);
}
