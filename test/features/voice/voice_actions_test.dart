import 'package:brainiac_plus/features/voice/voice_actions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

VoiceAction _action(
  String id,
  List<String> phrases, {
  bool needsClick = false,
  List<String>? ran,
}) => VoiceAction(
  id: id,
  label: id,
  phrases: phrases,
  needsClick: needsClick,
  run: () async {
    ran?.add(id);
    return '$id.';
  },
);

// P5 v2 Task 3: the commands of every section, one registry.
void main() {
  group('matchVoiceAction', () {
    final actions = [
      _action('settings', ['apri le impostazioni', 'impostazioni']),
      _action('build', ['compila', 'compila il progetto']),
      _action('stop', ['ferma', 'ferma il progetto'], needsClick: true),
    ];

    test('the whole sentence is the command, fillers allowed', () {
      expect(matchVoiceAction('Compila il progetto.', actions)?.id, 'build');
      expect(matchVoiceAction('puoi compilare?', actions), isNull);
      expect(matchVoiceAction('compila per favore', actions)?.id, 'build');
      expect(
        matchVoiceAction('Apri le impostazioni, grazie', actions)?.id,
        'settings',
      );
    });

    test('a question about a command is not the command', () {
      expect(matchVoiceAction('cosa fa compila nel progetto', actions), isNull);
    });

    test('a negation cancels', () {
      expect(matchVoiceAction('non compilare il progetto', actions), isNull);
      expect(matchVoiceAction('non compila', actions), isNull);
    });

    test('the longest phrase wins', () {
      expect(
        matchVoiceAction('ferma il progetto', actions)?.phrase,
        'ferma il progetto',
      );
    });
  });

  group('VoiceActionRegistry', () {
    test('the page on top comes first, and leaves with its page', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final reg = c.read(voiceActionRegistryProvider.notifier);
      final shell = Object();
      final page = Object();
      reg.register(shell, [
        _action('shell.open', ['apri']),
      ]);
      reg.register(page, [
        _action('page.open', ['apri']),
      ]);
      expect(
        matchVoiceAction(
          'apri',
          c.read(voiceActionRegistryProvider.notifier).all,
        )?.id,
        'page.open',
      );
      reg.unregister(page);
      expect(
        matchVoiceAction(
          'apri',
          c.read(voiceActionRegistryProvider.notifier).all,
        )?.id,
        'shell.open',
      );
    });
  });

  group('runVoiceAction', () {
    test('a plain action runs and returns what to say', () async {
      final ran = <String>[];
      final a = _action('build', ['compila'], ran: ran);
      expect(await runVoiceAction(a, confirm: (_) async => true), 'build.');
      expect(ran, ['build']);
    });

    test(
      'an action that needs a click asks first; a no runs nothing',
      () async {
        final ran = <String>[];
        final a = _action('stop', ['ferma'], needsClick: true, ran: ran);
        expect(await runVoiceAction(a, confirm: (_) async => false), '');
        expect(ran, isEmpty);
        expect(await runVoiceAction(a, confirm: (_) async => true), 'stop.');
        expect(ran, ['stop']);
      },
    );
  });

  // Review P5, I9 (plan Task 4): whisper's «VictorCraft» still finds
  // VectorCraft — one edit, only on words of 8 letters or more.
  test('one edit is forgiven on long words only', () {
    final actions = [
      _action('vector', ['apri vectorcraft']),
      _action('test', ['esegui i test']),
    ];
    expect(matchVoiceAction('apri victorcraft', actions)?.id, 'vector');
    expect(matchVoiceAction('esegui i text', actions), isNull);
  });
}
