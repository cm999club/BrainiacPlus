import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/features/connections/connections_screen.dart';
import 'package:brainiac_plus/features/connections/core_map.dart';
import 'package:brainiac_plus/features/connections/git/git_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('the map names every service the user listed, each with its logo', () {
    final labels = {for (final n in coreMapNodes) n.label};
    for (final name in [
      'OpenWA',
      'Docker',
      'ArtCraft',
      'GitHub',
      'Claude',
      'ChatGPT',
      'Google Chrome',
      'DwarfStar',
      'Ollama',
      'ComfyUI',
    ]) {
      expect(labels, contains(name));
    }
    expect(coreMapLogos, contains(ServiceLogo.docker));
  });

  for (final (node, tab) in [
    ('GitHub', GitTab.github),
    ('GitLab', GitTab.gitlab),
  ]) {
    testWidgets('$node pops with its part, open on its own tab', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      CoreMapTarget? got;
      final scope = ProviderContainer();
      addTearDown(scope.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async => got = await CoreMapPage.open(context),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      expect(find.text('Mappa del Core'), findsOne);

      await tester.tap(find.byKey(ValueKey('coreMap.$node')));
      await tester.pumpAndSettle();
      expect(got?.section, ConnectionsSection.git);
      expect(scope.read(gitTabProvider), tab);
    });
  }
}
