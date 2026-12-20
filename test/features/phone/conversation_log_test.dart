import 'package:brainiac_plus/features/phone/conversation_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la conversazione tiene l\'ordine: sentito, risposto, sentito…', () {
    final log = ConversationLog();
    log.heard('che ore sono');
    log.reply('Sono le tre.');
    log.heard('grazie');

    expect(log.entries, hasLength(3));
    expect(log.entries[0].fromCore, isFalse);
    expect(log.entries[1].fromCore, isTrue);
    expect(log.entries[1].text, 'Sono le tre.');
    expect(log.entries[2].text, 'grazie');
  });

  test('oltre il tetto cade il più vecchio, mai il più recente', () {
    final log = ConversationLog(cap: 3);
    log.heard('uno');
    log.reply('due');
    log.heard('tre');
    log.reply('quattro');

    expect(log.entries, hasLength(3));
    expect(log.entries.first.text, 'due');
    expect(log.entries.last.text, 'quattro');
  });

  test('il testo vuoto non diventa una bolla', () {
    final log = ConversationLog();
    log.heard('');
    log.reply('   ');
    expect(log.isEmpty, isTrue);
  });

  test('entries è una vista, non la lista interna', () {
    final log = ConversationLog();
    log.heard('ciao');
    expect(() => log.entries.clear(), throwsUnsupportedError);
  });
}
