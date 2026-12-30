import 'package:brainiac_plus/features/ai_assistant/services/whatsapp_aftermath.dart';
import 'package:brainiac_plus/features/ai_assistant/services/whatsapp_tool.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  WhatsappDelivery d(WhatsappOutcome how, [String? why]) =>
      (outcome: how, chat: 'Amici', text: 'Ciao\na tutti', why: why);

  test('nothing sent: a failure only when it was ordered', () {
    expect(whatsappAftermath([], ordered: false).failure, isNull);
    expect(whatsappAftermath([], ordered: true).failure, isNotNull);
  });

  test('sent, waiting and refused are ends, not failures', () {
    for (final how in [
      WhatsappOutcome.sent,
      WhatsappOutcome.waiting,
      WhatsappOutcome.refused,
      WhatsappOutcome.scheduled,
    ]) {
      final end = whatsappAftermath([d(how, 'x')], ordered: true);
      expect(end.failure, isNull, reason: how.name);
      expect(end.line, contains('Amici'));
      expect(end.line, contains('Ciao a tutti'));
    }
  });

  test('a failure followed by a send is a send; one left last is not', () {
    final failed = d(WhatsappOutcome.failed, 'WhatsApp non è collegato.');
    final sent = d(WhatsappOutcome.sent);
    expect(whatsappAftermath([failed, sent], ordered: true).failure, isNull);
    expect(
      whatsappAftermath([sent, failed], ordered: true).failure,
      contains('non è collegato'),
    );
  });
}
