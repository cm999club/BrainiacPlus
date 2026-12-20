import 'package:brainiac_plus/features/ai_assistant/services/computer_tool.dart';
import 'package:brainiac_plus/features/companion/hands/hands_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeHands implements Hands {
  final calls = <(String, Map<String, Object?>)>[];
  bool _paused = false;

  List<Map<String, Object?>> windows = [
    {
      'id': 11,
      'title': 'Documento',
      'app': 'Testo',
      'pid': 4242,
      'focused': true,
      'minimized': false,
      'frame': {'x': 100, 'y': 50, 'width': 800, 'height': 600},
      'buffer': {'x': 90, 'y': 40, 'width': 820, 'height': 620},
    },
    {
      'id': 12,
      'title': 'Terminale',
      'app': 'Console',
      'pid': 7,
      'focused': false,
      'minimized': true,
    },
  ];

  @override
  Future<Map<String, Object?>> call(
    String op, [
    Map<String, Object?>? args,
  ]) async {
    if (_paused) throw const HandsError('paused');
    calls.add((op, args ?? const {}));
    return switch (op) {
      'windows' => {'windows': windows},
      'focus' => {'ok': true, 'title': 'Terminale'},
      'open' => {'ok': true, 'app': 'Files'},
      'type' => {'ok': true, 'typed': (args!['text'] as String).length},
      _ => {'ok': true},
    };
  }

  @override
  void pause() => _paused = true;

  @override
  bool get paused => _paused;
}

void main() {
  late _FakeHands hands;
  late List<List<String>> ran;
  late Map<String, String> helperAnswers;

  ComputerToolHost host({String? helper = '/b/brainiac_atspi.py'}) =>
      ComputerToolHost(
        hands: hands,
        atspiHelper: helper,
        home: '/home/me',
        run: (exe, args, {workingDirectory, required timeout}) async {
          ran.add([exe, ...args]);
          if (exe == '/usr/bin/python3') {
            return (code: 0, out: helperAnswers[args[2]] ?? '{"error":"x"}');
          }
          return (code: 0, out: 'ciao\n');
        },
      );

  setUp(() {
    hands = _FakeHands();
    ran = [];
    helperAnswers = {
      'tree':
          '{"window":"Documento","nodes":[{"ref":"e0.2","role":"push button",'
          '"name":"Salva","actions":["click"],"box":{"x":10,"y":20,"width":80,'
          '"height":30}},{"ref":"e0.5","role":"entry","name":"Nome",'
          '"text":"Ada","states":["focused","editable"]}]}',
    };
  });

  test('look lists the windows and the elements of the focused one', () async {
    final r = await host().run(action: 'look');
    expect(r.ok, isTrue);
    expect(r.text, contains('w:11 [focused] Testo — Documento at 100,50'));
    expect(r.text, contains('w:12 [minimized] Console — Terminale'));
    expect(r.text, contains('e0.2 push button «Salva» {click} (10,20 80×30)'));
    expect(r.text, contains('e0.5 entry «Nome» = «Ada» [focused, editable]'));
    // The helper reads the focused window, by pid and title, isolated.
    expect(ran.single, [
      '/usr/bin/python3',
      '-I',
      '/b/brainiac_atspi.py',
      'tree',
      '--pid',
      '4242',
      '--title',
      'Documento',
    ]);
  });

  test('look without the helper still lists the windows', () async {
    final r = await host(helper: null).run(action: 'look');
    expect(r.ok, isTrue);
    expect(r.text, contains('w:11'));
    expect(r.text, contains('helper is not in this build'));
  });

  test('click on an element presses it by name', () async {
    helperAnswers['act'] = '{"ok":true,"action":"click"}';
    final r = await host().run(action: 'click', ref: 'e0.2');
    expect(r.text, 'Pressed e0.2.');
    expect(hands.calls.where((c) => c.$1 == 'click'), isEmpty);
  });

  test('an element without an action is clicked at its centre', () async {
    helperAnswers['act'] = '{"error":"no action"}';
    helperAnswers['extents'] = '{"box":{"x":10,"y":20,"width":80,"height":30}}';
    final r = await host().run(action: 'click', ref: 'e0.2');
    expect(r.ok, isTrue);
    // Buffer origin 90,40 + box centre 50,35.
    final click = hands.calls.lastWhere((c) => c.$1 == 'click');
    expect(click.$2, {'x': 140, 'y': 75, 'button': 'left', 'count': 1});
  });

  test('a point of the screen, double or right', () async {
    await host().run(action: 'click', ref: '@ 300, 400', text: 'double');
    expect(hands.calls.last.$2, {
      'x': 300,
      'y': 400,
      'button': 'left',
      'count': 2,
    });
    await host().run(action: 'click', ref: '@1,2', text: 'right');
    expect(hands.calls.last.$2['button'], 'right');
  });

  test('type fills a field by ref, or types with the keyboard', () async {
    helperAnswers['set-text'] = '{"ok":true}';
    final filled = await host().run(action: 'type', ref: 'e0.5', text: 'Bob');
    expect(filled.text, 'Filled e0.5.');
    expect(ran.last.sublist(3), [
      'set-text',
      '--pid',
      '4242',
      '--title',
      'Documento',
      '--ref',
      'e0.5',
      '--text',
      'Bob',
    ]);
    final typed = await host().run(action: 'type', text: 'ciao');
    expect(typed.text, 'Typed 4 characters.');
  });

  test('focus, open, key and scroll go to the hands', () async {
    void last(String op, Map<String, Object?> args) {
      expect(hands.calls.last.$1, op);
      expect(hands.calls.last.$2, args);
    }

    await host().run(action: 'focus', ref: 'w:12');
    last('focus', {'id': 12});
    await host().run(action: 'open', text: 'Files');
    last('open', {'name': 'Files'});
    await host().run(action: 'key', text: ' ctrl+s ');
    last('key', {'combo': 'ctrl+s'});
    await host().run(action: 'scroll', ref: '@5,6', text: 'up 4');
    last('scroll', {'direction': 'up', 'amount': 4, 'x': 5, 'y': 6});
  });

  test('shell runs bash directly, in the home folder', () async {
    final r = await host().run(action: 'shell', text: 'echo ciao');
    expect(r.ok, isTrue);
    expect(r.text, 'Exit code 0.\nciao\n');
    expect(ran.last, ['/bin/bash', '-lc', 'echo ciao']);
  });

  test('stopped: the hands and the shell refuse', () async {
    hands.pause();
    final click = await host().run(action: 'click', ref: '@1,1');
    expect(click.ok, isFalse);
    final shell = await host().run(action: 'shell', text: 'ls');
    expect(shell.ok, isFalse);
    expect(ran, isEmpty);
  });

  test('unknown actions and missing arguments say what is needed', () async {
    expect((await host().run(action: 'dance')).ok, isFalse);
    expect((await host().run(action: 'focus', ref: 'x')).text, contains('w:'));
    expect(
      (await host().run(action: 'click', ref: 'x')).text,
      contains('@x,y'),
    );
    expect((await host().run(action: 'shell')).ok, isFalse);
  });
}
