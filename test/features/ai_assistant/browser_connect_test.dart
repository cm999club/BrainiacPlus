import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/browser/chrome_profiles.dart';
import 'package:brainiac_plus/core/browser/everyday_link.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_connect.dart';
import 'package:brainiac_plus/features/ai_assistant/services/interaction_broker.dart';
import 'package:flutter_test/flutter_test.dart';

class _Link extends EverydayLink {
  static ChromeLinkState now = ChromeLinkState.off;
  const _Link();

  @override
  Future<ChromeLinkState> state(ChromeFlavor flavor) async => now;
}

void main() {
  const choice = EverydayChrome(
    flavor: ChromeFlavor.chrome,
    directory: 'Profile 1',
  );
  late InteractionBroker broker;
  final records = <InteractionRecord>[];
  setUp(() {
    broker = InteractionBroker()..addViewer();
    _Link.now = ChromeLinkState.off;
    records.clear();
  });
  tearDown(() => broker.dispose());

  Future<ChromeLinkEnd> ask() => chromeLinkVia(
    broker,
    sessionKey: () => 'k',
    link: const _Link(),
    onRecord: records.add,
    every: const Duration(milliseconds: 5),
  )(choice);

  Future<void> reply(String label) async {
    await Future<void>.delayed(Duration.zero);
    broker.answer(
      broker.pending.single.id,
      InteractionAnswer(
        choices: {
          kChromeLinkTitle: [label],
        },
      ),
    );
  }

  test('la card porta il profilo e i passi, e resta uguale nel file', () async {
    final future = ask();
    await Future<void>.delayed(Duration.zero);
    final r = broker.pending.single;
    expect(r.sessionId, 'k');
    expect(r.detail, contains('chrome://inspect/#remote-debugging'));
    final back = InteractionRequest.fromJson(r.toJson())!;
    expect(
      (back.chromeLink!.flavor, back.chromeLink!.directory),
      ('chrome', 'Profile 1'),
    );
    await reply(kChromeLinkDecline);
    expect(await future, ChromeLinkEnd.declined);
  });

  test('acceso il debug remoto la run riparte da sola', () async {
    final future = ask();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(broker.pending, hasLength(1));
    _Link.now = ChromeLinkState.ready;
    expect(await future, ChromeLinkEnd.linked);
    expect(broker.pending, isEmpty);
    expect(records.single.answer!.choices[kChromeLinkTitle], [kChromeLinkDone]);
  });

  test('«Fatto» vale come collegato', () async {
    final future = ask();
    await reply(kChromeLinkDone);
    expect(await future, ChromeLinkEnd.linked);
  });

  test('run fermata, e nessuna chat sullo schermo', () async {
    final future = ask();
    await Future<void>.delayed(Duration.zero);
    broker.cancel(broker.pending.single.id);
    expect(await future, ChromeLinkEnd.stopped);
    broker.removeViewer();
    expect(await ask(), ChromeLinkEnd.unseen);
  });
}
