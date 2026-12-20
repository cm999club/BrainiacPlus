import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_interactions.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart'
    show PhoneApiError;
import 'package:brainiac_plus/features/phone/projects/phone_session_models.dart';
import 'package:flutter_test/flutter_test.dart';

const _wa = InteractionRequest(
  id: 'ap-1',
  kind: InteractionKind.approval,
  title: 'WhatsApp: inviare a Marco Rinaldi (+39333)',
  detail: 'arrivo alle 8',
  actionKind: kWhatsappSendAction,
  sessionId: '-::s1',
);

const _risky = InteractionRequest(
  id: 'ap-2',
  kind: InteractionKind.approval,
  title: 'eseguire «rm -rf build»',
  detail: 'token=segreto',
  sessionId: '-::s1',
);

void main() {
  test('a WhatsApp send shows its text and is decided on the phone', () {
    final j = interactionJson(_wa);
    expect(j['phoneDecides'], isTrue);
    expect(j['detail'], 'arrivo alle 8');
    expect(j.containsKey('waiting'), isFalse);
    final p = PhoneInteraction.fromJson(j)!;
    expect(p.isApproval, isTrue);
    expect(p.phoneDecides, isTrue);
    expect(p.detail, 'arrivo alle 8');
  });

  test('every other approval stays on the computer, detail hidden', () {
    final j = interactionJson(_risky);
    expect(j.containsKey('detail'), isFalse);
    expect(j.containsKey('phoneDecides'), isFalse);
    expect(j['waiting'], 'computer');
    expect(
      () => answerFromPhone(_risky, null, null, rawApprove: true),
      throwsA(isA<PhoneApiError>()),
    );
  });

  test('yes is once, no is never, anything else is refused', () {
    expect(
      answerFromPhone(_wa, null, null, rawApprove: true).approval,
      ApprovalScope.once,
    );
    expect(
      answerFromPhone(_wa, null, null, rawApprove: false).approval,
      ApprovalScope.never,
    );
    expect(
      () => answerFromPhone(_wa, null, null, rawApprove: 'yes'),
      throwsA(isA<PhoneApiError>()),
    );
    expect(
      () => answerFromPhone(_wa, null, null),
      throwsA(isA<PhoneApiError>()),
    );
  });
}
