import 'dart:io';

import 'package:brainiac_plus/core/whatsapp/whatsapp_store.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/credential_file_guard.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  late WhatsappStore store;

  setUp(() {
    home = Directory.systemTemp.createTempSync('bp-wa-store');
    store = WhatsappStore(home.path);
  });
  tearDown(() => home.deleteSync(recursive: true));

  test('keys are private files in a private folder', () async {
    await store.writeKey(WhatsappStore.viewerKeyFile, 'viewer-key-123');
    expect(store.readKey(WhatsappStore.viewerKeyFile), 'viewer-key-123');
    expect(store.dir.statSync().mode & 0x1ff, 0x1c0); // 0700
    final f = File('${store.dir.path}/viewer.key');
    expect(f.statSync().mode & 0x1ff, 0x180); // 0600
  });

  test('only the three key files are written as keys', () {
    expect(() => store.writeKey('session.json', 'x'), throwsArgumentError);
  });

  test('a key file that is a link is not read', () async {
    store.dir.createSync(recursive: true);
    File('${home.path}/elsewhere').writeAsStringSync('planted-value-123\n');
    Link('${store.dir.path}/admin.key').createSync('${home.path}/elsewhere');
    expect(store.readKey(WhatsappStore.adminKeyFile), isNull);
  });

  test('the session id round-trips; garbage is none', () async {
    expect(store.readSessionId(), isNull);
    await store.writeSessionId('abc-123');
    expect(store.readSessionId(), 'abc-123');
    File('${store.dir.path}/session.json').writeAsStringSync('nope');
    expect(store.readSessionId(), isNull);
  });

  test('every key is a known secret, hidden from the models', () async {
    await store.writeKey(WhatsappStore.adminKeyFile, 'admin-key-abcdef');
    await store.writeKey(WhatsappStore.operatorKeyFile, 'operator-key-ghij');
    expect(store.knownSecrets(), ['admin-key-abcdef', 'operator-key-ghij']);
    expect(
      gatewayKnownSecrets(home.path),
      containsAll(['admin-key-abcdef', 'operator-key-ghij']),
    );
  });

  group('the folder is secret to the agent', () {
    test('file tools refuse it', () {
      expect(isGatewaySecretPath('/a/.brainiac/whatsapp'), isTrue);
      expect(isGatewaySecretPath('/a/.brainiac/whatsapp/admin.key'), isTrue);
      expect(isGatewaySecretPath('/a/.brainiac/whatsapp-notes'), isFalse);
      expect(
        appSecretRefusal('/a/.brainiac/whatsapp/viewer.key'),
        gatewaySecretRefusal,
      );
    });

    test('a command naming it is refused', () {
      expect(
        credentialFileNamedIn('cat ~/.brainiac/whatsapp/admin.key'),
        isNotNull,
      );
      expect(credentialFileNamedIn('ls ~/.brainiac/whatsapp'), isNotNull);
      expect(credentialFileNamedIn('ls ~/.brainiac/whatsapp-notes'), isNull);
    });
  });
}
