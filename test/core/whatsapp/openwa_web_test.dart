import 'package:brainiac_plus/core/whatsapp/openwa_web.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the chats page of the personal OpenWA', () {
    expect(openWaChatsUrl().toString(), 'http://127.0.0.1:2790/chats');
  });

  test('the WhatsApp window goes only to the personal OpenWA', () {
    expect(openWaWebAllows('http://127.0.0.1:2790/chats'), isTrue);
    expect(openWaWebAllows('http://127.0.0.1:2790/sessions?x=1'), isTrue);
    expect(openWaWebAllows('about:blank'), isTrue);
    // another project's OpenWA, other hosts, links in messages, other schemes.
    expect(openWaWebAllows('http://127.0.0.1:2785/chats'), isFalse);
    expect(openWaWebAllows('http://localhost:2790/chats'), isFalse);
    expect(openWaWebAllows('https://127.0.0.1:2790/'), isFalse);
    expect(openWaWebAllows('https://example.com/'), isFalse);
    expect(openWaWebAllows('file:///etc/passwd'), isFalse);
    expect(openWaWebAllows('javascript:alert(1)'), isFalse);
  });

  test('the sign-in takes the key as an argument, with the CSRF header', () {
    expect(kOpenWaSignInBody, contains("'X-API-Key': apiKey"));
    expect(
      kOpenWaSignInBody,
      contains("'X-Requested-With': 'OpenWA-Dashboard'"),
    );
    expect(kOpenWaSignInBody, contains("method: 'POST'"));
    expect(kOpenWaSignInBody, contains("location.replace('/chats')"));
  });
}
