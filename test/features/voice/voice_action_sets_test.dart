import 'package:brainiac_plus/features/voice/voice_action_sets.dart';
import 'package:brainiac_plus/features/voice/voice_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sections', () {
    late List<String> went;
    late List<VoiceAction> actions;
    setUp(() {
      went = [];
      actions = sectionVoiceActions(
        goTo: (section) async {
          went.add(section.name);
          return true;
        },
        shelved: (_) => false,
      );
    });

    test('every section has its phrases', () async {
      for (final (said, section) in [
        ('apri la dashboard', 'dashboard'),
        // The spec's own example (review P5, I6).
        ('apri i progetti', 'dashboard'),
        ('vai al terminale', 'terminal'),
        ('apri le automazioni', 'automations'),
        ('apri i file', 'files'),
        ('apri le impostazioni', 'settings'),
        ('apri i pacchetti', 'packages'),
        ('apri le app creative', 'craftApps'),
      ]) {
        final m = matchVoiceAction(said, actions);
        expect(m, isNotNull, reason: said);
        await m!.action.run();
        expect(went.last, section, reason: said);
      }
    });

    test('a jump that did not happen says nothing', () async {
      final quiet = sectionVoiceActions(
        goTo: (_) async => false,
        shelved: (_) => false,
      );
      expect(
        await matchVoiceAction('apri le impostazioni', quiet)!.action.run(),
        '',
      );
    });
  });

  group('project page', () {
    late List<String> did;
    var running = false;
    var canRun = true;
    List<VoiceAction> actions({String? build = 'flutter build linux'}) =>
        projectVoiceActions(
          name: 'sito',
          isRunning: () => running,
          canRun: () => canRun,
          run: () => did.add('run'),
          buildCommand: build,
          build: () => did.add('build'),
          testCommand: null,
          test: () => did.add('test'),
          stop: () => did.add('stop'),
          openPanel: (p) => did.add('panel:${p.name}'),
        );
    setUp(() {
      did = [];
      running = false;
      canRun = true;
    });

    test('avvia, compila run; ferma needs a click', () async {
      expect(
        await matchVoiceAction('avvia il progetto', actions())!.action.run(),
        'Avvio sito.',
      );
      expect(
        await matchVoiceAction('compila', actions())!.action.run(),
        'Compilo sito.',
      );
      expect(did, ['run', 'build']);
      expect(
        matchVoiceAction('ferma il progetto', actions())!.action.needsClick,
        isTrue,
      );
    });

    test(
      'a command the project does not have says why, runs nothing',
      () async {
        expect(
          await matchVoiceAction('compila', actions(build: null))!.action.run(),
          'Questo progetto non si compila: non ha un comando di build.',
        );
        expect(
          await matchVoiceAction('esegui i test', actions())!.action.run(),
          'Questo progetto non ha test da eseguire.',
        );
        expect(did, isEmpty);
      },
    );

    test('panels open by name', () async {
      await matchVoiceAction('apri le regole', actions())!.action.run();
      await matchVoiceAction('mostra la memoria', actions())!.action.run();
      await matchVoiceAction(
        'apri le app creative del progetto',
        actions(),
      )!.action.run();
      expect(did, ['panel:rules', 'panel:memory', 'panel:craft']);
    });
  });

  // Review P5, I7: a shelved section is not a command (it would swallow the
  // sentence and say nothing).
  test('shelved sections are not registered', () {
    final actions = sectionVoiceActions(
      goTo: (_) async => true,
      shelved: (s) => s == VoiceSection.files,
    );
    expect(matchVoiceAction('apri i file', actions), isNull);
    expect(matchVoiceAction('apri le impostazioni', actions), isNotNull);
  });

  // Review P5, I5: the page's state decides, read when spoken.
  group('project commands follow the page', () {
    late List<String> did;
    var running = false;
    var canRun = true;
    late List<VoiceAction> actions;
    setUp(() {
      did = [];
      running = false;
      canRun = true;
      actions = projectVoiceActions(
        name: 'sito',
        isRunning: () => running,
        canRun: () => canRun,
        run: () => did.add('run'),
        buildCommand: 'b',
        build: () => did.add('build'),
        testCommand: 't',
        test: () => did.add('test'),
        stop: () => did.add('stop'),
        openPanel: (_) {},
      );
    });

    Future<String> say(String text) => runVoiceAction(
      matchVoiceAction(text, actions)!.action,
      confirm: (_) async => true,
    );

    test('while running, avvia/compila/test refuse and say why', () async {
      running = true;
      for (final t in ['avvia', 'compila', 'esegui i test']) {
        expect(await say(t), contains('già in esecuzione'), reason: t);
      }
      expect(did, isEmpty);
    });

    test('ferma with nothing running: no dialog, says so', () async {
      var asked = false;
      final out = await runVoiceAction(
        matchVoiceAction('ferma', actions)!.action,
        confirm: (_) async => asked = true,
      );
      expect(asked, isFalse);
      expect(out, 'Non c\'è niente in esecuzione.');
      expect(did, isEmpty);
    });

    test('avvia on a project that cannot run says so', () async {
      canRun = false;
      expect(await say('avvia'), 'Questo progetto non si avvia da qui.');
      expect(did, isEmpty);
    });
  });
}
