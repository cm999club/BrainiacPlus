import 'package:brainiac_plus/core/platform/window_bus.dart';
import 'package:flutter_test/flutter_test.dart';

/// Two transports wired to each other: what one sends, the other receives.
/// This is the whole point of the transport seam — the protocol gets
/// exercised for real, without launching windows.
class _Wire implements WindowTransport {
  _Wire(this.myId);

  final int myId;
  final Map<int, _Wire> network = {};

  Future<Object?> Function(String, Object?, int)? _handler;

  /// Windows that have "closed": sending to one throws, as the plugin does.
  final Set<int> dead = {};

  void connect(_Wire other) {
    network[other.myId] = other;
    other.network[myId] = this;
  }

  @override
  Future<void> send(
    int targetWindowId,
    String method,
    Object? arguments,
  ) async {
    if (dead.contains(targetWindowId)) {
      throw StateError('window $targetWindowId is gone');
    }
    final target = network[targetWindowId];
    if (target == null) throw StateError('no window $targetWindowId');
    await target._handler?.call(method, arguments, myId);
  }

  @override
  void listen(
    Future<Object?> Function(String method, Object? arguments, int from)?
    handler,
  ) => _handler = handler;

  @override
  Future<List<int>> peers() async => network.keys.toList();
}

void main() {
  late _Wire mainWire;
  late _Wire panelWire;
  late MainWindowBus main;
  late PanelWindowBus panel;

  setUp(() {
    mainWire = _Wire(WindowWire.mainWindowId);
    panelWire = _Wire(7);
    mainWire.connect(panelWire);
    main = MainWindowBus(mainWire)..start();
    panel = PanelWindowBus(panelId: 'agents', transport: panelWire);
  });

  test('un pannello che entra viene registrato', () async {
    await panel.join();

    expect(main.panelWindows, contains(7));
    expect(main.panelOf(7), 'agents');
  });

  test('lo stato pubblicato arriva al pannello', () async {
    Object? received;
    panel.onState('agents', (payload) => received = payload);
    await panel.join();

    await main.publish('agents', {
      'tasks': [
        {'id': 'bgtask:1'},
      ],
    });

    expect(received, isA<Map>());
    expect((received! as Map)['tasks'], hasLength(1));
  });

  test('chi entra dopo riceve subito lo stato corrente, non uno schermo '
      'vuoto', () async {
    // Il caso reale: stacchi il pannello mentre gli agenti stanno già
    // girando. Senza questo vedresti il vuoto fino al prossimo cambiamento.
    await main.publish('agents', {'tasks': []});
    await main.publish('chat', {'messages': 3});

    final topics = <String, Object?>{};
    panel
      ..onState('agents', (p) => topics['agents'] = p)
      ..onState('chat', (p) => topics['chat'] = p);

    await panel.join();

    expect(topics.keys, containsAll(['agents', 'chat']));
  });

  test('un\'azione del pannello arriva alla finestra principale con i suoi '
      'argomenti', () async {
    String? cancelled;
    main.onAction('cancel', (args) => cancelled = args['id']?.toString());
    await panel.join();

    await panel.send('cancel', {'id': 'bgtask:42'});

    expect(cancelled, 'bgtask:42');
  });

  test('l\'azione dice anche da quale finestra arriva', () async {
    Object? from;
    main.onAction('dock', (args) => from = args['fromWindow']);
    await panel.join();

    await panel.send('dock', {'path': 'lib/main.dart'});

    expect(from, isA<int>());
    expect(main.panelOf(from! as int), isNotNull);
  });

  test('un\'azione senza gestore non fa saltare niente', () async {
    await panel.join();
    await expectLater(panel.send('inesistente'), completes);
  });

  test('uscendo, il pannello viene dimenticato', () async {
    await panel.join();
    await panel.leave();

    expect(main.panelWindows, isEmpty);
  });

  test('una finestra sparita senza salutare viene dimenticata al primo '
      'invio fallito', () async {
    // Chiusa dall'utente con la X: nessun «bye» arriva mai. La principale
    // non deve continuare a parlare al vuoto a ogni aggiornamento.
    await panel.join();
    expect(main.panelWindows, contains(7));

    mainWire.dead.add(7);
    await main.publish('agents', {'tasks': []});

    expect(main.panelWindows, isEmpty);
  });

  test('lo stato pubblicato dopo che tutti sono usciti non lancia', () async {
    await expectLater(main.publish('agents', {'tasks': []}), completes);
  });

  test('due pannelli ricevono entrambi lo stesso stato', () async {
    final second = _Wire(9);
    mainWire.connect(second);
    final other = PanelWindowBus(panelId: 'monitor', transport: second);

    var a = 0;
    var b = 0;
    panel.onState('agents', (_) => a++);
    other.onState('agents', (_) => b++);
    await panel.join();
    await other.join();

    await main.publish('agents', {'tasks': []});

    expect(a, 1);
    expect(b, 1);
  });
}
