import 'package:brainiac_plus/features/companion/hands/hands_client.dart';
import 'package:brainiac_plus/features/companion/hands/instant_commands.dart';
import 'package:brainiac_plus/features/companion/hands/instant_runner.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime(2026, 12, 19, 16);

InstantCommand? _m(String s, {LastScroll? last, DateTime? now}) =>
    matchInstantCommand(s, last: last, now: now ?? _t0);

HandsStep _one(String s) {
  final c = _m(s);
  expect(c, isNotNull, reason: s);
  expect(c!.steps, hasLength(1), reason: s);
  return c.steps.single;
}

class _FakeHands implements Hands {
  _FakeHands({this.focusedApp = 'Firefox'});
  final String focusedApp;
  final calls = <HandsStep>[];
  bool fail = false;

  @override
  Future<Map<String, Object?>> call(
    String op, [
    Map<String, Object?>? args,
  ]) async {
    if (op == 'windows') {
      return {
        'windows': [
          {'app': 'Terminale', 'focused': false},
          {'app': focusedApp, 'focused': true},
        ],
      };
    }
    if (fail) throw const HandsError('extension missing');
    calls.add(HandsStep(op, args ?? const {}));
    return {'ok': true};
  }

  @override
  void pause() {}

  @override
  bool get paused => false;
}

