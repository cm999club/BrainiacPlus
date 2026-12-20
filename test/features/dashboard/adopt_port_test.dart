import 'dart:io';

import 'package:brainiac_plus/core/services/port_allocator.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_creation_controller.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/adopt_stack_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'adopting avoids a port another project manifest already claims',
    () async {
      const path = '/home/someone/sviluppo/adopted-app';
      final preferred = stablePortFor(path);
      final container = ProviderContainer(
        overrides: [
          portsClaimedByOthersProvider.overrideWith((ref, own) => {preferred}),
        ],
      );
      addTearDown(container.dispose);

      final port = await container.read(adoptPortProvider)(path);

      expect(port, isNotNull);
      expect(port, isNot(preferred));
      expect(port, inInclusiveRange(5100, 5199));
      expect(
        container.read(portsClaimedByOthersProvider(path)),
        isNot(contains(port)),
      );
    },
  );

  test('a manifest-less server project is not "another project" to itself: '
      'adopting keeps the port it already ran on', () async {
    final root = Directory.systemTemp.createTempSync('adopt_own_port_');
    addTearDown(() => root.deleteSync(recursive: true));
    final vite = '${root.path}/vite_app';
    Directory(vite).createSync();
    File('$vite/package.json').writeAsStringSync(
      '{"name":"v","devDependencies":{"vite":"7.0.0"},'
      '"scripts":{"dev":"vite"}}',
    );
    final own = stablePortFor(vite);

    final container = ProviderContainer(
      overrides: [
        workspaceProjectsProvider.overrideWith(
          (ref) async => [
            WorkspaceProject(
              name: 'vite_app',
              path: vite,
              hasLib: false,
              kind: ProjectKind.node,
            ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(workspaceProjectsProvider.future);

    // The whole workspace counts it as taken (right for a NEW project)...
    expect(container.read(usedProjectPortsProvider), contains(own));
    // ...but the others' view leaves the project's own port out.
    expect(
      container.read(portsClaimedByOthersProvider(vite)),
      isNot(contains(own)),
    );
    if (await canBindLoopback(own)) {
      expect(await container.read(adoptPortProvider)(vite), own);
    }
  });
}
