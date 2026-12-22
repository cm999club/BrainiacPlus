import 'dart:convert';

import 'package:brainiac_plus/core/lophius/lophius.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/features/settings/providers/generation_handover.dart';
import 'package:brainiac_plus/features/settings/providers/lophius_controller.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/lophius_fakes.dart';

const _text = LophiusNotebookText(
  intro: 'i',
  model: 'm',
  prompts: 'p',
  chat: 'c',
);
const _rocm = LophiusTorch('ROCm', 'https://x/rocm', gpu: true);

void main() {
  late FakeLophiusMachine pc;
  late LophiusController c;
  late List<String> card;
  final paths = LophiusPaths('/h', os: HostOs.linux);

  LophiusController make({CardTurn? turn}) => LophiusController(
    machine: pc,
    paths: paths,
    card:
        turn ??
        (body, {required cancelled}) async {
          card.add('taken');
          await body();
          card.add('back');
        },
    poll: const Duration(milliseconds: 1),
    startTimeout: const Duration(milliseconds: 60),
    closeGrace: const Duration(milliseconds: 20),
  );

  setUp(() {
    pc = FakeLophiusMachine()..pythons['/usr/bin/python3'] = '3.14';
    card = [];
    c = make();
  });

  Future<void> ready() async {
    pc.files[paths.python] = '';
    pc.installed = '1.0.0';
    await c.refresh();
  }

  Future<Uri?> open({bool usesCard = true}) =>
      c.open('Qwen/Qwen3.5-0.8B', text: _text, usesCard: usesCard);

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 500 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(ok(), isTrue);
  }

  test('installs step by step, with this machine\'s PyTorch', () async {
    await c.refresh();
    expect(c.state.checked, isTrue);
    expect(c.state.installed, isFalse);
    pc.onSteps = () {
      if (pc.starts.length < lophiusInstallStepCount) return;
      pc.files[paths.python] = '';
      pc.installed = '1.0.0';
    };
    await c.install(_rocm);
    expect(pc.starts, hasLength(4));
    expect(pc.starts[0].executable, '/usr/bin/python3');
    expect(pc.starts[2].args.last, 'https://x/rocm');
    expect(c.state.installedVersion, '1.0.0');
    expect(c.state.last!.kind, LophiusOutcomeKind.installed);
    expect(c.state.busy, isFalse);
  });

  test('a Python too old is skipped; with none it says so', () async {
    pc.pythons
      ..['/usr/bin/python3'] = '3.9'
      ..['/usr/bin/python3.12'] = '3.12';
    await c.install(_rocm);
    expect(pc.starts.first.executable, '/usr/bin/python3.12');

    pc.starts.clear();
    pc.pythons.remove('/usr/bin/python3.12');
    await c.install(_rocm);
    expect(pc.starts, isEmpty);
    expect(c.state.last!.kind, LophiusOutcomeKind.noPython);
  });

  test('a step that fails stops there, with the reason', () async {
    pc.steps.addAll([
      (says: [], code: 0),
      (says: ['ERROR: no network', '[notice] x'], code: 1),
    ]);
    await c.install(_rocm);
    expect(pc.starts, hasLength(2));
    expect(c.state.last!.kind, LophiusOutcomeKind.installFailed);
    expect(c.state.last!.detail, 'ERROR: no network');
  });

  test('Ubuntu without python3-venv is told apart', () async {
    pc.steps.add((says: ['ensurepip is not available'], code: 1));
    await c.install(_rocm);
    expect(c.state.last!.kind, LophiusOutcomeKind.noVenv);
  });

  test('opens a page, keeps the card while open, gives it back', () async {
    await ready();
    final page = await open();
    expect(c.state.isOpen, isTrue);
    expect(page, c.state.page);
    expect(card, ['taken']);

    final order = jsonDecode(pc.starts.single.input!) as Map<String, Object?>;
    final token = order['token']! as String;
    expect(token, hasLength(64));
    expect(order['port'], kLophiusPort);
    expect(order['root'], paths.notebooks);
    expect(order.containsKey('allow_root'), isFalse);
    expect(page!.queryParameters['token'], token);
    // The token is in no argument, no environment and no file.
    expect(pc.starts.single.args.join(), isNot(contains(token)));
    expect('${pc.starts.single.environment}', isNot(contains(token)));
    pc.server!.say('GET /doc?token=$token');
    c.close();
    await until(() => !c.state.busy);
    expect(pc.files.values.join(), isNot(contains(token)));
    expect(pc.files[paths.log], contains('GET /doc?token=…'));

    expect(pc.server!.inputClosed, isTrue);
    expect(pc.server!.killed, isFalse);
    expect(card, ['taken', 'back']);
    expect(c.state.page, isNull);
    expect(c.state.last, isNull);
    expect(c.state.installed, isTrue);
  });

  test('a notebook that is there is never written over', () async {
    await ready();
    final nb = paths.notebookFor('Qwen/Qwen3.5-0.8B');
    pc.files[nb] = 'mine';
    await open();
    expect(pc.files[nb], 'mine');
    expect(pc.files[paths.serveScript], lophiusServeScript);
    c.close();
    await until(() => !c.state.busy);
  });

  test('on the processor alone the card is not taken', () async {
    await ready();
    expect(await open(usesCard: false), isNotNull);
    expect(card, isEmpty);
    c.close();
    await until(() => !c.state.busy);
  });

  test('a server that does not end is killed', () async {
    await ready();
    await open();
    pc.server!.obeys = false;
    c.close();
    expect(c.state.activity, LophiusActivity.closing);
    await until(() => !c.state.busy);
    expect(pc.server!.killed, isTrue);
  });

  test('cancelled while it starts: nothing opens, nothing is said', () async {
    await ready();
    pc.serverUp = false;
    final page = open();
    await until(() => pc.server != null);
    c.close();
    expect(await page, isNull);
    expect(c.state.last, isNull);
    expect(card, ['taken', 'back']);
  });

  test('cancelled in line for the card, the server never starts', () async {
    c = make(turn: (body, {required cancelled}) => cancelled);
    await ready();
    final page = open();
    expect(c.state.activity, LophiusActivity.waiting);
    c.close();
    expect(await page, isNull);
    expect(pc.starts, isEmpty);
    expect(c.state.busy, isFalse);
  });

  test('it says why it did not open', () async {
    await ready();
    pc.free = false;
    expect(await open(), isNull);
    expect(c.state.last!.kind, LophiusOutcomeKind.portBusy);
    expect(pc.starts, isEmpty);

    pc
      ..free = true
      ..serverUp = false;
    expect(await open(), isNull);
    expect(c.state.last!.kind, LophiusOutcomeKind.openFailed);
    expect(pc.server!.inputClosed, isTrue);

    c = make(
      turn: (body, {required cancelled}) => throw const HandoverRefused('no'),
    );
    await ready();
    expect(await open(), isNull);
    expect(c.state.last!.kind, LophiusOutcomeKind.cardRefused);
    expect(c.state.last!.detail, 'no');
  });

  test(
    'a server that dies by itself gives the card back and says it',
    () async {
      await ready();
      await open();
      pc.server!
        ..say('MemoryError: x')
        ..end(1);
      await until(() => !c.state.busy);
      expect(c.state.last!.kind, LophiusOutcomeKind.endedAlone);
      expect(c.state.last!.detail, 'MemoryError: x');
      expect(card, ['taken', 'back']);
    },
  );

  test('the app going away closes the server', () async {
    await ready();
    await open();
    c.dispose();
    expect(pc.server!.inputClosed, isTrue);
  });
}
