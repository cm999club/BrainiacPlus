import 'package:brainiac_plus/features/devices/phone_api/phone_chat_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('una risposta di testo in corso si ferma per prima', () {
    expect(
      phoneStopPlan(canStopReply: true, loading: true),
      PhoneStopPlan.reply,
    );
    expect(
      phoneStopPlan(canStopReply: true, loading: false),
      PhoneStopPlan.reply,
    );
  });

  test('un compito dell\'agente in corso: si ferma il compito', () {
    expect(
      phoneStopPlan(canStopReply: false, loading: true),
      PhoneStopPlan.task,
    );
  });

  test('niente in corso: niente da fermare, nessun effetto', () {
    expect(
      phoneStopPlan(canStopReply: false, loading: false),
      PhoneStopPlan.nothing,
    );
  });
}