void main() {
  group('scroll', () {
    test('Italian and English, with amounts', () {
      expect(
        _one('Scorri giù'),
        const HandsStep('scroll', {'direction': 'down', 'amount': 3}),
      );
      expect(
        _one('scorri su di 5'),
        const HandsStep('scroll', {'direction': 'up', 'amount': 5}),
      );
      expect(
        _one("Brainiac, scorri giù un po', per favore."),
        const HandsStep('scroll', {'direction': 'down', 'amount': 1}),
      );
      expect(
        _one('scendi molto'),
        const HandsStep('scroll', {'direction': 'down', 'amount': 10}),
      );
      expect(
        _one('scroll up 99'),
        const HandsStep('scroll', {'direction': 'up', 'amount': 20}),
      );
      expect(_one('pagina giù'), const HandsStep('key', {'combo': 'pagedown'}));
      expect(_one('page up'), const HandsStep('key', {'combo': 'pageup'}));
    });

    test('«ancora» repeats a recent scroll, and only a recent one', () {
      final last = _m('scorri giù di 6')!.scroll;
      expect(
        _m(
          'ancora',
          last: last,
          now: _t0.add(const Duration(seconds: 5)),
        )!.steps.single,
        const HandsStep('scroll', {'direction': 'down', 'amount': 6}),
      );
      expect(
        _m(
          "ancora un po'",
          last: last,
          now: _t0.add(const Duration(seconds: 5)),
        )!.steps.single,
        const HandsStep('scroll', {'direction': 'down', 'amount': 3}),
      );
      expect(
        _m('ancora', last: last, now: _t0.add(const Duration(seconds: 30))),
        isNull,
      );
      expect(_m('ancora'), isNull);
    });
  });

  test('tabs, zoom, shortcuts', () {
    expect(
      _one('scheda successiva'),
      const HandsStep('key', {'combo': 'ctrl+tab'}),
    );
    expect(
      _one('previous tab'),
      const HandsStep('key', {'combo': 'ctrl+shift+tab'}),
    );
    expect(
      _one('ingrandisci'),
      const HandsStep('key', {'combo': 'ctrl+equal'}),
    );
    expect(
      _one('zoom indietro'),
      const HandsStep('key', {'combo': 'ctrl+minus'}),
    );
    expect(_m('ricarica la pagina')!.browserOnly, isTrue);
    expect(_m('torna indietro')!.steps.single.args['combo'], 'alt+left');
    expect(_m('annulla')!.browserOnly, isFalse);
  });

  test('press: spoken key chords', () {
    expect(
      _one('premi ctrl più s'),
      const HandsStep('key', {'combo': 'ctrl+s'}),
    );
    expect(
      _one('premi control shift t'),
      const HandsStep('key', {'combo': 'ctrl+shift+t'}),
    );
    expect(_one('premi invio'), const HandsStep('key', {'combo': 'enter'}));
    expect(_one('press F5'), const HandsStep('key', {'combo': 'f5'}));
    expect(
      _one('premi freccia giù'),
      const HandsStep('key', {'combo': 'down'}),
    );
    expect(_m('premi il pulsante verde'), isNull);
    expect(spokenCombo('ctrl ctrl s'), isNull);
  });

  test('click at the pointer', () {
    expect(
      _one('clicca'),
      const HandsStep('click', {'button': 'left', 'count': 1}),
    );
    expect(
      _one('doppio clic'),
      const HandsStep('click', {'button': 'left', 'count': 2}),
    );
    expect(
      _one('clic destro'),
      const HandsStep('click', {'button': 'right', 'count': 1}),
    );
    expect(
      _one('right click'),
      const HandsStep('click', {'button': 'right', 'count': 1}),
    );
  });

  test('type and open keep the words, refuse what reads like a task', () {
    expect(
      _one('scrivi Ciao Marco'),
      const HandsStep('type', {'text': 'Ciao Marco'}),
    );
    expect(_m('scrivi una risposta a Marco'), isNull);
    expect(_m('scrivi ciao e poi invia'), isNull);
    expect(_one('apri Firefox'), const HandsStep('open', {'name': 'Firefox'}));
    expect(
      _one('apri il Terminale'),
      const HandsStep('open', {'name': 'Terminale'}),
    );
    expect(
      _one("apri l'app Blender"),
      const HandsStep('open', {'name': 'Blender'}),
    );
    expect(_m('apri le impostazioni e accendi il tema scuro'), isNull);
    expect(_m('apri nuova scheda')!.steps.single.args['combo'], 'ctrl+t');
  });

  test('anything else goes to the model', () {
    for (final s in [
      'che tempo fa domani?',
      'scorri giù fino ai commenti',
      'cerca Jev nella pagina',
      'clicca sul pulsante Salva',
      '',
      'scorri giù\npoi su',
    ]) {
      expect(_m(s), isNull, reason: s);
    }
  });

  test('browsers by the name of the focused window', () {
    expect(isBrowserApp('Firefox'), isTrue);
    expect(isBrowserApp('Google Chrome'), isTrue);
    expect(isBrowserApp('Terminale'), isFalse);
    expect(isBrowserApp(null), isFalse);
  });

  group('runner', () {
    test('acts and remembers the scroll for «ancora»', () async {
      final hands = _FakeHands();
      final runner = InstantCommandRunner(hands, now: () => _t0);
      expect(await runner.tryRun('scorri giù di 4'), 'Scorro giù.');
      expect(await runner.tryRun('ancora'), 'Scorro giù.');
      expect(hands.calls, [
        const HandsStep('scroll', {'direction': 'down', 'amount': 4}),
        const HandsStep('scroll', {'direction': 'down', 'amount': 4}),
      ]);
    });

    test('a browser key with no browser in front goes to the model', () async {
      final hands = _FakeHands(focusedApp: 'Terminale');
      final runner = InstantCommandRunner(hands);
      expect(await runner.tryRun('ricarica'), isNull);
      expect(hands.calls, isEmpty);
      expect(await runner.tryRun('annulla'), 'Annullo.');
    });

    test('not a command: null, nothing touched', () async {
      final hands = _FakeHands();
      expect(await InstantCommandRunner(hands).tryRun('ciao'), isNull);
      expect(hands.calls, isEmpty);
    });

    test('a hands error is said, not thrown', () async {
      final hands = _FakeHands()..fail = true;
      expect(
        await InstantCommandRunner(hands).tryRun('scorri giù'),
        'Non ci riesco: extension missing',
      );
    });
  });
}
