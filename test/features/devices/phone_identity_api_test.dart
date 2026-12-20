import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_store.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  late PhoneSessionApi api;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('phone_identity_');
    api = PhoneSessionApi(
      projects: () async => [
        WorkspaceProject(
          name: 'rete7',
          path: root.path,
          hasLib: true,
          kind: ProjectKind.flutter,
        ),
      ],
      chatsDir: () async => root,
    );
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'project.identity: nome, colori, font, presenza del logo, mai i byte',
    () async {
      const store = ProjectIdentityStore();
      final identity = ProjectIdentity.defaults(
        name: 'Palestra Pro',
        primary: BrandColor('#6366F1'),
      ).copyWith(tagline: 'Iscritti, abbonamenti');
      expect(store.save(root.path, identity), isTrue);

      final r = await api.handle('project.identity', {'project': root.path});
      final id = r['identity'] as Map<String, Object?>;
      expect(id['name'], 'Palestra Pro');
      expect(id['tagline'], 'Iscritti, abbonamenti');
      expect(id['primary'], '#6366F1');
      expect(id['schemes'], isNotEmpty);
      expect(id['colors'], isA<Map<String, Object?>>());
      expect((id['logo'] as Map)['png'], isFalse);
      expect((id['logo'] as Map)['svg'], isFalse);
      expect(id.containsKey('bytes'), isFalse);
    },
  );

  test('nessuna identità o chat libera: identity null', () async {
    expect(await api.handle('project.identity', {'project': root.path}), {
      'identity': null,
    });
    expect(await api.handle('project.identity', {'project': null}), {
      'identity': null,
    });
  });

  test('un progetto fuori elenco: badProject', () async {
    try {
      await api.handle('project.identity', {'project': '/altrove'});
      fail('doveva essere rifiutato');
    } on PhoneApiError catch (e) {
      expect(e.code, 'badProject');
    }
  });
}
