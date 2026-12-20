import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_voice_commands.dart';
import 'package:brainiac_plus/features/voice/voice_actions.dart';
import 'package:flutter_test/flutter_test.dart';

// P5 v2 Task 4 (P5 v1's matcher): Craft apps and project files by voice.
void main() {
  late List<String> opened;
  setUp(() => opened = []);

  Future<String> launch(CraftApp app, {String? file}) async {
    opened.add(file == null ? app.id : '${app.id}:$file');
    return '';
  }

  group('apps', () {
    late List<VoiceAction> actions;
    setUp(() => actions = craftAppVoiceActions(launch: launch));

    test(
      'by name, by Italian label, and split the way speech splits it',
      () async {
        for (final said in [
          'apri PhotoCraft',
          'apri il fotoritocco',
          'apri photo craft',
          'lancia photocraft',
        ]) {
          final m = matchVoiceAction(said, actions);
          expect(m, isNotNull, reason: said);
          await m!.action.run();
        }
        expect(opened, everyElement('photocraft'));
      },
    );

    test('the apps the Launcher brought are said by name too', () async {
      const fig = CraftApp(
        id: 'figcraft',
        name: 'FigCraft',
        labelIt: 'Design di interfacce e prototipi',
        repo: 'storytold/figcraft',
        curated: false,
      );
      final all = craftAppVoiceActions(
        launch: launch,
        apps: [...craftSuite, fig, craftLauncher],
      );
      final m = matchVoiceAction('apri fig craft', all);
      expect(m, isNotNull);
      await m!.action.run();
      expect(opened, ['figcraft']);
      // The Launcher is opened from its panel, not as «an app».
      expect(all.where((a) => a.id == 'craft.app.artcraft-launcher'), isEmpty);
    });

    test('a question about an app is not a command', () {
      expect(matchVoiceAction('cosa sa fare photocraft', actions), isNull);
      expect(matchVoiceAction('non aprire photocraft', actions), isNull);
    });

    test('the app opened says its name; a failed launch says why', () async {
      final ok = craftAppVoiceActions(launch: (app, {file}) async => '');
      expect(
        await matchVoiceAction('apri vectorcraft', ok)!.action.run(),
        'VectorCraft.',
      );
      final failed = craftAppVoiceActions(
        launch: (app, {file}) async => 'VectorCraft non è installata.',
      );
      expect(
        await matchVoiceAction('apri vectorcraft', failed)!.action.run(),
        'VectorCraft non è installata.',
      );
    });
  });

  group('project files', () {
    final vector = craftAppById('vectorcraft')!;
    final photo = craftAppById('photocraft')!;

    test(
      '«apri logo» opens the file in its app; «in <app>» names it',
      () async {
        final actions = craftFileVoiceActions([
          (path: '/p/assets/logo.svg', app: vector),
          (path: '/p/exports/hero.png', app: photo),
        ], launch: launch);
        await matchVoiceAction('apri il logo', actions)!.action.run();
        await matchVoiceAction(
          'apri hero in photocraft',
          actions,
        )!.action.run();
        expect(opened, [
          'vectorcraft:/p/assets/logo.svg',
          'photocraft:/p/exports/hero.png',
        ]);
      },
    );

    test('two files with one name: says which, opens nothing', () async {
      final actions = craftFileVoiceActions([
        (path: '/p/assets/logo.svg', app: vector),
        (path: '/p/exports/logo.png', app: photo),
      ], launch: launch);
      expect(
        await matchVoiceAction('apri logo', actions)!.action.run(),
        'Ce ne sono 2: logo.svg, logo.png.',
      );
      expect(opened, isEmpty);
      // Naming the app settles it.
      await matchVoiceAction('apri logo in vectorcraft', actions)!.action.run();
      expect(opened, ['vectorcraft:/p/assets/logo.svg']);
    });
  });
}
