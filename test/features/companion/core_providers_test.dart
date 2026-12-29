import 'dart:async';
import 'dart:ui' show Locale;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/interaction_broker_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/companion/companion_frame.dart';
import 'package:brainiac_plus/features/companion/companion_host.dart';
import 'package:brainiac_plus/features/companion/core_notices.dart';
import 'package:brainiac_plus/features/companion/core_providers.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _answer = Provider<void Function(String, String)>(
  (ref) =>
      (request, option) => companionAnswer(ref, request, option),
);

InteractionRequest _request(String id, InteractionKind kind) =>
    InteractionRequest(
      id: id,
      kind: kind,
      title: 'Quale?',
      questions: const [
        InteractionQuestion(
          header: 'x',
          question: 'Quale?',
          options: [
            InteractionOption(label: 'Rosso'),
            InteractionOption(label: 'Blu'),
          ],
        ),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the Core is out there only when it is on and has said so', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(coreOutsideProvider), isFalse);
    expect(callCore(c.read), isFalse);
    c.read(coreAliveProvider.notifier).state = true;
    expect(c.read(coreOutsideProvider), isTrue);
    expect(callCore(c.read), isTrue);
    expect(c.read(coreCallsProvider), 1);
    c
        .read(extendedSettingsProvider.notifier)
        .setSettings(const ExtendedAppSettings(coreOnScreen: false));
    expect(c.read(coreOutsideProvider), isFalse);
  });

  test('an old «off» nobody chose does not keep the Core inside', () {
    expect(const ExtendedAppSettings().coreOnScreen, isTrue);
    expect(
      ExtendedAppSettings.fromJson({'coreOnScreen': false}).coreOnScreen,
      isTrue,
    );
    final off = const ExtendedAppSettings(coreOnScreen: false).toJson();
    expect(ExtendedAppSettings.fromJson(off).coreOnScreen, isFalse);
  });

  test('answers only a question, only with one of its options', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final broker = c.read(interactionBrokerProvider);
    final answer = c.read(_answer);
    InteractionAnswer? got;
    unawaited(
      broker
          .request(_request('q', InteractionKind.question))
          .then((a) => got = a),
    );
    broker.request(_request('a', InteractionKind.approval)).ignore();
    answer('a', 'Rosso');
    answer('q', 'Verde');
    expect(broker.pending, hasLength(2));
    answer('q', 'Blu');
    await Future<void>.delayed(Duration.zero);
    expect(got!.choices, {
      'Quale?': ['Blu'],
    });
    expect(broker.pending.single.id, 'a');
  });

  test('a notice crosses in the app language and without secrets', () {
    final t = lookupAppLocalizations(const Locale('it'));
    final key = 'sk-ant-api03-${'aB3' * 20}';
    final words = companionNoticeWords(
      t,
      CoreNotice(
        id: 'x',
        kind: CoreNoticeKind.failed,
        title: 'Pubblica',
        detail: 'chiave $key',
        projectPath: r'C:\lavori\Sito',
        at: DateTime(2026, 12, 29, 9, 5),
        target: CoreNoticeTarget.agents,
      ),
    );
    expect(words.head, 'Non riuscito · Sito · 09:05');
    expect(words.detail, isNot(contains(key)));
    expect(words.act, 'Vedi');

    final frame = companionFrameOf(
      const CompanionInputs(
        on: true,
        notices: [
          CoreNotice(
            id: 'ask:1',
            kind: CoreNoticeKind.ask,
            title: 'Posso eseguire?',
            target: CoreNoticeTarget.chat,
          ),
        ],
      ),
      wordsOf: (n) => companionNoticeWords(t, n),
    );
    final notice = (frame['notices']! as List).single as Map;
    expect(notice['act'], 'Vedi e decidi');
    expect(notice.containsKey('request'), isFalse);
  });
}
